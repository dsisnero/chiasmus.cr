# Bounded execution helper.
#
# Crystal's `HTTP::Client` has no default read timeout, so a provider that
# accepts a connection and then never answers blocks its caller forever. The
# MCP server must stay responsive, so calls into an embedding provider are
# wrapped in a deadline instead of trusting the socket.
#
# A timed-out block keeps running in its fiber until its own I/O gives up; the
# budget is about giving the caller an answer, not about cancelling the work.

module Chiasmus
  module Utils
    module Deadline
      extend self

      class Exceeded < Exception
      end

      # Run `block`, raising `Exceeded` when it outlives `timeout`.
      def run(timeout : Time::Span, description : String, &block : -> T) : T forall T
        outcome = Channel(T | Exception).new(1)
        spawn do
          outcome.send(block.call)
        rescue ex
          outcome.send(ex)
        end

        select
        when value = outcome.receive
          raise value if value.is_a?(Exception)
          value
        when timeout(deadline_adjust(timeout))
          raise Exceeded.new("#{description} did not complete within #{format_span(timeout)}")
        end
      end

      # `select` rejects a zero span; a spent budget still needs a timeout value
      # so it fails immediately instead of starting work that cannot finish.
      private def deadline_adjust(timeout : Time::Span) : Time::Span
        timeout > Time::Span.zero ? timeout : Time::Span.new(nanoseconds: 1)
      end

      def format_span(span : Time::Span) : String
        seconds = span.total_seconds
        seconds >= 1 ? "#{seconds.round(1)}s" : "#{span.total_milliseconds.round(0).to_i}ms"
      end

      # Positive millisecond override from `name`, otherwise `default`.
      def from_env(name : String, default : Time::Span) : Time::Span
        millis = ENV[name]?.try(&.strip).try(&.to_i?)
        return default unless millis && millis > 0
        millis.milliseconds
      end

      # Wall-clock allowance shared by several sequential bounded calls.
      struct Budget
        def initialize(@total : Time::Span)
          @started = Time.instant
        end

        def total : Time::Span
          @total
        end

        def remaining : Time::Span
          @total - (Time.instant - @started)
        end

        def expired? : Bool
          remaining <= Time::Span.zero
        end

        # Longest slice this budget still allows, capped at `cap`.
        def slice(cap : Time::Span) : Time::Span
          remaining < cap ? remaining : cap
        end
      end
    end
  end
end
