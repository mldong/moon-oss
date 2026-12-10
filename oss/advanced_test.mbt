///|
/// 进阶族离线档（2026-12-09）：ProcessObject 回执、桶 WORM、MetaQuery 状态、
/// 访问点清单、冗余转换清单。404 那两格单独钉"读成 None 而不是抛错"。

///|
async test "process_object 走 x-oss-process 查询串并解 JSON 回执" {
  let json =
    #|{"bucket":"demo","object":"out.png","fileSize":68,"status":"OK"}
  let (client, stub) = extra_stub_client(data=@utf8.encode(json))
  let result = client.process_object(
    "demo", "src.png", "image/resize,w_1|sys/saveas,b_ZGVtbw==,o_b3V0LnBuZw==",
  )
  assert_eq(result.bucket, "demo")
  assert_eq(result.object, "out.png")
  assert_eq(result.file_size, 68L)
  assert_eq(result.status, "OK")
  assert_eq(stub.verbs[0], "POST")
  assert_true(stub.bodies[0].has_prefix("x-oss-process=image/resize"))
}

///|
async test "get_bucket_worm：有配置时解字段，404 读成 None" {
  let (client, _) = extra_stub_client(
    data=@utf8.encode(
      "<WormConfiguration><WormId>w1</WormId><State>Locked</State><RetentionPeriodInDays>30</RetentionPeriodInDays><CreationDate>t</CreationDate></WormConfiguration>",
    ),
  )
  match client.get_bucket_worm("demo") {
    Some(config) => {
      assert_eq(config.worm_id, "w1")
      assert_eq(config.state, "Locked")
      assert_eq(config.retention_days, 30)
    }
    None => fail("worm config should be parsed")
  }
  let (missing, _) = extra_stub_client(
    status=404,
    data=@utf8.encode(
      "<Error><Code>NoSuchWORMConfiguration</Code><Message>none</Message></Error>",
    ),
  )
  assert_true(missing.get_bucket_worm("demo") is None)
}

///|
async test "get_meta_query_status：404 读成 None，200 解状态" {
  let (missing, _) = extra_stub_client(
    status=404,
    data=@utf8.encode(
      "<Error><Code>MetaQueryNotExist</Code><Message>none</Message></Error>",
    ),
  )
  assert_true(missing.get_meta_query_status("demo") is None)
  let (client, _) = extra_stub_client(
    data=@utf8.encode(
      "<MetaQueryStatus><State>Running</State><Phase>FullScanning</Phase></MetaQueryStatus>",
    ),
  )
  match client.get_meta_query_status("demo") {
    Some(status) => {
      assert_eq(status.state, "Running")
      assert_eq(status.phase, "FullScanning")
    }
    None => fail("meta query status should be parsed")
  }
}

///|
async test "list_access_points 解条目并走服务级主机" {
  let xml =
    #|<ListAccessPointsResult><AccessPoints><AccessPoint><AccessPointName>ap1</AccessPointName>
    #|<Bucket>demo</Bucket><Status>enable</Status><NetworkOrigin>internet</NetworkOrigin></AccessPoint>
    #|</AccessPoints></ListAccessPointsResult>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let points = client.list_access_points()
  assert_eq(points.length(), 1)
  assert_eq(points[0].name, "ap1")
  assert_eq(points[0].bucket, "demo")
  assert_true(stub.urls[0].has_prefix("https://oss-cn-hangzhou.aliyuncs.com/"))
}

///|
async test "list_bucket_data_redundancy_transition 解任务字段" {
  let xml =
    #|<ListBucketDataRedundancyTransitionResult><BucketDataRedundancyTransition>
    #|<TaskId>t1</TaskId><Status>Processing</Status><ProcessPercentage>40</ProcessPercentage>
    #|<EstimatedRemainingTime>2</EstimatedRemainingTime></BucketDataRedundancyTransition>
    #|</ListBucketDataRedundancyTransitionResult>
  let (client, stub) = extra_stub_client(data=@utf8.encode(xml))
  let tasks = client.list_bucket_data_redundancy_transition("demo")
  assert_eq(tasks.length(), 1)
  assert_eq(tasks[0].task_id, "t1")
  assert_eq(tasks[0].process_percentage, 40)
  assert_eq(tasks[0].estimated_remaining_time, 2L)
  assert_true(stub.urls[0].contains("redundancyTransition"))
}
