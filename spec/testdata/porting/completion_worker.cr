require "./completion_fixture"

class CompletionWorkerStore < Porting::SQLiteStore
  protected def commit_update(connection : DB::Connection) : Nil
    checkpoint("before") if ARGV[0] == "before"
    super
    checkpoint("after") if ARGV[0] == "after"
  end

  private def checkpoint(stage : String) : Nil
    puts stage
    STDOUT.flush
    raise "Parent closed the completion barrier" unless STDIN.gets == "continue"
  end
end

mode, parent, project_id, revision, evidence, token = ARGV
timeout = mode == "try-once" ? 0.seconds : 2.seconds
opened = CompletionWorkerStore.open(File.join(parent, "ledger"), busy_timeout: timeout).receive
if failure = opened.failure?
  puts failure.code
  exit
end
store = opened.value!
sidecar = Porting::Verification::SQLiteReceiptStore.open(File.join(parent, "receipt-store"), project_id).receive.value!
verifier = CompletionFixture.verifier(store, parent, store: sidecar)
service = Porting::Completion::Service.new(store, verifier, CompletionFixture.policy, CompletionFixture.profile(parent))
outcome = service.complete("exact", evidence: evidence, expected_revision: Porting::Revision.new(project_id, revision.to_i64),
  operation_id: Porting::OperationID.new(token)).receive
if failure = outcome.failure?
  puts failure.code
else
  puts outcome.value!.to_json
end
