module Porting
  module RepositoryIdentity
    extend self

    record Context, repo_root : String, common_dir : String

    def at_root(path : String, root : String?) : String
      return path if root.nil? || Path.new(path).absolute?

      File.join(root, path)
    end

    def context_for(path : String) : Context?
      current = canonical_path(Dir.exists?(path) ? path : File.dirname(path))

      loop do
        git_entry = File.join(current, ".git")
        if Dir.exists?(git_entry)
          git_dir = canonical_path(git_entry)
          if File.file?(File.join(git_dir, "HEAD"))
            return Context.new(repo_root: current, common_dir: git_common_dir_for(git_dir))
          end
        end

        if File.file?(git_entry)
          if git_dir = parse_git_dir_pointer(git_entry)
            return Context.new(repo_root: current, common_dir: git_common_dir_for(git_dir))
          end
        end

        parent = File.dirname(current)
        return nil if parent == current
        current = parent
      end
    rescue
      nil
    end

    private def parse_git_dir_pointer(git_file : String) : String?
      line = File.read_lines(git_file).first?
      return nil unless line
      prefix = "gitdir: "
      return nil unless line.starts_with?(prefix)
      canonical_path(File.expand_path(line[prefix.size..], File.dirname(git_file)))
    rescue
      nil
    end

    private def git_common_dir_for(git_dir : String) : String
      common_dir_file = File.join(git_dir, "commondir")
      return canonical_path(git_dir) unless File.file?(common_dir_file)
      rel_path = File.read(common_dir_file).strip
      return canonical_path(git_dir) if rel_path.empty?
      canonical_path(File.expand_path(rel_path, git_dir))
    rescue
      canonical_path(git_dir)
    end

    def relative_path(repo_root : String, abs_path : String) : String?
      root = canonical_path(repo_root)
      path = canonical_path(abs_path)
      prefix = "#{root}/"
      return nil unless path.starts_with?(prefix)
      path.byte_slice(prefix.bytesize, path.bytesize - prefix.bytesize)
    end

    def canonical_path(path : String) : String
      File.realpath(path)
    rescue
      File.expand_path(path)
    end
  end
end
