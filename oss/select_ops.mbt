///|
/// 对象内查询（SelectObject）。CSV 与 JSON 两种输入共用一套骨架：
/// `POST /<key>?x-oss-process=csv/select|json/select`，body 是 `SelectRequest` XML
/// （`Expression` 按官方做 Base64），应答是 OSS 自有帧协议的 event-stream。
///
/// 帧协议（官方文档「返回 Body」一节钉形，与 AWS S3 Select 的 event-stream **不同形**）：
///
/// ```text
/// Version(1) | Frame-Type(3) | Payload-Length(4) | Header-Checksum(4) | Payload | Payload-Checksum(4)
/// ```
///
/// 整数一律大端，Version 现为 1。Frame-Type：Data=8388609、Continuous=8388612、End=8388613。
/// Data 帧的 Payload = `offset(8) + data`；Continuous = `offset(8)`；End = `offset(8) +
/// total-scanned(8) + http-status(4) + error-message`。Payload-Checksum 是**整个 Payload**
/// 的 CRC32（IEEE）；`enable_payload_crc` 打开时逐帧比对（server 读数为 0 的帧跳过），
/// 不符报 `BadResponse`——绝不静默交回坏数据。
///
/// 历史账（2026-12-01 拆穿）：旧解码器按 AWS event-stream 的头块形状解析，真桶流上只会
/// 在第一帧就 break 交空；当时的"真桶已解出 Records"只验过"事件流非空"。本轮解码器
/// 改按官方帧协议，CSV/JSON 两条 live 腿都真解出 Records 才算数。
pub async fn Client::select_object_csv(
  self : Client,
  bucket : String,
  key : String,
  expression : String,
  record_delimiter~ : String = "\n",
  field_delimiter~ : String = ",",
  compression~ : String = "none",
  enable_payload_crc~ : Bool = false,
  skip_partial_data_record~ : Bool? = None,
  max_skipped_records_allowed~ : Int32? = None,
) -> Bytes raise @error.OssError {
  if expression.is_empty() {
    raise @error.BadParam("select_object_csv needs an expression")
  }
  let comp = normalize_compression(compression)
  let document = select_csv_document(
    expression,
    record_delimiter~,
    field_delimiter~,
    compression=comp,
    enable_payload_crc~,
    skip_partial_data_record~,
    max_skipped_records_allowed~,
  )
  let raw = select_run(
    self,
    bucket,
    key,
    "csv/select",
    document,
    enable_payload_crc~,
  )
  raw
}

///|
/// 对象内查询 JSON：`POST /<key>?x-oss-process=json/select`。官方 `SelectRequest`
/// 的 JSON 档：输入 `Type` = DOCUMENT（整文档）/ LINES（逐行），输出 JSON 或 CSV，
/// 压缩官方枚举只有 None|GZIP。参数值大小写不敏感，未知值在发送前就拒。
pub async fn Client::select_object_json(
  self : Client,
  bucket : String,
  key : String,
  expression : String,
  json_type~ : String = "DOCUMENT",
  output~ : String = "json",
  output_record_delimiter~ : String = "\n",
  compression~ : String = "none",
  enable_payload_crc~ : Bool = false,
  skip_partial_data_record~ : Bool? = None,
  max_skipped_records_allowed~ : Int32? = None,
) -> Bytes raise @error.OssError {
  if expression.is_empty() {
    raise @error.BadParam("select_object_json needs an expression")
  }
  let jt = normalize_json_type(json_type)
  let out = normalize_output(output)
  let comp = normalize_compression(compression)
  let document = select_json_document(
    expression,
    json_type=jt,
    output=out,
    output_record_delimiter~,
    compression=comp,
    enable_payload_crc~,
    skip_partial_data_record~,
    max_skipped_records_allowed~,
  )
  let raw = select_run(
    self,
    bucket,
    key,
    "json/select",
    document,
    enable_payload_crc~,
  )
  raw
}

///|
/// 选择并解码：`select_object_csv` + [select_records]，直接给 Data 帧拼接的结果字节。
pub async fn Client::select_object_csv_records(
  self : Client,
  bucket : String,
  key : String,
  expression : String,
  record_delimiter~ : String = "\n",
  field_delimiter~ : String = ",",
  compression~ : String = "none",
  enable_payload_crc~ : Bool = false,
  skip_partial_data_record~ : Bool? = None,
  max_skipped_records_allowed~ : Int32? = None,
) -> Bytes raise @error.OssError {
  let stream = self.select_object_csv(
    bucket,
    key,
    expression,
    record_delimiter~,
    field_delimiter~,
    compression~,
    enable_payload_crc~,
    skip_partial_data_record~,
    max_skipped_records_allowed~,
  )
  select_records_checked(stream)
}

