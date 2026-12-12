require "../../spec_helper"
require "../../../src/chiasmus/graph/types"
require "../../../src/chiasmus/graph/extractor"
require "../../../src/chiasmus/graph/analyses"
require "../../../src/chiasmus/graph/cache"
require "file_utils"

include Chiasmus::Graph

describe "async cache persistence" do
  it "extract_graph returns before cache persistence completes, then flush writes the cache" do
    tmpdir = File.join(Dir.tempdir, "async-cache-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    Dir.mkdir_p(cache_dir)

    file_path = File.join(tmpdir, "test.cr")
    File.write(file_path, "class X\nend\n")

    begin
      entered = Channel(Bool).new(1)
      release = Channel(Bool).new(1)
      result_chan = Channel(CodeGraph).new(1)

      GraphCache.set_before_file_cache_write_hook_for_test do
        entered.send(true)
        release.receive?
      end

      spawn do
        graph = Extractor.extract_graph(
          [SourceFile.new(path: file_path, content: File.read(file_path))],
          cache_dir: cache_dir,
        )
        result_chan.send(graph)
      end

      entered.receive
      graph = TreeSitterManager::Timeout.with_timeout_async(250, result_chan)
      graph.should_not be_nil

      cached_graph = graph || raise "expected cached graph"
      names = cached_graph.defines.map(&.name).to_set
      names.should contain("X")

      before_flush = GraphCache.check_file_cache([{path: file_path, content: File.read(file_path)}], cache_dir)
      before_flush[:hits].should be_empty

      release.send(true)
      GraphCache.flush_async_writes

      after_flush = GraphCache.check_file_cache([{path: file_path, content: File.read(file_path)}], cache_dir)
      after_flush[:hits].size.should eq(1)
    ensure
      GraphCache.clear_before_file_cache_write_hook_for_test
      GraphCache.close_file_cache_stores_for_test
      FileUtils.rm_rf(tmpdir)
    end
  end

  it "run_analysis returns before snapshot persistence completes, then flush writes the snapshot" do
    tmpdir = File.join(Dir.tempdir, "async-snap-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    repo_key = GraphCache.default_repo_key(Dir.current)
    Dir.mkdir_p(cache_dir)

    file_path = File.join(tmpdir, "test.cr")
    File.write(file_path, "class Y\n  def m\n  end\nend\n")

    begin
      entered = Channel(Bool).new(1)
      release = Channel(Bool).new(1)
      result_chan = Channel(AnalysisResult).new(1)

      GraphCache.set_before_snapshot_write_hook_for_test do
        entered.send(true)
        release.receive?
      end

      spawn do
        result = Analyses.run_analysis(
          [file_path],
          AnalysisRequest.new(analysis: AnalysisType::Summary),
          cache_dir: cache_dir,
          save_snapshot: "test-snap",
        )
        result_chan.send(result)
      end

      entered.receive
      result = TreeSitterManager::Timeout.with_timeout_async(250, result_chan)
      result.should_not be_nil

      graph_result = result || raise "expected async cache graph result"
      result_json = graph_result.result.to_s
      result_json.should_not be_empty

      snap_dir = File.join(cache_dir, repo_key, "snapshots")
      snaps = Dir.glob(File.join(snap_dir, "*.json"))
      snaps.should be_empty

      release.send(true)
      GraphCache.flush_async_writes

      snaps = Dir.glob(File.join(snap_dir, "*.json"))
      snaps.should_not be_empty
    ensure
      GraphCache.clear_before_snapshot_write_hook_for_test
      FileUtils.rm_rf(tmpdir)
    end
  end

  it "flushes snapshots without waiting for queued file-cache writes" do
    tmpdir = File.join(Dir.tempdir, "snapshot-only-flush-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    repo_key = GraphCache.default_repo_key(Dir.current)
    Dir.mkdir_p(cache_dir)

    file_path = File.join(tmpdir, "queued.cr")
    File.write(file_path, "class Queued; end\n")
    entered = Channel(Bool).new(1)
    release = Channel(Bool).new(1)
    flushed = Channel(Bool).new(1)

    begin
      GraphCache.set_before_file_cache_write_hook_for_test do
        entered.send(true)
        release.receive?
      end

      Extractor.extract_graph(
        [SourceFile.new(path: file_path, content: File.read(file_path))],
        cache_dir: cache_dir,
      )
      entered.receive

      GraphCache.save_snapshot_async("independent", CodeGraph.new, cache_dir, repo_key: repo_key)
      spawn do
        GraphCache.flush_snapshot_writes
        flushed.send(true)
      end

      TreeSitterManager::Timeout.with_timeout_async(250, flushed).should be_true
      GraphCache.list_snapshots(cache_dir, repo_key: repo_key).should contain("independent")
    ensure
      release.send(true) unless release.closed?
      GraphCache.clear_before_file_cache_write_hook_for_test
      GraphCache.flush_async_writes
      GraphCache.close_file_cache_stores_for_test
      FileUtils.rm_rf(tmpdir)
    end
  end

  it "persists an unrelated snapshot while another snapshot is blocked" do
    tmpdir = File.join(Dir.tempdir, "independent-snapshot-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    repo_key = "independent-snapshot-spec"
    entered = Channel(Bool).new(1)
    release = Channel(Bool).new(1)
    finished = Channel(Bool).new(1)
    hook_mutex = Mutex.new
    first_write = true

    begin
      GraphCache.set_before_snapshot_write_hook_for_test do
        should_block = hook_mutex.synchronize do
          block = first_write
          first_write = false
          block
        end
        if should_block
          entered.send(true)
          release.receive?
        end
      end

      GraphCache.save_snapshot_async("blocked", CodeGraph.new, cache_dir, repo_key: repo_key)
      entered.receive

      spawn do
        GraphCache.save_snapshot_async_and_wait("independent", CodeGraph.new, cache_dir, repo_key: repo_key)
        finished.send(true)
      end

      TreeSitterManager::Timeout.with_timeout_async(250, finished).should be_true
      GraphCache.load_snapshot("independent", cache_dir, repo_key: repo_key).should_not be_nil
    ensure
      release.send(true) unless release.closed?
      GraphCache.clear_before_snapshot_write_hook_for_test
      GraphCache.flush_snapshot_writes
      FileUtils.rm_rf(tmpdir)
    end
  end

  it "records an asynchronous snapshot receipt through readiness" do
    tmpdir = File.join(Dir.tempdir, "snapshot-receipt-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    repo_key = "snapshot-receipt-spec"
    entered = Channel(Bool).new(1)
    release = Channel(Bool).new(1)

    begin
      GraphCache.set_before_snapshot_write_hook_for_test do
        entered.send(true)
        release.receive?
      end

      GraphCache.save_snapshot_async("recoverable", CodeGraph.new, cache_dir, repo_key: repo_key)
      entered.receive

      receipt = GraphCache.snapshot_status("recoverable", cache_dir, repo_key: repo_key)
      receipt.should_not be_nil
      (receipt || raise "Expected snapshot receipt").state.should eq("writing")

      release.send(true)
      GraphCache.flush_snapshot_writes

      ready = GraphCache.snapshot_status("recoverable", cache_dir, repo_key: repo_key)
      ready.should_not be_nil
      (ready || raise "Expected ready snapshot receipt").state.should eq("ready")
      GraphCache.load_snapshot("recoverable", cache_dir, repo_key: repo_key).should_not be_nil

      GraphCache.delete_snapshot("recoverable", cache_dir, repo_key: repo_key)
      GraphCache.snapshot_status("recoverable", cache_dir, repo_key: repo_key).should be_nil
    ensure
      release.send(true) unless release.closed?
      GraphCache.clear_before_snapshot_write_hook_for_test
      GraphCache.flush_snapshot_writes
      FileUtils.rm_rf(tmpdir)
    end
  end

  it "records a failed receipt when an asynchronous snapshot write raises" do
    tmpdir = File.join(Dir.tempdir, "failed-snapshot-receipt-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    repo_key = "failed-snapshot-receipt-spec"

    begin
      GraphCache.set_before_snapshot_write_hook_for_test do
        raise "forced snapshot receipt failure"
      end

      expect_raises(Exception, /forced snapshot receipt failure/) do
        GraphCache.save_snapshot_async_and_wait("failed", CodeGraph.new, cache_dir, repo_key: repo_key)
      end

      receipt = GraphCache.snapshot_status("failed", cache_dir, repo_key: repo_key)
      receipt.should_not be_nil
      failed = receipt || raise "Expected failed snapshot receipt"
      failed.state.should eq("failed")
      failed.error.not_nil!.should contain("forced snapshot receipt failure")
    ensure
      GraphCache.clear_before_snapshot_write_hook_for_test
      GraphCache.flush_snapshot_writes
      FileUtils.rm_rf(tmpdir)
    end
  end

  it "coalesces queued retries for the same snapshot target" do
    tmpdir = File.join(Dir.tempdir, "coalesced-snapshot-#{Random::Secure.hex(8)}")
    cache_dir = File.join(tmpdir, "cache")
    repo_key = "coalesced-snapshot-spec"
    entered = Channel(Bool).new(1)
    release = Channel(Bool).new(1)
    enqueued = Channel(Bool).new(2)
    finished = Channel(Bool).new(2)
    hook_mutex = Mutex.new
    write_count = 0

    first = CodeGraph.new(defines: [DefinesFact.new(file: "first.cr", name: "first", kind: SymbolKind::Function, span: Span.line_range(1))])
    latest = CodeGraph.new(defines: [DefinesFact.new(file: "latest.cr", name: "latest", kind: SymbolKind::Function, span: Span.line_range(1))])

    begin
      GraphCache.set_before_snapshot_write_hook_for_test do
        block_first = hook_mutex.synchronize do
          write_count += 1
          write_count == 1
        end
        if block_first
          entered.send(true)
          release.receive?
        end
      end

      GraphCache.save_snapshot_async("retry", first, cache_dir, repo_key: repo_key)
      entered.receive
      GraphCache.set_after_snapshot_enqueue_hook_for_test { enqueued.send(true) }
      spawn do
        GraphCache.save_snapshot_async_and_wait("retry", first, cache_dir, repo_key: repo_key)
        finished.send(true)
      end
      enqueued.receive
      spawn do
        GraphCache.save_snapshot_async_and_wait("retry", latest, cache_dir, repo_key: repo_key)
        finished.send(true)
      end
      enqueued.receive

      release.send(true)
      finished.receive.should be_true
      finished.receive.should be_true

      hook_mutex.synchronize { write_count }.should eq(2)
      snapshot = GraphCache.load_snapshot("retry", cache_dir, repo_key: repo_key)
      snapshot.not_nil!.defines.map(&.name).should eq(["latest"])
    ensure
      release.send(true) unless release.closed?
      GraphCache.clear_after_snapshot_enqueue_hook_for_test
      GraphCache.clear_before_snapshot_write_hook_for_test
      GraphCache.flush_snapshot_writes
      FileUtils.rm_rf(tmpdir)
    end
  end
end
