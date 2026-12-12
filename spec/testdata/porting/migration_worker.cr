require "./migration_fixture"
require "../../../src/porting/sqlite"

class MigrationWorkerStore < Porting::SQLiteStore
  protected def commit_update(connection : DB::Connection) : Nil
    checkpoint("before") if ARGV[0] == "before"
    super
    checkpoint("after") if ARGV[0] == "after"
  end

  private def checkpoint(stage : String) : Nil
    puts stage
    STDOUT.flush
    raise "Parent closed the migration checkpoint" unless STDIN.gets == "continue"
  end
end

mode, directory, project_id, revision, token = ARGV
busy_timeout = mode == "try-once" ? 0.seconds : 2.seconds
opened = MigrationWorkerStore.open(directory, busy_timeout: busy_timeout).receive
if failure = opened.failure?
  puts failure.code
  exit
end
result = opened.value!.migrate_id("moved", "destination", MigrationFixture.review,
  expected_revision: Porting::Revision.new(project_id, revision.to_i64), operation_id: Porting::OperationID.new(token)).receive
if failure = result.failure?
  puts failure.code
else
  puts result.value!.to_json
end
