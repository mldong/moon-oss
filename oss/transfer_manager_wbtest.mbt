///|
fn tm_client() -> Client raise @error.OssError {
  let credentials = @auth.Credentials::new("ak", "sk")
  let config = @config.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com", "cn-hangzhou", credentials,
  )
  Client::new(config, @transport.AsyncHttpTransport::new())
}

///|
test "transfer manager seeds empty state and restores a given state" {
  let client = tm_client() catch { _ => abort("client must build") }
  let fresh = TransferManager::new(
    client,
    "b",
    part_size=102400,
    threshold=102400,
  )
  assert_eq(fresh.state().upload_id, "")
  let saved = TransferState::{
    upload_id: "upload-1",
    offset: 204800,
    parts: [(1, "etag-a"), (2, "etag-b")],
  }
  let restored = TransferManager::restore(client, "b", saved)
  assert_eq(restored.state().upload_id, "upload-1")
  assert_eq(restored.state().offset, 204800)
  assert_eq(restored.state().parts.length(), 2)
}

///|
test "transfer manager state and restore copy parts arrays" {
  let client = tm_client() catch { _ => abort("client must build") }
  let source = TransferState::{
    upload_id: "upload-1",
    offset: 102400,
    parts: [(1, "etag-a")],
  }
  let restored = TransferManager::restore(client, "b", source)
  source.parts.push((2, "etag-b"))
  assert_eq(restored.state().parts.length(), 1)
  let snapshot = restored.state()
  snapshot.parts.push((3, "etag-c"))
  assert_eq(restored.state().parts.length(), 1)
  assert_eq(restored.state().parts[0].0, 1)
}
