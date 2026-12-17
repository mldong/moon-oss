///|
/// B1 补齐批的离线档（2026-12-09）：`get_object_meta`、`seal_append_object`、
/// `clean_restored_object`、`option_object`、`list_objects_v1`、`list_object_versions`、
/// `create_select_object_meta`。全部走公开面＋桩传输，真请求的形状与读数在
/// `live_extra_test.mbt` 的「真桶·B1」腿里对。

///|
struct ExtraBody {
  data : Bytes
  mut sent : Bool
  mut closed : Bool
}

///|
impl @transport.ResponseBody for ExtraBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed stub body")
  }
  if self.sent {
    return None
  }
  self.sent = true
  Some(self.data)
}

///|
impl @transport.ResponseBody for ExtraBody with fn close(self) {
  self.closed = true
}

///|
struct ExtraStub {
  status : Int32
  headers : Array[@transport.Header]
  data : Bytes
  verbs : Array[String]
  urls : Array[String]
  bodies : Array[String]
  sent_headers : Array[Array[@transport.Header]]
}

///|
fn extra_verb(verb : @transport.Method) -> String {
  match verb {
    Get => "GET"
    Head => "HEAD"
    Put => "PUT"
    Post => "POST"
    Delete => "DELETE"
    Patch => "PATCH"
    Options => "OPTIONS"
  }
}

///|
fn extra_body_text(body : @transport.RequestBody) -> String {
  match body {
    Empty => ""
    Bytes(data) => @utf8.decode_lossy(data.exact_view())
    Stream(_, _) => "<stream>"
  }
}

///|
impl @transport.Transport for ExtraStub with fn send(self, request) {
  self.verbs.push(extra_verb(request.http_method))
  self.urls.push(request.url)
  self.bodies.push(extra_body_text(request.body))
  self.sent_headers.push(request.headers)
  let body : &@transport.ResponseBody = ExtraBody::{
    data: self.data,
    sent: false,
    closed: false,
  }
  { status: self.status, headers: self.headers, body, }
}

///|
fn extra_stub_client(
  status~ : Int32 = 200,
  headers~ : Array[@transport.Header] = [],
  data~ : Bytes = Bytes::make(0, b'\x00'),
) -> (@oss.Client, ExtraStub) raise @error.OssError {
  let credentials = @auth.Credentials::new("ak-example", "sk-example")
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  )
  let stub = ExtraStub::{
    status,
    headers,
    data,
    verbs: [],
    urls: [],
    bodies: [],
    sent_headers: [],
  }
  let client = @oss.Client::new(config, stub)
  (client, stub)
}

///|
fn extra_header(name : String, value : String) -> @transport.Header {
  @transport.Header::{ name, value, }
}

///|
async test "get_object_meta 走 HEAD ?objectMeta，读数按头取" {
  let (client, stub) = extra_stub_client(headers=[
    extra_header("content-length", "12"),
    extra_header("etag", "\"abc\""),
    extra_header("x-oss-version-id", "v1"),
    extra_header("x-oss-hash-crc64ecma", "12345"),
    extra_header("last-modified", "Tue, 09 Dec 2026 00:00:00 GMT"),
    extra_header("x-oss-meta-owner", "mldong"),
  ])
  let meta = client.get_object_meta("demo", "note.txt")
  assert_eq(meta.content_length, 12L)
  assert_eq(meta.etag, Some("\"abc\""))
  assert_eq(meta.version_id, Some("v1"))
  assert_eq(meta.hash_crc64, Some("12345"))
  assert_eq(meta.metadata, [("owner", "mldong")])
  assert_eq(stub.verbs, ["HEAD"])
  assert_true(stub.urls[0].contains("objectMeta"))
}

///|
async test "seal_append_object 走 POST ?seal 并读 sealed-time" {
  let (client, stub) = extra_stub_client(headers=[
    extra_header("x-oss-sealed-time", "2026-12-09T00:00:00.000Z"),
  ])
  let seal_result = client.seal_append_object("demo", "log.txt", position=7L)
  assert_eq(seal_result.sealed_time, Some("2026-12-09T00:00:00.000Z"))
  assert_eq(stub.verbs, ["POST"])
  assert_true(stub.urls[0].contains("seal"))
  assert_true(stub.urls[0].contains("position=7"))
}

