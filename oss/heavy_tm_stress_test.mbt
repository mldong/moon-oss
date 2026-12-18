///|
/// 重负载压测组（2026-12-18 起）：把 TransferManager / Client 的并发规模从 2 路
/// 推到 16–32 路。桩传输自带服务端状态（对象体、分片体、etag、range 切片），
/// 判据落在可验证事实上：每键分片号严格 1..N 无重复、每片都带 content-md5、
/// 完成数对账、下载拼回的内容逐字正确、manager 同实例闸内串行。耗时只打印不设闸。

///|
struct HeavyStub {
  bodies : Map[String, Bytes]
  part_bodies : Map[(String, Int32), Bytes]
  part_numbers : Array[(String, Int32)]
  completes : Array[(String, String)]
  part_md5s : Array[String]
  copies : Array[String]
  duplicates : Array[String]
  mut duplicate_part : Bool
  mut in_flight : Int32
  mut max_in_flight : Int32
}

///|
fn heavy_stub() -> HeavyStub {
  {
    bodies: Map([]),
    part_bodies: Map([]),
    part_numbers: [],
    completes: [],
    part_md5s: [],
    copies: [],
    duplicates: [],
    duplicate_part: false,
    in_flight: 0,
    max_in_flight: 0,
  }
}

///|
struct HeavyStubBody {
  data : Bytes
  mut sent : Bool
  mut closed : Bool
}

///|
impl @transport.ResponseBody for HeavyStubBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed stub body")
  }
  if self.sent {
    None
  } else {
    self.sent = true
    Some(self.data)
  }
}

///|
impl @transport.ResponseBody for HeavyStubBody with fn close(self) {
  self.closed = true
}

///|
fn heavy_response(
  status : Int32,
  headers : Array[@transport.Header],
  text : String,
) -> @transport.Response {
  let body : &@transport.ResponseBody = HeavyStubBody::{
    data: @utf8.encode(text),
    sent: false,
    closed: false,
  }
  { status, headers, body, }
}

///|
/// 按 range 原值（`bytes=a-b`）切片；不认的形状回空体。
fn heavy_slice(data : Bytes, range : String) -> Bytes {
  if !range.has_prefix("bytes=") {
    return Bytes::make(0, b' ')
  }
  let spec = range["bytes=".length():].to_owned()
  match spec.split_once("-") {
    None => Bytes::make(0, b' ')
    Some((start_text, end_text)) => {
      let start : Int32 = @string.parse_int(start_text.clamped_view(), radix=10) catch {
        _ => 0
      }
      let end : Int32 = @string.parse_int(end_text.clamped_view(), radix=10) catch {
        _ => data.length() - 1
      }
      if start >= data.length() || end < start {
        Bytes::make(0, b' ')
      } else {
        let cut = if end + 1 < data.length() { end + 1 } else { data.length() }
        data[start:cut].to_owned()
      }
    }
  }
}

///|
fn heavy_header_of(request : @transport.Request, name : String) -> String {
  for header in request.headers {
    if header.name.to_lower() == name {
      return header.value
    }
  }
  ""
}

///|
fn heavy_request_bytes(request : @transport.Request) -> Bytes {
  match request.body {
    @transport.RequestBody::Bytes(data) => data
    _ => Bytes::make(0, b' ')
  }
}

///|
fn HeavyStub::heavy_merge_parts(self : HeavyStub, key : String) -> Bytes {
  let merged : Array[Byte] = []
  let mut number = 1
  while number <= 10000 {
    match self.part_bodies.get((key, number)) {
      None => break
      Some(part) => {
        merged.append(part.to_array())
        number += 1
      }
    }
  }
  Bytes::from_array(merged)
}

///|
fn HeavyStub::heavy_get(
  self : HeavyStub,
  request : @transport.Request,
  key : String,
) -> @transport.Response {
  let body = match self.bodies.get(key) {
    None => return heavy_response(404, [], "")
    Some(data) => data
  }
  let range = heavy_header_of(request, "range")
  if range.is_empty() {
    heavy_response(
      200,
      [
        @transport.Header::{
          name: "content-length",
          value: body.length().to_string(),
        },
        @transport.Header::{ name: "etag", value: "etag-" + key, },
        @transport.Header::{
          name: "content-type",
          value: "application/octet-stream",
        },
      ],
      @utf8.decode_lossy(body.exact_view()),
    )
  } else {
    let cut = heavy_slice(body, range)
    heavy_response(
      206,
      [
        @transport.Header::{
          name: "content-length",
          value: cut.length().to_string(),
        },
        @transport.Header::{
          name: "content-range",
          value: range + "/" + body.length().to_string(),
        },
        @transport.Header::{ name: "etag", value: "etag-" + key, },
      ],
      @utf8.decode_lossy(cut.exact_view()),
    )
  }
}

