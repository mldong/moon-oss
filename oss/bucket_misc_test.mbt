///|
/// B2 第二批的离线档（2026-12-09）：HTTPS 配置、存储配额、覆盖写规则、自定义日志字段、
/// 样式、区域、复制位置/进度、CNAME 令牌。桩传输与 `extra_ops_test.mbt` 共用。

///|
async test "https 配置：TLS 与套件两段各自取，不串读 Enable" {
  let xml =
    #|<HttpsConfiguration><TLS><Enable>true</Enable><TLSVersion>TLSv1.2</TLSVersion>
    #|<TLSVersion>TLSv1.3</TLSVersion></TLS><CipherSuite><Enable>true</Enable>
    #|<StrongCipherSuite>false</StrongCipherSuite></CipherSuite></HttpsConfiguration>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let config = client.get_bucket_https_config("demo")
  assert_true(config.tls_enabled)
  assert_eq(config.tls_versions, ["TLSv1.2", "TLSv1.3"])
  assert_true(config.cipher_enabled)
  assert_true(!config.strong_cipher_suite)
  assert_true(stub.urls[0].contains("httpsConfig"))
}

///|
async test "https 配置写入：只给 TLS 时不带 CipherSuite 段" {
  let (client, stub) = extra_stub_client()
  client.put_bucket_https_config("demo", ["TLSv1.2"])
  let body = stub.bodies[0]
  assert_true(body.contains("<TLSVersion>TLSv1.2</TLSVersion>"))
  assert_true(!body.contains("<CipherSuite>"))
  client.put_bucket_https_config(
    "demo",
    ["TLSv1.3"],
    strong_cipher_suite=Some(true),
  )
  assert_true(
    stub.bodies[1].contains("<StrongCipherSuite>true</StrongCipherSuite>"),
  )
  let mut rejected = false
  client.put_bucket_https_config("demo", []) catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "存储配额：读、写、删三条，非法值本地拒" {
  let (client, stub) = extra_stub_client(
    data=@utf8.encode(
      "<QuotaConfiguration><StorageQuota>1024</StorageQuota><Mode>Standard</Mode><CurrentUsage>12</CurrentUsage></QuotaConfiguration>",
    ),
  )
  let quota = client.get_bucket_storage_quota("demo")
  assert_eq(quota.storage_quota, 1024L)
  assert_eq(quota.mode, "Standard")
  assert_eq(quota.current_usage, 12L)
  client.put_bucket_storage_quota("demo", 2048L)
  assert_true(stub.bodies[1].contains("<StorageQuota>2048</StorageQuota>"))
  client.delete_bucket_storage_quota("demo")
  assert_eq(stub.verbs[2], "DELETE")
  let mut rejected = false
  client.put_bucket_storage_quota("demo", 0L) catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "覆盖写规则：读回规则与 principals，写入时动作只收 forbid/allow" {
  let xml =
    #|<OverwriteConfiguration><Rule><ID>r1</ID><Action>forbid</Action><Prefix>logs/</Prefix>
    #|<Principals><Principal>user-a</Principal><Principal>user-b</Principal></Principals></Rule>
    #|</OverwriteConfiguration>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let config = client.get_bucket_overwrite_config("demo")
  assert_eq(config.rules.length(), 1)
  assert_eq(config.rules[0].action, "forbid")
  assert_eq(config.rules[0].principals, ["user-a", "user-b"])
  client.put_bucket_overwrite_config("demo", [
    @oss.OverwriteRule::{
      id: "",
      action: "Forbid",
      prefix: "logs/",
      suffix: "",
      principals: ["user-a"],
    },
  ])
  let body = stub.bodies[1]
  assert_true(body.contains("<Action>forbid</Action>"))
  assert_true(body.contains("<ID>rule-1</ID>"))
  client.delete_bucket_overwrite_config("demo")
  assert_eq(stub.verbs[2], "DELETE")
  let mut rejected = false
  client.put_bucket_overwrite_config("demo", [
    @oss.OverwriteRule::{
      id: "x",
      action: "drop",
      prefix: "",
      suffix: "",
      principals: [],
    },
  ]) catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "自定义日志字段：读回两层，写入超 6 条本地拒" {
  let xml =
    #|<UserDefinedLogFieldsConfiguration><HeaderSet><header>header-a</header></HeaderSet>
    #|<ParamSet><parameter>param-a</parameter></ParamSet></UserDefinedLogFieldsConfiguration>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let fields = client.get_user_defined_log_fields_config("demo")
  assert_eq(fields.headers, ["header-a"])
  assert_eq(fields.parameters, ["param-a"])
  client.put_user_defined_log_fields_config("demo", ["h1"], ["p1"])
  assert_true(stub.bodies[1].contains("<header>h1</header>"))
  client.delete_user_defined_log_fields_config("demo")
  assert_eq(stub.verbs[2], "DELETE")
  let mut rejected = false
  client.put_user_defined_log_fields_config(
    "demo",
    ["a", "b", "c", "d", "e", "f", "g"],
    [],
  ) catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "样式四件：写入带 styleName，列出解出条目，删除走 DELETE" {
  let xml =
    #|<StyleList><Style><Name>thumb</Name><Category>image</Category>
    #|<Content>image/resize,w_100</Content></Style></StyleList>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let styles = client.list_style("demo")
  assert_eq(styles.length(), 1)
  assert_eq(styles[0].name, "thumb")
  client.put_style("demo", "thumb", "image/resize,w_100")
  assert_true(stub.urls[1].contains("styleName=thumb"))
  assert_true(stub.bodies[1].contains("<Content>image/resize,w_100</Content>"))
  client.delete_style("demo", "thumb")
  assert_eq(stub.verbs[2], "DELETE")
  let mut rejected = false
  client.put_style("demo", "", "x") catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
}

///|
async test "地域清单、复制位置与进度、CNAME 令牌" {
  let regions = extra_stub_client(
    data=@utf8.encode(
      "<RegionInfoList><RegionInfo><Region>oss-cn-hangzhou</Region><InternetEndpoint>oss-cn-hangzhou.aliyuncs.com</InternetEndpoint></RegionInfo></RegionInfoList>",
    ),
  )
  let infos = regions.0.describe_regions()
  assert_eq(infos.length(), 1)
  assert_eq(infos[0].region, "oss-cn-hangzhou")
  assert_true(
    regions.1.urls[0].has_prefix("https://oss-cn-hangzhou.aliyuncs.com/"),
  )
  let locations = extra_stub_client(
    data=@utf8.encode(
      "<ReplicationLocation><Location>oss-cn-beijing</Location></ReplicationLocation>",
    ),
  )
  assert_eq(locations.0.get_bucket_replication_location("demo"), [
    "oss-cn-beijing",
  ])
  let progress = extra_stub_client(
    data=@utf8.encode(
      "<ReplicationProgress><Rule><ID>r1</ID><Status>doing</Status><Prefix>p/</Prefix></Rule></ReplicationProgress>",
    ),
  )
  let prog = progress.0.get_bucket_replication_progress("demo")
  assert_eq(prog.rules.length(), 1)
  assert_eq(prog.rules[0].status, "doing")
  let token = extra_stub_client(
    data=@utf8.encode(
      "<CnameToken><Bucket>demo</Bucket><Cname>a.example.com</Cname><Token>abc</Token><ExpireTime>t</ExpireTime></CnameToken>",
    ),
  )
  let created = token.0.create_cname_token("demo", "a.example.com")
  assert_eq(created.token, "abc")
  assert_true(token.1.urls[0].contains("comp=token"))
  assert_true(token.1.bodies[0].contains("<Cname>a.example.com</Cname>"))
}

///|
async test "秒级复制 RTC：?rtc 带规则 ID，开／关只换 Status，缺规则 ID 本地拒" {
  let (client, stub) = extra_stub_client()
  client.put_bucket_rtc("demo", "r1", true)
  assert_eq(stub.verbs[0], "PUT")
  assert_true(stub.urls[0].contains("rtc"))
  assert_true(stub.bodies[0].contains("<RTC><Status>enabled</Status></RTC>"))
  assert_true(stub.bodies[0].contains("<ID>r1</ID>"))
  client.put_bucket_rtc("demo", "r1", false)
  assert_true(stub.bodies[1].contains("<RTC><Status>disabled</Status></RTC>"))
  let mut rejected = false
  client.put_bucket_rtc("demo", "", true) catch {
    @error.BadParam(_) => rejected = true
    _ => ()
  }
  assert_true(rejected)
  assert_eq(stub.urls.length(), 2)
}
