///|
/// Offline PostObject STS check: the form carries `x-oss-security-token` and
/// empty buckets are rejected before any request.
struct PostStsBody {
  mut closed : Bool
}

///|
impl @transport.ResponseBody for PostStsBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed stub body")
  }
  None
}

///|
impl @transport.ResponseBody for PostStsBody with fn close(self) {
  self.closed = true
}

///|
struct PostStsStub {
  bodies : Array[String]
}

///|
impl @transport.Transport for PostStsStub with fn send(self, request) {
  match request.body {
    @transport.RequestBody::Bytes(data) =>
      self.bodies.push(@utf8.decode_lossy(data.exact_view()))
    _ => self.bodies.push("")
  }
  let body : &@transport.ResponseBody = PostStsBody::{ closed: false, }
  { status: 204, headers: [], body, }
}

///|
async test "post_object with sts credentials puts the token in the form" {
  let credentials = @auth.Credentials::new("ak", "sk").with_security_token(
    "tok-1",
  )
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  ) catch {
    _ => abort("config must build")
  }
  let stub = PostStsStub::{ bodies: [], }
  let client = @oss.Client::new(config, stub)
  let outcome = try {
    let _ = client.post_object("demo", "k.txt", b"abc")
    "no-error"
  } catch {
    err => err.text()
  }
  assert_eq(outcome, "no-error")
  assert_eq(stub.bodies.length(), 1)
  let body = stub.bodies[0]
  assert_true(body.contains("name=\"x-oss-security-token\"\r\n\r\ntok-1\r\n"))
  let empty_bucket = try {
    let _ = client.post_object("", "k.txt", b"abc")
    "no-error"
  } catch {
    err => err.text()
  }
  assert_true(empty_bucket.has_prefix("oss bad-param:"))
  let path_config = try {
    let _ = @config.Config::new(
      "https://oss-cn-hangzhou.aliyuncs.com/extra", "cn-hangzhou", credentials,
    )
    "no-error"
  } catch {
    err => err.text()
  }
  assert_true(path_config.has_prefix("oss bad-param:"))
}
