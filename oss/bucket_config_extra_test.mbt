///|
/// B2 首批的离线档（2026-12-09）：统计、策略公开态、访问跟踪、归档直读、公共访问阻断
/// （桶级与账号级）。桩传输与 `extra_ops_test.mbt` 共用，真请求形状在真桶腿里对。

///|
async test "get_bucket_stat 走 ?stat 并按字段取数" {
  let xml =
    #|<BucketStat><Storage>4096</Storage><ObjectCount>3</ObjectCount>
    #|<MultipartUploadCount>1</MultipartUploadCount><LiveChannelCount>0</LiveChannelCount>
    #|<LastModifiedTime>1765000000</LastModifiedTime><StandardStorage>1024</StandardStorage>
    #|<InfrequentAccessStorage>2048</InfrequentAccessStorage><ArchiveStorage>1024</ArchiveStorage>
    #|<ColdArchiveStorage>0</ColdArchiveStorage></BucketStat>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let stat = client.get_bucket_stat("demo")
  assert_eq(stat.storage, 4096L)
  assert_eq(stat.object_count, 3L)
  assert_eq(stat.multipart_upload_count, 1L)
  assert_eq(stat.last_modified_time, 1765000000L)
  assert_eq(stat.infrequent_access_storage, 2048L)
  assert_true(stub.urls[0].contains("stat"))
}

///|
async test "get_bucket_policy_status 读 IsPublic" {
  let (client, stub) = extra_stub_client(
    data=@utf8.encode("<PolicyStatus><IsPublic>true</IsPublic></PolicyStatus>"),
  )
  let status = client.get_bucket_policy_status("demo")
  assert_true(status.is_public)
  assert_true(stub.urls[0].contains("policyStatus"))
}

///|
async test "访问跟踪读写：历史值原样回，写时大小写归一" {
  let (client, stub) = extra_stub_client(
    data=@utf8.encode(
      "<AccessMonitorConfiguration><Status>Enabled</Status></AccessMonitorConfiguration>",
    ),
  )
  let status = client.get_bucket_access_monitor("demo")
  assert_eq(status, "Enabled")
  assert_true(stub.urls[0].contains("accessmonitor"))
  client.put_bucket_access_monitor("demo", "disabled")
  assert_eq(stub.verbs[1], "PUT")
  assert_true(stub.bodies[1].contains("<Status>Disabled</Status>"))
  let mut rejected = false
  client.put_bucket_access_monitor("demo", "paused") catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "归档直读写读：开关进 XML" {
  let (client, stub) = extra_stub_client(
    data=@utf8.encode(
      "<ArchiveDirectReadConfiguration><Enabled>true</Enabled></ArchiveDirectReadConfiguration>",
    ),
  )
  assert_true(client.get_bucket_archive_direct_read("demo"))
  client.put_bucket_archive_direct_read("demo", false)
  assert_eq(stub.verbs[1], "PUT")
  assert_true(stub.bodies[1].contains("<Enabled>false</Enabled>"))
}

///|
async test "桶级公共访问阻断：读、写、删三条" {
  let (client, stub) = extra_stub_client(
    data=@utf8.encode(
      "<PublicAccessBlockConfiguration><BlockPublicAccess>true</BlockPublicAccess></PublicAccessBlockConfiguration>",
    ),
  )
  assert_true(client.get_bucket_public_access_block("demo"))
  client.put_bucket_public_access_block("demo", false)
  assert_true(
    stub.bodies[1].contains("<BlockPublicAccess>false</BlockPublicAccess>"),
  )
  client.delete_bucket_public_access_block("demo")
  assert_eq(stub.verbs[2], "DELETE")
  assert_true(stub.urls[2].contains("publicAccessBlock"))
}

///|
async test "账号级公共访问阻断走服务级主机" {
  let (client, stub) = extra_stub_client(
    data=@utf8.encode(
      "<PublicAccessBlockConfiguration><BlockPublicAccess>false</BlockPublicAccess></PublicAccessBlockConfiguration>",
    ),
  )
  assert_true(!client.get_public_access_block())
  client.put_public_access_block(true)
  client.delete_public_access_block()
  // 服务级入口的主机不带桶前缀
  assert_true(stub.urls[0].has_prefix("https://oss-cn-hangzhou.aliyuncs.com/"))
  assert_true(
    stub.bodies[1].contains("<BlockPublicAccess>true</BlockPublicAccess>"),
  )
  assert_eq(stub.verbs[2], "DELETE")
}
