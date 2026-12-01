///|
/// SelectRequest XML 的逐字钉形（Issues #2 验收）：CSV 档保持既有形状（回归不破），
/// 新增的 EnablePayloadCrc / Options / JSON 档各钉一条；参数归一的拒绝分支单测。

///|
test "select document base64-encodes expression and delimiters" {
  assert_eq(
    select_csv_document(
      "SELECT * FROM object",
      record_delimiter="\n",
      field_delimiter=",",
    ),
    "<SelectRequest><Expression>U0VMRUNUICogRlJPTSBvYmplY3Q=</Expression>" +
    "<InputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter>" +
    "<FieldDelimiter>LA==</FieldDelimiter></CSV></InputSerialization>" +
    "<OutputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter></CSV>" +
    "<OutputRawData>false</OutputRawData></OutputSerialization></SelectRequest>",
  )
}

///|
test "csv document carries EnablePayloadCrc after the CSV segment" {
  assert_eq(
    select_csv_document(
      "SELECT * FROM object",
      record_delimiter="\n",
      field_delimiter=",",
      enable_payload_crc=true,
    ),
    "<SelectRequest><Expression>U0VMRUNUICogRlJPTSBvYmplY3Q=</Expression>" +
    "<InputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter>" +
    "<FieldDelimiter>LA==</FieldDelimiter></CSV></InputSerialization>" +
    "<OutputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter></CSV>" +
    "<OutputRawData>false</OutputRawData>" +
    "<EnablePayloadCrc>true</EnablePayloadCrc></OutputSerialization>" +
    "</SelectRequest>",
  )
}

///|
test "csv document carries Options only when a knob is set" {
  assert_eq(
    select_csv_document(
      "SELECT * FROM object",
      record_delimiter="\n",
      field_delimiter=",",
      skip_partial_data_record=Some(true),
      max_skipped_records_allowed=Some(5),
    ),
    "<SelectRequest><Expression>U0VMRUNUICogRlJPTSBvYmplY3Q=</Expression>" +
    "<InputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter>" +
    "<FieldDelimiter>LA==</FieldDelimiter></CSV></InputSerialization>" +
    "<OutputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter></CSV>" +
    "<OutputRawData>false</OutputRawData></OutputSerialization>" +
    "<Options><SkipPartialDataRecord>true</SkipPartialDataRecord>" +
    "<MaxSkippedRecordsAllowed>5</MaxSkippedRecordsAllowed></Options>" +
    "</SelectRequest>",
  )
  assert_true(
    select_csv_document(
      "SELECT * FROM object",
      record_delimiter="\n",
      field_delimiter=",",
    ).find("<Options>")
    is None,
  )
}

///|
test "json document pins Type, GZIP compression and json output" {
  assert_eq(
    select_json_document(
      "SELECT * FROM OSSOBJECT",
      json_type="LINES",
      output="json",
      output_record_delimiter="\n",
      compression="GZIP",
      enable_payload_crc=false,
      skip_partial_data_record=None,
      max_skipped_records_allowed=None,
    ),
    "<SelectRequest><Expression>" +
    "U0VMRUNUICogRlJPTSBPU1NPQkpFQ1Q=" +
    "</Expression>" +
    "<InputSerialization><CompressionType>GZIP</CompressionType>" +
    "<JSON><Type>LINES</Type></JSON></InputSerialization>" +
    "<OutputSerialization><JSON><RecordDelimiter>Cg==</RecordDelimiter>" +
    "</JSON><OutputRawData>false</OutputRawData></OutputSerialization>" +
    "</SelectRequest>",
  )
}

///|
test "json document pins csv output, crc and empty-compression omission" {
  assert_eq(
    select_json_document(
      "SELECT * FROM OSSOBJECT",
      json_type="DOCUMENT",
      output="csv",
      output_record_delimiter="\n",
      compression="None",
      enable_payload_crc=true,
      skip_partial_data_record=Some(false),
      max_skipped_records_allowed=None,
    ),
    "<SelectRequest><Expression>" +
    "U0VMRUNUICogRlJPTSBPU1NPQkpFQ1Q=" +
    "</Expression>" +
    "<InputSerialization><JSON><Type>DOCUMENT</Type></JSON>" +
    "</InputSerialization>" +
    "<OutputSerialization><CSV><RecordDelimiter>Cg==</RecordDelimiter>" +
    "</CSV><OutputRawData>false</OutputRawData>" +
    "<EnablePayloadCrc>true</EnablePayloadCrc></OutputSerialization>" +
    "<Options><SkipPartialDataRecord>false</SkipPartialDataRecord></Options>" +
    "</SelectRequest>",
  )
}

///|
test "参数归一：大小写不敏感，未知值发送前就拒" {
  assert_eq(normalize_json_type("lines"), "LINES")
  assert_eq(normalize_json_type("Document"), "DOCUMENT")
  assert_eq(normalize_output("CSV"), "csv")
  assert_eq(normalize_compression(""), "None")
  assert_eq(normalize_compression("GZip"), "GZIP")
  try {
    let _ = normalize_json_type("array")
    fail("must reject unknown json type")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = normalize_output("parquet")
    fail("must reject unknown output")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = normalize_compression("bzip2")
    fail("must reject bzip2 with the official enum note")
  } catch {
    @error.BadParam(text) => assert_true(text.find("None|GZIP") is Some(_))
    _other => fail("wrong error arm")
  }
}
