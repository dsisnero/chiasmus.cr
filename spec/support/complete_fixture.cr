require "../spec_helper"
require "../../src/chiasmus/complete"
require "../../src/chiasmus/facts_cli"

def chiasmus_complete_cli_binary : String
  File.join(chiasmus_cli_cache_dir, "chiasmus-complete-cli-test")
end

def chiasmus_complete_cli_sources : Array(String)
  [
    File.join(Dir.current, "src", "chiasmus_complete.cr"),
    File.join(Dir.current, "src", "chiasmus", "complete.cr"),
    File.join(Dir.current, "src", "chiasmus", "parity.cr"),
    File.join(Dir.current, "shard.yml"),
  ]
end

def chiasmus_complete_cli_binary_current?(binary : String) : Bool
  return false unless File.exists?(binary)

  binary_mtime = File.info(binary).modification_time
  chiasmus_complete_cli_sources.none? { |path| File.info(path).modification_time > binary_mtime }
rescue
  false
end

def build_chiasmus_complete_cli : String
  binary = chiasmus_complete_cli_binary
  return binary if chiasmus_complete_cli_binary_current?(binary)

  CHIASMUS_CLI_BUILD_MUTEX.synchronize do
    return binary if chiasmus_complete_cli_binary_current?(binary)

    Dir.mkdir_p(File.dirname(binary))
    result = Process.run(
      "crystal",
      ["build", "src/chiasmus_complete.cr", "-o", binary],
      env: chiasmus_cli_env,
      error: STDERR
    )
    raise "Failed to build chiasmus-complete CLI test binary: #{result.exit_code}" unless result.success?
  end

  binary
end

def chiasmus_complete_repo_bundle_dir : String
  File.join(chiasmus_cli_cache_dir, "chiasmus-complete-repo-bundle")
end

def chiasmus_complete_repo_bundle_current?(dir : String) : Bool
  required = [
    File.join(dir, "source_facts.pl"),
    File.join(dir, "parity.tsv"),
    File.join(dir, "completion_status.tsv"),
    File.join(dir, "completion_incomplete.tsv"),
  ]
  return false unless required.all? { |path| File.exists?(path) }

  bundle_mtime = required.map { |path| File.info(path).modification_time }.min
  inputs = [
    __FILE__,
    File.join(Dir.current, "src", "chiasmus", "facts_cli.cr"),
    File.join(Dir.current, "src", "chiasmus", "complete.cr"),
    File.join(Dir.current, "src", "chiasmus", "parity.cr"),
    # the bundle embeds this ledger's rows, so a ledger edit must rebuild it
    File.join(Dir.current, "plans", "inventory", "typescript_port_inventory.tsv"),
  ]

  inputs.none? { |path| File.info(path).modification_time > bundle_mtime }
end

def build_chiasmus_complete_repo_bundle : String
  dir = chiasmus_complete_repo_bundle_dir
  return dir if chiasmus_complete_repo_bundle_current?(dir)

  binary = build_chiasmus_complete_cli
  CHIASMUS_CLI_BUILD_MUTEX.synchronize do
    return dir if chiasmus_complete_repo_bundle_current?(dir)

    FileUtils.rm_rf(dir)
    Dir.mkdir_p(dir)

    root = Dir.current
    source_facts = File.join(dir, "source_facts.pl")
    target_facts = File.join(dir, "target_facts.pl")
    report = File.join(dir, "parity.tsv")
    inventory = File.join(root, "plans", "inventory", "typescript_port_inventory.tsv")
    {"typescript" => {File.join(root, "vendor", "chiasmus"), source_facts}, "crystal" => {File.join(root, "src"), target_facts}}.each do |language, paths|
      source_dir, facts_path = paths
      File.open(facts_path, "w") do |output|
        result = Chiasmus::FactsCLI.run(["--language", language, "--dir", source_dir, "--cache-dir", File.join(dir, "facts_cache")], output)
        raise "Failed to generate #{language} facts for completion fixture: #{result}" unless result == 0
      end
    end

    args = ["--inventory", inventory, "--root", root, "--source-facts", source_facts]
    File.open(report, "w") do |output|
      result = Chiasmus::Parity::CLI.run(args + ["--crystal-facts", target_facts, "--parser", "regex"], output)
      raise "Failed to generate parity report for completion fixture: #{result}" unless result == 0
    end

    args += ["--parity-report", report]
    {"status" => 2, "incomplete" => 0}.each do |query, expected_exit_code|
      File.open(File.join(dir, "completion_#{query}.tsv"), "w") do |output|
        result = Process.run(binary, args + ["--query", query], env: chiasmus_cli_env, output: output, error: STDERR)
        raise "Unexpected completion fixture exit code for #{query}: #{result.exit_code}" unless result.exit_code == expected_exit_code
      end
    end
  end

  dir
end
