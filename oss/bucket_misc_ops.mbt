///|
/// B2 第二批（2026-12-09）：HTTPS 配置、存储配额、覆盖写规则、自定义日志字段、
/// 样式、区域清单、复制位置/进度、CNAME 令牌。查询串与 XML 根元素逐条按官方 Go 基线核过。

///|
/// `GET /?httpsConfig`：桶的 TLS 版本与加密套件配置。没配过时服务端回 404
/// `NoSuchHttpsConfig`，这条方法照常抛 `Service`。
pub async fn Client::get_bucket_https_config(
  self : Client,
  bucket : String,
) -> HttpsConfig raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("httpsConfig", "")])
  let body = response_body_text(response.body, response.status)
  // `<Enable>` 在 TLS 与 CipherSuite 两段里各有一份，不切段会把 TLS 的读数当套件开关
  let tls = section_or_empty(body, "TLS")
  let cipher = section_or_empty(body, "CipherSuite")
  HttpsConfig::{
    tls_enabled: or_empty(xml_first(tls, "Enable")) == "true",
    tls_versions: xml_all(tls, "TLSVersion"),
    cipher_enabled: or_empty(xml_first(cipher, "Enable")) == "true",
    strong_cipher_suite: or_empty(xml_first(cipher, "StrongCipherSuite")) ==
    "true",
    custom_cipher_suites: xml_all(cipher, "CustomCipherSuite"),
    tls13_custom_cipher_suites: xml_all(cipher, "TLS13CustomCipherSuite"),
    body,
  }
}

///|
fn section_or_empty(body : String, tag : String) -> String {
  match xml_sections(body, tag) {
    [first, ..] => first
    [] => ""
  }
}

///|
/// `PUT /?httpsConfig`：给桶配 TLS 版本与（可选）加密套件。`tls_versions` 至少要给一档；
/// 只配 TLS 段时 `strong_cipher_suite` 传 `None`，整段省略。
pub async fn Client::put_bucket_https_config(
  self : Client,
  bucket : String,
  tls_versions : Array[String],
  cipher_enabled~ : Bool = true,
  strong_cipher_suite~ : Bool? = None,
  custom_cipher_suites~ : Array[String] = [],
  tls13_custom_cipher_suites~ : Array[String] = [],
) -> Unit raise @error.OssError {
  if tls_versions.length() == 0 {
    raise @error.BadParam("https config needs at least one TLS version")
  }
  let mut tls = "<TLS><Enable>true</Enable>"
  for version in tls_versions {
    tls = tls + "<TLSVersion>" + xml_escape(version) + "</TLSVersion>"
  }
  tls = tls + "</TLS>"
  let mut cipher = ""
  if strong_cipher_suite is Some(_) ||
    custom_cipher_suites.length() > 0 ||
    tls13_custom_cipher_suites.length() > 0 {
    cipher = "<CipherSuite><Enable>" + cipher_enabled.to_string() + "</Enable>"
    match strong_cipher_suite {
      Some(strong) =>
        cipher = cipher +
          "<StrongCipherSuite>" +
          strong.to_string() +
          "</StrongCipherSuite>"
      None => ()
    }
    for suite in custom_cipher_suites {
      cipher = cipher +
        "<CustomCipherSuite>" +
        xml_escape(suite) +
        "</CustomCipherSuite>"
    }
    for suite in tls13_custom_cipher_suites {
      cipher = cipher +
        "<TLS13CustomCipherSuite>" +
        xml_escape(suite) +
        "</TLS13CustomCipherSuite>"
    }
    cipher = cipher + "</CipherSuite>"
  }
  let document = "<HttpsConfiguration>" + tls + cipher + "</HttpsConfiguration>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("httpsConfig", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `GET /?quota`：桶的存储配额与当前用量。
pub async fn Client::get_bucket_storage_quota(
  self : Client,
  bucket : String,
) -> StorageQuota raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("quota", "")])
  let body = response_body_text(response.body, response.status)
  StorageQuota::{
    storage_quota: xml_int64(body, "StorageQuota"),
    mode: or_empty(xml_first(body, "Mode")),
    current_usage: xml_int64(body, "CurrentUsage"),
    body,
  }
}

