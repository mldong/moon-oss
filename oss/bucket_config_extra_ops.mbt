///|
/// B2 首批（2026-12-09）：桶统计、策略公开态、访问跟踪、公共访问阻断、归档直读。
/// 五族都是"一两个开关 + 一条查询串"，读写形状已按官方 Go 基线逐条核过。

///|
/// `GET /?stat`：桶的存储量、对象数、未完成分片数等统计。服务端隔一段时间才刷新，
/// 拿到的是最近一次汇总值，不保证与刚写入的字节数逐位一致。
pub async fn Client::get_bucket_stat(
  self : Client,
  bucket : String,
) -> BucketStat raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("stat", "")])
  let body = response_body_text(response.body, response.status)
  BucketStat::{
    storage: xml_int64(body, "Storage"),
    object_count: xml_int64(body, "ObjectCount"),
    multipart_upload_count: xml_int64(body, "MultipartUploadCount"),
    live_channel_count: xml_int64(body, "LiveChannelCount"),
    last_modified_time: xml_int64(body, "LastModifiedTime"),
    standard_storage: xml_int64(body, "StandardStorage"),
    infrequent_access_storage: xml_int64(body, "InfrequentAccessStorage"),
    archive_storage: xml_int64(body, "ArchiveStorage"),
    cold_archive_storage: xml_int64(body, "ColdArchiveStorage"),
    body,
  }
}

///|
/// `GET /?policyStatus`：当前桶策略是否允许公开访问。**没有桶策略时服务端回 404
/// `NoSuchBucketPolicy`**，这里不把它读成"不公开"——调用方要区分就按 `Service.code` 判。
pub async fn Client::get_bucket_policy_status(
  self : Client,
  bucket : String,
) -> PolicyStatus raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("policyStatus", "")])
  let body = response_body_text(response.body, response.status)
  PolicyStatus::{
    is_public: or_empty(xml_first(body, "IsPublic")) == "true",
    body,
  }
}

///|
/// `GET /?accessmonitor`：桶的访问跟踪状态，回 `Enabled`／`Disabled` 原文。
pub async fn Client::get_bucket_access_monitor(
  self : Client,
  bucket : String,
) -> String raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("accessmonitor", "")])
  let body = response_body_text(response.body, response.status)
  or_empty(xml_first(body, "Status"))
}

///|
/// `PUT /?accessmonitor`：开关访问跟踪。`status` 只收 `Enabled`／`Disabled`
/// （大小写不敏感），其余值在本地就拒——官方枚举只有这两档。
pub async fn Client::put_bucket_access_monitor(
  self : Client,
  bucket : String,
  status : String,
) -> Unit raise @error.OssError {
  let value = access_monitor_status(status)
  let document = "<AccessMonitorConfiguration><Status>" +
    value +
    "</Status></AccessMonitorConfiguration>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("accessmonitor", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
fn access_monitor_status(value : String) -> String raise @error.OssError {
  let v = value.to_lower()
  if v == "enabled" {
    "Enabled"
  } else if v == "disabled" {
    "Disabled"
  } else {
    raise @error.BadParam("access monitor status must be Enabled or Disabled")
  }
}

///|
/// `GET /?bucketArchiveDirectRead`：归档对象是否开了实时直读。
pub async fn Client::get_bucket_archive_direct_read(
  self : Client,
  bucket : String,
) -> Bool raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("bucketArchiveDirectRead", ""),
  ])
  let body = response_body_text(response.body, response.status)
  or_empty(xml_first(body, "Enabled")) == "true"
}

///|
/// `PUT /?bucketArchiveDirectRead`：开／关归档对象实时直读。
pub async fn Client::put_bucket_archive_direct_read(
  self : Client,
  bucket : String,
  enabled : Bool,
) -> Unit raise @error.OssError {
  let document = "<ArchiveDirectReadConfiguration><Enabled>" +
    enabled.to_string() +
    "</Enabled></ArchiveDirectReadConfiguration>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("bucketArchiveDirectRead", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `GET /?publicAccessBlock`（桶级）：该桶是否被"阻断公共访问"覆盖。
pub async fn Client::get_bucket_public_access_block(
  self : Client,
  bucket : String,
) -> Bool raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("publicAccessBlock", "")])
  let body = response_body_text(response.body, response.status)
  public_access_block_of(body)
}

///|
/// `PUT /?publicAccessBlock`（桶级）：给该桶开／关"阻断公共访问"。
pub async fn Client::put_bucket_public_access_block(
  self : Client,
  bucket : String,
  block : Bool,
) -> Unit raise @error.OssError {
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("publicAccessBlock", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(
      @utf8.encode(public_access_block_document(block).clamped_view()),
    ),
  )
  discard_body(response)
}

///|
/// `DELETE /?publicAccessBlock`（桶级）：删掉桶级配置，回落到账号级判定。
pub async fn Client::delete_bucket_public_access_block(
  self : Client,
  bucket : String,
) -> Unit raise @error.OssError {
  let response = request(self, "DELETE", bucket, query=[
    ("publicAccessBlock", ""),
  ])
  discard_body(response)
}

///|
/// `GET /?publicAccessBlock`（账号级）：整账号是否被"阻断公共访问"覆盖。
/// 账号级入口走服务级主机（与 [Client::list_buckets] 同一条通道）。
pub async fn Client::get_public_access_block(
  self : Client,
) -> Bool raise @error.OssError {
  let response = request(
    self,
    "GET",
    "",
    query=[("publicAccessBlock", "")],
    service_level=true,
  )
  let body = response_body_text(response.body, response.status)
  public_access_block_of(body)
}

///|
/// `PUT /?publicAccessBlock`（账号级）：开／关整账号的"阻断公共访问"。
pub async fn Client::put_public_access_block(
  self : Client,
  block : Bool,
) -> Unit raise @error.OssError {
  let response = request(
    self,
    "PUT",
    "",
    query=[("publicAccessBlock", "")],
    service_level=true,
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(
      @utf8.encode(public_access_block_document(block).clamped_view()),
    ),
  )
  discard_body(response)
}

///|
/// `DELETE /?publicAccessBlock`（账号级）。
pub async fn Client::delete_public_access_block(
  self : Client,
) -> Unit raise @error.OssError {
  let response = request(
    self,
    "DELETE",
    "",
    query=[("publicAccessBlock", "")],
    service_level=true,
  )
  discard_body(response)
}

///|
fn public_access_block_document(block : Bool) -> String {
  "<PublicAccessBlockConfiguration><BlockPublicAccess>" +
  block.to_string() +
  "</BlockPublicAccess></PublicAccessBlockConfiguration>"
}

///|
fn public_access_block_of(body : String) -> Bool {
  or_empty(xml_first(body, "BlockPublicAccess")) == "true"
}

///|
fn xml_int64(body : String, tag : String) -> Int64 {
  parse_int64(or_empty(xml_first(body, tag)))
}