///|
/// End 帧的 4xx/5xx 是流式处理的最终状态（官方文档明文：Response Header 发出后还有
/// 数据非法时改不了头里的 Status，只能在 End 帧里报最终结果）——这条便捷入口把
/// 最终错误翻成 `BadResponse`，不给"返回了半截数据但没报错"的静默假象。
fn select_records_checked(stream : Bytes) -> Bytes raise @error.OssError {
  let decoded = select_decode(stream)
  if decoded.end_status >= 400 {
    raise @error.BadResponse(
      "select ended with status " +
      decoded.end_status.to_string() +
      ": " +
      decoded.end_message,
    )
  }
  decoded.payload
}

///|
/// 选择并解码：`select_object_json` + [select_records]，直接给 Data 帧拼接的结果字节。
pub async fn Client::select_object_json_records(
  self : Client,
  bucket : String,
  key : String,
  expression : String,
  json_type~ : String = "DOCUMENT",
  output~ : String = "json",
  output_record_delimiter~ : String = "\n",
  compression~ : String = "none",
  enable_payload_crc~ : Bool = false,
  skip_partial_data_record~ : Bool? = None,
  max_skipped_records_allowed~ : Int32? = None,
) -> Bytes raise @error.OssError {
  let stream = self.select_object_json(
    bucket,
    key,
    expression,
    json_type~,
    output~,
    output_record_delimiter~,
    compression~,
    enable_payload_crc~,
    skip_partial_data_record~,
    max_skipped_records_allowed~,
  )
  select_records_checked(stream)
}

///|
/// 两条 select 共用的发送段：POST 一份 SelectRequest XML，把整个 event-stream 读回来。

///|
/// 应答读数：`bytes` 是整个应答体；`output_raw` 是 `x-oss-select-output-raw` 头的读数
/// ——true 表示服务端回了裸数据（对象字节本身），不是帧。
priv struct SelectAnswer {
  bytes : Bytes
  output_raw : Bool
}

