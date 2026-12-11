require "../../../src/porting/sqlite"

class FixtureSQLiteStore < Porting::SQLiteStore
  protected def commit_update(connection : DB::Connection) : Nil
    checkpoint("before") if ARGV[0].starts_with?("before")
    super
    checkpoint("after") if ARGV[0] == "after"
  end

  private def checkpoint(stage : String) : Nil
    puts stage
    STDOUT.flush
    raise "Parent closed the fixture barrier" unless STDIN.gets == "continue"
  end
end

mode, directory, project_id, revision, id, token = ARGV
busy_timeout = mode == "try-once" ? 0.milliseconds : 2.seconds
store = FixtureSQLiteStore.open(directory, busy_timeout: busy_timeout).receive.value!
notes = mode == "before-spill" ? "x" * (4 * 1024 * 1024) : token
patch = Porting::UpdatePatch.new(notes: notes)
outcome = store.update_id(id, patch, expected_revision: Porting::Revision.new(project_id, revision.to_i64),
  operation_id: Porting::OperationID.new(token)).receive
if failure = outcome.failure?
  puts failure.code
else
  puts outcome.value!.to_json
end
