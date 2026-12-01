///|
/// 图片处理两条入口的黑盒档（Issues #3 验收）：桩传输断言 `x-oss-process` 查询串
/// 进了 URL（编码形状）且参与签名（authorization 非空即已重签）。

///|
struct UrlStubBody {
  mut closed : Bool
}

///|
impl @transport.ResponseBody for UrlStubBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed url stub body")
  }
  None
}

///|
impl @transport.ResponseBody for UrlStubBody with fn close(self) {
  self.closed = true
}

///|
struct UrlStub {
  url : Array[String]
  sent : Array[String]
}

///|
impl @transport.Transport for UrlStub with fn send(self, request) {
  self.url.push(request.url)
  let mut authorization = ""
  for header in request.headers {
    if header.name == "authorization" {
      authorization = header.value
    }
  }
  self.sent.push(authorization)
  let body : &@transport.ResponseBody = UrlStubBody::{ closed: false, }
  { status: 200, headers: [], body, }
}

///|
fn url_stub_client() -> (@oss.Client, UrlStub) raise @error.OssError {
  let credentials = @auth.Credentials::new("ak", "sk")
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  )
  let transport = UrlStub::{ url: [], sent: [], }
  let client = @oss.Client::new(config, transport)
  (client, transport)
}

///|
async test "get_object 带 process：查询串进了 URL 且带着签名" {
  let (client, stub) = url_stub_client()
  let process = @image.ImageProcess::new()
    .auto_orient()
    .resize(w=Some(100))
    .format("webp")
    .text()
  let _ = client.get_object("demo", "pic.jpg", process~)
  assert_eq(stub.url.length(), 1)
  assert_true(
    stub.url[0].find(
      "x-oss-process=image%2Fauto-orient%2C1%2Fresize%2Cw_100%2Fformat%2Cwebp",
    )
    is Some(_),
  )
  assert_eq(stub.sent.length(), 1)
  assert_true(stub.sent[0] != "")
}

///|
async test "get_object 不带 process：URL 不带处理参数" {
  let (client, stub) = url_stub_client()
  let _ = client.get_object("demo", "pic.jpg")
  assert_eq(stub.url.length(), 1)
  assert_true(stub.url[0].find("x-oss-process") is None)
  assert_true(stub.url[0].has_suffix("/pic.jpg"))
}