///|
/// `PUT /?quota`：设配额字节上限与口径（`Standard`／`Archive`）。
pub async fn Client::put_bucket_storage_quota(
  self : Client,
  bucket : String,
  storage_quota : Int64,
  mode~ : String = "Standard",
) -> Unit raise @error.OssError {
  if storage_quota <= 0L {
    raise @error.BadParam("storage quota must be positive")
  }
  let document = "<QuotaConfiguration><StorageQuota>" +
    storage_quota.to_string() +
    "</StorageQuota><Mode>" +
    xml_escape(mode) +
    "</Mode></QuotaConfiguration>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("quota", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `DELETE /?quota`：取消配额限制。
pub async fn Client::delete_bucket_storage_quota(
  self : Client,
  bucket : String,
) -> Unit raise @error.OssError {
  let response = request(self, "DELETE", bucket, query=[("quota", "")])
  discard_body(response)
}

///|
/// `GET /?overwriteConfig`：覆盖写规则表。没配过时 404 `NoSuchBucketOverwriteConfig`。
pub async fn Client::get_bucket_overwrite_config(
  self : Client,
  bucket : String,
) -> OverwriteConfig raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("overwriteConfig", "")])
  let body = response_body_text(response.body, response.status)
  let rules : Array[OverwriteRule] = []
  for section in xml_sections(body, "Rule") {
    let principals : Array[String] = []
    for group in xml_sections(section, "Principals") {
      principals.append(xml_all(group, "Principal"))
    }
    rules.push(OverwriteRule::{
      id: or_empty(xml_first(section, "ID")),
      action: or_empty(xml_first(section, "Action")),
      prefix: or_empty(xml_first(section, "Prefix")),
      suffix: or_empty(xml_first(section, "Suffix")),
      principals,
    })
  }
  OverwriteConfig::{ rules, body, }
}

///|
/// `PUT /?overwriteConfig`：整表替换覆盖写规则。动作只收 `forbid`（禁覆写）与
/// `allow`（放行），其余值本地拒——官方枚举就这两档。
pub async fn Client::put_bucket_overwrite_config(
  self : Client,
  bucket : String,
  rules : Array[OverwriteRule],
) -> Unit raise @error.OssError {
  if rules.length() == 0 {
    raise @error.BadParam("overwrite config needs at least one rule")
  }
  let mut document = "<OverwriteConfiguration>"
  let mut index = 0
  for rule in rules {
    let action = rule.action.to_lower()
    if action != "forbid" && action != "allow" {
      raise @error.BadParam(
        "overwrite rule action must be forbid or allow, got: " + rule.action,
      )
    }
    index = index + 1
    let id = if rule.id.is_empty() {
      "rule-" + index.to_string()
    } else {
      rule.id
    }
    document = document +
      "<Rule><ID>" +
      xml_escape(id) +
      "</ID><Action>" +
      action +
      "</Action>"
    if !rule.prefix.is_empty() {
      document = document + "<Prefix>" + xml_escape(rule.prefix) + "</Prefix>"
    }
    if !rule.suffix.is_empty() {
      document = document + "<Suffix>" + xml_escape(rule.suffix) + "</Suffix>"
    }
    if rule.principals.length() > 0 {
      document = document + "<Principals>"
      for principal in rule.principals {
        document = document +
          "<Principal>" +
          xml_escape(principal) +
          "</Principal>"
      }
      document = document + "</Principals>"
    }
    document = document + "</Rule>"
  }
  document = document + "</OverwriteConfiguration>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("overwriteConfig", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `DELETE /?overwriteConfig`：清空覆盖写规则。
pub async fn Client::delete_bucket_overwrite_config(
  self : Client,
  bucket : String,
) -> Unit raise @error.OssError {
  let response = request(self, "DELETE", bucket, query=[("overwriteConfig", "")])
  discard_body(response)
}

///|
/// `GET /?userDefinedLogFieldsConfig`：自定义日志字段（header 与 query 参数各最多 6 条）。
pub async fn Client::get_user_defined_log_fields_config(
  self : Client,
  bucket : String,
) -> UserDefinedLogFields raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("userDefinedLogFieldsConfig", ""),
  ])
  let body = response_body_text(response.body, response.status)
  UserDefinedLogFields::{
    headers: xml_all(body, "header"),
    parameters: xml_all(body, "parameter"),
    body,
  }
}

