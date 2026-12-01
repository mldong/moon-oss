///|
/// 服务端加密：`GET/PUT/DELETE /?encryption`。只读回 `SSEAlgorithm` 这一格；
/// 未配置时 404 读成 `None`。
pub async fn Client::put_bucket_encryption(
  self : Client,
  bucket : String,
  algorithm~ : String = "AES256",
) -> Unit raise @error.OssError {
  if algorithm.is_empty() {
    raise @error.BadParam("encryption algorithm is required")
  }
  let document = encryption_document(algorithm)
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("encryption", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
pub async fn Client::get_bucket_encryption(
  self : Client,
  bucket : String,
) -> String? raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("encryption", "")]) catch {
    err =>
      match err {
        @error.OssError::Service(details) =>
          if details.status == 404 {
            return None
          } else {
            raise err
          }
        _ => raise err
      }
  }
  let body = response_body_text(response.body, response.status)
  xml_first(body, "SSEAlgorithm")
}

///|
pub async fn Client::delete_bucket_encryption(
  self : Client,
  bucket : String,
) -> Unit raise @error.OssError {
  let response = request(self, "DELETE", bucket, query=[("encryption", "")])
  discard_body(response)
}

///|
fn encryption_document(algorithm : String) -> String {
  // OSS 的请求根元素是 `ServerSideEncryptionRule`（不是 S3 的 ServerSideEncryption
  // Configuration；2026-12-01 真桶两轮实测：两种 S3 形根都回 400 MalformedXML）。
  "<ServerSideEncryptionRule><ApplyServerSideEncryptionByDefault><SSEAlgorithm>" +
  xml_escape(algorithm) +
  "</SSEAlgorithm></ApplyServerSideEncryptionByDefault></ServerSideEncryptionRule>"
}
