///|
/// 重试层的黑盒档（Issues #1 验收）：白盒文件拿不到 `for "test"` 导入（async 运行时
/// 在那一块），所以这里全部走公开面——桩传输 + `with_retry` + 真实操作驱动 `request`。
/// 脚本化传输按序回放应答或传输错误，记下每发的 Authorization 头；等待注入只记账不真睡。
/// 夹具的键、签名、桶名全是编出来的串，不对应任何真凭据。

///|
struct StubBody {
  mut closed : Bool
}

///|
impl @transport.ResponseBody for StubBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed stub body")
  }
  None
}

///|
impl @transport.ResponseBody for StubBody with fn close(self) {
  self.closed = true
}

///|
priv enum Step {
  Reply(Int32)
  Fail(@transport.TransportError)
}

///|
struct StubTransport {
  steps : Array[Step]
  /// 每一发请求的 authorization 头读数，按序
  sent : Array[String]
}

///|
impl @transport.Transport for StubTransport with fn send(self, request) {
  let mut authorization = ""
  for header in request.headers {
    if header.name == "authorization" {
      authorization = header.value
    }
  }
  self.sent.push(authorization)
  let step = self.steps[self.sent.length() - 1]
  match step {
    Reply(status) => {
      let body : &@transport.ResponseBody = StubBody::{ closed: false, }
      { status, headers: [], body, }
    }
    Fail(err) => raise err
  }
}

///|
struct RecSleeper {
  naps : Array[Int32]
}

///|
fn retry_client(
  steps : Array[Step],
  rec : RecSleeper,
  policy : @oss.RetryPolicy,
) -> (@oss.Client, StubTransport) raise @error.OssError {
  let credentials = @auth.Credentials::new("ak", "sk")
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  )
  let transport = StubTransport::{ steps, sent: [], }
  let client = @oss.Client::new(config, transport).with_retry(policy, sleep=ms => {
    rec.naps.push(ms)
  })
  (client, transport)
}

///|
async fn expect_service(
  client : @oss.Client,
  status_want : Int32,
) -> @error.ServiceError {
  try {
    let _ = client.get_object("demo", "k.txt")
    fail("must raise a Service error")
  } catch {
    @error.Service(details) => {
      assert_eq(details.status, status_want)
      details
    }
    _other => fail("wrong error arm")
  }
}

///|
async test "503 翻脸一次后 200：重发一次、睡一次，每一发都带着重签的 Authorization" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 0L,
    max_delay_ms: 0L,
    jitter: false,
  }
  let (client, stub) = retry_client([Reply(503), Reply(200)], rec, policy)
  let data = client.get_object("demo", "k.txt")
  assert_eq(data.body.length(), 0)
  assert_eq(stub.sent.length(), 2)
  assert_true(stub.sent[0].has_prefix("OSS4-HMAC-SHA256 Credential="))
  assert_true(stub.sent[1].has_prefix("OSS4-HMAC-SHA256 Credential="))
  assert_true(stub.sent[0].contains("Signature="))
  assert_true(stub.sent[1].contains("Signature="))
  assert_eq(rec.naps.length(), 1)
  assert_eq(rec.naps[0], 0)
}

///|
async test "重试耗尽：Service 错误带尝试次数" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 0L,
    max_delay_ms: 0L,
    jitter: false,
  }
  let (client, stub) = retry_client(
    [Reply(503), Reply(503), Reply(503)],
    rec,
    policy,
  )
  let details = expect_service(client, 503)
  assert_true(details.message.find("after 3 attempts") is Some(_))
  // 三次尝试之间睡了两次
  assert_eq(rec.naps.length(), 2)
  assert_eq(stub.sent.length(), 3)
}

///|
async test "传输错误耗尽：Network 错误带尝试次数" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 2,
    base_delay_ms: 0L,
    max_delay_ms: 0L,
    jitter: false,
  }
  let (client, stub) = retry_client(
    [
      Fail(@transport.TransportError::Network("boom")),
      Fail(@transport.TransportError::Network("boom")),
    ],
    rec,
    policy,
  )
  try {
    let _ = client.get_object("demo", "k.txt")
    fail("must raise a Network error")
  } catch {
    @error.Network(text) =>
      assert_true(text.find("after 2 attempts") is Some(_))
    _other => fail("wrong error arm")
  }
  assert_eq(stub.sent.length(), 2)
}

