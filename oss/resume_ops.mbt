///|
/// 可续传上传的最小形态：**不 abort 失败会话**，而是把 `upload_id`、已传偏移与
/// 已完成分片交回调用方持久化；下次把 `resume_upload_id~`、`resume_offset~`、
/// `resume_parts~` 原样传回就从缺口继续。`state` 字段给出一段可打日志的快照
/// （`<uploadId>|<offset>|<n>:<etag>,...`）。
pub(all) struct ResumeUpload {
  etag : String?
  state : String
  error : String?
  resume_upload_id : String
  resume_offset : Int32
  resume_parts : Array[(Int32, String)]
}

///|
pub fn resume_state_text(
  upload_id : String,
  offset : Int32,
  parts : Array[(Int32, String)],
) -> String {
  let encoded : Array[String] = []
  for part in parts {
    encoded.push(part.0.to_string() + ":" + part.1)
  }
  upload_id + "|" + offset.to_string() + "|" + encoded.join(",")
}

///|
/// 一条式可续传上传。成功时 `state` 为空串；失败时返回已完成分片的 `state`
/// 与错误文案，且**不 abort** 会话，调用方可用同一状态再调一次。
pub async fn Client::put_bytes_resumable(
  self : Client,
  bucket : String,
  key : String,
  data : Bytes,
  part_size~ : Int32 = 8388608,
  threshold~ : Int32 = 8388608,
  content_type~ : String = "",
  resume_upload_id~ : String = "",
  resume_offset~ : Int32 = 0,
  resume_parts~ : Array[(Int32, String)] = [],
  compute_md5~ : Bool = false,
  progress~ : ((Int32, Int32) -> Unit)? = None,
) -> ResumeUpload raise @error.OssError {
  require_object_target(bucket, key)
  reject_crlf("content_type", content_type)
  if part_size <= 0 || threshold <= 0 {
    raise @error.BadParam("part_size and threshold must be positive")
  }
  if resume_upload_id.is_empty() &&
    (resume_offset != 0 || !resume_parts.is_empty()) {
    raise @error.BadParam(
      "resume_offset and resume_parts require resume_upload_id",
    )
  }
  if resume_upload_id.is_empty() && data.length() <= threshold {
    let put = self.put_object(bucket, key, data, content_type~)
    return ResumeUpload::{
      etag: Some(put.etag),
      state: "",
      error: None,
      resume_upload_id: "",
      resume_offset: 0,
      resume_parts: [],
    }
  }
  if part_size < 102400 {
    raise @error.BadParam("OSS part_size must be at least 102400 bytes")
  }
  if !resume_upload_id.is_empty() {
    if resume_offset < 0 || resume_offset > data.length() {
      raise @error.BadParam("resume_offset is outside the data length")
    }
    for i in 0..<resume_parts.length() {
      if resume_parts[i].0 != i + 1 {
        raise @error.BadParam(
          "resume_parts must be numbered consecutively from 1",
        )
      }
    }
    if resume_parts.is_empty() {
      if resume_offset != 0 {
        raise @error.BadParam("resume_offset provided without resume_parts")
      }
    } else {
      let done = resume_parts.length().to_int64() * part_size.to_int64()
      let total = data.length().to_int64()
      let expected = if done >= total { total } else { done }
      if resume_offset.to_int64() != expected {
        raise @error.BadParam(
          "resume_offset does not match resume_parts for part_size",
        )
      }
    }
  }
  let mut upload_id = resume_upload_id
  let mut offset = resume_offset
  // 复制一份再追加：直接改调用方传入的数组会让并发的两次调用共享同一份分片清单，
  // 也会把调用方持有的状态对象悄悄改掉。
  let parts : Array[(Int32, String)] = []
  for pair in resume_parts {
    parts.push(pair)
  }
  if upload_id.is_empty() {
    upload_id = self.create_multipart_upload(bucket, key, content_type~)
  }
  while offset < data.length() {
    let end = if offset + part_size < data.length() {
      offset + part_size
    } else {
      data.length()
    }
    let number = parts.length() + 1
    let etag = self.upload_part(
      bucket,
      key,
      upload_id,
      number,
      data[offset:end].to_owned(),
      compute_md5~,
    ) catch {
      err =>
        return ResumeUpload::{
          etag: None,
          state: resume_state_text(upload_id, offset, parts),
          error: Some(err.text()),
          resume_upload_id: upload_id,
          resume_offset: offset,
          resume_parts: parts,
        }
    }
    parts.push((number, etag))
    offset = end
    match progress {
      Some(report) => report(offset, data.length())
      None => ()
    }
  }
  let etag = self.complete_multipart_upload(bucket, key, upload_id, parts) catch {
    err =>
      return ResumeUpload::{
        etag: None,
        state: resume_state_text(upload_id, offset, parts),
        error: Some(err.text()),
        resume_upload_id: upload_id,
        resume_offset: offset,
        resume_parts: parts,
      }
  }
  ResumeUpload::{
    etag: Some(etag),
    state: "",
    error: None,
    resume_upload_id: "",
    resume_offset: 0,
    resume_parts: [],
  }
}
