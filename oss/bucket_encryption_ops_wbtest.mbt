///|
test "encryption document carries the algorithm" {
  let document = encryption_document("AES256")
  // 根元素是 OSS 的 ServerSideEncryptionRule（S3 形的两种根真桶都回 400，2026-12-01 实测）
  assert_true(
    document.contains(
      "<ServerSideEncryptionRule><ApplyServerSideEncryptionByDefault>" +
      "<SSEAlgorithm>AES256</SSEAlgorithm>",
    ),
  )
  assert_true(document.find("ServerSideEncryptionConfiguration") is None)
}
