require "file_utils"
require "../../spec_helper"

private def with_projection_bundle(& : String ->) : Nil
  bundle = File.join(Dir.tempdir, "chiasmus-reconciliation-golden-#{Random::Secure.hex(8)}")
  Dir.mkdir_p(bundle)
  yield bundle
ensure
  FileUtils.rm_rf(bundle) if bundle
end

describe "legacy reconciliation projections" do
  [{"populated", "source.pl", true}, {"empty", "empty.pl", true}, {"without_inventory", "source.pl", false}].each do |scenario, source, with_inventory|
    it "preserves the #{scenario} bundle and individual report bytes" do
      fixture = File.expand_path("../../testdata/porting/reconciliation", __DIR__)
      rules = File.join(fixture, "rules.yml")
      options = [
        "--source-facts", File.join(fixture, source),
        "--crystal-facts", File.join(fixture, "target.pl"),
        "--map-rules", rules,
        "--source-declarations", File.join(fixture, "source.jsonl"),
        "--target-declarations", File.join(fixture, "target.jsonl"),
      ]
      options += ["--inventory", File.join(fixture, "inventory.tsv")] if with_inventory
      with_projection_bundle do |workspace|
        bundle = File.join(workspace, "reports")
        cache = File.join(workspace, "cache")
        errors = IO::Memory.new
        golden = File.join(fixture, "golden", scenario)
        filenames = %w[maps.tsv surfaces.tsv maps.pl port-concepts.jsonl]
        filenames << "divergences.tsv" if with_inventory
        standalone = {"maps.tsv" => "maps", "maps.pl" => "maps-prolog", "surfaces.tsv" => "surfaces", "divergences.tsv" => "divergences"}
        [nil, cache, cache].each do |cache_dir|
          arguments = options + ["--bundle-dir", bundle]
          arguments += ["--cache-dir", cache_dir] if cache_dir
          Chiasmus::Parity::CLI.run(arguments, IO::Memory.new, errors).should eq(0), errors.to_s
          Dir.children(bundle).sort.should eq(filenames.sort)
          filenames.each do |filename|
            expected = File.read(File.join(golden, filename)).sub("# rules=rules.yml\n", "# rules=#{rules}\n")
            File.read(File.join(bundle, filename)).should eq(expected)
          end
        end
        filenames.each do |filename|
          expected = File.read(File.join(golden, filename)).sub("# rules=rules.yml\n", "# rules=#{rules}\n")
          if format = standalone[filename]?
            output = IO::Memory.new
            code = Chiasmus::Parity::CLI.run(options + ["--format", format], output, errors)
            code.should eq(0), errors.to_s
            output.to_s.should eq(expected)
          end
        end
      end
    end
  end
end
