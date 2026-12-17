///|
/// 一次上传的续传状态。`parts` 里是已完成分片的 (号, ETag)。
pub(all) struct TransferState {
  upload_id : String
  offset : Int32
  parts : Array[(Int32, String)]
}

///|
fn copy_pairs(parts : Array[(Int32, String)]) -> Array[(Int32, String)] {
  let out : Array[(Int32, String)] = []
  for pair in parts {
    out.push(pair)
  }
  out
}

///|
/// 持有策略与状态的传输管理器：超过 `threshold` 自动分片、按 `part_size` 切片、
/// 每片回调 `progress`；失败后会话不 abort，状态留在对象里，下一次 `upload` 自动续传。
/// 单槽位只跟踪一个键：换键时旧续传状态会被丢弃，不把它套到新对象上。
pub struct TransferManager {
  client : Client
  bucket : String
  part_size : Int32
  threshold : Int32
  progress : ((Int32, Int32) -> Unit)?
  slot : Array[TransferState]
}

///|
pub fn TransferManager::new(
  client : Client,
  bucket : String,
  part_size~ : Int32 = 8388608,
  threshold~ : Int32 = 8388608,
  progress~ : ((Int32, Int32) -> Unit)? = None,
) -> TransferManager {
  TransferManager::{
    client,
    bucket,
    part_size,
    threshold,
    progress,
    slot: [{ upload_id: "", offset: 0, parts: [], }],
  }
}

///|
/// 从外部持久化的状态恢复一个管理器。
pub fn TransferManager::restore(
  client : Client,
  bucket : String,
  state : TransferState,
  part_size~ : Int32 = 8388608,
  threshold~ : Int32 = 8388608,
  progress~ : ((Int32, Int32) -> Unit)? = None,
) -> TransferManager {
  let restored = TransferState::{
    upload_id: state.upload_id,
    offset: state.offset,
    parts: copy_pairs(state.parts),
  }
  TransferManager::{
    client,
    bucket,
    part_size,
    threshold,
    progress,
    slot: [restored],
  }
}

///|
pub fn TransferManager::state(self : TransferManager) -> TransferState {
  let current = self.slot[0]
  TransferState::{
    upload_id: current.upload_id,
    offset: current.offset,
    parts: copy_pairs(current.parts),
  }
}

///|
/// manager 只有一个续传槽位（`slot`），并发 `upload` 会共享同一份 `parts` 数组并互相覆盖
/// 会话状态。按 manager 的槽位身份挂包级串行闸，同一 manager 上的 `upload` 排队执行；
/// 不动结构体字段，公开面与生成接口逐字不变。
priv struct TransferGate {
  slot : Array[TransferState]
  mu : @async.Mutex
  mut refs : Int32
  mut key : String
}

///|
priv struct TransferGates {
  rows : Array[TransferGate]
}

///|
let transfer_gates : TransferGates = { rows: [], }

///|
priv struct TransferGateLease {
  gate : TransferGate
  mut acquired : Bool
}

///|
fn TransferManager::lease_gate(self : TransferManager) -> TransferGateLease {
  for row in transfer_gates.rows {
    if physical_equal(row.slot, self.slot) {
      row.refs += 1
      let lease : TransferGateLease = { gate: row, acquired: false, }
      return lease
    }
  }
  let gate : TransferGate = {
    slot: self.slot,
    mu: @async.Mutex(),
    refs: 1,
    key: "",
  }
  transfer_gates.rows.push(gate)
  let lease : TransferGateLease = { gate, acquired: false, }
  lease
}

///|
async fn TransferGateLease::wait(self : TransferGateLease) -> Unit noraise {
  self.gate.mu.acquire()
  self.acquired = true
}

///|
fn TransferGateLease::release(self : TransferGateLease) -> Unit {
  if self.acquired {
    self.gate.mu.release()
  }
  self.gate.refs -= 1
  if self.gate.refs == 0 && self.gate.slot[0].upload_id.is_empty() {
    let rows = transfer_gates.rows
    let mut found = -1
    for i in 0..<rows.length() {
      if physical_equal(rows[i].slot, self.gate.slot) {
        found = i
      }
    }
    if found >= 0 {
      rows.remove(found) |> ignore
    }
  }
}

///|
pub async fn TransferManager::upload(
  self : TransferManager,
  key : String,
  data : Bytes,
) -> ResumeUpload raise @error.OssError {
  require_object_target(self.bucket, key)
  let lease = self.lease_gate()
  defer lease.release()
  lease.wait()
  let gate = lease.gate
  if !gate.key.is_empty() && gate.key != key {
    self.slot[0] = TransferState::{ upload_id: "", offset: 0, parts: [], }
  }
  gate.key = key
  let current = self.slot[0]
  let outcome = self.client.put_bytes_resumable(
    self.bucket,
    key,
    data,
    part_size=self.part_size,
    threshold=self.threshold,
    resume_upload_id=current.upload_id,
    resume_offset=current.offset,
    resume_parts=current.parts,
    progress=self.progress,
  )
  if outcome.error is Some(_) {
    self.slot[0] = TransferState::{
      upload_id: outcome.resume_upload_id,
      offset: outcome.resume_offset,
      parts: copy_pairs(outcome.resume_parts),
    }
  } else {
    self.slot[0] = TransferState::{ upload_id: "", offset: 0, parts: [], }
  }
  outcome
}

