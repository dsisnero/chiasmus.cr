require "c/signal"
require "c/unistd"

# These bindings use the public spawn.h ABIs of Darwin and glibc. The backend
# is selected separately from the portable verification contracts.
lib LibPortingSpawn
  {% if flag?(:darwin) %}
    type Attributes = Void*
    type Actions = Void*
  {% else %}
    struct Attributes
      flags : LibC::Short
      pgroup : LibC::PidT
      sigdefault : LibC::SigsetT
      sigmask : LibC::SigsetT
      sched_priority : LibC::Int
      sched_policy : LibC::Int
      padding : LibC::Int[16]
    end

    struct Actions
      allocated : LibC::Int
      used : LibC::Int
      actions : Void*
      padding : LibC::Int[16]
    end
  {% end %}

  fun spawn = posix_spawn(pid : LibC::PidT*, path : LibC::Char*, actions : Actions*,
                          attributes : Attributes*, argv : LibC::Char**, env : LibC::Char**) : LibC::Int
  fun attr_init = posix_spawnattr_init(attributes : Attributes*) : LibC::Int
  fun attr_destroy = posix_spawnattr_destroy(attributes : Attributes*) : LibC::Int
  fun attr_flags = posix_spawnattr_setflags(attributes : Attributes*, flags : LibC::Short) : LibC::Int
  fun attr_pgroup = posix_spawnattr_setpgroup(attributes : Attributes*, group : LibC::PidT) : LibC::Int
  fun attr_sigdefault = posix_spawnattr_setsigdefault(attributes : Attributes*, signals : LibC::SigsetT*) : LibC::Int
  fun attr_sigmask = posix_spawnattr_setsigmask(attributes : Attributes*, signals : LibC::SigsetT*) : LibC::Int
  fun actions_init = posix_spawn_file_actions_init(actions : Actions*) : LibC::Int
  fun actions_destroy = posix_spawn_file_actions_destroy(actions : Actions*) : LibC::Int
  fun actions_dup2 = posix_spawn_file_actions_adddup2(actions : Actions*, fd : LibC::Int, target : LibC::Int) : LibC::Int
  fun actions_chdir = posix_spawn_file_actions_addchdir_np(actions : Actions*, path : LibC::Char*) : LibC::Int
end

module Porting::Verification
  private module UnixSpawn
    private SET_PROCESS_GROUP   = 0x02_i16
    private SET_SIGNAL_DEFAULTS = 0x04_i16
    private SET_SIGNAL_MASK     = 0x08_i16

    def self.start(invocation : Invocation, output : IO::FileDescriptor, error : IO::FileDescriptor) : LibC::PidT
      # Retain the strings for the full native call and send no ambient env.
      argv = [invocation.executable] + invocation.argv
      environment = invocation.environment.map { |name, value| "#{name}=#{value}" }
      argv_pointers = c_strings(argv)
      environment_pointers = c_strings(environment)
      attributes = uninitialized LibPortingSpawn::Attributes
      actions = uninitialized LibPortingSpawn::Actions
      check(LibPortingSpawn.attr_init(pointerof(attributes)), "initializing process attributes")
      begin
        configure_attributes(pointerof(attributes))
        check(LibPortingSpawn.actions_init(pointerof(actions)), "initializing process file actions")
        begin
          File.open(File::NULL, "r") do |input|
            configure_actions(pointerof(actions), invocation.working_directory, input, output, error)
            Crystal::System::Process.lock_write do
              check(LibPortingSpawn.spawn(out pid, invocation.executable, pointerof(actions), pointerof(attributes),
                argv_pointers.to_unsafe, environment_pointers.to_unsafe), "starting #{invocation.executable.inspect}")
              pid
            end
          end
        ensure
          LibPortingSpawn.actions_destroy(pointerof(actions))
        end
      ensure
        LibPortingSpawn.attr_destroy(pointerof(attributes))
      end
    end

    def self.kill_group(pid : LibC::PidT) : String?
      if LibC.kill(-pid, LibC::SIGKILL) != 0 && Errno.value != Errno::ESRCH
        "Could not stop verification process group: #{Errno.value.message}"
      end
    end

    private def self.configure_attributes(attributes : LibPortingSpawn::Attributes*) : Nil
      flags = SET_PROCESS_GROUP | SET_SIGNAL_DEFAULTS | SET_SIGNAL_MASK
      {% if flag?(:darwin) %}
        flags |= 0x4000_i16 # POSIX_SPAWN_CLOEXEC_DEFAULT
      {% end %}
      check(LibPortingSpawn.attr_flags(attributes, flags), "setting process flags")
      check(LibPortingSpawn.attr_pgroup(attributes, 0), "setting process group")
      LibC.sigemptyset(out signals)
      check(LibPortingSpawn.attr_sigmask(attributes, pointerof(signals)), "setting process signal mask")
      LibC.sigaddset(pointerof(signals), LibC::SIGPIPE)
      check(LibPortingSpawn.attr_sigdefault(attributes, pointerof(signals)), "setting process signal defaults")
    end

    private def self.configure_actions(actions : LibPortingSpawn::Actions*, directory : String, *streams : IO::FileDescriptor) : Nil
      check(LibPortingSpawn.actions_chdir(actions, directory), "setting process working directory")
      streams.each_with_index do |stream, target|
        check(LibPortingSpawn.actions_dup2(actions, stream.fd, target), "redirecting process streams")
      end
    end

    private def self.c_strings(values : Array(String)) : Array(LibC::Char*)
      values.map(&.to_unsafe) << Pointer(LibC::Char).null
    end

    private def self.check(code : Int32, action : String) : Nil
      raise IO::Error.new("Error #{action}: #{Errno.new(code).message}") unless code == 0
    end
  end
end
