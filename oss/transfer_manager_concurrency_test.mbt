///|
/// TransferManager 并发：manager 只有一个续传槽位，两个 upload 并发跑在同一实例上时
/// 不得共享同一个 parts 数组、不得互相改写上传会话。桩传输在每次 send 里主动让出，
/// 把真实网络请求之间的交错点放大；判据是每个 key 的分片号严格 1,2,3 且无重复。

///|
struct TmStubBody {
  data : Bytes
  mut sent : Bool
  mut closed : Bool
}

///|
impl @transport.ResponseBody for TmStubBody with fn read(self, _max_bytes) {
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
impl @transport.ResponseBody for TmStubBody with fn close(self) {
  self.closed = true
}

///|
fn tm_path_of(url : String) -> String {
  match url.find(".com/") {
    None => ""
    Some(pos) => {
      let rest = url[pos + 5:].to_owned()
      match rest.find("?") {
        Some(cut) => rest[:cut].to_owned()
        None => rest
      }
    }
  }
}

///|
fn tm_query_of(url : String, name : String) -> String? {
  match url.find("?") {
    None => None
    Some(pos) => {
      let query = url[pos + 1:].to_owned()
      for pair in query.split("&") {
        let item = pair.to_owned()
        match item.split_once("=") {
          Some((key, value)) =>
            if key.to_owned() == name {
              return Some(value.to_owned())
            }
          None => if item == name { return Some("") }
        }
      }
      None
    }
  }
}

///|
struct TmConcurrentStub {
  part_numbers : Array[(String, Int32)]
  completes : Array[(String, String)]
  mut duplicate_part : Bool
}

///|
fn tm_response(
  status : Int32,
  headers : Array[@transport.Header],
  text : String,
) -> @transport.Response {
  let body : &@transport.ResponseBody = TmStubBody::{
    data: @utf8.encode(text),
    sent: false,
    closed: false,
  }
  { status, headers, body, }
}

///|
impl @transport.Transport for TmConcurrentStub with fn send(self, request) {
  @async.sleep(1)
  let url = request.url
  let key = tm_path_of(url)
  match request.http_method {
    @transport.Method::Post =>
      match tm_query_of(url, "uploads") {
        Some(_) => {
          let upload_id = "upload-" + key
          tm_response(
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
              tm_response(
                200,
                [],
                "<CompleteMultipartUploadResult><ETag>\"done-" +
                key +
                "\"</ETag></CompleteMultipartUploadResult>",
              )
            }
            None => tm_response(400, [], "")
          }
      }
    @transport.Method::Put =>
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
            }
          }
          self.part_numbers.push((key, number))
          let etag = "\"etag-" + key + "-" + number.to_string() + "\""
          tm_response(
            200,
            [@transport.Header::{ name: "etag", value: etag, }],
            "",
          )
        }
        None => tm_response(400, [], "")
      }
    _ => tm_response(400, [], "")
  }
}

///|
fn sorted_part_numbers(
  rows : Array[(String, Int32)],
  key : String,
) -> Array[Int32] {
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
async test "TransferManager 同实例并发 upload 不共享分片状态" {
  let credentials = @auth.Credentials::new("ak", "sk") catch {
    _ => abort("credentials must build")
  }
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  ) catch {
    _ => abort("config must build")
  }
  let stub = TmConcurrentStub::{
    part_numbers: [],
    completes: [],
    duplicate_part: false,
  }
  let client = @oss.Client::new(config, stub)
  let manager = @oss.TransferManager::new(
    client,
    "demo",
    part_size=102400,
    threshold=102400,
  )
  let chunk = StringBuilder()
  for _ in 0..<1000 {
    chunk.write_string("0123456789")
  }
  let unit = chunk.to_string()
  let whole = StringBuilder()
  for _ in 0..<30 {
    whole.write_string(unit)
  }
  let data = @utf8.encode(whole.to_string())
  let errors : Array[String] = []
  let outcomes : Array[@oss.ResumeUpload] = []
  @async.with_task_group() <| group => {
    group.spawn_bg() <| () => {
      outcomes.push(manager.upload("key-a", data)) catch {
        err => errors.push(err.text())
      }
    }
    group.spawn_bg() <| () => {
      outcomes.push(manager.upload("key-b", data)) catch {
        err => errors.push(err.text())
      }
    }
  }
  assert_eq(errors, [])
  assert_eq(outcomes.length(), 2)
  for outcome in outcomes {
    assert_true(outcome.error is None)
  }
  let a_parts = sorted_part_numbers(stub.part_numbers, "key-a")
  let b_parts = sorted_part_numbers(stub.part_numbers, "key-b")
  assert_true(!stub.duplicate_part)
  assert_eq(a_parts, [1, 2, 3])
  assert_eq(b_parts, [1, 2, 3])
  assert_eq(manager.state().upload_id, "")
}

///|
async test "put_bytes_resumable 不就地改写调用方传入的 resume_parts" {
  let credentials = @auth.Credentials::new("ak", "sk") catch {
    _ => abort("credentials must build")
  }
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  ) catch {
    _ => abort("config must build")
  }
  let stub = TmConcurrentStub::{
    part_numbers: [],
    completes: [],
    duplicate_part: false,
  }
  let client = @oss.Client::new(config, stub)
  let chunk = StringBuilder()
  for _ in 0..<1000 {
    chunk.write_string("0123456789")
  }
  let unit = chunk.to_string()
  let whole = StringBuilder()
  for _ in 0..<30 {
    whole.write_string(unit)
  }
  let data = @utf8.encode(whole.to_string())
  let input : Array[(Int32, String)] = [(1, "etag-existing")]
  let outcome = client.put_bytes_resumable(
    "demo",
    "copy-key",
    data,
    part_size=102400,
    threshold=102400,
    resume_upload_id="upload-pre",
    resume_offset=0,
    resume_parts=input,
  ) catch {
    err => fail("resumable raised: " + err.text())
  }
  assert_true(outcome.error is None)
  assert_eq(input.length(), 1)
  assert_eq(input[0], (1, "etag-existing"))
  assert_eq(managerless_part_check(stub.part_numbers), [2, 3, 4])
}

///|
fn managerless_part_check(rows : Array[(String, Int32)]) -> Array[Int32] {
  let out : Array[Int32] = []
  for row in rows {
    if row.0 == "copy-key" {
      out.push(row.1)
    }
  }
  out.sort()
  out
}

///|
struct StsHeaderBody {
  mut closed : Bool
}

///|
impl @transport.ResponseBody for StsHeaderBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed stub body")
  }
  None
}

///|
impl @transport.ResponseBody for StsHeaderBody with fn close(self) {
  self.closed = true
}

///|
struct StsHeaderStub {
  seen : Array[(String, String)]
}

///|
impl @transport.Transport for StsHeaderStub with fn send(self, request) {
  for header in request.headers {
    self.seen.push((header.name.to_lower(), header.value))
  }
  let body : &@transport.ResponseBody = StsHeaderBody::{ closed: false, }
  { status: 200, headers: [], body, }
}

///|
async test "凭据带安全令牌时请求头也带上 x-oss-security-token" {
  let credentials = @auth.Credentials::new("ak", "sk").with_security_token(
    "token-1",
  )
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  ) catch {
    _ => abort("config must build")
  }
  let stub = StsHeaderStub::{ seen: [], }
  let client = @oss.Client::new(config, stub)
  client.delete_object("demo", "k") catch {
    err => fail("delete_object raised: " + err.text())
  }
  assert_true(
    stub.seen.any(p => p.0 == "x-oss-security-token" && p.1 == "token-1"),
  )
}
