///|
/// 最小可运行示例：不连网络、不需要凭据，只把一条请求钉成可复现的签名样本。
/// 起法：moon run --target wasm examples/hello
///
/// 签名与预签名都把时刻当入参，所以这里每次跑出来的输出是同一份——示例要能照抄、
/// 能对照，而不是打印"SDK 已初始化"这种任何实现都能打出来的话。
fn main {
  let credentials = @ossauth.Credentials::new("ak-example", "sk-example") catch {
    err => abort("credentials: " + err.text())
  }
  let request = @ossauth.RequestToSign::{
    verb: "GET",
    canonical_uri: "/demo-bucket/note.txt",
    query: [("acl", "")],
    headers: [("x-oss-date", "20261018T064124Z")],
  }
  let signed = credentials.sign_at("cn-zhangjiakou", 1792305684000L, request) catch {
    err => abort("sign: " + err.text())
  }
  println("scope: " + signed.scope)
  println("authorization: " + signed.authorization)
  let presigned = credentials.presign_at(
    "cn-zhangjiakou", "20261018T064124Z", 600L, request,
  ) catch {
    err => abort("presign: " + err.text())
  }
  println("presigned query: " + presigned.query)
  let config = @ossconfig.Config::new(
    "https://oss-cn-zhangjiakou.aliyuncs.com", "cn-zhangjiakou", credentials,
  ) catch {
    err => abort("config: " + err.text())
  }
  println("host of demo-bucket: " + config.host_of("demo-bucket"))
  println(
    "canonical uri: " + config.canonical_uri_of("demo-bucket", key="note.txt"),
  )
}
