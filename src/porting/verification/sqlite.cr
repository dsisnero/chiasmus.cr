require "sqlite3"
require "../verification"
require "../sqlite/tasks"

module Porting::Verification
  # A separately seeded receipt sidecar. It owns its schema and binds exactly
  # one ledger project identity without changing that project's SQLite format.
  class SQLiteReceiptStore < ReceiptStore
    DATABASE_FILENAME = "verification.sqlite3"
    private APPLICATION_ID    = 0x50565246
    private STORE_VERSION     =          1

    def self.seed(directory : String, project_id : String, *, busy_timeout : Time::Span = 2.seconds) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, project_id, busy_timeout)
        store.bootstrap
        store
      end
    end

    def self.open(directory : String, project_id : String, *, busy_timeout : Time::Span = 2.seconds) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, project_id, busy_timeout)
        store.validate_open
        store
      end
    end

    private def initialize(@directory : String, @project_id : String, @busy_timeout : Time::Span)
      Validation.absolute(@directory, "receipt store directory")
      Validation.text(@project_id, "receipt store project ID")
      if @busy_timeout < Time::Span.zero
        Validation.invalid("Expected a nonnegative receipt store busy timeout")
      end
      @database_path = File.join(@directory, DATABASE_FILENAME)
    end

    def append(receipt : Receipt) : Channel(Outcome(Receipt))
      SQLiteTasks.run(Receipt) do
        check_receipt(receipt)
        payload = receipt.to_json
        sha256 = Digest::SHA256.hexdigest(payload)
        with_connection do |connection|
          # One implicit SQLite transaction either appends the entire receipt
          # or leaves the previous committed database untouched.
          SQLiteTasks.execute(connection, "INSERT INTO verification_receipts VALUES (?, ?) ON CONFLICT(sha256) DO NOTHING",
            sha256, payload)
          previous = connection.query_one("SELECT payload FROM verification_receipts WHERE sha256 = ?", sha256, as: String)
          invalid("A verification receipt key has inconsistent content") unless previous == payload
        end
        receipt
      end
    end

    def fetch(sha256 : String) : Channel(Outcome(Receipt?))
      SQLiteTasks.run(Receipt?) do
        Validation.invalid("Expected a lowercase SHA-256 receipt key") unless sha256.matches?(/\A[0-9a-f]{64}\z/)
        with_connection do |connection|
          if payload = connection.query_one?("SELECT payload FROM verification_receipts WHERE sha256 = ?", sha256, as: String)
            invalid("Verification receipt content does not match its key") unless Digest::SHA256.hexdigest(payload) == sha256
            receipt = Receipt.from_json(payload)
            check_receipt(receipt)
            invalid("Verification receipt encoding is inconsistent") unless receipt.sha256 == sha256
            receipt
          end
        end
      end
    end

    protected def validate_open : Nil
      with_connection { }
    end

    protected def bootstrap : Nil
      claim_directory
      SQLiteTasks.connect(@database_path, @busy_timeout) do |connection|
        SQLiteTasks.configure(connection, bootstrap: true)
        # If bootstrap fails before COMMIT, closing this private connection
        # rolls it back, and a later open rejects the incomplete store.
        SQLiteTasks.execute(connection, "BEGIN IMMEDIATE")
        SQLiteTasks.execute(connection, "CREATE TABLE project (project_id TEXT NOT NULL PRIMARY KEY)")
        SQLiteTasks.execute(connection, "CREATE TABLE verification_receipts (sha256 TEXT NOT NULL PRIMARY KEY, payload TEXT NOT NULL)")
        SQLiteTasks.execute(connection, "INSERT INTO project VALUES (?)", @project_id)
        SQLiteTasks.execute(connection, "PRAGMA application_id = #{APPLICATION_ID}")
        SQLiteTasks.execute(connection, "PRAGMA user_version = #{STORE_VERSION}")
        SQLiteTasks.execute(connection, "COMMIT")
      end
    end

    private def with_connection(&)
      SQLiteTasks.connect(@database_path, @busy_timeout, before_open: -> { check_path }) do |connection|
        SQLiteTasks.configure(connection, bootstrap: false)
        check_binding(connection)
        yield connection
      end
    end

    private def claim_directory : Nil
      Dir.mkdir(@directory, 0o700)
    rescue File::AlreadyExistsError
      ProjectError.raise_for(FailureCode::StoreExists, "Receipt store path already exists: #{@directory}")
    end

    private def check_path : Nil
      info = File.info?(@directory, follow_symlinks: false)
      ProjectError.raise_for(FailureCode::MissingStore, "Receipt store does not exist: #{@directory}") unless info
      invalid("Expected a verification receipt store directory: #{@directory}") unless info.directory?
      database = File.info?(@database_path, follow_symlinks: false)
      unless database && database.file? && database.size > 0
        ProjectError.raise_for(FailureCode::UninitializedStore, "Receipt store has no initialized database: #{@directory}")
      end
    end

    private def check_binding(connection : DB::Connection) : Nil
      application = connection.query_one("PRAGMA application_id", as: Int64)
      version = connection.query_one("PRAGMA user_version", as: Int64)
      if application == 0 && version == 0
        ProjectError.raise_for(FailureCode::UninitializedStore, "Receipt store has no initialized schema: #{@directory}")
      end
      unless application == APPLICATION_ID && version == STORE_VERSION
        invalid("Unsupported SQLite verification receipt store version")
      end
      project_id = connection.query_one("SELECT project_id FROM project", as: String)
      invalid("Receipt store belongs to a different ledger project") unless project_id == @project_id
    end

    private def check_receipt(receipt : Receipt) : Nil
      unless receipt.version == Receipt::VERSION && receipt.revision.project_id == @project_id && receipt.consistent?
        invalid("Unsupported, inconsistent or foreign verification receipt")
      end
    end

    private def invalid(message : String) : NoReturn
      ProjectError.raise_for(FailureCode::InvalidStore, message)
    end
  end
end