///|
fn HeavyStub::heavy_head(
  self : HeavyStub,
  _request : @transport.Request,
  key : String,
) -> @transport.Response {
  let body = match self.bodies.get(key) {
    None => return heavy_response(404, [], "")
    Some(data) => data
  }
  heavy_response(
    200,
    [
      @transport.Header::{
        name: "content-length",
        value: body.length().to_string(),
      },
      @transport.Header::{ name: "etag", value: "etag-" + key, },
      @transport.Header::{
        name: "content-type",
        value: "application/octet-stream",
      },
    ],
    "",
  )
}

///|
fn HeavyStub::heavy_put(
  self : HeavyStub,
  request : @transport.Request,
  key : String,
) -> @transport.Response {
  let url = request.url
  match tm_query_of(url, "partNumber") {
    Some(number_text) => {
      let number : Int32 = @string.parse_int(
        number_text.clamped_view(),
        radix=10,
      ) catch {
        _ => 0
      }
      for seen in self.part_numbers {
        if seen.0 == key && seen.1 == number {
          self.duplicate_part = true
          self.duplicates.push(key + "#" + number.to_string())
        }
      }
      self.part_numbers.push((key, number))
      let md5 = heavy_header_of(request, "content-md5")
      self.part_md5s.push(md5)
      let body = heavy_request_bytes(request)
      self.part_bodies[(key, number)] = body
      heavy_response(
        200,
        [
          @transport.Header::{
            name: "etag",
            value: "\"etag-" + key + "-" + number.to_string() + "\"",
          },
        ],
        "",
      )
    }
    None =>
      match tm_query_of(url, "uploadId") {
        Some(upload_id) => {
          self.completes.push((key, upload_id))
          let final_body = self.heavy_merge_parts(key)
          self.bodies[key] = final_body
          heavy_response(
            200,
            [],
            "<CompleteMultipartUploadResult><ETag>\"done-" +
            key +
            "\"</ETag></CompleteMultipartUploadResult>",
          )
        }
        None =>
          match tm_query_of(url, "uploads") {
            Some(_) => {
              let upload_id = "upload-" + key
              heavy_response(
                200,
                [],
                "<InitiateMultipartUploadResult><UploadId>" +
                upload_id +
                "</UploadId></InitiateMultipartUploadResult>",
              )
            }
            None => self.heavy_put_plain(request, key)
          }
      }
  }
}

///|
fn HeavyStub::heavy_put_plain(
  self : HeavyStub,
  request : @transport.Request,
  key : String,
) -> @transport.Response {
  let copy_source = heavy_header_of(request, "x-oss-copy-source")
  if !copy_source.is_empty() {
    let trimmed = if copy_source.has_prefix("/") {
      copy_source[1:].to_owned()
    } else {
      copy_source
    }
    let source_key = match trimmed.split_once("/") {
      Some((_, rest)) => rest.to_owned()
      None => trimmed
    }
    self.copies.push(source_key + "->" + key)
    match self.bodies.get(source_key) {
      None => heavy_response(404, [], "")
      Some(data) => {
        self.bodies[key] = data
        heavy_response(
          200,
          [],
          "<CopyObjectResult><ETag>\"copy-" +
          key +
          "\"</ETag></CopyObjectResult>",
        )
      }
    }
  } else {
    let body = heavy_request_bytes(request)
    self.bodies[key] = body
    heavy_response(
      200,
      [],
      "<PutObjectResult><ETag>\"put-" + key + "\"</ETag></PutObjectResult>",
    )
  }
}

///|
fn HeavyStub::heavy_post(
  self : HeavyStub,
  request : @transport.Request,
  key : String,
) -> @transport.Response {
  let url = request.url
  match tm_query_of(url, "uploads") {
    Some(_) => {
      let upload_id = "upload-" + key
      heavy_response(
        200,
        [],
        "<InitiateMultipartUploadResult><UploadId>" +
        upload_id +
        "</UploadId></InitiateMultipartUploadResult>",
      )
    }
    None =>
      match tm_query_of(url, "uploadId") {
        Some(upload_id) => {
          self.completes.push((key, upload_id))
          let final_body = self.heavy_merge_parts(key)
          self.bodies[key] = final_body
          heavy_response(
            200,
            [],
            "<CompleteMultipartUploadResult><ETag>\"done-" +
            key +
            "\"</ETag></CompleteMultipartUploadResult>",
          )
        }
        None => heavy_response(400, [], "")
      }
  }
}

