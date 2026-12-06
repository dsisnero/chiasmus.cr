# Called by evaluate_porting_storage.py in an isolated directory with Prism on CRYSTAL_PATH.
require "json"
require "prism"

include Prism::DSL

def verify(label : String, condition : Bool) : Nil
  raise label unless condition
end

def storage_frame(document : JSON::Any, rows : Array(JSON::Any)) : Prism::DataFrame
  reviews = rows.map(&.["review"]?)
  arrays = Prism.from_columns({
    source_id:      Arrow::StringArray.from_values(rows.map(&.["source_id"].as_s)),
    kind:           Arrow::StringArray.from_values(rows.map(&.["kind"].as_s)),
    status:         Arrow::StringArray.from_values(rows.map(&.["status"].as_s)),
    ordinal:        Arrow::Int64Array.from_values(rows.map_with_index { |_, ordinal| ordinal.to_i64 }),
    review:         Arrow::StringArray.from_nullable(reviews.map(&.try(&.as_s?))),
    review_present: Arrow::BooleanArray.from_values(reviews.map { |value| !value.nil? }),
    payload:        Arrow::StringArray.from_values(rows.map(&.to_json)),
  }).to_arrow
  metadata = Arrow::Metadata.new({
    "fixture.schema_version" => document["schema_version"].raw.to_s,
    "fixture.baseline"       => document["baseline"].to_json,
  })
  schema = Arrow::Schema.new(arrays.schema.fields, metadata)
  Prism.from_arrow(Arrow::RecordBatch.try_new(schema, arrays.columns))
end

def verify_values(label : String, expected : Prism::DataFrame, restored : Prism::DataFrame) : Nil
  verify("#{label} schema fields changed", restored.schema.fields == expected.schema.fields)
  verify("#{label} typed column values changed", restored.to_arrow.columns == expected.to_arrow.columns)
  verify("#{label} review states collapsed", restored["review"].to_a.first(4) == [nil, "unknown", nil, ""])
  verify("#{label} lost review presence", restored["review_present"].to_a.first(4) == [true, true, false, true])
end

def verify_parquet_metadata(expected : Prism::DataFrame, restored : Prism::DataFrame) : Nil
  reader = Parquet::File::SerializedFileReader.new(Parquet::File::FileChunkReader.new("ledger.parquet"))
  builder = Parquet::Arrow::ParquetRecordBatchReaderBuilder.try_new(reader)
  verify("Parquet footer metadata changed", builder.schema == expected.schema)
  verify("Prism Parquet frame metadata behavior changed", restored.schema.metadata.empty?)
  puts "Parquet footer retained both metadata keys; Prism returned a frame with neither key"
end

def verify_nested : Nil
  spans = Arrow::ListArray.from_iter_primitive(Int64, [
    [1_i64, nil], [] of Int64?, nil,
  ] of Array(Int64?)?)
  nested = Prism.from_columns({spans: spans})
  nested.write_parquet("nested.parquet")
  restored = Prism.read_parquet("nested.parquet")
  verify("Parquet nested list values or schema changed", restored.to_arrow == nested.to_arrow)
end

def verify_query(document : JSON::Any, rows : Array(JSON::Any)) : Nil
  expected = rows.select { |row| row["status"].as_s == "ported" }.map(&.["source_id"].as_s)
  aliases = document["aliases"].as_a
  alias_ids = aliases.map(&.["source_id"].as_s)
  labels = aliases.map(&.["alias"].as_s)
  alias_frame = Prism.from_columns({
    source_id: Arrow::StringArray.from_values(alias_ids),
    label:     Arrow::StringArray.from_values(labels),
  })
  plan = Prism.scan_parquet("ledger.parquet", batch_size: 47)
    .filter(col("status") == lit("ported"))
    .select("source_id", "ordinal")
  result = plan.collect.sort_by("ordinal")
  verify("Parquet projected scan read unexpected fields", result.column_names == ["source_id", "ordinal"])
  verify("Parquet ordered filter", result["source_id"].to_a == expected)
  joined = result.join(alias_frame, on: "source_id").sort_by("ordinal", "label")
  verify("Parquet ordered exact-ID join", joined["label"].to_a == labels.reverse)
  verify("Parquet joined unexpected IDs", joined["source_id"].to_a == alias_ids.reverse)
  puts "Prism scan verified #{result.row_count} filtered rows and #{joined.row_count} exact-ID joins"
  puts plan.explain
end

def verify_collision(rows : Array(JSON::Any)) : Nil
  id = rows.first["source_id"].as_s
  collisions = Prism.from_columns({
    source_id: Arrow::StringArray.from_values([id, id]),
    ordinal:   Arrow::Int64Array.from_values([9_i64, 2_i64]),
  })
  collisions.write_parquet("collisions.parquet")
  restored = Prism.read_parquet("collisions.parquet").sort_by("source_id", "ordinal")
  verify("Parquet collapsed duplicate IDs", restored["source_id"].to_a == [id, id])
  verify("Parquet collision tie-break", restored["ordinal"].to_a == [2_i64, 9_i64])
end

document = File.open("ledger.json") { |file| JSON.parse(file) }
rows = document["rows"].as_a
frame = storage_frame(document, rows)
frame.write_ipc("ledger.arrow")
frame.write_parquet("ledger.parquet", row_group_size: 128)
ipc = Prism.read_ipc("ledger.arrow")
verify("Arrow IPC schema metadata changed", ipc.schema == frame.schema)
verify_values("Arrow IPC", frame, ipc)
restored = Prism.read_parquet("ledger.parquet", batch_size: 113)
verify_values("Parquet", frame, restored)
verify_parquet_metadata(frame, restored)
payloads = restored["payload"].to_a.map { |payload| JSON.parse(payload.as(String)) }
verify("Parquet legacy columns or nested evidence changed", payloads == rows)
verify_nested
verify_query(document, rows)
verify_collision(rows)
puts "Prism IPC and Parquet verified typed values, nested lists, opaque evidence and duplicate IDs"
