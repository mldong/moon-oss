///|
/// 进阶族（2026-12-09）：`x-oss-process` 持久化（ProcessObject）与四个只读入口
/// （桶 WORM、MetaQuery 状态、访问点清单、冗余转换清单）。
///
/// 边界按"CI 能不能测"划：需要账号开通、额外 RAM 角色、域名归属校验或按量计费的写侧
/// （InitiateBucketWorm／OpenMetaQuery／CreateAccessPoint／冗余转换建任务）本轮不实现，
/// 只在 PARITY 里记明原因；这里收的都是现有凭据就能真桶验到的读数。

///|
pub(all) struct ProcessResult {
  bucket : String
  object : String
  file_size : Int64
  status : String
  body : String
}

///|
pub(all) struct WormConfig {
  worm_id : String
  state : String
  retention_days : Int32
  creation_date : String?
}

///|
pub(all) struct MetaQueryStatus {
  state : String
  phase : String
  create_time : String?
  update_time : String?
}

///|
pub(all) struct AccessPointInfo {
  name : String
  bucket : String
  status : String
  network_origin : String
}

///|
pub(all) struct RedundancyTask {
  task_id : String
  status : String
  process_percentage : Int32
  estimated_remaining_time : Int64
}