///|
/// 两条 select 共用的发送段：POST 一份 SelectRequest XML，把整个应答体读回来。
async fn select_post(
  client : Client,
  bucket : String,
  key : String,
  process : String,
  document : String,
) -> SelectAnswer raise @error.OssError {
  require_object_target(bucket, key)
  let response = request(
    client,
    "POST",
    bucket,
    key~,
    query=[("x-oss-process", process)],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  let output_raw = header_of(response.headers, "x-oss-select-output-raw")
    .unwrap_or("")
    .to_lower() ==
    "true"
  let raw = read_all(response.body)
  response.body.close()
  { bytes: raw, output_raw, }
}

///|
/// 发送 + 裸/帧两路归一：服务端回了裸数据就原样交回（没帧可解也没校验可做）；
/// 回了帧就按 `enable_payload_crc` 逐帧校验后交回 event-stream。
async fn select_run(
  client : Client,
  bucket : String,
  key : String,
  process : String,
  document : String,
  enable_payload_crc~ : Bool,
) -> Bytes raise @error.OssError {
  let answer = select_post(client, bucket, key, process, document)
  if answer.output_raw {
    return answer.bytes
  }
  if enable_payload_crc {
    select_verify_crc(answer.bytes)
  }
  answer.bytes
}

///|
fn b64_of(text : String) -> String {
  @base64.encode(@utf8.encode(text.clamped_view()).exact_view())
}

///|
/// `SelectRequest` 的共享骨架：CSV 与 JSON 只差 input / output 两段；options 为空串时
/// 整个 `Options` 元素省略（官方 CSV 语法样例的形状）。
fn select_document(
  expression : String,
  input~ : String,
  output~ : String,
  options~ : String,
) -> String {
  "<SelectRequest><Expression>" +
  b64_of(expression) +
  "</Expression>" +
  input +
  output +
  options +
  "</SelectRequest>"
}

///|
fn compression_segment(kind : String) -> String {
  if kind == "None" {
    ""
  } else {
    "<CompressionType>" + kind + "</CompressionType>"
  }
}

///|
fn crc_segment(enable_payload_crc : Bool) -> String {
  if enable_payload_crc {
    "<EnablePayloadCrc>true</EnablePayloadCrc>"
  } else {
    ""
  }
}

///|
fn options_segment(
  skip_partial_data_record~ : Bool? = None,
  max_skipped_records_allowed~ : Int32? = None,
) -> String {
  let body = match skip_partial_data_record {
    Some(v) =>
      if v {
        "<SkipPartialDataRecord>true</SkipPartialDataRecord>"
      } else {
        "<SkipPartialDataRecord>false</SkipPartialDataRecord>"
      }
    None => ""
  }
  let body = match max_skipped_records_allowed {
    Some(v) =>
      body +
      "<MaxSkippedRecordsAllowed>" +
      v.to_string() +
      "</MaxSkippedRecordsAllowed>"
    None => body
  }
  if body.is_empty() {
    ""
  } else {
    "<Options>" + body + "</Options>"
  }
}

///|
fn select_csv_document(
  expression : String,
  record_delimiter~ : String,
  field_delimiter~ : String,
  compression~ : String = "None",
  enable_payload_crc~ : Bool = false,
  skip_partial_data_record~ : Bool? = None,
  max_skipped_records_allowed~ : Int32? = None,
) -> String {
  select_document(
    expression,
    input="<InputSerialization>" +
      compression_segment(compression) +
      "<CSV><RecordDelimiter>" +
      b64_of(record_delimiter) +
      "</RecordDelimiter><FieldDelimiter>" +
      b64_of(field_delimiter) +
      "</FieldDelimiter></CSV></InputSerialization>",
    output="<OutputSerialization><CSV><RecordDelimiter>" +
      b64_of(record_delimiter) +
      "</RecordDelimiter></CSV>" +
      output_raw_segment() +
      crc_segment(enable_payload_crc) +
      "</OutputSerialization>",
    options=options_segment(
      skip_partial_data_record~,
      max_skipped_records_allowed~,
    ),
  )
}

///|
fn select_json_document(
  expression : String,
  json_type~ : String,
  output~ : String,
  output_record_delimiter~ : String,
  compression~ : String,
  enable_payload_crc~ : Bool,
  skip_partial_data_record~ : Bool?,
  max_skipped_records_allowed~ : Int32?,
) -> String {
  let output_body = if output == "csv" {
    "<CSV><RecordDelimiter>" +
    b64_of(output_record_delimiter) +
    "</RecordDelimiter></CSV>"
  } else {
    "<JSON><RecordDelimiter>" +
    b64_of(output_record_delimiter) +
    "</RecordDelimiter></JSON>"
  }
  select_document(
    expression,
    input="<InputSerialization>" +
      compression_segment(compression) +
      "<JSON><Type>" +
      json_type +
      "</Type></JSON></InputSerialization>",
    output="<OutputSerialization>" +
      output_body +
      output_raw_segment() +
      crc_segment(enable_payload_crc) +
      "</OutputSerialization>",
    options=options_segment(
      skip_partial_data_record~,
      max_skipped_records_allowed~,
    ),
  )
}

///|
/// `OutputRawData` 显式钉成 false（帧模式）是这里的承重件：官方文档写明"请求中不指定
/// 该值时，OSS 服务端会自动选择一种格式返回"——2026-12-01 真桶实测，不指定时服务端
/// 直接回裸数据（连帧都没有）。指定 false 才拿得到 event-stream。
fn output_raw_segment() -> String {
  "<OutputRawData>false</OutputRawData>"
}

///|
/// 参数归一：值大小写不敏感，钉成官方拼写；未知值（含官方枚举里没有的 BZIP2）在
/// 发送前就拒，不替服务端猜。
fn normalize_json_type(value : String) -> String raise @error.OssError {
  let v = value.to_lower()
  if v == "document" {
    "DOCUMENT"
  } else if v == "lines" {
    "LINES"
  } else {
    raise @error.BadParam(
      "select json_type must be DOCUMENT or LINES, got: " + value,
    )
  }
}

///|
fn normalize_output(value : String) -> String raise @error.OssError {
  let v = value.to_lower()
  if v == "json" || v == "csv" {
    v
  } else {
    raise @error.BadParam("select output must be json or csv, got: " + value)
  }
}

///|
fn normalize_compression(value : String) -> String raise @error.OssError {
  let v = value.to_lower()
  if v == "" || v == "none" {
    "None"
  } else if v == "gzip" {
    "GZIP"
  } else if v == "bzip2" {
    raise @error.BadParam(
      "compression bzip2 is not in the official SelectObject enum (None|GZIP)",
    )
  } else {
    raise @error.BadParam(
      "select compression must be none or gzip, got: " + value,
    )
  }
}

///|
/// event-stream 的解码读数。`payload` 是所有 Data 帧 data 段的拼接（即查询结果字节）；
/// 汇报帧的读数单列——调用方要进展拿 `progress_offset`，要终态拿 `scanned_bytes` /
/// `end_status` / `end_message`（没有对应帧时是 -1 / 空串）。
pub(all) struct SelectDecoded {
  payload : Bytes
  /// Continuous / Data 帧最新汇报的扫描位置（从文件头起）
  progress_offset : Int64
  /// End 帧 `total scanned bytes`；没有 End 帧为 -1
  scanned_bytes : Int64
  /// End 帧的最终 http status code；没有 End 帧为 -1
  end_status : Int32
  /// End 帧的 error message（含跳过行号清单）；没有 End 帧为空串
  end_message : String
}

///|
/// 把 event-stream 解成读数。畸帧（帧型不对、长度对不上、尾部截断）当作流结束处理
/// ——与旧解析器同一条容忍口径；CRC 校验是独立一步（[select_verify_crc]），本函数
/// 不抬错。
pub fn select_decode(event_stream : Bytes) -> SelectDecoded {
  let out : Array[Byte] = []
  let mut cursor = 0
  let total = event_stream.length()
  let mut progress = -1L
  let mut scanned = -1L
  let mut status = -1
  let mut message = ""
  // 最小的帧是 Continuous：12 头 + 8 payload + 4 校验 = 24
  while cursor + 24 <= total {
    let head = read_u32_be(event_stream, cursor)
    let frame_type = head & 0x00FFFFFF
    let payload_len = read_u32_be(event_stream, cursor + 4)
    if frame_type != 8388609 && frame_type != 8388612 && frame_type != 8388613 {
      break
    }
    // 帧体 = 12 字节头 + payload + 4 字节校验；payload 区必须装得下 offset 的 8 字节
    if payload_len < 8 || cursor + payload_len + 16 > total {
      break
    }
    let payload_start = cursor + 12
    let payload_end = payload_start + payload_len
    let offset = read_i64_be(event_stream, payload_start)
    progress = offset
    if frame_type == 8388609 {
      out.append(
        event_stream[payload_start + 8:payload_end].to_owned().to_array(),
      )
    } else if frame_type == 8388613 {
      if payload_len >= 20 {
        scanned = read_i64_be(event_stream, payload_start + 8)
        status = read_u32_be(event_stream, payload_start + 16)
        message = @utf8.decode_lossy(
          event_stream[payload_start + 20:payload_end],
        )
      }
    }
    cursor = cursor + payload_len + 16
  }
  {
    payload: Bytes::from_array(out),
    progress_offset: progress,
    scanned_bytes: scanned,
    end_status: status,
    end_message: message,
  }
}

///|
/// 逐帧校验 Payload-Checksum：CRC32（IEEE）对整个 Payload 区，与帧尾 4 字节比对。
/// server 读数为 0 的帧跳过（官方协议允许不带校验值的帧）；不符报 `BadResponse`，
/// 帧型与两边读数都带在文案里。`enable_payload_crc` 打开的 select 入口自动走这一步。
pub fn select_verify_crc(event_stream : Bytes) -> Unit raise @error.OssError {
  let mut cursor = 0
  let total = event_stream.length()
  // 最小的帧是 Continuous：12 头 + 8 payload + 4 校验 = 24
  while cursor + 24 <= total {
    let head = read_u32_be(event_stream, cursor)
    let frame_type = head & 0x00FFFFFF
    let payload_len = read_u32_be(event_stream, cursor + 4)
    if frame_type != 8388609 && frame_type != 8388612 && frame_type != 8388613 {
      break
    }
    if payload_len < 8 || cursor + payload_len + 16 > total {
      break
    }
    let payload_start = cursor + 12
    let payload_end = payload_start + payload_len
    let server_raw = read_u32_be(event_stream, payload_end)
    if server_raw != 0 {
      let server = unsigned32(server_raw)
      let client = @hash.crc32_of_bytes(
        event_stream[payload_start:payload_end].to_owned(),
      )
      if client != server {
        raise @error.BadResponse(
          "select frame payload crc mismatch, frame-type " +
          frame_type.to_string() +
          ": client " +
          client.to_string() +
          " but server " +
          server.to_string(),
        )
      }
    }
    cursor = cursor + payload_len + 16
  }
}

///|
/// 把按符号读出来的 u32 归一回无符号数（帧里的整数都是大端无符号，读进 Int32
/// 高位会变负）。
fn unsigned32(value : Int32) -> Int64 {
  if value < 0 {
    value.to_int64() + 4294967296L
  } else {
    value.to_int64()
  }
}

///|
/// 选择并解码：兼容入口，直接给 Data 帧拼接的结果字节。要进展与终态读数用
/// [select_decode]。
pub fn select_records(event_stream : Bytes) -> Bytes {
  select_decode(event_stream).payload
}

///|
fn read_u32_be(data : Bytes, at : Int32) -> Int32 {
  (data[at].to_int() << 24) +
  (data[at + 1].to_int() << 16) +
  (data[at + 2].to_int() << 8) +
  data[at + 3].to_int()
}

///|
fn read_i64_be(data : Bytes, at : Int32) -> Int64 {
  unsigned32(read_u32_be(data, at)) * 4294967296L +
  unsigned32(read_u32_be(data, at + 4))
}