///|
/// `PUT /?userDefinedLogFieldsConfig`：整表替换自定义日志字段。官方上限是每侧 6 条，
/// 超了本地就拒（服务端也会拒，但早拒少一次往返）。
pub async fn Client::put_user_defined_log_fields_config(
  self : Client,
  bucket : String,
  headers : Array[String],
  parameters : Array[String],
) -> Unit raise @error.OssError {
  if headers.length() > 6 || parameters.length() > 6 {
    raise @error.BadParam(
      "user-defined log fields allow at most 6 entries each",
    )
  }
  let mut document = "<UserDefinedLogFieldsConfiguration><HeaderSet>"
  for name in headers {
    document = document + "<header>" + xml_escape(name) + "</header>"
  }
  document = document + "</HeaderSet><ParamSet>"
  for name in parameters {
    document = document + "<parameter>" + xml_escape(name) + "</parameter>"
  }
  document = document + "</ParamSet></UserDefinedLogFieldsConfiguration>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("userDefinedLogFieldsConfig", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `DELETE /?userDefinedLogFieldsConfig`：清空自定义日志字段。
pub async fn Client::delete_user_defined_log_fields_config(
  self : Client,
  bucket : String,
) -> Unit raise @error.OssError {
  let response = request(self, "DELETE", bucket, query=[
    ("userDefinedLogFieldsConfig", ""),
  ])
  discard_body(response)
}

///|
/// `PUT /?rtc`：为一条复制规则开／关 RTC（秒级复制）。`rule_id` 必填——
/// 官方这条是按规则配的，没有全局开关。
pub async fn Client::put_bucket_rtc(
  self : Client,
  bucket : String,
  rule_id : String,
  enabled : Bool,
) -> Unit raise @error.OssError {
  if rule_id.is_empty() {
    raise @error.BadParam("put_bucket_rtc needs a rule id")
  }
  let document = "<ReplicationRule><RTC><Status>" +
    (if enabled { "enabled" } else { "disabled" }) +
    "</Status></RTC><ID>" +
    xml_escape(rule_id) +
    "</ID></ReplicationRule>"
  let response = request(
    self,
    "PUT",
    bucket,
    query=[("rtc", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `PUT /?style&styleName=<name>[&category=<cat>]`：建或改一条图片样式。
pub async fn Client::put_style(
  self : Client,
  bucket : String,
  name : String,
  content : String,
  category~ : String = "",
) -> Unit raise @error.OssError {
  if name.is_empty() {
    raise @error.BadParam("put_style needs a style name")
  }
  if content.is_empty() {
    raise @error.BadParam("put_style needs style content")
  }
  let query : Array[(String, String)] = [("style", ""), ("styleName", name)]
  add_param(query, "category", category)
  let document = "<Style><Content>" + xml_escape(content) + "</Content></Style>"
  let response = request(
    self,
    "PUT",
    bucket,
    query~,
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// `GET /?style&styleName=<name>`：读一条样式的正文。
pub async fn Client::get_style(
  self : Client,
  bucket : String,
  name : String,
) -> String raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("style", ""),
    ("styleName", name),
  ])
  let body = response_body_text(response.body, response.status)
  or_empty(xml_first(body, "Content"))
}

///|
/// `GET /?style`：列全部样式。
pub async fn Client::list_style(
  self : Client,
  bucket : String,
) -> Array[StyleInfo] raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("style", "")])
  let body = response_body_text(response.body, response.status)
  let styles : Array[StyleInfo] = []
  for section in xml_sections(body, "Style") {
    styles.push(StyleInfo::{
      name: or_empty(xml_first(section, "Name")),
      category: or_empty(xml_first(section, "Category")),
      content: or_empty(xml_first(section, "Content")),
      create_time: xml_first(section, "CreateTime"),
      last_modify_time: xml_first(section, "LastModifyTime"),
    })
  }
  styles
}

///|
/// `DELETE /?style&styleName=<name>`：删一条样式。
pub async fn Client::delete_style(
  self : Client,
  bucket : String,
  name : String,
) -> Unit raise @error.OssError {
  let response = request(self, "DELETE", bucket, query=[
    ("style", ""),
    ("styleName", name),
  ])
  discard_body(response)
}

///|
/// `GET /?regions`（服务级）：列当前账号可见的地域与端点。
pub async fn Client::describe_regions(
  self : Client,
) -> Array[RegionInfo] raise @error.OssError {
  let response = request(
    self,
    "GET",
    "",
    query=[("regions", "")],
    service_level=true,
  )
  let body = response_body_text(response.body, response.status)
  let regions : Array[RegionInfo] = []
  for section in xml_sections(body, "RegionInfo") {
    regions.push(RegionInfo::{
      region: or_empty(xml_first(section, "Region")),
      internet_endpoint: xml_first(section, "InternetEndpoint"),
      internal_endpoint: xml_first(section, "InternalEndpoint"),
      accelerate_endpoint: xml_first(section, "AccelerateEndpoint"),
    })
  }
  regions
}

///|
/// `GET /?replicationLocation`：该桶可选的复制目标地域。
pub async fn Client::get_bucket_replication_location(
  self : Client,
  bucket : String,
) -> Array[String] raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("replicationLocation", ""),
  ])
  let body = response_body_text(response.body, response.status)
  xml_all(body, "Location")
}

