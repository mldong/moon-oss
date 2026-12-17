///|
/// Select Meta（`x-oss-process=csv/meta|json/meta`）：为 CSV/JSON 对象建一份元数据索引，
/// 之后 `select_object_*` 能省掉逐次扫描。请求体是 `CsvMetaRequest`／`JsonMetaRequest`，
/// 应答与 select 同一套帧协议，但用的是两种**专用帧型**（CSV=8388614、JSON=8388615）。
///
/// Meta 帧的 payload 布局（官方 Go 基线 `analysisMetaEndFrameCSV/JSON` 现读）：
/// `offset(8) | total-scanned(8) | status(4) | splits(4) | rows(8) | [columns(4) 仅 CSV] | 错误文案`。

///|
/// 建 Select 元数据索引。`format` 取 `csv` 或 `json`；CSV 档的分隔符按官方要求
/// 在请求体里做 Base64（与 `select_object_csv` 同一形状），JSON 档只给 `Type`。
/// 索引已存在且 `overwrite_if_exists=false` 时服务端回冲突，这条方法照常抛 `Service`。
pub async fn Client::create_select_object_meta(
  self : Client,
  bucket : String,
  key : String,
  format~ : String = "csv",
  record_delimiter~ : String = "\n",
  field_delimiter~ : String = ",",
  quote_character~ : String = "",
  json_type~ : String = "LINES",
  compression~ : String = "none",
  overwrite_if_exists~ : Bool = false,
  enable_payload_crc~ : Bool = false,
) -> SelectMeta raise @error.OssError {
  require_object_target(bucket, key)
  let kind = format.to_lower()
  if kind != "csv" && kind != "json" {
    raise @error.BadParam(
      "select meta format must be csv or json, got: " + format,
    )
  }
  let comp = normalize_compression(compression)
  let document = select_meta_document(
    kind,
    record_delimiter~,
    field_delimiter~,
    quote_character~,
    json_type~,
    compression=comp,
    overwrite_if_exists~,
  )
  let response = request(
    self,
    "POST",
    bucket,
    key~,
    query=[("x-oss-process", kind + "/meta")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  let raw = read_all(response.body)
  response.body.close()
  if enable_payload_crc {
    select_verify_crc(raw)
  }
  select_meta_decode(raw)
}

///|
fn select_meta_document(
  kind : String,
  record_delimiter~ : String,
  field_delimiter~ : String,
  quote_character~ : String,
  json_type~ : String,
  compression~ : String,
  overwrite_if_exists~ : Bool,
) -> String {
  let input = if kind == "csv" {
    "<InputSerialization>" +
    compression_segment(compression) +
    "<CSV><RecordDelimiter>" +
    b64_of(record_delimiter) +
    "</RecordDelimiter><FieldDelimiter>" +
    b64_of(field_delimiter) +
    "</FieldDelimiter>" +
    (if quote_character.is_empty() {
      ""
    } else {
      "<QuoteCharacter>" + b64_of(quote_character) + "</QuoteCharacter>"
    }) +
    "</CSV></InputSerialization>"
  } else {
    "<InputSerialization>" +
    compression_segment(compression) +
    "<JSON><Type>" +
    xml_escape(json_type) +
    "</Type></JSON></InputSerialization>"
  }
  let overwrite = if overwrite_if_exists {
    "<OverwriteIfExists>true</OverwriteIfExists>"
  } else {
    "<OverwriteIfExists>false</OverwriteIfExists>"
  }
  if kind == "csv" {
    "<CsvMetaRequest>" + input + overwrite + "</CsvMetaRequest>"
  } else {
    "<JsonMetaRequest>" + input + overwrite + "</JsonMetaRequest>"
  }
}

///|
/// 扫 event-stream 里的 Meta 帧。畸帧按"没有 Meta 帧"处理（`status = -1`），
/// 与 `select_decode` 同一条容忍口径——不静默交回一个看似成功的空结果。
fn select_meta_decode(stream : Bytes) -> SelectMeta {
  let total = stream.length()
  let mut cursor = 0
  let mut scanned = -1L
  let mut status = -1
  let mut splits = 0
  let mut rows = 0L
  let mut columns = 0
  let mut message = ""
  while cursor + 24 <= total {
    let head = read_u32_be(stream, cursor)
    let frame_type = head & 0x00FFFFFF
    let payload_len = read_u32_be(stream, cursor + 4)
    let known = frame_type == 8388609 ||
      frame_type == 8388612 ||
      frame_type == 8388613 ||
      frame_type == 8388614 ||
      frame_type == 8388615
    if !known {
      break
    }
    if payload_len < 8 || cursor + payload_len + 16 > total {
      break
    }
    let payload_start = cursor + 12
    let payload_end = payload_start + payload_len
    if frame_type == 8388614 || frame_type == 8388615 {
      // 偏移之后才是计数区
      let base = payload_start + 8
      let columns_bytes = if frame_type == 8388614 { 4 } else { 0 }
      if payload_len >= 8 + 8 + 4 + 4 + 8 + columns_bytes {
        scanned = read_i64_be(stream, base)
        status = read_u32_be(stream, base + 8)
        splits = read_u32_be(stream, base + 12)
        rows = read_i64_be(stream, base + 16)
        if columns_bytes == 4 {
          columns = read_u32_be(stream, base + 24)
        }
        let message_start = base + 24 + columns_bytes
        message = @utf8.decode_lossy(stream[message_start:payload_end])
      }
    }
    cursor = cursor + payload_len + 16
  }
  SelectMeta::{
    total_scanned: scanned,
    status,
    splits_count: splits,
    rows_count: rows,
    columns_count: columns,
    error_message: message,
    body: stream,
  }
}
