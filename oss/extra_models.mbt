///|
/// B1 补齐批（2026-12-09）新增的读数类型：对象元数据、追加写封存、CORS 预检、
/// 版本列举、V1 列举回执与 Select Meta 帧。放在单独文件里，免得 `models.mbt`
/// 继续变长；本包是扁平命名空间，位置不影响可见性。

///|
/// `HEAD /<key>?objectMeta` 的读数。与 `stat_object`（`HEAD /<key>`）的差别是官方
/// 这一条专门回 ETag／大小／可访问时间／版本号／CRC64／转储时间，不回用户元数据；
/// 这里两边的头都收，读到什么给什么，读不到就是 `None`。
pub(all) struct ObjectMeta {
  content_length : Int64
  etag : String?
  last_modified : String?
  last_access_time : String?
  version_id : String?
  hash_crc64 : String?
  transition_time : String?
  object_type : String?
  storage_class : String?
  metadata : Array[(String, String)]
}

///|
/// `POST /<key>?seal` 的回执。`sealed_time` 是**首次**封存的时间，重复调用不变；
/// 服务端没回这个头（老桶）时为 `None`。
pub(all) struct SealResult {
  sealed_time : String?
}

///|
/// `OPTIONS /<key>` 的跨域预检读数。被桶的 CORS 规则拒时服务端回 4xx，
/// 这条方法会抛 `Service`——所以"允许与否"看的是能不能拿到 `allow_origin`。
pub(all) struct CorsPreflight {
  allow_origin : String?
  allow_methods : String?
  allow_headers : String?
  expose_headers : String?
  max_age : Int64?
}

///|
/// 一个版本条目。`is_delete_marker` 为真时这条来自 `<DeleteMarker>`，
/// `etag`／`size` 按官方语义缺省为空／0（删除标记没有内容）。
pub(all) struct ObjectVersion {
  key : String
  version_id : String
  is_latest : Bool
  is_delete_marker : Bool
  last_modified : String?
  etag : String?
  size : Int64
  storage_class : String?
}

///|
/// `GET /?versions` 一页的读数。`body` 留原文，形状对不上时能回查。
pub(all) struct VersionListing {
  versions : Array[ObjectVersion]
  is_truncated : Bool
  next_key_marker : String?
  next_version_id_marker : String?
  key_marker : String
  version_id_marker : String
  body : String
}

///|
/// `GET /`（ListObjects V1）一页的读数。V1 的续页符是"上一页最后一个键"，
/// 服务端在截断时回 `NextMarker`；没回就由调用方拿最后一个 `key` 当 marker。
pub(all) struct ObjectListingV1 {
  objects : Array[ObjectInfo]
  common_prefixes : Array[String]
  is_truncated : Bool
  next_marker : String?
  body : String
}

///|
/// `x-oss-process=csv/meta|json/meta` 的 Meta 帧读数（帧型 8388614／8388615）。
/// `status` 为 2xx 表示索引建好；`error_message` 是服务端给的原文，非空即失败原因。
/// `body` 留整条 event-stream，帧解不动时能回查。
pub(all) struct SelectMeta {
  total_scanned : Int64
  status : Int32
  splits_count : Int32
  rows_count : Int64
  columns_count : Int32
  error_message : String
  body : Bytes
}