///|
async test "clean_restored_object 走 POST ?cleanRestoredObject" {
  let (client, stub) = extra_stub_client()
  client.clean_restored_object("demo", "cold.bin")
  assert_eq(stub.verbs, ["POST"])
  assert_true(stub.urls[0].contains("cleanRestoredObject"))
}

///|
async test "option_object 走 OPTIONS 并带上预检头" {
  let (client, stub) = extra_stub_client(headers=[
    extra_header("access-control-allow-origin", "https://example.com"),
    extra_header("access-control-allow-methods", "GET,PUT"),
    extra_header("access-control-max-age", "3600"),
  ])
  let pre = client.option_object(
    "demo",
    "note.txt",
    "https://example.com",
    "PUT",
    request_headers="x-custom",
  )
  assert_eq(pre.allow_origin, Some("https://example.com"))
  assert_eq(pre.max_age, Some(3600L))
  assert_eq(stub.verbs, ["OPTIONS"])
  let sent = stub.sent_headers[0]
  let mut saw_origin = false
  let mut saw_method = false
  for h in sent {
    if h.name == "origin" && h.value == "https://example.com" {
      saw_origin = true
    }
    if h.name == "access-control-request-method" && h.value == "PUT" {
      saw_method = true
    }
  }
  assert_true(saw_origin)
  assert_true(saw_method)
}

///|
async test "list_objects_v1 不带 list-type，续页符读 NextMarker" {
  let xml =
    #|<ListBucketResult><IsTruncated>true</IsTruncated><NextMarker>k3</NextMarker><Prefix>p</Prefix>
    #|<Contents><Key>k1</Key><Size>1</Size><ETag>"e1"</ETag><LastModified>t1</LastModified></Contents>
    #|<Contents><Key>k2</Key><Size>2</Size><ETag>"e2"</ETag><LastModified>t2</LastModified></Contents>
    #|<CommonPrefixes><Prefix>p/dir/</Prefix></CommonPrefixes></ListBucketResult>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let page = client.list_objects_v1("demo", prefix="p", max_keys=2)
  assert_eq(page.objects.length(), 2)
  assert_eq(page.objects[0].key, "k1")
  assert_eq(page.objects[1].size, 2L)
  assert_eq(page.common_prefixes, ["p/dir/"])
  assert_true(page.is_truncated)
  assert_eq(page.next_marker, Some("k3"))
  assert_true(!stub.urls[0].contains("list-type"))
  assert_true(stub.urls[0].contains("max-keys=2"))
}

///|
async test "list_object_versions 带 versions= 并分出删除标记" {
  let xml =
    #|<ListVersionsResult><IsTruncated>true</IsTruncated><NextKeyMarker>k2</NextKeyMarker>
    #|<NextVersionIdMarker>v2</NextVersionIdMarker>
    #|<Version><Key>k1</Key><VersionId>v1</VersionId><IsLatest>true</IsLatest><Size>9</Size><ETag>"e"</ETag></Version>
    #|<DeleteMarker><Key>k2</Key><VersionId>v2</VersionId><IsLatest>true</IsLatest></DeleteMarker>
    #|</ListVersionsResult>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let page = client.list_object_versions("demo")
  assert_eq(page.versions.length(), 2)
  assert_eq(page.versions[0].version_id, "v1")
  assert_true(page.versions[0].is_latest)
  assert_true(!page.versions[0].is_delete_marker)
  assert_true(page.versions[1].is_delete_marker)
  assert_eq(page.versions[1].size, 0L)
  assert_eq(page.next_key_marker, Some("k2"))
  assert_eq(page.next_version_id_marker, Some("v2"))
  assert_true(stub.urls[0].contains("versions"))
}

///|
fn be_push_u32(buf : Array[Byte], value : Int32) -> Unit {
  buf.push(((value >> 24) & 0xFF).reinterpret_as_uint().to_byte())
  buf.push(((value >> 16) & 0xFF).reinterpret_as_uint().to_byte())
  buf.push(((value >> 8) & 0xFF).reinterpret_as_uint().to_byte())
  buf.push((value & 0xFF).reinterpret_as_uint().to_byte())
}

