///|
/// 追加写：`POST /<key>?append&position=N`。对象必须是 appendable 类型；
/// 首次从 `position=0` 起，后续用服务端回的 `next_position`。
pub async fn Client::append_object(
  self : Client,
  bucket : String,
  key : String,
  data : Bytes,
  position~ : Int64 = 0L,
  content_type~ : String = "",
) -> AppendResult raise @error.OssError {
  require_object_target(bucket, key)
  reject_crlf("content_type", content_type)
  if position < 0L {
    raise @error.BadParam("append position must be non-negative")
  }
  let headers : Array[(String, String)] = []
  if !content_type.is_empty() {
    headers.push(("content-type", content_type))
  }
  let response = request(
    self,
    "POST",
    bucket,
    key~,
    query=append_query(position),
    extra_headers=headers,
    body=@transport.RequestBody::Bytes(data),
  )
  discard_body(response)
  AppendResult::{
    next_position: header_int64(response.headers, "x-oss-next-append-position"),
    etag: header_of(response.headers, "etag"),
    body: "",
  }
}

///|
fn append_query(position : Int64) -> Array[(String, String)] {
  [("append", ""), ("position", position.to_string())]
}

///|
fn header_int64(headers : Array[@transport.Header], name : String) -> Int64? {
  match header_of(headers, name) {
    None => None
    Some(value) =>
      if value.is_empty() {
        None
      } else {
        Some(
          @string.parse_int64(value.clamped_view(), radix=10) catch {
            _ => 0L
          },
        )
      }
  }
}
