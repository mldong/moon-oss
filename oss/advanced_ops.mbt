///|
/// `POST /<key>`：处理并把结果落盘（`sys/saveas` 系列）。与 `get_object(process~)`
/// 的差别是这条**写**：源对象不动，处理结果按 `saveas` 里的目标桶/键新建一个对象。
/// 官方把处理串放在**请求体**（`x-oss-process=<串>`，表单编码）而不是查询串——
/// 拿查询串发会被服务端回 `400 no x-oss-process parameter found`。
pub async fn Client::process_object(
  self : Client,
  bucket : String,
  key : String,
  process : String,
) -> ProcessResult raise @error.OssError {
  require_object_target(bucket, key)
  if process.is_empty() {
    raise @error.BadParam("process_object needs a process expression")
  }
  let payload = "x-oss-process=" + process
  let response = request(
    self,
    "POST",
    bucket,
    key~,
    extra_headers=[("content-type", "application/x-www-form-urlencoded")],
    body=@transport.RequestBody::Bytes(@utf8.encode(payload.clamped_view())),
  )
  let body = response_body_text(response.body, response.status)
  ProcessResult::{
    bucket: json_text(body, "bucket"),
    object: json_text(body, "object"),
    file_size: json_int64(body, "fileSize"),
    status: json_text(body, "status"),
    body,
  }
}

///|
/// `GET /?worm`：桶的合规保留策略。没建锁时服务端回 404 `NoSuchWORMConfiguration`，
/// 这里读成 `None`（"没配"与"读失败"分开，别把 403 也吞成 None）。
pub async fn Client::get_bucket_worm(
  self : Client,
  bucket : String,
) -> WormConfig? raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("worm", "")]) catch {
    @error.OssError::Service(d) =>
      if d.code == "NoSuchWORMConfiguration" {
        return None
      } else {
        raise @error.Service(d)
      }
    err => raise err
  }
  let body = response_body_text(response.body, response.status)
  Some(WormConfig::{
    worm_id: or_empty(xml_first(body, "WormId")),
    state: or_empty(xml_first(body, "State")),
    retention_days: parse_int64(
      or_empty(xml_first(body, "RetentionPeriodInDays")),
    ).to_int(),
    creation_date: xml_first(body, "CreationDate"),
  })
}

///|
/// `GET /?metaQuery`：元数据索引库状态。没开时 404 `MetaQueryNotExist` → `None`。
pub async fn Client::get_meta_query_status(
  self : Client,
  bucket : String,
) -> MetaQueryStatus? raise @error.OssError {
  let response = request(self, "GET", bucket, query=[("metaQuery", "")]) catch {
    @error.OssError::Service(d) =>
      if d.code == "MetaQueryNotExist" {
        return None
      } else {
        raise @error.Service(d)
      }
    err => raise err
  }
  let body = response_body_text(response.body, response.status)
  Some(MetaQueryStatus::{
    state: or_empty(xml_first(body, "State")),
    phase: or_empty(xml_first(body, "Phase")),
    create_time: xml_first(body, "CreateTime"),
    update_time: xml_first(body, "UpdateTime"),
  })
}

///|
/// `GET /?accessPoint`（服务级）：列账号下的访问点。没建过就是空数组。
pub async fn Client::list_access_points(
  self : Client,
) -> Array[AccessPointInfo] raise @error.OssError {
  let response = request(
    self,
    "GET",
    "",
    query=[("accessPoint", "")],
    service_level=true,
  )
  let body = response_body_text(response.body, response.status)
  let points : Array[AccessPointInfo] = []
  for section in xml_sections(body, "AccessPoint") {
    points.push(AccessPointInfo::{
      name: or_empty(xml_first(section, "AccessPointName")),
      bucket: or_empty(xml_first(section, "Bucket")),
      status: or_empty(xml_first(section, "Status")),
      network_origin: or_empty(xml_first(section, "NetworkOrigin")),
    })
  }
  points
}

///|
/// `GET /?redundancyTransition`：该桶的冗余类型转换任务。没有任务就是空数组。
pub async fn Client::list_bucket_data_redundancy_transition(
  self : Client,
  bucket : String,
) -> Array[RedundancyTask] raise @error.OssError {
  let response = request(self, "GET", bucket, query=[
    ("redundancyTransition", ""),
  ])
  let body = response_body_text(response.body, response.status)
  let tasks : Array[RedundancyTask] = []
  for section in xml_sections(body, "BucketDataRedundancyTransition") {
    tasks.push(RedundancyTask::{
      task_id: or_empty(xml_first(section, "TaskId")),
      status: or_empty(xml_first(section, "Status")),
      process_percentage: parse_int64(
        or_empty(xml_first(section, "ProcessPercentage")),
      ).to_int(),
      estimated_remaining_time: parse_int64(
        or_empty(xml_first(section, "EstimatedRemainingTime")),
      ),
    })
  }
  tasks
}

///|
/// 从扁平 JSON 里取一个字符串字段。ProcessObject 的回执只有四个短字段，
/// 为此引一个 JSON 解析器不划算；读不到给空串（与 XML 那族的 `or_empty` 同一口径）。
fn json_text(body : String, name : String) -> String {
  let needle = "\"" + name + "\":"
  match body.find(needle) {
    None => ""
    Some(at) => {
      let rest = body[at + needle.length():body.length()].to_owned()
      let trimmed = rest.trim_start()
      if trimmed.has_prefix("\"") {
        match trimmed[1:trimmed.length()].find("\"") {
          Some(end) => trimmed[1:end + 1].to_owned()
          None => ""
        }
      } else {
        ""
      }
    }
  }
}

///|
/// 取一个数字字段（回执里 fileSize 是裸数字，没有引号）。
fn json_int64(body : String, name : String) -> Int64 {
  let needle = "\"" + name + "\":"
  match body.find(needle) {
    None => 0L
    Some(at) => {
      let rest = body[at + needle.length():body.length()]
        .to_owned()
        .trim_start()
      let mut digits = ""
      for c in rest.to_array() {
        if c >= '0' && c <= '9' {
          digits = digits + c.to_string()
        } else {
          break
        }
      }
      if digits.is_empty() {
        0L
      } else {
        parse_int64(digits)
      }
    }
  }
}
