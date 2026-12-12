require "spec"
require "../../src/chiasmus/plan"

describe Chiasmus::Plan::CLI do
  it "preserves all planning CLI artifact bytes" do
    fixtures = "spec/testdata/porting/planning"
    artifacts = %w[rank.tsv rank.json safe.tsv safe.json slice.tsv slice.json track.tsv track.json refresh.tsv refresh.json audit.md audit.json seed-parity.md]
    artifacts.each do |artifact|
      mode, format = artifact.split('.')
      args = [mode, "--facts", "#{fixtures}/facts.pl", "--format", format]
      args.concat(["--parity-plan", "#{fixtures}/tracked.md"]) if mode.in?("track", "refresh")
      args.concat(["--previous-facts", "#{fixtures}/previous.pl"]) if mode == "refresh"
      args.concat(["--symbol", "hub"]) if mode == "audit"
      output = IO::Memory.new
      error = IO::Memory.new

      Chiasmus::Plan::CLI.run(args, output, error).should eq(0), error.to_s
      output.to_s.should eq(File.read("#{fixtures}/golden/#{artifact}")), artifact
    end
  end
end
