{% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
  require "fiber/execution_context"
{% end %}

module Porting
  private module SQLiteTasks
    {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
      private WORKERS = Fiber::ExecutionContext::Parallel.new("porting-sqlite", 2)
    {% end %}

    def self.run(type : T.class, &work : -> T) : Channel(Outcome(T)) forall T
      result = Channel(Outcome(T)).new(1)
      task = work
      {% if compare_versions(Crystal::VERSION, "1.21.0") >= 0 %}
        WORKERS.spawn { deliver(result, task) }
      {% else %}
        spawn { deliver(result, task) }
      {% end %}
      result
    end

    def self.retry_busy(timeout : Time::Span, &)
      started = Time.instant
      loop do
        return yield
      rescue error : ::SQLite3::Exception
        raise error unless busy?(error)

        remaining = timeout - started.elapsed
        if remaining <= Time::Span.zero
          ProjectError.raise_for(FailureCode::StorageBusy, error.message || "SQLite project is busy")
        end
        sleep Math.min(10.milliseconds, remaining)
      end
    end

    private def self.busy?(error : ::SQLite3::Exception) : Bool
      code = error.code & 0xff
      code == LibSQLite3::Code::BUSY.value || code == LibSQLite3::Code::LOCKED.value
    end

    private def self.deliver(channel : Channel(Outcome(T)), work : Proc(T)) : Nil forall T
      channel.send(Outcome(T).new(work.call))
    rescue error : ProjectError
      channel.send(Outcome(T).new(error.failure))
    rescue error : JSON::ParseException
      channel.send(Outcome(T).new(Failure.new(FailureCode::InvalidStore, error.message || "Invalid stored JSON")))
    rescue error : ::SQLite3::Exception | DB::Error | IO::Error
      channel.send(Outcome(T).new(Failure.new(FailureCode::StorageFailed, error.message || "SQLite project operation failed")))
    ensure
      channel.close
    end
  end
end
