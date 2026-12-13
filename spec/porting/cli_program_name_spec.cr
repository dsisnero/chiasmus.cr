require "spec"
require "../../src/porting/cli"

describe Porting::CLI do
  it "preserves the default help text" do
    output = IO::Memory.new
    error = IO::Memory.new
    Porting::CLI.run(["--help"], output, error).should eq(0)
    output.to_s.should eq(<<-TEXT + "\n")
      Usage: chiasmus-porting capabilities
             chiasmus-porting <command> --config PATH [--request PATH]

      Commands: discover, typed, inventory, initialize, verify, check, update, complete, refresh, migrate, reconcile, plan
      TEXT
    error.to_s.should be_empty
  end

  it "names concurrent invocations independently in help and usage errors" do
    replies = Channel(Tuple(String, String, String, Int32, Int32)).new(2)
    {"porting", "other-porting"}.each do |name|
      spawn do
        output = IO::Memory.new
        error = IO::Memory.new
        help_status = Porting::CLI.run(["-h"], output, error, program_name: name)
        error_status = Porting::CLI.run(["unexpected"], IO::Memory.new, error, program_name: name)
        replies.send({name, output.to_s, error.to_s, help_status, error_status})
      end
    end

    2.times do
      name, usage, error, help_status, error_status = replies.receive
      help_status.should eq(0)
      error_status.should eq(2)
      usage.should start_with("Usage: #{name} capabilities\n       #{name} <command>")
      envelope = JSON.parse(error)
      envelope["version"].as_i.should eq(1)
      envelope["command"].as_s.should eq("unexpected")
      envelope["error"]["code"].as_s.should eq("usage_error")
      envelope["error"]["message"].as_s.should eq(usage.chomp)
    end
  end

  it "preserves capability response bytes across program names" do
    default = IO::Memory.new
    aliased = IO::Memory.new
    Porting::CLI.run(["capabilities"], default, IO::Memory.new).should eq(0)
    Porting::CLI.run(["capabilities"], aliased, IO::Memory.new, program_name: "porting").should eq(0)
    aliased.to_s.should eq(default.to_s)
  end
end
