///|
/// 预签名带图片处理参数的钉形用例（Issues #3 验收）：`x-oss-process` 是查询参数，
/// V4 规则下全量入签——URL 里的处理串是编码形状，且签名参数齐备。

///|
test "presigned_get_url 带 process：处理串编码进查询块，签名参数齐备" {
  let credentials = @auth.Credentials::new("ak", "sk")
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  )
  let client = Client::new(config, @transport.AsyncHttpTransport::new())
  let url = client.presigned_get_url(
    "demo",
    "pic.jpg",
    process="image/resize,w_100",
  )
  assert_true(url.find("x-oss-process=image%2Fresize%2Cw_100") is Some(_))
  assert_true(url.find("x-oss-signature=") is Some(_))
  assert_true(url.find("x-oss-credential=") is Some(_))
  assert_true(url.find("x-oss-expires=") is Some(_))
}
