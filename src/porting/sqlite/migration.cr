module Porting
  class SQLiteStore
    private REFRESH_SCHEMA = {
      <<-SQL,
        CREATE TABLE refresh_manifests (
          sha256 TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
          content TEXT NOT NULL
        )
        SQL
      "ALTER TABLE project ADD COLUMN refresh_manifest_sha256 TEXT REFERENCES refresh_manifests(sha256)",
      <<-SQL,
        CREATE TABLE migration_history (
          operation_id TEXT PRIMARY KEY NOT NULL REFERENCES operations(operation_id),
          history_json TEXT NOT NULL
        )
        SQL
      <<-SQL,
        CREATE TABLE retired_rows (
          id TEXT PRIMARY KEY NOT NULL REFERENCES ledger_rows(id),
          replacement_id TEXT REFERENCES ledger_rows(id),
          operation_id TEXT NOT NULL REFERENCES migration_history(operation_id),
          manifest_sha256 TEXT NOT NULL REFERENCES refresh_manifests(sha256)
        )
        SQL
      "CREATE TABLE alias_ids (id TEXT PRIMARY KEY NOT NULL COLLATE BINARY)",
    }

    private REFRESH_OPERATION_SCHEMA = <<-SQL
      CREATE TABLE revised_operations (
        operation_id TEXT PRIMARY KEY NOT NULL COLLATE BINARY,
        revision_after INTEGER NOT NULL UNIQUE,
        affected_id TEXT NOT NULL REFERENCES ledger_rows(id),
        changeset_json TEXT NOT NULL,
        receipt_json TEXT NOT NULL,
        command TEXT NOT NULL CHECK (command IN ('update_id', 'complete', 'migrate_id'))
      )
      SQL

    # Explicitly bind the existing active inventory to an exact old manifest
    # and enable reviewed baseline publication in one schema transaction.
    def self.upgrade_for_refresh(directory : String, baseline : BaselineRefresh::Manifest,
                                 *, busy_timeout : Time::Span = DEFAULT_BUSY_TIMEOUT) : Channel(Outcome(self))
      SQLiteTasks.run(self) do
        store = new(directory, busy_timeout)
        store.upgrade_for_refresh(baseline)
        store
      end
    end

    def baseline_manifest(sha256 : String? = nil) : Channel(Outcome(BaselineRefresh::Manifest?))
      SQLiteTasks.run(BaselineRefresh::Manifest?) do
        project_transaction(Transaction::Read) do |connection, version|
          require_refresh!(version)
          fingerprint = sha256 || active_manifest_sha256(connection)
          content = connection.query_one?("SELECT content FROM refresh_manifests WHERE sha256 = ?", fingerprint, as: String)
          if content
            decoded = BaselineRefresh::Manifest.decode(content, expected_sha256: fingerprint)
            if failure = decoded.failure?
              ProjectError.raise_for(FailureCode::InvalidStore, failure.message)
            end
            decoded.value!
          elsif sha256.nil?
            ProjectError.raise_for(FailureCode::InvalidStore, "The active refresh manifest is missing from the registry")
          end
        end
      end
    end

    def dry_run_migrate_id(old_id : String, new_id : String?, migration : Migration::Review, *, expected_revision : Revision,
                           operation_id : OperationID) : Channel(Outcome(Migration::Plan))
      SQLiteTasks.run(Migration::Plan) do
        request = Migration::Request.new(old_id, new_id, migration, expected_revision, operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          require_refresh!(version)
          previous = previous_migration(connection, version, request)
          previous.try(&.first.plan) || stage_publication(connection, version, request).history.plan
        end
      end
    end

    def migrate_id(old_id : String, new_id : String?, migration : Migration::Review, *, expected_revision : Revision,
                   operation_id : OperationID) : Channel(Outcome(Migration::Receipt))
      SQLiteTasks.run(Migration::Receipt) do
        request = Migration::Request.new(old_id, new_id, migration, expected_revision, operation_id)
        project_transaction(Transaction::Update) do |connection, version|
          require_refresh!(version)
          if previous = previous_migration(connection, version, request)
            previous.last
          else
            publish_migration(connection, version, request, stage_publication(connection, version, request))
          end
        end
      end
    end

    def migration_receipt(operation_id : OperationID) : Channel(Outcome(Migration::Receipt?))
      SQLiteTasks.run(Migration::Receipt?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          migration_record(connection, version, operation_id).try(&.last)
        end
      end
    end

    def migration_history(operation_id : OperationID) : Channel(Outcome(Migration::History?))
      SQLiteTasks.run(Migration::History?) do
        UpdateRequest.validate_operation_id!(operation_id)
        project_transaction(Transaction::Read) do |connection, version|
          migration_record(connection, version, operation_id).try(&.first)
        end
      end
    end

    def retired_id(id : String) : Channel(Outcome(Migration::RetiredIdentity?))
      SQLiteTasks.run(Migration::RetiredIdentity?) do
        project_transaction(Transaction::Read) do |connection, version|
          require_refresh!(version)
          connection.query_one?(<<-SQL, id) do |result|
            SELECT retired_rows.replacement_id, retired_rows.operation_id, retired_rows.manifest_sha256, ledger_rows.payload
            FROM retired_rows JOIN ledger_rows USING (id) WHERE retired_rows.id = ?
            SQL
            Migration::RetiredIdentity.new(id, result.read(String?), OperationID.new(result.read(String)), result.read(String), result.read(String))
          end
        end
      end
    end

    protected def upgrade_for_refresh(baseline : BaselineRefresh::Manifest) : Nil
      project_transaction(Transaction::Upgrade) do |connection, version|
        snapshot = read_snapshot(connection, version)
        validate_manifest!(baseline, snapshot.inventory, snapshot.revision, allow_active_marker: version == REFRESH_VERSION)
        if version == REFRESH_VERSION
          check_active_manifest!(connection, baseline, snapshot.revision)
        else
          enable_refresh(connection, version, baseline, snapshot.inventory)
        end
      end
    end

    private def enable_refresh(connection : DB::Connection, version : Int64, baseline : BaselineRefresh::Manifest, snapshot : Inventory::Snapshot) : Nil
      execute(connection, REFRESH_OPERATION_SCHEMA)
      command = version == UPDATE_VERSION ? "'update_id'" : "command"
      execute(connection, "INSERT INTO revised_operations SELECT operation_id, revision_after, affected_id, changeset_json, receipt_json, #{command} FROM operations")
      execute(connection, "DROP TABLE operations")
      execute(connection, "ALTER TABLE revised_operations RENAME TO operations")
      REFRESH_SCHEMA.each { |sql| execute(connection, sql) }
      store_manifest(connection, baseline)
      execute(connection, "UPDATE project SET refresh_manifest_sha256 = ? WHERE singleton = 1", baseline.sha256)
      snapshot.aliases.each { |entry| execute(connection, "INSERT INTO alias_ids VALUES (?)", entry.legacy_id) }
      execute(connection, "PRAGMA user_version = #{REFRESH_VERSION}")
    end

    private def require_refresh!(version : Int64) : Nil
      unless version == REFRESH_VERSION
        ProjectError.raise_for(FailureCode::MigrationUnsupported, "Refresh publication requires an explicitly enabled v3 store with a pinned baseline manifest")
      end
    end

    private def stage_publication(connection : DB::Connection, version : Int64, request : Migration::Request) : Migration::Publication
      snapshot = read_snapshot(connection, version)
      request.check_revision!(snapshot.revision)
      baseline = request.review.refresh.old_manifest
      check_active_manifest!(connection, baseline, snapshot.revision)
      validate_manifest!(baseline, snapshot.inventory, snapshot.revision, allow_active_marker: true)
      validate_new_ids!(connection, request.review.proposal.additions, snapshot.revision)
      publication = Migration::Publication.new(request, snapshot)
      post_image = decode_inventory(publication.history.after_inventory_json, FailureCode::IdentityConflict)
      validate_manifest!(request.review.refresh.new_manifest, post_image, snapshot.revision, allow_active_marker: true)
      publication
    end

    private def validate_manifest!(manifest : BaselineRefresh::Manifest, inventory : Inventory::Snapshot, revision : Revision? = nil,
                                   *, allow_active_marker : Bool = false) : Nil
      unless manifest.matches?(inventory, allow_active_marker: allow_active_marker)
        ProjectError.raise_for(FailureCode::BaselineMismatch,
          "The manifest must match the exact active IDs, subjects and explicit baseline, scope and kind metadata. Use a fully documented seed for a new refresh-enabled store if legacy provenance is incomplete.", revision)
      end
    end

    private def validate_new_ids!(connection : DB::Connection, additions : Array(String), revision : Revision) : Nil
      reserved = connection.query_all("SELECT id FROM ledger_rows UNION SELECT id FROM alias_ids", as: String).to_set
      additions.each do |id|
        if reserved.includes?(id)
          ProjectError.raise_for(FailureCode::IdentityConflict, "Candidate exact ID #{id.inspect} is already reserved by an active or historical identity or alias", revision)
        end
      end
    end

    private def check_active_manifest!(connection : DB::Connection, manifest : BaselineRefresh::Manifest, revision : Revision) : Nil
      unless active_manifest_sha256(connection) == manifest.sha256
        ProjectError.raise_for(FailureCode::BaselineMismatch, "The supplied previous manifest is no longer the active baseline", revision)
      end
      check_manifest_archive!(connection, manifest)
    end

    private def active_manifest_sha256(connection : DB::Connection) : String
      connection.query_one("SELECT refresh_manifest_sha256 FROM project WHERE singleton = 1", as: String)
    end

    private def store_manifest(connection : DB::Connection, manifest : BaselineRefresh::Manifest) : Nil
      execute(connection, "INSERT INTO refresh_manifests VALUES (?, ?) ON CONFLICT(sha256) DO NOTHING", manifest.sha256, manifest.content)
      check_manifest_archive!(connection, manifest)
    end

    private def check_manifest_archive!(connection : DB::Connection, manifest : BaselineRefresh::Manifest) : Nil
      archived = connection.query_one?("SELECT content FROM refresh_manifests WHERE sha256 = ?", manifest.sha256, as: String)
      unless archived == manifest.content
        ProjectError.raise_for(FailureCode::InvalidStore, "Archived refresh manifest does not match its pinned content fingerprint")
      end
    end

    private def publish_migration(connection : DB::Connection, version : Int64, request : Migration::Request,
                                  publication : Migration::Publication) : Migration::Receipt
      history = publication.history
      plan = history.plan
      receipt = request.receipt(plan)
      insert_published_rows(connection, publication)
      write_operation(connection, version, "migrate_id", request.operation_id, publication.changeset, receipt.to_json)
      execute(connection, "INSERT INTO migration_history VALUES (?, ?)", request.operation_id.value, history.to_json)
      plan.retirements.each do |entry|
        execute(connection, "INSERT INTO retired_rows VALUES (?, ?, ?, ?)", entry.id, entry.replacement_id, request.operation_id.value, receipt.old_manifest_sha256)
      end
      publication.new_alias_ids.each { |id| execute(connection, "INSERT INTO alias_ids VALUES (?)", id) }
      store_manifest(connection, request.review.refresh.new_manifest)
      execute(connection, <<-SQL, publication.envelope_json, plan.after_revision.number, plan.after_baseline_sha256, receipt.new_manifest_sha256)
        UPDATE project SET envelope_json = ?, revision = ?, baseline_sha256 = ?, refresh_manifest_sha256 = ? WHERE singleton = 1
        SQL
      unless read_content(connection, version).last == history.after_inventory_json
        ProjectError.raise_for(FailureCode::InvalidStore, "Staged migration does not match the reviewed ledger projection")
      end
      receipt
    end

    private def insert_published_rows(connection : DB::Connection, publication : Migration::Publication) : Nil
      publication.updated_rows.each do |id, payload|
        execute(connection, "UPDATE ledger_rows SET payload = ? WHERE id = ? AND payload != ?", payload, id, payload)
      end
      position = connection.query_one("SELECT COALESCE(MAX(position), 0) FROM ledger_rows", as: Int64)
      publication.inserted_rows.each do |id, payload|
        position += 1
        execute(connection, "INSERT INTO ledger_rows VALUES (?, ?, ?)", id, position, payload)
      end
    end

    private def previous_migration(connection : DB::Connection, version : Int64, request : Migration::Request) : {Migration::History, Migration::Receipt}?
      if previous = migration_record(connection, version, request.operation_id)
        receipt = previous.last
        check_operation_digest!(request.operation_id, receipt.request_version, Migration::Request::DIGEST_VERSION, receipt.request_sha256, request.sha256)
        previous
      end
    end

    private def migration_record(connection : DB::Connection, version : Int64, operation_id : OperationID) : {Migration::History, Migration::Receipt}?
      return unless stored = stored_operation(connection, version, operation_id)

      receipt = stored.receipt(Migration::Receipt, "migrate_id", operation_id)
      payload = connection.query_one?("SELECT history_json FROM migration_history WHERE operation_id = ?", operation_id.value, as: String)
      history = Migration::History.from_json(payload) if payload
      unless history && receipt.operation_id == operation_id && receipt.consistent?(stored.changeset, history)
        ProjectError.raise_for(FailureCode::InvalidStore, "Stored migration receipt and history do not agree")
      end
      {history, receipt}
    end

    private def active_row_filter(version : Int64, *, exact : Bool = false) : String
      if version == REFRESH_VERSION
        clause = "NOT EXISTS (SELECT 1 FROM retired_rows WHERE retired_rows.id = ledger_rows.id)"
        exact ? " WHERE id = ? AND #{clause}" : " WHERE #{clause}"
      else
        exact ? " WHERE id = ?" : ""
      end
    end

    private def retired?(connection : DB::Connection, id : String) : Bool
      connection.query_one?("SELECT 1 FROM retired_rows WHERE id = ?", id, as: Int64) == 1
    end
  end
end