///|
/// `GET /?replicationProgress`：各复制规则的进度。没配复制时 404
/// `NoSuchReplicationConfiguration`。
pub async fn Client::get_bucket_replication_progress(
  self : Client,
  bucket : String,
) -> ReplicationProgress raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("replicationProgress", ""),
  ])
  let body = response_body_text(response.body, response.status)
  let rules : Array[ReplicationRuleProgress] = []
  for section in xml_sections(body, "Rule") {
    rules.push(ReplicationRuleProgress::{
      id: or_empty(xml_first(section, "ID")),
      status: or_empty(xml_first(section, "Status")),
      prefix: or_empty(xml_first(section, "Prefix")),
    })
  }
  ReplicationProgress::{ rules, body, }
}

///|
/// `POST /?cname&comp=token`：为要绑到该桶的域名建 CNAME 令牌。域名得先在账号下
/// 验证过归属，否则服务端回 `CnameVerificationFail`。
pub async fn Client::create_cname_token(
  self : Client,
  bucket : String,
  cname : String,
) -> CnameToken raise @error.OssError {
  if cname.is_empty() {
    raise @error.BadParam("create_cname_token needs a cname")
  }
  let document = "<BucketCnameConfiguration><Cname>" +
    xml_escape(cname) +
    "</Cname></BucketCnameConfiguration>"
  let response = request(
    self,
    "POST",
    bucket,
    query=[("cname", ""), ("comp", "token")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  cname_token_of(response_body_text(response.body, response.status))
}

///|
/// `GET /?cname&comp=token&cname=<domain>`：读已有令牌。
pub async fn Client::get_cname_token(
  self : Client,
  bucket : String,
  cname : String,
) -> CnameToken raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("cname", ""),
    ("comp", "token"),
    ("cname", cname),
  ])
  cname_token_of(response_body_text(response.body, response.status))
}

///|
fn cname_token_of(body : String) -> CnameToken {
  CnameToken::{
    bucket: or_empty(xml_first(body, "Bucket")),
    cname: or_empty(xml_first(body, "Cname")),
    token: or_empty(xml_first(body, "Token")),
    expire_time: xml_first(body, "ExpireTime"),
    body,
  }
}
