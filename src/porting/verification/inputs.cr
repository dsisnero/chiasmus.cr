require "file_utils"
require "random/secure"

module Porting::Verification
  # Observed content and ordinary permission bits for one declared input file.
  record FileFingerprint, input : Input, path : String, permissions : Int16, sha256 : String do
    include JSON::Serializable
  end

  # The resolved executable and measured bytes for one selected check.
  record ToolFingerprint, check_id : String, executable : String, version : String, sha256 : String, permissions : Int16 do
    include JSON::Serializable
  end

  # Ordered immutable fingerprints of the captured request inputs.
  class Fingerprints
    include JSON::Serializable
    @files : Array(FileFingerprint)
    @tools : Array(ToolFingerprint)
    getter ledger_sha256 : String
    getter baseline_sha256 : String
    getter profile_sha256 : String
    getter runner_sha256 : String

    def initialize(@ledger_sha256 : String, @baseline_sha256 : String, @profile_sha256 : String,
                   @runner_sha256 : String, files : Array(FileFingerprint), tools : Array(ToolFingerprint))
      @files = files.dup
      @tools = tools.dup
    end

    def files : Array(FileFingerprint)
      @files.dup
    end

    def tools : Array(ToolFingerprint)
      @tools.dup
    end
  end

  private class CapturedInputs
    getter fingerprints : Fingerprints

    def initialize(@profile : Profile, snapshot : ProjectSnapshot, checks : Array(Check), runner_sha256 : String,
                   @staging : String? = nil)
      @fingerprints = capture(snapshot, checks, runner_sha256)
    end

    private def capture(snapshot : ProjectSnapshot, checks : Array(Check), runner_sha256 : String) : Fingerprints
      roots = {Root::Source => real_root(@profile.source_root), Root::Target => real_root(@profile.target_root)}
      if staging = @staging
        staging_path = Path[File.realpath(staging)]
        roots.each_value do |root|
          if staging_path.parts[0, Path[root].parts.size] == Path[root].parts
            Validation.invalid("Verification staging directory is inside declared root #{root.inspect}")
          end
        end
        roots.each_key { |root| Dir.mkdir(staged_root(staging, root), 0o700) }
      end
      files = fingerprint_files(roots, @staging)
      tools = checks.map { |check| fingerprint_tool(check) }
      baseline = RawJSON.object(snapshot.seed_json)["baseline"]?
      Fingerprints.new(snapshot.inventory.provenance.sha256, Digest::SHA256.hexdigest(baseline || ""),
        @profile.sha256, runner_sha256, files, tools)
    rescue error : IO::Error
      inaccessible(error)
    end

    def invocation(check : Check) : Invocation
      staging = @staging || raise "Verification did not stage inputs"
      current = File.join(staged_root(staging, check.working_root), check.working_path)
      missing(current) unless File.directory?(current)
      argv = check.argv.map do |argument|
        if root = argument.root
          path = File.join(staged_root(staging, root), argument.value)
          missing(path) unless File.exists?(path)
          path
        else
          argument.value
        end
      end
      tool_index = @fingerprints.tools.find { |tool| tool.check_id == check.id } || raise "Missing selected verification tool"
      Invocation.new(check.id, tool_index.executable, current, argv, check.environment, check.selections, check.timeout, check.output_limit)
    end

    def staged_files_match? : Bool
      return true unless staging = @staging

      roots = {Root::Source => staged_root(staging, Root::Source), Root::Target => staged_root(staging, Root::Target)}
      fingerprint_files(roots, nil) == @fingerprints.files
    rescue ProjectError | IO::Error
      false
    end

    private def fingerprint_files(roots : Hash(Root, String), staging : String?) : Array(FileFingerprint)
      entries = [] of FileFingerprint
      @profile.inputs.each do |input|
        root = roots[input.root]
        inspect_components(root, input.path)
        destination = staging.try { |directory| staged_root(directory, input.root) }
        before = entries.size
        walk(input, input.path, root, destination, entries)
        inspect_components(root, input.path)
        if before == entries.size
          ProjectError.raise_for(FailureCode::MissingVerificationInput, "No files in declared input #{input.path.inspect}")
        end
      end
      entries
    end

    private def inspect_components(root : String, relative : String) : Nil
      return if relative == "."

      path = root
      parts = relative.split('/')
      parts.first(parts.size - 1).each do |part|
        path = File.join(path, part)
        info = File.info?(path, follow_symlinks: false) || missing(path)
        unsupported(path) unless info.directory?
      end
    end

    private def walk(input : Input, relative : String, root : String, destination : String?, entries : Array(FileFingerprint)) : Nil
      path = File.join(root, relative)
      info = File.info?(path, follow_symlinks: false) || missing(path)
      if info.file?
        target = destination.try { |directory| File.join(directory, relative) }
        hash, permissions = fingerprint_file(path, info, target)
        entries << FileFingerprint.new(input, relative, permissions, hash)
      elsif info.directory?
        destination.try { |directory| FileUtils.mkdir_p(File.join(directory, relative), mode: 0o700) }
        Dir.children(path).sort!.each do |child|
          Validation.relative(child, "input filename")
          child_path = relative == "." ? child : File.join(relative, child)
          walk(input, child_path, root, destination, entries)
        end
      else
        unsupported(path)
      end
    end

    private def fingerprint_tool(check : Check) : ToolFingerprint
      tool = check.tool
      executable = File.realpath(tool.executable)
      info = File.info?(executable, follow_symlinks: false) || missing(executable)
      unsupported(executable) unless info.file?
      hash, permissions = fingerprint_file(executable, info, nil)
      ToolFingerprint.new(check.id, executable, tool.version, hash, permissions)
    end

    private def fingerprint_file(path : String, expected : File::Info, destination : String?) : {String, Int16}
      digest = Digest::SHA256.new
      File.open(path) do |file|
        opened = file.info
        unchanged_file!(path, expected, opened)
        if destination
          FileUtils.mkdir_p(File.dirname(destination), mode: 0o700)
          File.open(destination, "w") { |copy| read_file(file, digest, copy) }
          File.chmod(destination, expected.permissions)
        else
          read_file(file, digest, nil)
        end
        unchanged_file!(path, opened, file.info)
      end
      unchanged_file!(path, expected, File.info?(path, follow_symlinks: false) || missing(path))
      {digest.hexfinal, expected.permissions.value}
    end

    private def read_file(file : File, digest : Digest::SHA256, copy : File?) : Nil
      buffer = Bytes.new(64 * 1024)
      while (count = file.read(buffer)) > 0
        chunk = buffer[0, count]
        digest.update(chunk)
        copy.try(&.write(chunk))
        Fiber.yield
      end
    end

    private def unchanged_file!(path : String, before : File::Info, after : File::Info) : Nil
      if !after.file? || !after.same_file?(before) || after.size != before.size ||
         after.modification_time != before.modification_time || after.permissions != before.permissions
        ProjectError.raise_for(FailureCode::VerificationInputFailed, "Verification input changed while it was captured: #{path}")
      end
    end

    private def real_root(path : String) : String
      resolved = File.realpath(path)
      missing(path) unless File.directory?(resolved)
      resolved
    end

    private def staged_root(staging : String, root : Root) : String
      File.join(staging, root.source? ? "source" : "target")
    end

    private def missing(path : String) : NoReturn
      ProjectError.raise_for(FailureCode::MissingVerificationInput, "Missing verification input: #{path}")
    end

    private def unsupported(path : String) : NoReturn
      ProjectError.raise_for(FailureCode::VerificationInputFailed, "Expected a regular verification input file or directory: #{path}")
    end

    private def inaccessible(error : IO::Error) : NoReturn
      code = error.is_a?(File::NotFoundError) ? FailureCode::MissingVerificationInput : FailureCode::VerificationInputFailed
      ProjectError.raise_for(code, error.message || "Unable to capture verification inputs")
    end
  end
end