///|
impl @transport.Transport for HeavyStub with fn send(self, request) {
  self.in_flight += 1
  if self.in_flight > self.max_in_flight {
    self.max_in_flight = self.in_flight
  }
  @async.sleep(1)
  self.in_flight -= 1
  let key = tm_path_of(request.url)
  match request.http_method {
    @transport.Method::Get => self.heavy_get(request, key)
    @transport.Method::Head => self.heavy_head(request, key)
    @transport.Method::Put => self.heavy_put(request, key)
    @transport.Method::Post => self.heavy_post(request, key)
    @transport.Method::Delete => {
      self.bodies.remove(key) |> ignore
      heavy_response(204, [], "")
    }
    _ => heavy_response(400, [], "")
  }
}

///|
fn heavy_parts_of(rows : Array[(String, Int32)], key : String) -> Array[Int32] {
  let out : Array[Int32] = []
  for row in rows {
    if row.0 == key {
      out.push(row.1)
    }
  }
  out.sort()
  out
}

///|
fn heavy_data(kind : Char, total : Int32) -> Bytes {
  let unit = StringBuilder()
  for _ in 0..<1000 {
    unit.write_char(kind)
  }
  let text = unit.to_string()
  let builder = StringBuilder()
  while builder.to_string().length() < total {
    builder.write_string(text)
  }
  @utf8.encode(builder.to_string()[:total])
}

///|
fn heavy_client(stub : HeavyStub) -> @oss.Client {
  let credentials = @auth.Credentials::new("ak", "sk") catch {
    _ => abort("credentials must build")
  }
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  ) catch {
    _ => abort("config must build")
  }
  @oss.Client::new(config, stub)
}

