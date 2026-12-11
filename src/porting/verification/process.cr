require "../verification"

{% if flag?(:darwin) || (flag?(:linux) && !flag?(:musl) && !flag?(:android)) %}
  require "./unix_spawn"
{% end %}

module Porting::Verification
  # The separately selected Unix process backend uses private process groups.
  # Commands are trusted local executables, and may be run concurrently.
  class ProcessRunner < Runner
    private CLEANUP_LIMIT = 1.second

    getter max_concurrency : Int32
    getter fingerprint : String

    def initialize(@max_concurrency : Int32 = 1)
      unless @max_concurrency.in?(1..64)
        Validation.invalid("Expected process concurrency between 1 and 64")
      end
      @slots = Channel(Bool).new(@max_concurrency)
      platform = {{ {flag?(:darwin), flag?(:linux), flag?(:musl), flag?(:x86_64), flag?(:aarch64)} }}
      identity = "porting/unix-posix-spawn/v1/#{platform}/#{CLEANUP_LIMIT.total_milliseconds}/#{@max_concurrency}"
      @fingerprint = Digest::SHA256.hexdigest(identity)
    end

    def self.supported? : Bool
      {% if flag?(:darwin) || (flag?(:linux) && !flag?(:musl) && !flag?(:android)) %}
        true
      {% else %}
        false
      {% end %}
    end

    def run(invocation : Invocation, cancellation : Cancellation) : Channel(Execution)
      result = Channel(Execution).new(1)
      spawn deliver(result, invocation, cancellation)
      result
    end

    private def deliver(result : Channel(Execution), invocation : Invocation, cancellation : Cancellation) : Nil
      result.send(run_queued(invocation, cancellation))
    ensure
      result.close
    end

    private def run_queued(invocation : Invocation, cancellation : Cancellation) : Execution
      return Execution.new(ProcessStatus::Cancelled) if cancellation.cancelled?
      unless self.class.supported?
        return Execution.new(ProcessStatus::Unsupported, diagnostic: "The process-group runner requires macOS or glibc Linux")
      end
      select
      when cancellation.signal.receive?
        return Execution.new(ProcessStatus::Cancelled)
      when @slots.send(true)
      end
      begin
        return Execution.new(ProcessStatus::Cancelled) if cancellation.cancelled?

        {% if flag?(:darwin) || (flag?(:linux) && !flag?(:musl) && !flag?(:android)) %}
          execute(invocation, cancellation)
        {% else %}
          Execution.new(ProcessStatus::Unsupported)
        {% end %}
      ensure
        @slots.receive
      end
    end

    {% if flag?(:darwin) || (flag?(:linux) && !flag?(:musl) && !flag?(:android)) %}
      private record StreamResult, capture : Capture, error : String? = nil
      private alias Exit = Process::Status | String

      private def execute(invocation : Invocation, cancellation : Cancellation) : Execution
        started = Time.instant
        stdout_read, stdout_write = IO.pipe(write_blocking: true)
        stderr_read, stderr_write = IO.pipe(write_blocking: true)

        begin
          pid = UnixSpawn.start(invocation, stdout_write, stderr_write)
        rescue error : IO::Error
          return Execution.new(ProcessStatus::StartFailed, diagnostic: error.message)
        ensure
          stdout_write.close
          stderr_write.close
        end
        stdout_result = Channel(StreamResult).new(1)
        stderr_result = Channel(StreamResult).new(1)
        process_result = Channel(Exit).new(1)
        child = Process.new(Crystal::System::Process.new(pid))
        spawn drain(stdout_read, invocation.output_limit, stdout_result)
        spawn drain(stderr_read, invocation.output_limit, stderr_result)
        spawn wait_process(child, process_result)

        state = ProcessStatus::Exited
        exit = select
        when value = process_result.receive
          value
        when cancellation.signal.receive?
          state = ProcessStatus::Cancelled
          nil
        when timeout(Math.max(1.nanosecond, invocation.timeout - started.elapsed))
          state = ProcessStatus::TimedOut
          nil
        end
        group_error = UnixSpawn.kill_group(pid)
        group_stopped = group_error.nil?
        deadline = Time.instant + CLEANUP_LIMIT
        exit ||= receive_until(process_result, deadline)
        stdout = receive_until(stdout_result, deadline) || StreamResult.new(Capture.new("", true), "stdout did not close after process cleanup")
        stderr = receive_until(stderr_result, deadline) || StreamResult.new(Capture.new("", true), "stderr did not close after process cleanup")
        diagnostic = group_error || stdout.error || stderr.error
        code = nil
        signal = nil
        case exit
        when Process::Status
          signal = exit.exit_signal?.try(&.value)
          code = exit.exit_code unless signal
        when String
          diagnostic ||= exit
        when Nil
          diagnostic ||= "Child did not exit after process cleanup"
        end
        state = ProcessStatus::ExecutionFailed if state.exited? && diagnostic
        Execution.new(state, stdout.capture, stderr.capture, code, signal, diagnostic)
      rescue error : IO::Error
        Execution.new(ProcessStatus::ExecutionFailed, diagnostic: error.message)
      ensure
        UnixSpawn.kill_group(pid) if pid && !group_stopped
        stdout_read.try(&.close)
        stderr_read.try(&.close)
        stdout_write.try(&.close)
        stderr_write.try(&.close)
      end

      private def wait_process(process : Process, result : Channel(Exit)) : Nil
        result.send(process.wait)
      rescue error : IO::Error | RuntimeError
        result.send(error.message || "Child wait failed")
      end

      private def drain(io : IO::FileDescriptor, limit : Int32, result : Channel(StreamResult)) : Nil
        buffer = Bytes.new(8192)
        captured = IO::Memory.new
        truncated = false
        error = nil
        begin
          while (count = io.read(buffer)) > 0
            available = Math.min(limit - captured.size, count)
            truncated ||= available < count
            captured.write(buffer[0, available]) if available > 0
            Fiber.yield
          end
        rescue failure : IO::Error
          error = failure.message || "Child output drain failed"
        ensure
          result.send(StreamResult.new(Capture.new(captured.to_s, truncated), error))
        end
      end

      private def receive_until(channel : Channel(T), deadline : Time::Instant) : T? forall T
        select
        when result = channel.receive
          result
        when timeout(Math.max(1.nanosecond, deadline - Time.instant))
          nil
        end
      end
    {% end %}
  end
end
