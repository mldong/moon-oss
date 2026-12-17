///|
/// B1 补齐批的对象面四条（2026-12-09）：`HEAD ?objectMeta`、`POST ?seal`、
/// `POST ?cleanRestoredObject`、`OPTIONS` 预检。四条都不带正文，读数全在头上。

///|
/// `HEAD /<key>?objectMeta`：查对象元数据（ETag、大小、可访问时间、版本号、CRC64、
/// 转储时间），不取内容。与 [Client::stat_object] 同族但**不同入口**——官方把它单列，
/// 回的也是另一组头（`x-oss-last-access-time`／`x-oss-transition-time` 只有这条给）。
pub async fn Client::get_object_meta(
  self : Client,
  bucket : String,
  key : String,
) -> ObjectMeta raise @error.OssError {
  require_object_target(bucket, key)
  let response = request(self, "HEAD", bucket, key~, query=[("objectMeta", "")])
  discard_body(response)
  ObjectMeta::{
    content_length: header_int64(response.headers, "content-length").unwrap_or(
      0L,
    ),
    etag: header_of(response.headers, "etag"),
    last_modified: header_of(response.headers, "last-modified"),
    last_access_time: header_of(response.headers, "x-oss-last-access-time"),
    version_id: header_of(response.headers, "x-oss-version-id"),
    hash_crc64: header_of(response.headers, "x-oss-hash-crc64ecma"),
    transition_time: header_of(response.headers, "x-oss-transition-time"),
    object_type: header_of(response.headers, "x-oss-object-type"),
    storage_class: header_of(response.headers, "x-oss-storage-class"),
    metadata: meta_pairs(response.headers),
  }
}

///|
/// `POST /<key>?seal`：封存追加写对象。封存后不能再 `append_object`，
/// 但可以交给生命周期规则转冷归档。回执里的 `x-oss-sealed-time` 是首次封存时间。
/// `POST /<key>?seal&position=N`：封存追加写对象。`position` 是**期望的对象长度**
/// （官方定义里这一条是必选参数，等于当前已写入字节数）——对不上服务端拒绝；
/// 封存后不能再 `append_object`，但可以交给生命周期规则转冷归档。
/// 回执里的 `x-oss-sealed-time` 是首次封存时间。
pub async fn Client::seal_append_object(
  self : Client,
  bucket : String,
  key : String,
  position~ : Int64,
) -> SealResult raise @error.OssError {
  require_object_target(bucket, key)
  if position < 0L {
    raise @error.BadParam("seal position must be non-negative")
  }
  let response = request(
    self,
    "POST",
    bucket,
    key~,
    query=[("seal", ""), ("position", position.to_string())],
    extra_headers=[("content-type", "application/xml")],
  )
  discard_body(response)
  SealResult::{ sealed_time: header_of(response.headers, "x-oss-sealed-time"), }
}

///|
/// `POST /<key>?cleanRestoredObject`：清理解冻产生的可读副本，让对象回到冷归档状态。
/// 只有已经解冻（`restore_object` 成功过）的对象需要它；其余情况下服务端按状态码判。
pub async fn Client::clean_restored_object(
  self : Client,
  bucket : String,
  key : String,
) -> Unit raise @error.OssError {
  require_object_target(bucket, key)
  let response = request(
    self,
    "POST",
    bucket,
    key~,
    query=[("cleanRestoredObject", "")],
    extra_headers=[("content-type", "application/xml")],
  )
  discard_body(response)
}

///|
/// `OPTIONS /<key>`：跨域预检。`origin` 与 `request_method` 必填，`request_headers`
/// 是预检里要申请的自定义头（逗号分隔）。桶没配 CORS 或规则不允许时服务端回 4xx，
/// 这条方法照常抛 `Service`，不会把"被拒"读成"允许"。
pub async fn Client::option_object(
  self : Client,
  bucket : String,
  key : String,
  origin : String,
  request_method : String,
  request_headers~ : String = "",
) -> CorsPreflight raise @error.OssError {
  require_object_target(bucket, key)
  if origin.is_empty() {
    raise @error.BadParam("option_object needs an origin")
  }
  if request_method.is_empty() {
    raise @error.BadParam("option_object needs a request method")
  }
  reject_crlf("origin", origin)
  reject_crlf("request_method", request_method)
  reject_crlf("request_headers", request_headers)
  let headers : Array[(String, String)] = [
    ("origin", origin),
    ("access-control-request-method", request_method),
  ]
  if !request_headers.is_empty() {
    headers.push(("access-control-request-headers", request_headers))
  }
  let response = request(self, "OPTIONS", bucket, key~, extra_headers=headers)
  discard_body(response)
  CorsPreflight::{
    allow_origin: header_of(response.headers, "access-control-allow-origin"),
    allow_methods: header_of(response.headers, "access-control-allow-methods"),
    allow_headers: header_of(response.headers, "access-control-allow-headers"),
    expose_headers: header_of(response.headers, "access-control-expose-headers"),
    max_age: header_int64(response.headers, "access-control-max-age"),
  }
}