///|
async test "HEAVY-TM1 TransferManager 16 路并发 upload：每键分片严格 1..11、全完成、闸内串行" {
  let stub = heavy_stub()
  let manager = @oss.TransferManager::new(
    heavy_client(stub),
    "demo",
    part_size=102400,
    threshold=102400,
  )
  // 1MiB + 10 字节 → 11 片（每片 102400）
  let data = heavy_data('z', 1048586)
  let errors : Array[String] = []
  let outcomes : Array[@oss.ResumeUpload] = []
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<16 {
      let n = i
      group.spawn_bg() <| () => {
        outcomes.push(manager.upload("tm-key-" + n.to_string(), data)) catch {
          err => errors.push(err.text())
        }
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println(
    "HEAVY-TM1 16 路 upload 耗时 ms=" +
    elapsed.to_string() +
    " 分片数=" +
    stub.part_numbers.length().to_string(),
  )
  assert_eq(errors, [])
  assert_eq(outcomes.length(), 16)
  for outcome in outcomes {
    assert_true(outcome.error is None)
  }
  assert_eq(stub.completes.length(), 16)
  if stub.duplicate_part {
    println("DIAG duplicate parts: " + stub.duplicates.join(","))
  }
  assert_true(!stub.duplicate_part)
  for i in 0..<16 {
    let key = "tm-key-" + i.to_string()
    let parts = heavy_parts_of(stub.part_numbers, key)
    let expected : Array[Int32] = []
    for n in 1..<12 {
      expected.push(n)
    }
    assert_eq(parts, expected)
  }
  assert_eq(stub.max_in_flight, 1)
  assert_eq(manager.state().upload_id, "")
}

///|
async test "HEAVY-RESUME1 16 路并发 put_bytes_resumable compute_md5：每片都带 content-md5" {
  let stub = heavy_stub()
  let client = heavy_client(stub)
  let data = heavy_data('r', 1048586)
  let errors : Array[String] = []
  let outcomes : Array[@oss.ResumeUpload] = []
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<16 {
      let n = i
      group.spawn_bg() <| () => {
        let key = "resume-key-" + n.to_string()
        outcomes.push(
          client.put_bytes_resumable(
            "demo",
            key,
            data,
            part_size=102400,
            threshold=102400,
            compute_md5=true,
          ),
        ) catch {
          err => errors.push(err.text())
        }
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println("HEAVY-RESUME1 16 路续传 upload 耗时 ms=" + elapsed.to_string())
  assert_eq(errors, [])
  assert_eq(outcomes.length(), 16)
  for outcome in outcomes {
    assert_true(outcome.error is None)
  }
  assert_eq(stub.completes.length(), 16)
  assert_true(!stub.duplicate_part)
  assert_eq(stub.part_md5s.length(), 16 * 11)
  for md5 in stub.part_md5s {
    assert_true(!md5.is_empty())
  }
}

///|
async test "HEAVY-TM2 upload+download+copy_to 混合 24 路：下载拼回逐字正确、复制对账" {
  let stub = heavy_stub()
  let manager = @oss.TransferManager::new(
    heavy_client(stub),
    "demo",
    part_size=102400,
    threshold=102400,
  )
  let body_a = heavy_data('a', 262144)
  let errors : Array[String] = []
  let uploaded : Array[String] = []
  @async.with_task_group() <| group => {
    for i in 0..<8 {
      let n = i
      group.spawn_bg() <| () => {
        let key = "mix-key-" + n.to_string()
        let outcome = manager.upload(key, body_a) catch {
          err => {
            errors.push(err.text())
            return
          }
        }
        if outcome.error is Some(_) {
          errors.push("upload " + key + " returned error")
        } else {
          uploaded.push(key)
        }
      }
    }
  }
  assert_eq(errors, [])
  assert_eq(uploaded.length(), 8)
  let downloaded : Array[@oss.ObjectData] = []
  let copied : Array[String] = []
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<8 {
      let n = i
      group.spawn_bg() <| () => {
        // chunk_size 低于对象尺寸：走 Range 分片下载再拼接
        let got = manager.download(
          "mix-key-" + n.to_string(),
          chunk_size=100000,
        ) catch {
          err => {
            errors.push("download: " + err.text())
            return
          }
        }
        downloaded.push(got)
      }
    }
    for i in 0..<8 {
      let n = i
      group.spawn_bg() <| () => {
        let etag = manager.copy_to(
          "mix-key-" + n.to_string(),
          "demo",
          "copied-" + n.to_string(),
        ) catch {
          err => {
            errors.push("copy: " + err.text())
            return
          }
        }
        copied.push(etag)
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println(
    "HEAVY-TM2 混合 24 路耗时 ms=" +
    elapsed.to_string() +
    " 复制数=" +
    copied.length().to_string(),
  )
  assert_eq(errors, [])
  assert_eq(downloaded.length(), 8)
  assert_eq(copied.length(), 8)
  for got in downloaded {
    assert_eq(got.body, body_a)
  }
  assert_eq(stub.copies.length(), 8)
  for i in 0..<8 {
    let dest = "copied-" + i.to_string()
    let body = match stub.bodies.get(dest) {
      Some(data) => data
      None => fail("copied body missing: " + dest)
    }
    assert_eq(body, body_a)
  }
  assert_eq(manager.state().upload_id, "")
}

///|
async test "HEAVY-CLIENT1 32 路并发 put_bytes_auto 不同键：分片严格 1..5、md5 全带" {
  let stub = heavy_stub()
  let client = heavy_client(stub)
  // 512000 = 5×102400：恰好 5 片，末片不带余量；compute_md5 每片都带上 content-md5
  let data = heavy_data('c', 512000)
  let errors : Array[String] = []
  let outcomes : Array[@oss.PutObjectResult] = []
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<32 {
      let n = i
      group.spawn_bg() <| () => {
        let key = "auto-key-" + n.to_string()
        outcomes.push(
          client.put_bytes_auto(
            "demo",
            key,
            data,
            part_size=102400,
            threshold=102400,
            compute_md5=true,
          ),
        ) catch {
          err => errors.push(err.text())
        }
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println(
    "HEAVY-CLIENT1 32 路 put_bytes_auto 耗时 ms=" + elapsed.to_string(),
  )
  assert_eq(errors, [])
  assert_eq(outcomes.length(), 32)
  assert_eq(stub.completes.length(), 32)
  assert_true(!stub.duplicate_part)
  assert_eq(stub.part_md5s.length(), 32 * 5)
  for i in 0..<32 {
    let key = "auto-key-" + i.to_string()
    let parts = heavy_parts_of(stub.part_numbers, key)
    let expected : Array[Int32] = []
    for n in 1..<6 {
      expected.push(n)
    }
    assert_eq(parts, expected)
    // 服务端合并出的对象体逐字正确
    let body = match stub.bodies.get(key) {
      Some(stored) => stored
      None => fail("body missing: " + key)
    }
    assert_eq(body, data)
  }
  for md5 in stub.part_md5s {
    assert_true(!md5.is_empty())
  }
}