///|
async test "400 不重试：一发就报，没睡" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 100L,
    max_delay_ms: 100L,
    jitter: false,
  }
  let (client, stub) = retry_client([Reply(400)], rec, policy)
  let details = expect_service(client, 400)
  assert_true(details.message.find("attempts") is None)
  assert_eq(stub.sent.length(), 1)
  assert_eq(rec.naps.length(), 0)
}

///|
async test "POST 5xx 不重发：非幂等动词与档位无关" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 100L,
    max_delay_ms: 100L,
    jitter: false,
  }
  let (client, stub) = retry_client([Reply(503)], rec, policy)
  try {
    let _ = client.delete_objects("demo", ["k1"])
    fail("must raise a Service error")
  } catch {
    @error.Service(details) => assert_eq(details.status, 503)
    _other => fail("wrong error arm")
  }
  assert_eq(stub.sent.length(), 1)
  assert_eq(rec.naps.length(), 0)
}

///|
async test "POST 的传输错误同样不重发" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 0L,
    max_delay_ms: 0L,
    jitter: false,
  }
  let (client, stub) = retry_client(
    [Fail(@transport.TransportError::Timeout)],
    rec,
    policy,
  )
  try {
    let _ = client.delete_objects("demo", ["k1"])
    fail("must raise a Network error")
  } catch {
    @error.Network(_) => ()
    _other => fail("wrong error arm")
  }
  assert_eq(stub.sent.length(), 1)
}

///|
async test "Timeout 重试：第二次成功" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 0L,
    max_delay_ms: 0L,
    jitter: false,
  }
  let (client, stub) = retry_client(
    [Fail(@transport.TransportError::Timeout), Reply(200)],
    rec,
    policy,
  )
  let data = client.get_object("demo", "k.txt")
  assert_eq(data.body.length(), 0)
  assert_eq(stub.sent.length(), 2)
  assert_eq(rec.naps.length(), 1)
}

///|
async test "429 也算可重试档" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 0L,
    max_delay_ms: 0L,
    jitter: false,
  }
  let (client, stub) = retry_client(
    [Reply(429), Reply(429), Reply(200)],
    rec,
    policy,
  )
  let data = client.get_object("demo", "k.txt")
  assert_eq(data.body.length(), 0)
  assert_eq(stub.sent.length(), 3)
}

///|
async test "退避按指数翻倍并封顶" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 4,
    base_delay_ms: 100L,
    max_delay_ms: 1000L,
    jitter: false,
  }
  let (client, _stub) = retry_client(
    [Reply(503), Reply(503), Reply(503), Reply(503)],
    rec,
    policy,
  )
  let _ = expect_service(client, 503)
  assert_eq(rec.naps, [100, 200, 400])
  let capped = RecSleeper::{ naps: [], }
  let tight = @oss.RetryPolicy::{
    max_attempts: 4,
    base_delay_ms: 500L,
    max_delay_ms: 600L,
    jitter: false,
  }
  let (client2, _stub2) = retry_client(
    [Reply(503), Reply(503), Reply(503), Reply(503)],
    capped,
    tight,
  )
  let _ = expect_service(client2, 503)
  assert_eq(capped.naps, [500, 600, 600])
}

///|
async test "抖动落在 [裸/2, 裸) 区间，不越过封顶" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 1000L,
    max_delay_ms: 1000L,
    jitter: true,
  }
  let (client, _stub) = retry_client(
    [Reply(503), Reply(503), Reply(503)],
    rec,
    policy,
  )
  let _ = expect_service(client, 503)
  assert_eq(rec.naps.length(), 2)
  for nap in rec.naps {
    assert_true(nap >= 500)
    assert_true(nap < 1000)
  }
}

///|
async test "默认关闭：不配 with_retry 的 client 503 一发就报，行为与从前一致" {
  let credentials = @auth.Credentials::new("ak", "sk")
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  )
  let transport = StubTransport::{ steps: [Reply(503)], sent: [], }
  let client = @oss.Client::new(config, transport)
  let _ = expect_service(client, 503)
  assert_eq(transport.sent.length(), 1)
}

///|
async test "with_retry 把 <1 的次数归一成 1，等于不重试" {
  let rec = RecSleeper::{ naps: [], }
  let policy = @oss.RetryPolicy::{
    max_attempts: 0,
    base_delay_ms: 100L,
    max_delay_ms: 100L,
    jitter: false,
  }
  let (client, stub) = retry_client([Reply(503)], rec, policy)
  let _ = expect_service(client, 503)
  assert_eq(stub.sent.length(), 1)
  assert_eq(rec.naps.length(), 0)
}