///|
fn be_push_i64(buf : Array[Byte], value : Int64) -> Unit {
  let mut shift = 56
  while shift >= 0 {
    let chunk = ((value >> shift) & 0xFFL).to_int()
    buf.push(chunk.reinterpret_as_uint().to_byte())
    shift = shift - 8
  }
}

///|
/// 拼一条 Meta 帧：版本 1 + 帧型 3 字节 + payload 长度 + payload + 4 字节校验占位。
fn meta_frame(frame_type : Int32, payload : Array[Byte]) -> Bytes {
  let out : Array[Byte] = []
  out.push(b'\x01')
  out.push(((frame_type >> 16) & 0xFF).reinterpret_as_uint().to_byte())
  out.push(((frame_type >> 8) & 0xFF).reinterpret_as_uint().to_byte())
  out.push((frame_type & 0xFF).reinterpret_as_uint().to_byte())
  be_push_u32(out, payload.length().to_int())
  be_push_u32(out, 0) // header checksum 占位（解码器跳过）
  out.append(payload)
  be_push_u32(out, 0)
  Bytes::from_array(out)
}

///|
async test "create_select_object_meta 走 csv/meta 并解出计数" {
  let payload : Array[Byte] = []
  be_push_i64(payload, 0L) // offset
  be_push_i64(payload, 128L) // total scanned
  be_push_u32(payload, 200) // status
  be_push_u32(payload, 2) // splits
  be_push_i64(payload, 7L) // rows
  be_push_u32(payload, 3) // columns
  let frame = meta_frame(8388614, payload)
  let (client, stub) = extra_stub_client(data=frame)
  let meta = client.create_select_object_meta(
    "demo",
    "table.csv",
    record_delimiter="\n",
    field_delimiter=",",
  )
  assert_eq(meta.status, 200)
  assert_eq(meta.total_scanned, 128L)
  assert_eq(meta.splits_count, 2)
  assert_eq(meta.rows_count, 7L)
  assert_eq(meta.columns_count, 3)
  assert_eq(meta.error_message, "")
  assert_true(stub.urls[0].contains("x-oss-process=csv%2Fmeta"))
  let body = stub.bodies[0]
  assert_true(body.contains("<CsvMetaRequest>"))
  assert_true(body.contains("<OverwriteIfExists>false</OverwriteIfExists>"))
}

///|
async test "create_select_object_meta json 档用 JsonMetaRequest 并拒未知格式" {
  let payload : Array[Byte] = []
  be_push_i64(payload, 0L)
  be_push_i64(payload, 64L)
  be_push_u32(payload, 200)
  be_push_u32(payload, 1)
  be_push_i64(payload, 4L)
  let frame = meta_frame(8388615, payload)
  let (client, stub) = extra_stub_client(data=frame)
  let meta = client.create_select_object_meta("demo", "a.json", format="json")
  assert_eq(meta.rows_count, 4L)
  assert_eq(meta.columns_count, 0)
  assert_true(stub.bodies[0].contains("<JsonMetaRequest>"))
  let mut rejected = false
  try {
    let _ = client.create_select_object_meta("demo", "a.txt", format="xml")
    ()
  } catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "empty object keys and buckets are rejected before any request" {
  let (client, stub) = extra_stub_client()
  let outcomes : Array[String] = []
  outcomes.push(
    try {
      let _ = client.delete_object("demo", "")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.get_object("demo", "")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.put_object("demo", "", b"x")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.delete_object("", "key")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.get_bucket_acl("")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.list_objects("")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.presigned_get_url("demo", "")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  outcomes.push(
    try {
      let _ = client.post_object("", "k", b"x")
      "no-error"
    } catch {
      err => err.text()
    },
  )
  let mut bad = 0
  for outcome in outcomes {
    if outcome.has_prefix("oss bad-param:") {
      bad += 1
    }
  }
  assert_eq(bad, outcomes.length())
  assert_eq(stub.verbs.length(), 0)
}
