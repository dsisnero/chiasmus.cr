require "../../../src/porting/verification/sqlite"

directory, project_id, sha256 = ARGV
store = Porting::Verification::SQLiteReceiptStore.open(directory, project_id).receive.value!
receipt = store.fetch(sha256).receive.value! || raise "Receipt missing after restart"
puts receipt.to_json
