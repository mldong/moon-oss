///|
/// 桶复制：`GET /?replication`、`POST /?comp=add&replication`、`POST /?comp=delete&replication`
/// （官方 Go V2 `api_op_bucket_replication.go:232-452`，2026-10-22 现读）。
/// 本版覆盖规则 ID／前缀／状态／目标桶与地域／传输类型／历史对象复制；
/// RTC、KMS、进度与源端选择条件不在这一版。
pub(all) struct ReplicationRule {
  id : String
  prefix : String
  status : String
  destination_bucket : String
  destination_location : String
  transfer_type : String
  historical_object_replication : String
}

///|
pub(all) struct ReplicationConfig {
  rules : Array[ReplicationRule]
}

///|
pub fn ReplicationRule::new(
  id : String,
  destination_bucket : String,
  status~ : String = "Enabled",
  prefix~ : String = "",
) -> ReplicationRule {
  ReplicationRule::{
    id,
    prefix,
    status,
    destination_bucket,
    destination_location: "",
    transfer_type: "",
    historical_object_replication: "Disabled",
  }
}

///|
pub async fn Client::put_bucket_replication(
  self : Client,
  bucket : String,
  config : ReplicationConfig,
) -> Unit raise @error.OssError {
  if config.rules.is_empty() {
    raise @error.BadParam("put_bucket_replication needs at least one rule")
  }
  for rule in config.rules {
    if rule.destination_bucket.is_empty() {
      raise @error.BadParam(
        "replication rule without a destination bucket: " + rule.id,
      )
    }
    let status = rule.status.to_lower()
    if status != "enabled" && status != "disabled" {
      raise @error.BadParam(
        "replication rule status must be Enabled or Disabled, got " +
        rule.status,
      )
    }
  }
  let document = replication_document(config)
  let response = request(
    self,
    "POST",
    bucket,
    query=[("comp", "add"), ("replication", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(@utf8.encode(document.clamped_view())),
  )
  discard_body(response)
}

///|
/// 未配置时 OSS 回 404；这一档落成 `None`。
pub async fn Client::get_bucket_replication(
  self : Client,
  bucket : String,
) -> ReplicationConfig? raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("replication", "")]) catch {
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
  Some(parse_replication(body))
}

///|

///|
/// 删除复制规则：官方 DeleteBucketReplication 的 body 根元素是 `ReplicationRules`
/// （子节点直接是 `<ID>`；官方文档 2026-12-01 现读）——用 ReplicationConfiguration
/// 当根或空 body 都会被服务端回 400 MalformedXML（真桶实测）。删除是异步的：规则
/// 先进 closing 状态，清理完才真删；closing 期间重复删除回 204 NoContent，幂等。
fn replication_delete_document(rule_ids : Array[String]) -> String {
  let mut document = "<ReplicationRules>"
  for id in rule_ids {
    document = document + "<ID>" + xml_escape(id) + "</ID>"
  }
  document + "</ReplicationRules>"
}

///|
pub async fn Client::delete_bucket_replication(
  self : Client,
  bucket : String,
  rule_ids : Array[String],
) -> Unit raise @error.OssError {
  if rule_ids.is_empty() {
    raise @error.BadParam(
      "delete_bucket_replication needs at least one rule id",
    )
  }
  let response = request(
    self,
    "POST",
    bucket,
    query=[("comp", "delete"), ("replication", "")],
    extra_headers=[("content-type", "application/xml")],
    body=@transport.RequestBody::Bytes(
      @utf8.encode(replication_delete_document(rule_ids).clamped_view()),
    ),
  )
  discard_body(response)
}

///|
fn replication_document(config : ReplicationConfig) -> String {
  // 官方规则 XML 用 `PrefixSet` 包裹前缀，`Status` / `HistoricalObjectReplication`
  // 的官方枚举是小写 enabled / disabled（2026-12-01 真桶实测：裸 `<Prefix>` +
  // 大写状态回 400 MalformedXML）。
  let mut out = "<ReplicationConfiguration>"
  for rule in config.rules {
    out = out + "<Rule><ID>" + xml_escape(rule.id) + "</ID>"
    out = out +
      "<PrefixSet><Prefix>" +
      xml_escape(rule.prefix) +
      "</Prefix></PrefixSet>"
    out = out + "<Status>" + xml_escape(rule.status.to_lower()) + "</Status>"
    out = out +
      "<Destination><Bucket>" +
      xml_escape(rule.destination_bucket) +
      "</Bucket>"
    if !rule.destination_location.is_empty() {
      out = out +
        "<Location>" +
        xml_escape(rule.destination_location) +
        "</Location>"
    }
    if !rule.transfer_type.is_empty() {
      out = out +
        "<TransferType>" +
        xml_escape(rule.transfer_type) +
        "</TransferType>"
    }
    out = out + "</Destination>"
    if !rule.historical_object_replication.is_empty() {
      out = out +
        "<HistoricalObjectReplication>" +
        xml_escape(rule.historical_object_replication.to_lower()) +
        "</HistoricalObjectReplication>"
    }
    out = out + "</Rule>"
  }
  out + "</ReplicationConfiguration>"
}

///|
fn parse_replication(body : String) -> ReplicationConfig {
  let rules : Array[ReplicationRule] = []
  for section in xml_sections(body, "Rule") {
    let destination = match xml_section_of(section, "Destination") {
      Some(text) => text
      None => ""
    }
    rules.push(ReplicationRule::{
      id: xml_first(section, "ID").unwrap_or(""),
      prefix: xml_first(section, "Prefix").unwrap_or(""),
      status: xml_first(section, "Status").unwrap_or(""),
      destination_bucket: xml_first(destination, "Bucket").unwrap_or(""),
      destination_location: xml_first(destination, "Location").unwrap_or(""),
      transfer_type: xml_first(destination, "TransferType").unwrap_or(""),
      historical_object_replication: xml_first(
        section, "HistoricalObjectReplication",
      ).unwrap_or(""),
    })
  }
  ReplicationConfig::{ rules, }
}
