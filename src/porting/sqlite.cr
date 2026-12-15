require "sqlite3"
require "random/secure"
require "./completion"
require "./migration"
require "./plan_document"
require "./sqlite/tasks"

module Porting
  # Optional SQLite project adapter. Its constructor commands take an absolute
  # directory path, and every operation owns its connection and transaction.
  class SQLiteStore < Project
    include Completion::Store
    include Migration::Store

    DATABASE_FILENAME    = "ledger.sqlite3"
    DEFAULT_BUSY_TIMEOUT = 2.seconds

    private APPLICATION_ID     = 0x504F5254
    private UPDATE_VERSION     =          1
    private COMPLETION_VERSION =          2
    private REFRESH_VERSION    =          3
    private COMPLETION_SCHEMA  = "ALTER TABLE operations ADD COLUMN command TEXT NOT NULL DEFAULT 'update_id' CHECK (command IN ('update_id', 'complete'))"
    private PLAN_SCHEMA        = {
      <<-SQL,
        CREATE TABLE IF NOT EXISTS plan_state (
          singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
          schema_version INTEGER NOT NULL CHECK (schema_version = 1),
          revision INTEGER NOT NULL CHECK (revision >= 0),
          focus TEXT NOT NULL DEFAULT ''
        )
        SQL
      <<-SQL,
        CREATE TABLE IF NOT EXISTS plan_items (
          id TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
          position INTEGER NOT NULL UNIQUE CHECK (position > 0),
          row_id TEXT REFERENCES ledger_rows(id),
          text TEXT NOT NULL DEFAULT '',
          CHECK (row_id IS NOT NULL OR text <> '')
        )
        SQL
      <<-SQL,
        CREATE TABLE IF NOT EXISTS plan_operations (
          operation_id TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
          revision_after INTEGER NOT NULL UNIQUE,
          changeset_json TEXT NOT NULL,
          receipt_json TEXT NOT NULL
        )
        SQL
    }

    private enum Transaction
      Read
      Seed
      Upgrade
      Update
    end

    private record StoredOperation, changeset : Changeset, payload : String, command : String do
      def receipt(type : T.class, expected_command : String, operation_id : OperationID) : T forall T
        if command != expected_command
          ProjectError.raise_for(FailureCode::OperationConflict, "Operation ID #{operation_id.value.inspect} belongs to #{command}")
        end
        type.from_json(payload)
      end
    end

    private SCHEMA = {
      <<-SQL,
        CREATE TABLE project (
          singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
          project_id TEXT NOT NULL,
          revision INTEGER NOT NULL CHECK (revision >= 0),
          seed_json TEXT NOT NULL,
          envelope_json TEXT NOT NULL,
          baseline_sha256 TEXT NOT NULL
        )
        SQL
      <<-SQL,
        CREATE TABLE ledger_rows (
          id TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
          position INTEGER NOT NULL UNIQUE CHECK (position > 0),
          payload TEXT NOT NULL
        )
        SQL
      <<-SQL,
        CREATE TABLE operations (
          operation_id TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
          revision_after INTEGER NOT NULL UNIQUE,
          affected_id TEXT NOT NULL REFERENCES ledger_rows(id),
          changeset_json TEXT NOT NULL,
          receipt_json TEXT NOT NULL
        )
        SQL
    }

    private def initialize(@directory : String, @busy_timeout : Time::Span)
      if !@directory.valid_encoding? || @directory.includes?('\0') || !Path[@directory].absolute?
        ProjectError.raise_for(FailureCode::InvalidConfiguration, "Expected an absolute project store directory")
      end
      if @busy_timeout < Time::Span.zero
        ProjectError.raise_for(FailureCode::InvalidConfiguration, "Expected a nonnegative SQLite busy timeout")
      end
      @database_path = File.join(@directory, DATABASE_FILENAME)
    end

    # Open and validate an existing store, including SQLite journal recovery.
    def self.open(directory : String, *, busy_timeout : Time::Span = DEFAULT_BUSY_TIMEOUT) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, busy_timeout)
        store.validate_open
        store
      end
    end

    # Validate an explicit import and claim a new directory atomically.
    # A new store enables completion only when explicitly selected.
    def self.seed(directory : String, seed_json : String, *, completion : Bool = false, refresh_baseline : BaselineRefresh::Manifest? = nil,
                  busy_timeout : Time::Span = DEFAULT_BUSY_TIMEOUT) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, busy_timeout)
        store.seed_from(seed_json, completion, refresh_baseline)
        store
      end
    end

    # Explicitly and transactionally opt an existing v1 project into v2.
    # This preserves the project identity, revision, ordinary receipts and seed.
    def self.upgrade_for_completion(directory : String, *, busy_timeout : Time::Span = DEFAULT_BUSY_TIMEOUT) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, busy_timeout)
        store.upgrade_for_completion
        store
      end
    end

    def read : Channel(Outcome(ProjectSnapshot))
      SQLiteTasks.run(ProjectSnapshot) do
        project_transaction(Transaction::Read) { |connection, version| read_snapshot(connection, version) }
      end
    end

    def update_id(id : String, patch : UpdatePatch, *, expected_revision : Revision, operation_id : OperationID) : Channel(Outcome(UpdateReceipt))
      SQLiteTasks.run(UpdateReceipt) do
        request = UpdateRequest.new(id, patch, expected_revision, operation_id)
        project_transaction(Transaction::Update) do |connection, version|
          if previous = previous_update(connection, version, request)
            previous.last
          else
            commit_update_request(connection, version, request, build_changeset(connection, version, request))
          end
        end
      end
    end

    def dry_run_update_id(id : String, patch : UpdatePatch, *, expected_revision : Revision, operation_id : OperationID) : Channel(Outcome(Changeset))
      SQLiteTasks.run(Changeset) do
        request = UpdateRequest.new(id, patch, expected_revision, operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          previous_update(connection, version, request).try(&.first) || build_changeset(connection, version, request)
        end
      end
    end

    def receipt(operation_id : OperationID) : Channel(Outcome(UpdateReceipt?))
      SQLiteTasks.run(UpdateReceipt?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          stored_operation(connection, version, operation_id).try(&.receipt(UpdateReceipt, "update_id", operation_id))
        end
      end
    end

    def history(operation_id : OperationID) : Channel(Outcome(Changeset?))
      SQLiteTasks.run(Changeset?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          stored_operation(connection, version, operation_id).try(&.changeset)
        end
      end
    end

    def preview_completion(request : Completion::Request, assessor : Completion::Assessor) : Channel(Outcome(Changeset))
      SQLiteTasks.run(Changeset) do
        project_transaction(Transaction::Read) do |connection, version|
          require_completion!(version)
          request.check_configuration!(assessor)
          if previous = previous_completion(connection, version, request)
            previous.first
          else
            snapshot = read_snapshot(connection, version)
            changeset = build_completion(connection, version, request, snapshot)
            assessor.assess(request.id, snapshot, request.evidence).receive.value!.require_ready!
            changeset
          end
        end
      end
    end

    def commit_completion(request : Completion::Request, assessor : Completion::Assessor) : Channel(Outcome(Completion::Receipt))
      SQLiteTasks.run(Completion::Receipt) do
        project_transaction(Transaction::Update) do |connection, version|
          require_completion!(version)
          request.check_configuration!(assessor)
          if previous = previous_completion(connection, version, request)
            previous.last
          else
            commit_completion_request(connection, version, request, assessor)
          end
        end
      end
    end

    def completion_receipt(operation_id : OperationID) : Channel(Outcome(Completion::Receipt?))
      SQLiteTasks.run(Completion::Receipt?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          stored_operation(connection, version, operation_id).try { |stored| decode_completion(stored, operation_id) }
        end
      end
    end

    def latest_completion(id : String) : Channel(Outcome(Completion::Receipt?))
      SQLiteTasks.run(Completion::Receipt?) do
        project_transaction(Transaction::Read) do |connection, version|
          current_completion(connection, version, id) if version >= COMPLETION_VERSION
        end
      end
    end

    private def current_completion(connection : DB::Connection, version : Int64, id : String) : Completion::Receipt?
      return if version == REFRESH_VERSION && retired?(connection, id)

      token = connection.query_one?(
        "SELECT operation_id FROM operations WHERE affected_id = ? AND command = 'complete' ORDER BY revision_after DESC LIMIT 1",
        id, as: String)
      return unless token

      operation_id = OperationID.new(token)
      receipt = stored_operation(connection, version, operation_id).try { |stored| decode_completion(stored, operation_id) }
      receipt if version < REFRESH_VERSION || receipt.try(&.baseline_sha256) == effective_baseline(connection)
    end

    protected def validate_open : Nil
      project_transaction(Transaction::Read) { |connection| read_revision(connection) }
    end

    def plan_init : Channel(Outcome(PlanDocument::State))
      SQLiteTasks.run(PlanDocument::State) do
        project_transaction(Transaction::Upgrade) do |connection, _version|
          enable_plan(connection)
          read_plan(connection)
        end
      end
    end

    def plan_read : Channel(Outcome(PlanDocument::State))
      SQLiteTasks.run(PlanDocument::State) do
        project_transaction(Transaction::Read) do |connection, _version|
          require_plan!(connection)
          read_plan(connection)
        end
      end
    end

    def plan_seed(content : String) : Channel(Outcome(PlanDocument::State))
      export = PlanDocument::Export.decode(content)
      if failure = export.failure?
        channel = Channel(Outcome(PlanDocument::State)).new(1)
        channel.send(Outcome(PlanDocument::State).new(failure))
        channel.close
        return channel
      end
      seed = export.value!
      SQLiteTasks.run(PlanDocument::State) do
        project_transaction(Transaction::Upgrade) do |connection, version|
          enable_plan(connection)
          snapshot = read_snapshot(connection, version)
          items = seed.items.map do |item|
            row_id = item.row_id
            if row_id
              row = snapshot.inventory.resolve?(row_id) ||
                    ProjectError.raise_for(FailureCode::MissingID, "Unknown active inventory ID #{row_id.inspect}")
              row_id = row.id
            end
            PlanDocument::Item.new(item.id, row_id, item.text)
          end
          state = PlanDocument::State.new(Revision.new(snapshot.revision.project_id, seed.revision), seed.focus, items)
          PlanDocument::Patch.validate_state!(state)
          replace_plan(connection, state)
          read_plan(connection)
        end
      end
    end

    def plan_update(request : PlanDocument::Request) : Channel(Outcome(PlanDocument::Receipt))
      SQLiteTasks.run(PlanDocument::Receipt) do
        project_transaction(Transaction::Update) do |connection, version|
          require_plan!(connection)
          if previous = previous_plan_operation(connection, request)
            previous.last
          else
            changeset = build_plan_changeset(connection, version, request)
            receipt = request.receipt(changeset)
            replace_plan(connection, plan_after_changeset(changeset, connection, version))
            execute(connection, "INSERT INTO plan_operations VALUES (?, ?, ?, ?)",
              request.operation_id.value, changeset.after_revision.number, changeset.to_json, receipt.to_json)
            receipt
          end
        end
      end
    end

    def plan_dry_run(request : PlanDocument::Request) : Channel(Outcome(PlanDocument::Changeset))
      SQLiteTasks.run(PlanDocument::Changeset) do
        project_transaction(Transaction::Read) do |connection, version|
          require_plan!(connection)
          if previous = previous_plan_operation(connection, request)
            previous.first
          else
            build_plan_changeset(connection, version, request)
          end
        end
      end
    end

    def plan_receipt(operation_id : OperationID) : Channel(Outcome(PlanDocument::Receipt?))
      SQLiteTasks.run(PlanDocument::Receipt?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, _version|
          require_plan!(connection)
          previous_plan_operation(connection, nil, operation_id: operation_id).try(&.last)
        end
      end
    end

    def plan_history(operation_id : OperationID) : Channel(Outcome(PlanDocument::Changeset?))
      SQLiteTasks.run(PlanDocument::Changeset?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, _version|
          require_plan!(connection)
          previous_plan_operation(connection, nil, operation_id: operation_id).try(&.first)
        end
      end
    end

    protected def upgrade_for_completion : Nil
      project_transaction(Transaction::Upgrade) do |connection, version|
        enable_completion(connection) if version == UPDATE_VERSION
      end
    end

    protected def seed_from(seed_json : String, completion : Bool, refresh_baseline : BaselineRefresh::Manifest?) : Nil
      snapshot = decode_inventory(seed_json, FailureCode::InvalidSeed)
      if snapshot.rows.empty?
        ProjectError.raise_for(FailureCode::InvalidSeed, "Cannot seed a project from an empty inventory")
      end
      document = RawJSON.object(seed_json)
      rows = RawJSON.array(document.delete("rows") || raise "Validated seed omitted rows")
      # The exact seed retains the archive. The mutable projection has independent rows.
      document.delete("legacy_tsv")
      envelope = RawJSON.write_object(document)
      baseline_sha256 = ProjectSnapshot.baseline_sha256(seed_json)
      validate_manifest!(refresh_baseline, snapshot) if refresh_baseline
      claim_directory
      with_connection(bootstrap: true) do |connection|
        transaction(connection, Transaction::Seed) do
          seed_database(connection, snapshot, rows, seed_json, envelope, baseline_sha256)
          if refresh_baseline
            enable_refresh(connection, UPDATE_VERSION.to_i64, refresh_baseline, snapshot)
          elsif completion
            enable_completion(connection)
          end
        end
      end
    end

    # :nodoc:
    # Kept at the actual COMMIT step so recovery specs can stop a writer on
    # either side of the durability boundary, before delivering its outcome.
    protected def commit_update(connection : DB::Connection) : Nil
      execute(connection, "COMMIT")
    end

    # :nodoc:
    # Recovery/race fixtures can pause staged writes before the final guard.
    protected def completion_checkpoint(connection : DB::Connection) : Nil
    end

    private def claim_directory : Nil
      # The store path may sit under directories that do not exist yet
      # (`plans/project` in a fresh repository), so create the parents.
      if Dir.exists?(@directory)
        ProjectError.raise_for(FailureCode::StoreExists, "Project store path already exists: #{@directory}")
      end
      Dir.mkdir_p(@directory, 0o700)
    rescue error : File::AlreadyExistsError
      ProjectError.raise_for(FailureCode::StoreExists, "Project store path already exists: #{@directory}")
    end

    private def seed_database(connection : DB::Connection, snapshot : Inventory::Snapshot, rows : Array(String),
                              seed_json : String, envelope : String, baseline_sha256 : String) : Nil
      SCHEMA.each { |sql| execute(connection, sql) }
      project_id = Random::Secure.hex(16)
      execute(connection, "INSERT INTO project VALUES (1, ?, 0, ?, ?, ?)", project_id, seed_json, envelope, baseline_sha256)
      snapshot.each do |row|
        execute(connection, "INSERT INTO ledger_rows VALUES (?, ?, ?)", row.id, row.position, rows[row.position - 1])
      end
      execute(connection, "PRAGMA application_id = #{APPLICATION_ID}")
      execute(connection, "PRAGMA user_version = #{UPDATE_VERSION}")
    end

    private def enable_completion(connection : DB::Connection) : Nil
      execute(connection, COMPLETION_SCHEMA)
      execute(connection, "PRAGMA user_version = #{COMPLETION_VERSION}")
    end

    private def require_completion!(version : Int64) : Nil
      unless version >= COMPLETION_VERSION
        ProjectError.raise_for(FailureCode::CompletionUnsupported, "Completion requires an explicitly enabled v2 ledger store")
      end
    end

    private def project_transaction(mode : Transaction, &)
      with_connection do |connection|
        transaction(connection, mode) { yield connection, check_header(connection) }
      end
    end

    private def with_connection(*, bootstrap : Bool = false, &)
      guard = -> { check_path unless bootstrap }
      SQLiteTasks.connect(@database_path, @busy_timeout, before_open: guard) do |connection|
        SQLiteTasks.configure(connection, bootstrap)
        yield connection
      end
    end

    private def check_path : Nil
      unless File.exists?(@directory)
        ProjectError.raise_for(FailureCode::MissingStore, "Project store directory is absent: #{@directory}")
      end
      unless File.directory?(@directory)
        ProjectError.raise_for(FailureCode::InvalidStore, "Project store path is not a directory: #{@directory}")
      end
      database = File.info?(@database_path)
      unless database && database.type.file? && database.size > 0
        ProjectError.raise_for(FailureCode::UninitializedStore, "Project store has no initialized database: #{@directory}")
      end
    end

    private def check_header(connection : DB::Connection) : Int64
      application_id = connection.query_one("PRAGMA application_id", as: Int64)
      version = connection.query_one("PRAGMA user_version", as: Int64)
      if application_id == 0 && version == 0
        ProjectError.raise_for(FailureCode::UninitializedStore, "Project store has no initialized schema: #{@directory}")
      end
      unless application_id == APPLICATION_ID && version.in?(UPDATE_VERSION, COMPLETION_VERSION, REFRESH_VERSION)
        ProjectError.raise_for(FailureCode::InvalidStore, "Unsupported SQLite application or project store version")
      end
      version
    end

    private def transaction(connection : DB::Connection, mode : Transaction, &)
      execute(connection, mode.read? ? "BEGIN" : "BEGIN IMMEDIATE")
      begin
        value = yield
        if mode.update?
          commit_update(connection)
        else
          execute(connection, "COMMIT")
        end
        committed = true
        value
      ensure
        rollback(connection) unless committed
      end
    end

    private def rollback(connection : DB::Connection) : Nil
      execute(connection, "ROLLBACK")
    rescue ::SQLite3::Exception
      # SQLite can already have rolled back on I/O errors. The connection
      # is closed after this block, releasing any still-active transaction.
    end

    private def execute(connection : DB::Connection, sql : String, *args) : Nil
      SQLiteTasks.execute(connection, sql, *args)
    end

    private def read_revision(connection : DB::Connection) : Revision
      project_id, number = connection.query_one("SELECT project_id, revision FROM project WHERE singleton = 1", as: {String, Int64})
      Revision.new(project_id, number)
    end

    private def read_content(connection : DB::Connection, version : Int64) : {Revision, String, String}
      project_id, number, seed, envelope = connection.query_one(
        "SELECT project_id, revision, seed_json, envelope_json FROM project WHERE singleton = 1",
        as: {String, Int64, String, String})
      revision = Revision.new(project_id, number)
      return {revision, seed, seed} if number == 0

      rows = connection.query_all("SELECT payload FROM ledger_rows#{active_row_filter(version)} ORDER BY position", as: String)
      fields = RawJSON.object(envelope)
      fields["rows"] = RawJSON.write_array(rows)
      {revision, seed, RawJSON.write_object(fields)}
    end

    private def decode_inventory(content : String, code : FailureCode) : Inventory::Snapshot
      case result = Inventory::JSONDocument.decode(content, @database_path)
      in Inventory::ReadSuccess
        result.snapshot
      in Inventory::ReadFailure
        ProjectError.raise_for(code, result.diagnostic.message)
      end
    end

    private def read_snapshot(connection : DB::Connection, version : Int64) : ProjectSnapshot
      revision, seed, content = read_content(connection, version)
      ProjectSnapshot.new(revision, decode_inventory(content, FailureCode::InvalidStore), seed)
    end

    private def stored_operation(connection : DB::Connection, version : Int64, operation_id : OperationID) : StoredOperation?
      # v1 entries are all ordinary updates. Inspect the schema version inside
      # the same transaction as this read, including during an explicit upgrade.
      command = version == UPDATE_VERSION ? "'update_id'" : "command"
      connection.query_one?("SELECT changeset_json, receipt_json, #{command} FROM operations WHERE operation_id = ?", operation_id.value) do |result|
        StoredOperation.new(Changeset.from_json(result.read(String)), result.read(String), result.read(String))
      end
    end

    private def previous_update(connection : DB::Connection, version : Int64, request : UpdateRequest) : {Changeset, UpdateReceipt}?
      if previous = stored_operation(connection, version, request.operation_id)
        receipt = previous.receipt(UpdateReceipt, "update_id", request.operation_id)
        check_operation_digest!(request.operation_id, receipt.request_version, UpdateRequest::DIGEST_VERSION, receipt.request_sha256, request.sha256)
        {previous.changeset, receipt}
      end
    end

    private def previous_completion(connection : DB::Connection, version : Int64, request : Completion::Request) : {Changeset, Completion::Receipt}?
      if previous = stored_operation(connection, version, request.operation_id)
        receipt = decode_completion(previous, request.operation_id)
        check_operation_digest!(request.operation_id, receipt.request_version, Completion::Request::DIGEST_VERSION, receipt.request_sha256, request.sha256)
        {previous.changeset, receipt}
      end
    end

    private def decode_completion(stored : StoredOperation, operation_id : OperationID) : Completion::Receipt
      receipt = stored.receipt(Completion::Receipt, "complete", operation_id)
      unless receipt.operation_id == operation_id && receipt.consistent?(stored.changeset)
        ProjectError.raise_for(FailureCode::InvalidStore, "Stored completion receipt and history do not agree")
      end
      receipt
    end

    private def check_operation_digest!(id : OperationID, stored_version : Int32, expected_version : Int32, stored_sha256 : String, expected_sha256 : String) : Nil
      unless stored_version == expected_version && stored_sha256 == expected_sha256
        ProjectError.raise_for(FailureCode::OperationConflict, "Operation ID #{id.value.inspect} already has a different request")
      end
    end

    private def row_payload(connection : DB::Connection, version : Int64, id : String, revision : Revision) : String
      connection.query_one?("SELECT payload FROM ledger_rows#{active_row_filter(version, exact: true)}", id, as: String) ||
        ProjectError.raise_for(FailureCode::MissingID, "Unknown exact inventory ID #{id.inspect}", revision)
    end

    private def build_changeset(connection : DB::Connection, version : Int64, request : UpdateRequest) : Changeset
      revision = read_revision(connection)
      request.check_revision!(revision)
      request.changeset(row_payload(connection, version, request.id, revision), revision)
    end

    private def build_completion(connection : DB::Connection, version : Int64, request : Completion::Request, snapshot : ProjectSnapshot) : Changeset
      revision = snapshot.revision
      request.check_revision!(revision)
      request.changeset(row_payload(connection, version, request.id, revision), revision)
    end

    private def commit_update_request(connection : DB::Connection, version : Int64, request : UpdateRequest, changeset : Changeset) : UpdateReceipt
      receipt = request.receipt(changeset, effective_baseline(connection))
      write_changeset(connection, changeset)
      write_operation(connection, version, "update_id", request.operation_id, changeset, receipt.to_json)
      receipt
    end

    private def commit_completion_request(connection : DB::Connection, version : Int64,
                                          request : Completion::Request, assessor : Completion::Assessor) : Completion::Receipt
      before = read_snapshot(connection, version)
      changeset = build_completion(connection, version, request, before)
      write_changeset(connection, changeset)
      receipt = request.receipt(changeset, before, read_snapshot(connection, version))
      write_operation(connection, version, "complete", request.operation_id, changeset, receipt.to_json)
      completion_checkpoint(connection)
      # Re-load immutable evidence and observe the live external inputs at the
      # final guard. A rejection rolls back the staged row, revision and history.
      assessor.assess(request.id, before, request.evidence).receive.value!.require_ready!
      receipt
    end

    private def enable_plan(connection : DB::Connection) : Nil
      PLAN_SCHEMA.each { |sql| execute(connection, sql) }
      execute(connection, "INSERT OR IGNORE INTO plan_state (singleton, schema_version, revision, focus) VALUES (1, 1, 0, '')")
    end

    private def plan_enabled?(connection : DB::Connection) : Bool
      connection.query_one?("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'plan_state'", as: Int64) == 1
    end

    private def require_plan!(connection : DB::Connection) : Nil
      unless plan_enabled?(connection)
        ProjectError.raise_for(FailureCode::PlanUnsupported, "Plan overlay requires `plan-doc --init` on this store")
      end
    end

    private def read_plan(connection : DB::Connection) : PlanDocument::State
      project_id = connection.query_one("SELECT project_id FROM project WHERE singleton = 1", as: String)
      revision, focus = connection.query_one("SELECT revision, focus FROM plan_state WHERE singleton = 1", as: {Int64, String})
      items = [] of PlanDocument::Item
      connection.query("SELECT id, row_id, text FROM plan_items ORDER BY position") do |result|
        while result.move_next
          items << PlanDocument::Item.new(result.read(String), result.read(String?), result.read(String))
        end
      end
      PlanDocument::State.new(Revision.new(project_id, revision), focus, items)
    end

    private def replace_plan(connection : DB::Connection, state : PlanDocument::State) : Nil
      execute(connection, "UPDATE plan_state SET revision = ?, focus = ? WHERE singleton = 1",
        state.revision.number, state.focus)
      execute(connection, "DELETE FROM plan_items")
      state.items.each_with_index do |item, index|
        execute(connection, "INSERT INTO plan_items (id, position, row_id, text) VALUES (?, ?, ?, ?)",
          item.id, index + 1, item.row_id, item.text)
      end
    end

    private def build_plan_changeset(connection : DB::Connection, version : Int64, request : PlanDocument::Request) : PlanDocument::Changeset
      state = read_plan(connection)
      snapshot = read_snapshot(connection, version).inventory
      after = request.patch.apply(state, snapshot)
      request.changeset(state, after, state.revision)
    end

    private def plan_after_changeset(changeset : PlanDocument::Changeset, connection : DB::Connection, version : Int64) : PlanDocument::State
      export = PlanDocument::Export.decode(changeset.after_json).value!
      snapshot = read_snapshot(connection, version).inventory
      items = export.items.map do |item|
        row_id = item.row_id
        if row_id
          row = snapshot.resolve?(row_id) ||
                ProjectError.raise_for(FailureCode::MissingID, "Unknown active inventory ID #{row_id.inspect}")
          row_id = row.id
        end
        PlanDocument::Item.new(item.id, row_id, item.text)
      end
      project_id = connection.query_one("SELECT project_id FROM project WHERE singleton = 1", as: String)
      PlanDocument::State.new(Revision.new(project_id, export.revision), export.focus, items)
    end

    private def previous_plan_operation(connection : DB::Connection, request : PlanDocument::Request?,
                                        *, operation_id : OperationID? = nil) : {PlanDocument::Changeset, PlanDocument::Receipt}?
      token = request.try(&.operation_id) || operation_id ||
              raise ArgumentError.new("Expected a plan request or operation ID")
      payload = connection.query_one?("SELECT changeset_json, receipt_json FROM plan_operations WHERE operation_id = ?", token.value) do |result|
        {result.read(String), result.read(String)}
      end
      return unless payload
      changeset = PlanDocument::Changeset.from_json(payload[0])
      receipt = PlanDocument::Receipt.from_json(payload[1])
      if req = request
        unless receipt.request_version == PlanDocument::Request::DIGEST_VERSION && receipt.request_sha256 == req.sha256
          ProjectError.raise_for(FailureCode::OperationConflict, "Operation ID #{token.value.inspect} already has a different request")
        end
      end
      {changeset, receipt}
    end

    private def write_changeset(connection : DB::Connection, changeset : Changeset) : Nil
      execute(connection, "UPDATE ledger_rows SET payload = ? WHERE id = ?", changeset.after_json, changeset.id)
      execute(connection, "UPDATE project SET revision = ? WHERE singleton = 1", changeset.after_revision.number)
    end

    private def effective_baseline(connection : DB::Connection) : String
      connection.query_one("SELECT baseline_sha256 FROM project WHERE singleton = 1", as: String)
    end

    private def write_operation(connection : DB::Connection, version : Int64, command : String, id : OperationID,
                                changeset : Changeset, receipt_json : String) : Nil
      columns = "operation_id, revision_after, affected_id, changeset_json, receipt_json"
      if version == UPDATE_VERSION
        execute(connection, "INSERT INTO operations (#{columns}) VALUES (?, ?, ?, ?, ?)",
          id.value, changeset.after_revision.number, changeset.id, changeset.to_json, receipt_json)
      else
        execute(connection, "INSERT INTO operations (#{columns}, command) VALUES (?, ?, ?, ?, ?, ?)",
          id.value, changeset.after_revision.number, changeset.id, changeset.to_json, receipt_json, command)
      end
    end
  end
end

require "./sqlite/migration"