///|
/// 分片下载：先 HEAD 取尺寸，超过 `chunk_size` 就按 Range 逐段取回再拼接。
/// 元数据取第一段的回包；`content_length` 用服务端总尺寸。
pub async fn TransferManager::download(
  self : TransferManager,
  key : String,
  chunk_size~ : Int32 = 8388608,
) -> ObjectData raise @error.OssError {
  require_object_target(self.bucket, key)
  if chunk_size <= 0 {
    raise @error.BadParam("chunk_size must be positive")
  }
  let head = self.client.stat_object(self.bucket, key)
  if head.size <= chunk_size.to_int64() || head.size <= 0L {
    let whole = self.client.get_object(self.bucket, key)
    match self.progress {
      Some(report) => {
        let total = if whole.content_length > 0L {
          whole.content_length
        } else {
          head.size
        }
        report(total.to_int(), total.to_int())
      }
      None => ()
    }
    return whole
  }
  let merged : Array[Byte] = []
  let mut first : ObjectData? = None
  let mut start = 0L
  while start < head.size {
    let end = if start + chunk_size.to_int64() < head.size {
      start + chunk_size.to_int64() - 1L
    } else {
      head.size - 1L
    }
    let part = self.client.get_object(
      self.bucket,
      key,
      range="bytes=" + start.to_string() + "-" + end.to_string(),
    )
    if first is None {
      first = Some(part)
    }
    merged.append(part.body.to_array())
    start = end + 1L
    match self.progress {
      Some(report) => report(start.to_int(), head.size.to_int())
      None => ()
    }
  }
  match first {
    None => self.client.get_object(self.bucket, key)
    Some(template) =>
      ObjectData::{
        content_length: head.size,
        content_type: template.content_type,
        metadata: template.metadata,
        content_range: None,
        etag: template.etag,
        body: Bytes::from_array(merged),
      }
  }
}

///|
/// 跨桶搬运：源对象不超过 `threshold` 走单发复制，否则在目标桶建分片任务、
/// 用 `upload_part_copy` 按 `part_size` 复制分片再合并。返回目标对象的 ETag。
pub async fn TransferManager::copy_to(
  self : TransferManager,
  source_key : String,
  dest_bucket : String,
  dest_key : String,
  threshold~ : Int32 = 8388608,
  part_size~ : Int32 = 8388608,
) -> String raise @error.OssError {
  require_object_target(self.bucket, source_key)
  require_object_target(dest_bucket, dest_key)
  if part_size <= 0 || threshold <= 0 {
    raise @error.BadParam("part_size and threshold must be positive")
  }
  let head = self.client.stat_object(self.bucket, source_key)
  if head.size <= threshold.to_int64() {
    let copied = self.client.copy_object(
      self.bucket,
      source_key,
      dest_bucket,
      dest_key,
    )
    match self.progress {
      Some(report) => report(head.size.to_int(), head.size.to_int())
      None => ()
    }
    return copied.etag
  }
  if part_size < 102400 {
    raise @error.BadParam("OSS part_size must be at least 102400 bytes")
  }
  let upload_id = self.client.create_multipart_upload(dest_bucket, dest_key)
  let parts : Array[(Int32, String)] = []
  let mut start = 0L
  let mut number = 1
  while start < head.size {
    let end = if start + part_size.to_int64() < head.size {
      start + part_size.to_int64() - 1L
    } else {
      head.size - 1L
    }
    let outcome : Result[String, @error.OssError] = Ok(
      self.client.upload_part_copy(
        self.bucket,
        source_key,
        dest_bucket,
        dest_key,
        upload_id,
        number,
        copy_source_range="bytes=" + start.to_string() + "-" + end.to_string(),
      ).etag,
    ) catch {
      err => {
        let _ = self.client.abort_multipart_upload(
          dest_bucket, dest_key, upload_id,
        ) catch {
          _ => ()
        }
        Err(err)
      }
    }
    let etag = match outcome {
      Ok(value) => value
      Err(err) => raise err
    }
    parts.push((number, etag))
    number = number + 1
    start = end + 1L
    match self.progress {
      Some(report) => report(start.to_int(), head.size.to_int())
      None => ()
    }
  }
  let completed : Result[String, @error.OssError] = Ok(
    self.client.complete_multipart_upload(
      dest_bucket, dest_key, upload_id, parts,
    ),
  ) catch {
    err => {
      let _ = self.client.abort_multipart_upload(
        dest_bucket, dest_key, upload_id,
      ) catch {
        _ => ()
      }
      Err(err)
    }
  }
  match completed {
    Ok(etag) => etag
    Err(err) => raise err
  }
}
