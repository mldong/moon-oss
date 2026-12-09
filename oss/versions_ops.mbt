///|
/// B1 补齐批的列举两条（2026-12-09）：ListObjects V1 与 ListObjectVersions。
/// 与 V2 的差别只在查询串与续页符，行解析与 `list_objects` 同一把尺。

///|
/// `GET /`（ListObjects V1）：不带 `list-type`，续页符是 `marker`（上一页最后一个键），
/// 截断时服务端回 `NextMarker`。V2 的 `continuation-token` 是服务端自己发的，
/// 两者不能混用——这里不自动翻页，翻页由调用方拿着 `next_marker` 走。
pub async fn Client::list_objects_v1(
  self : Client,
  bucket : String,
  prefix~ : String = "",
  delimiter~ : String = "",
  max_keys~ : Int32 = 100,
  marker~ : String = "",
) -> ObjectListingV1 raise @error.OssError {
  let query : Array[(String, String)] = [("max-keys", max_keys.to_string())]
  add_param(query, "prefix", prefix)
  add_param(query, "delimiter", delimiter)
  add_param(query, "marker", marker)
  let response = request(self, "GET", bucket, query~)
  let body = response_body_text(response.body, response.status)
  ObjectListingV1::{
    objects: list_contents(body),
    common_prefixes: list_common_prefixes(body),
    is_truncated: or_empty(xml_first(body, "IsTruncated")) == "true",
    next_marker: xml_first(body, "NextMarker"),
    body,
  }
}

///|
/// `GET /?versions`：列对象的所有版本（含删除标记）。`key_marker` 与
/// `version_id_marker` 要成对翻：同一把键可能有多个版本，只给 `key_marker`
/// 会把同键的其余版本跳过。
pub async fn Client::list_object_versions(
  self : Client,
  bucket : String,
  prefix~ : String = "",
  delimiter~ : String = "",
  key_marker~ : String = "",
  version_id_marker~ : String = "",
  max_keys~ : Int32 = 100,
) -> VersionListing raise @error.OssError {
  let query : Array[(String, String)] = [
    ("versions", ""),
    ("max-keys", max_keys.to_string()),
  ]
  add_param(query, "prefix", prefix)
  add_param(query, "delimiter", delimiter)
  add_param(query, "key-marker", key_marker)
  add_param(query, "version-id-marker", version_id_marker)
  let response = request(self, "GET", bucket, query~)
  let body = response_body_text(response.body, response.status)
  let versions : Array[ObjectVersion] = []
  for section in xml_sections(body, "Version") {
    versions.push(version_of(section, is_delete_marker=false))
  }
  // `<DeleteMarker>` 与 `<Version>` 是两条并列的条目流，官方按时间序混排；
  // 我们分两个数组带回，调用方按 `last_modified` 自己合。
  for section in xml_sections(body, "DeleteMarker") {
    versions.push(version_of(section, is_delete_marker=true))
  }
  VersionListing::{
    versions,
    is_truncated: or_empty(xml_first(body, "IsTruncated")) == "true",
    next_key_marker: xml_first(body, "NextKeyMarker"),
    next_version_id_marker: xml_first(body, "NextVersionIdMarker"),
    key_marker: or_empty(xml_first(body, "KeyMarker")),
    version_id_marker: or_empty(xml_first(body, "VersionIdMarker")),
    body,
  }
}

///|
fn version_of(section : String, is_delete_marker~ : Bool) -> ObjectVersion {
  ObjectVersion::{
    key: or_empty(xml_first(section, "Key")),
    version_id: or_empty(xml_first(section, "VersionId")),
    is_latest: or_empty(xml_first(section, "IsLatest")) == "true",
    is_delete_marker,
    last_modified: xml_first(section, "LastModified"),
    etag: xml_first(section, "ETag"),
    size: parse_int64(or_empty(xml_first(section, "Size"))),
    storage_class: xml_first(section, "StorageClass"),
  }
}

///|
/// 列举回包的行解析。V1／V2 的 `<Contents>` 形状相同，抽出来一处维护。
fn list_contents(body : String) -> Array[ObjectInfo] {
  let objects : Array[ObjectInfo] = []
  for section in xml_sections(body, "Contents") {
    objects.push(ObjectInfo::{
      key: or_empty(xml_first(section, "Key")),
      etag: xml_first(section, "ETag"),
      size: parse_int64(or_empty(xml_first(section, "Size"))),
      last_modified: xml_first(section, "LastModified"),
      storage_class: xml_first(section, "StorageClass"),
    })
  }
  objects
}

///|
/// `<CommonPrefixes>` 要切段再取 `<Prefix>`：顶层还有一个回显请求 prefix 的
/// `<Prefix>`，直接 `xml_all` 会把回显那一条当成目录。
fn list_common_prefixes(body : String) -> Array[String] {
  let prefixes : Array[String] = []
  for group in xml_sections(body, "CommonPrefixes") {
    prefixes.push(or_empty(xml_first(group, "Prefix")))
  }
  prefixes
}
