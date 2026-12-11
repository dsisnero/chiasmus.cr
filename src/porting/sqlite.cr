require "sqlite3"
require "random/secure"
require "./project"
require "./sqlite/tasks"

module Porting
  # Optional SQLite project adapter. Its constructor commands take an absolute
  # directory path, and every operation owns its connection and transaction.
  class SQLiteStore < Project
    DATABASE_FILENAME    = "ledger.sqlite3"
    DEFAULT_BUSY_TIMEOUT = 2.seconds

    private APPLICATION_ID = 0x504F5254
    private STORE_VERSION  =          1

    private enum Transaction
      Read
      Seed
      Update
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
    def self.seed(directory : String, seed_json : String, *, busy_timeout : Time::Span = DEFAULT_BUSY_TIMEOUT) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, busy_timeout)
        store.seed_from(seed_json)
        store
      end
    end

    def read : Channel(Outcome(ProjectSnapshot))
      SQLiteTasks.run(ProjectSnapshot) do
        with_connection do |connection|
          revision, seed_json, content = transaction(connection, Transaction::Read) { read_content(connection) }
          ProjectSnapshot.new(revision, decode_inventory(content, FailureCode::InvalidStore), seed_json)
        end
      end
    end

    def update_id(id : String, patch : UpdatePatch, *, expected_revision : Revision, operation_id : OperationID) : Channel(Outcome(UpdateReceipt))
      SQLiteTasks.run(UpdateReceipt) do
        request = UpdateRequest.new(id, patch, expected_revision, operation_id)
        with_connection do |connection|
          transaction(connection, Transaction::Update) do
            if previous = previous_operation(connection, request)
              previous[1]
            else
              commit_operation(connection, request, build_changeset(connection, request))
            end
          end
        end
      end
    end

    def dry_run_update_id(id : String, patch : UpdatePatch, *, expected_revision : Revision, operation_id : OperationID) : Channel(Outcome(Changeset))
      SQLiteTasks.run(Changeset) do
        request = UpdateRequest.new(id, patch, expected_revision, operation_id)
        with_connection do |connection|
          transaction(connection, Transaction::Read) do
            previous_operation(connection, request).try(&.first) || build_changeset(connection, request)
          end
        end
      end
    end

    def receipt(operation_id : OperationID) : Channel(Outcome(UpdateReceipt?))
      SQLiteTasks.run(UpdateReceipt?) do
        UpdateRequest.validate_operation_id!(operation_id)
        with_connection { |connection| stored_operation(connection, operation_id).try(&.last) }
      end
    end

    def history(operation_id : OperationID) : Channel(Outcome(Changeset?))
      SQLiteTasks.run(Changeset?) do
        UpdateRequest.validate_operation_id!(operation_id)
        with_connection { |connection| stored_operation(connection, operation_id).try(&.first) }
      end
    end

    protected def validate_open : Nil
      with_connection { |connection| read_revision(connection) }
    end

    protected def seed_from(seed_json : String) : Nil
      snapshot = decode_inventory(seed_json, FailureCode::InvalidSeed)
      if snapshot.rows.empty?
        ProjectError.raise_for(FailureCode::InvalidSeed, "Cannot seed a project from an empty inventory")
      end
      document = RawJSON.object(seed_json)
      rows = RawJSON.array(document.delete("rows") || raise "Validated seed omitted rows")
      # The exact seed retains the archive. The mutable projection has independent rows.
      document.delete("legacy_tsv")
      envelope = RawJSON.write_object(document)
      baseline_sha256 = Digest::SHA256.hexdigest(document["baseline"]? || "")
      claim_directory
      with_connection(bootstrap: true) do |connection|
        transaction(connection, Transaction::Seed) do
          seed_database(connection, snapshot, rows, seed_json, envelope, baseline_sha256)
        end
      end
    end

    # :nodoc:
    # Kept at the actual COMMIT step so recovery specs can stop a writer on
    # either side of the durability boundary, before delivering its outcome.
    protected def commit_update(connection : DB::Connection) : Nil
      execute(connection, "COMMIT")
    end

    private def claim_directory : Nil
      Dir.mkdir(@directory, 0o700)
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
      execute(connection, "PRAGMA user_version = #{STORE_VERSION}")
    end

    private def with_connection(*, bootstrap : Bool = false, &)
      SQLiteTasks.retry_busy(@busy_timeout) do
        check_path unless bootstrap
        uri = URI.new(scheme: "sqlite3", path: URI.encode_www_form(@database_path),
          query: "prepared_statements_cache=false")
        DB.connect(uri) do |connection|
          configure(connection, bootstrap)
          yield connection
        end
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

    private def configure(connection : DB::Connection, bootstrap : Bool) : Nil
      execute(connection, "PRAGMA busy_timeout = 0")
      execute(connection, "PRAGMA synchronous = FULL")
      execute(connection, "PRAGMA foreign_keys = ON")
      pragma = bootstrap ? "PRAGMA journal_mode = DELETE" : "PRAGMA journal_mode"
      journal = connection.query_one(pragma, as: String)
      unless journal == "delete"
        ProjectError.raise_for(FailureCode::InvalidStore, "Expected SQLite DELETE journal mode, found #{journal.inspect}")
      end
      check_header(connection) unless bootstrap
    end

    private def check_header(connection : DB::Connection) : Nil
      application_id = connection.query_one("PRAGMA application_id", as: Int64)
      version = connection.query_one("PRAGMA user_version", as: Int64)
      if application_id == 0 && version == 0
        ProjectError.raise_for(FailureCode::UninitializedStore, "Project store has no initialized schema: #{@directory}")
      end
      unless application_id == APPLICATION_ID && version == STORE_VERSION
        ProjectError.raise_for(FailureCode::InvalidStore, "Unsupported SQLite application or project store version")
      end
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
      # Scoped result sets in this driver reset and finalize statements even
      # when SQLite rejects a statement. There are no cached statements.
      connection.query(sql, *args, &.move_next)
    end

    private def read_revision(connection : DB::Connection) : Revision
      project_id, number = connection.query_one("SELECT project_id, revision FROM project WHERE singleton = 1", as: {String, Int64})
      Revision.new(project_id, number)
    end

    private def read_content(connection : DB::Connection) : {Revision, String, String}
      project_id, number, seed, envelope = connection.query_one(
        "SELECT project_id, revision, seed_json, envelope_json FROM project WHERE singleton = 1",
        as: {String, Int64, String, String})
      revision = Revision.new(project_id, number)
      return {revision, seed, seed} if number == 0

      rows = connection.query_all("SELECT payload FROM ledger_rows ORDER BY position", as: String)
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

    private def stored_operation(connection : DB::Connection, operation_id : OperationID) : {Changeset, UpdateReceipt}?
      connection.query_one?("SELECT changeset_json, receipt_json FROM operations WHERE operation_id = ?", operation_id.value) do |result|
        {Changeset.from_json(result.read(String)), UpdateReceipt.from_json(result.read(String))}
      end
    end

    private def previous_operation(connection : DB::Connection, request : UpdateRequest) : {Changeset, UpdateReceipt}?
      previous = stored_operation(connection, request.operation_id)
      return unless previous

      receipt = previous[1]
      unless receipt.request_version == UpdateRequest::DIGEST_VERSION && receipt.request_sha256 == request.sha256
        ProjectError.raise_for(FailureCode::OperationConflict, "Operation ID #{request.operation_id.value.inspect} already has a different request")
      end
      previous
    end

    private def build_changeset(connection : DB::Connection, request : UpdateRequest) : Changeset
      revision = read_revision(connection)
      request.check_revision!(revision)
      row = connection.query_one?("SELECT payload FROM ledger_rows WHERE id = ?", request.id, as: String)
      unless row
        ProjectError.raise_for(FailureCode::MissingID, "Unknown exact inventory ID #{request.id.inspect}", revision)
      end
      request.changeset(row, revision)
    end

    private def commit_operation(connection : DB::Connection, request : UpdateRequest, changeset : Changeset) : UpdateReceipt
      baseline = connection.query_one("SELECT baseline_sha256 FROM project WHERE singleton = 1", as: String)
      receipt = request.receipt(changeset, baseline)
      execute(connection, "UPDATE ledger_rows SET payload = ? WHERE id = ?", changeset.after_json, request.id)
      execute(connection, "UPDATE project SET revision = ? WHERE singleton = 1", changeset.after_revision.number)
      execute(connection, "INSERT INTO operations VALUES (?, ?, ?, ?, ?)",
        request.operation_id.value, changeset.after_revision.number, request.id, changeset.to_json, receipt.to_json)
      receipt
    end
  end
end
