///|
/// B2 首批（2026-12-09）的桶级读数类型：统计、策略公开态、访问跟踪、
/// 公共访问阻断、归档直读。单开关的能力一律回 `Bool`，免得为一行 XML 造一个结构体。

///|
/// `GET /?stat` 的读数。这里只收官方文档里常用的几档；没读到的计数字段按 0 给，
/// `body` 留原文，写错了字段名时能回查（统计值本身是服务端算的，客户端不做推断）。
pub(all) struct BucketStat {
  storage : Int64
  object_count : Int64
  multipart_upload_count : Int64
  live_channel_count : Int64
  last_modified_time : Int64
  standard_storage : Int64
  infrequent_access_storage : Int64
  archive_storage : Int64
  cold_archive_storage : Int64
  body : String
}

///|
/// `GET /?policyStatus` 的读数：当前桶策略是否允许公开访问。
/// 没有桶策略时服务端回 `NoSuchBucketPolicy`，这条方法照常抛 `Service`。
pub(all) struct PolicyStatus {
  is_public : Bool
  body : String
}
