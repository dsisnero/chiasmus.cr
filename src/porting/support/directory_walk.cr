require "dir-walk"

module Porting
  module Support
    # Shared adapter for dir-walk. Hidden entries are excluded, symlinks are
    # not followed, and .gitignore files do not alter a scan's results.
    module DirectoryWalk
      extend self

      def files(root : String, max_depth : Int32 = 0, *, strict : Bool = false,
                prune : Proc(String, Bool)? = nil) : Array(String)
        paths = Channel(String).new(256)
        result = Channel(Array(String)).new(1)
        first_error : Exception? = nil
        error_mutex = Mutex.new

        spawn do
          collected = [] of String
          while path = paths.receive?
            collected << path
          end
          result.send(collected)
        end

        begin
          Dir::Walk.walk(config(max_depth), root) do |path, entry, error|
            if error
              error_mutex.synchronize { first_error ||= error } if strict
              next
            end
            next unless entry

            if prune.try(&.call(path))
              raise Dir::Walk::ErrSkipDir.new if entry.dir?
              next
            end
            next unless entry.file?

            paths.send(path)
          end
        ensure
          paths.close
        end

        if error = error_mutex.synchronize { first_error }
          raise error
        end
        result.receive
      end

      private def config(max_depth : Int32) : Dir::Walk::Config
        ignore_options = Dir::Walk::Ignore::IgnoreOptions.new(
          hidden: true,
          ignore: false,
          parents: false,
          git_ignore: false,
          git_exclude: false,
          require_git: false,
        )

        Dir::Walk::Config.new(
          follow: false,
          max_depth: max_depth,
          ignore: true,
          ignore_opts: ignore_options,
        )
      end
    end
  end
end
