///|
/// B2 第二批（2026-12-09）的读数类型：HTTPS 配置、存储配额、覆盖写规则、
/// 自定义日志字段、样式、区域清单、复制位置/进度、CNAME 令牌。

///|
pub(all) struct HttpsConfig {
  tls_enabled : Bool
  tls_versions : Array[String]
  cipher_enabled : Bool
  strong_cipher_suite : Bool
  custom_cipher_suites : Array[String]
  tls13_custom_cipher_suites : Array[String]
  body : String
}

///|
/// `GET /?quota` 的读数。`mode` 是 `Standard`／`Archive` 一类的配额口径原文；
/// 账号没开配额能力时这条请求回 403 `BucketStorageQuotaDisabled`。
pub(all) struct StorageQuota {
  storage_quota : Int64
  mode : String
  current_usage : Int64
  body : String
}

///|
/// 覆盖写规则：`principals` 为空表示"所有用户"，否则按 `Principal` 逐条列。
pub(all) struct OverwriteRule {
  id : String
  action : String
  prefix : String
  suffix : String
  principals : Array[String]
}

///|
pub(all) struct OverwriteConfig {
  rules : Array[OverwriteRule]
  body : String
}

///|
/// 自定义日志字段：`headers` 与 `parameters` 都是上限 6 条的字符串表。
pub(all) struct UserDefinedLogFields {
  headers : Array[String]
  parameters : Array[String]
  body : String
}

///|
pub(all) struct StyleInfo {
  name : String
  category : String
  content : String
  create_time : String?
  last_modify_time : String?
}

///|
pub(all) struct RegionInfo {
  region : String
  internet_endpoint : String?
  internal_endpoint : String?
  accelerate_endpoint : String?
}

///|
pub(all) struct ReplicationRuleProgress {
  id : String
  status : String
  prefix : String
}

///|
pub(all) struct ReplicationProgress {
  rules : Array[ReplicationRuleProgress]
  body : String
}

///|
/// `?cname&comp=token` 的回执：令牌串与过期时间。建令牌要求域名已在账号下验证过，
/// 没验证时服务端回 `CnameVerificationFail`。
pub(all) struct CnameToken {
  bucket : String
  cname : String
  token : String
  expire_time : String?
  body : String
}
