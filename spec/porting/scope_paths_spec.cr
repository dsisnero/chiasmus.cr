require "spec"
require "../../src/porting/cli/scope_paths"

describe Porting::CLI::ScopePaths do
  it "uses slash-separated logical paths for nested Windows files" do
    root = Path.windows(%q(C:\release\source))
    Porting::CLI::ScopePaths.logical_relative(root, Path.windows(%q(c:/RELEASE/source/src\Widget.cr))).should eq("src/Widget.cr")
    Porting::CLI::ScopePaths.logical_relative(root, root).should eq(".")
  end

  it "rejects Windows sibling prefixes, parent and different-drive locations" do
    root = Path.windows(%q(C:\release\source))
    Porting::CLI::ScopePaths.logical_relative(root, Path.windows(%q(C:\release\source-other\file.cr))).should be_nil
    Porting::CLI::ScopePaths.logical_relative(root, Path.windows(%q(C:\release))).should be_nil
    Porting::CLI::ScopePaths.logical_relative(root, Path.windows(%q(D:\release\source\file.cr))).should be_nil
  end

  it "preserves POSIX spelling while excluding siblings" do
    root = Path.posix("/release/source")
    Porting::CLI::ScopePaths.logical_relative(root, Path.posix("/release/source/src/Widget.cr")).should eq("src/Widget.cr")
    Porting::CLI::ScopePaths.logical_relative(root, Path.posix("/release/source-other/Widget.cr")).should be_nil
    Porting::CLI::ScopePaths.logical_relative(root, Path.posix("/release/Source/src/Widget.cr")).should be_nil
  end
end
