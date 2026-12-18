///|
/// 真端点重负载压测档（2026-12-18 起）：本机带 OSS_* 凭据时，64 路并发
/// put→get→delete 往返、8 路并发三段分片上传、32 路并发 stat + 并发列举，
/// 全部打真实 OSS 端点。缺凭据整段响亮跳过；只写本轮自命名前缀，先清扫再判红。
/// 判据与耗时无关：零错误、内容逐字、分片合并与列举读数真实。

///|
fn lstress_env() -> (String, String, String, String)? {
  let names : Array[String] = ["OSS_AK", "OSS_SK", "OSS_BUCKET", "OSS_REGION"]
  let missing : Array[String] = []
  for name in names {
    if @env.get_env_var(name).unwrap_or("").is_empty() {
      missing.push(name)
    }
  }
  if missing.length() > 0 {
    println("missing: " + missing.join(", "))
    None
  } else {
    Some(
      (
        @env.get_env_var("OSS_AK").unwrap_or(""),
        @env.get_env_var("OSS_SK").unwrap_or(""),
        @env.get_env_var("OSS_BUCKET").unwrap_or(""),
        @env.get_env_var("OSS_REGION").unwrap_or(""),
      ),
    )
  }
}

///|
fn lstress_skip() -> Unit {
  println("SKIP live OSS stress, OSS_* not supplied")
  println(
    "SKIP IS NOT A PASS: the concurrent live legs were not measured by this run.",
  )
}

///|
fn lstress_build(
  env : (String, String, String, String),
) -> @oss.Client raise @error.OssError {
  let credentials = @auth.Credentials::new(env.0, env.1)
  let config = @config.Config::new(
    "https://oss-" + env.3 + ".aliyuncs.com",
    env.3,
    credentials,
  )
  let client = @oss.Client::new(config, @transport.AsyncHttpTransport::new())
  // 与 live_test 同款：公网间歇 timeout 在腿内消化（3 次＋退避抖动）
  client.with_retry(@oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 500,
    max_delay_ms: 5000,
    jitter: true,
  })
}

///|
fn lstress_tag() -> String {
  "moonfs-stress-" + @auth.now_millis().to_string()
}

///|
fn lstress_unit(kind : Char, total : Int32) -> Bytes {
  let unit = StringBuilder()
  for _ in 0..<1000 {
    unit.write_char(kind)
  }
  let text = unit.to_string()
  let builder = StringBuilder()
  while builder.to_string().length() < total {
    builder.write_string(text)
  }
  @utf8.encode(builder.to_string()[:total])
}

///|
async fn lstress_cleanup(
  client : @oss.Client,
  bucket : String,
  keys : Array[String],
) -> Unit {
  for key in keys {
    let _ = client.delete_object(bucket, key) catch {
      err => println("cleanup " + key + ": " + err.text())
    }
  }
}

///|
async test "LSTRESS1 64 路并发 put/get/delete 真实端点：内容逐字、零错误" {
  let env = match lstress_env() {
    None => {
      lstress_skip()
      return
    }
    Some(value) => value
  }
  let client = lstress_build(env) catch {
    err => fail("client build: " + err.text())
  }
  let bucket = env.2
  let tag = lstress_tag()
  let keys : Array[String] = []
  for i in 0..<64 {
    keys.push(tag + "/t-" + i.to_string())
  }
  let errors : Array[String] = []
  let mismatches : Array[Int32] = []
  let ok_rounds : @ref.Ref[Int32] = @ref.Ref(0)
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<64 {
      let n = i
      group.spawn_bg() <| () => {
        let key = tag + "/t-" + n.to_string()
        // 每路自己的 64KiB 内容：读回必须逐字相同
        let body = lstress_unit(if n % 2 == 0 { 'e' } else { 'o' }, 65536 + n)
        let _ = client.put_object(bucket, key, body) catch {
          err => {
            errors.push("put " + key + ": " + err.text())
            return
          }
        }
        let got = client.get_object(bucket, key) catch {
          err => {
            errors.push("get " + key + ": " + err.text())
            return
          }
        }
        if got.body != body {
          mismatches.push(n)
        }
        client.delete_object(bucket, key) catch {
          err => errors.push("delete " + key + ": " + err.text())
        }
        ok_rounds.val += 1
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println(
    "LSTRESS1 64 路往返耗时 ms=" +
    elapsed.to_string() +
    " 完成=" +
    ok_rounds.val.to_string(),
  )
  // 先清扫再判红
  lstress_cleanup(client, bucket, keys)
  assert_eq(errors, [])
  assert_eq(mismatches, [])
  assert_eq(ok_rounds.val, 64)
}

///|
async test "LSTRESS2 8 路并发三段分片上传真实端点：合并逐字、零错误" {
  let env = match lstress_env() {
    None => {
      lstress_skip()
      return
    }
    Some(value) => value
  }
  let client = lstress_build(env) catch {
    err => fail("client build: " + err.text())
  }
  let bucket = env.2
  let tag = lstress_tag()
  // OSS 分片：除末片外每片至少 100KiB
  let part_a = lstress_unit('x', 102400)
  let part_b = lstress_unit('y', 102400)
  let part_c = lstress_unit('z', 1024)
  let expected = @utf8.decode_lossy(part_a.exact_view()) +
    @utf8.decode_lossy(part_b.exact_view()) +
    @utf8.decode_lossy(part_c.exact_view())
  let expected_bytes = @utf8.encode(expected)
  let keys : Array[String] = []
  for i in 0..<8 {
    keys.push(tag + "/mp-" + i.to_string())
  }
  let errors : Array[String] = []
  let mismatches : Array[Int32] = []
  let upload_ids : Array[String] = []
  let ok_rounds : @ref.Ref[Int32] = @ref.Ref(0)
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<8 {
      let n = i
      group.spawn_bg() <| () => {
        let key = tag + "/mp-" + n.to_string()
        let upload_id = client.create_multipart_upload(bucket, key) catch {
          err => {
            errors.push("init " + key + ": " + err.text())
            return
          }
        }
        upload_ids.push(upload_id)
        let etag_a = client.upload_part(bucket, key, upload_id, 1, part_a) catch {
          err => {
            errors.push("part1 " + key + ": " + err.text())
            return
          }
        }
        let etag_b = client.upload_part(bucket, key, upload_id, 2, part_b) catch {
          err => {
            errors.push("part2 " + key + ": " + err.text())
            return
          }
        }
        let etag_c = client.upload_part(bucket, key, upload_id, 3, part_c) catch {
          err => {
            errors.push("part3 " + key + ": " + err.text())
            return
          }
        }
        let parts : Array[(Int32, String)] = [
          (1, etag_a),
          (2, etag_b),
          (3, etag_c),
        ]
        let _ = client.complete_multipart_upload(bucket, key, upload_id, parts) catch {
          err => {
            errors.push("complete " + key + ": " + err.text())
            return
          }
        }
        let got = client.get_object(bucket, key) catch {
          err => {
            errors.push("get " + key + ": " + err.text())
            return
          }
        }
        if got.body != expected_bytes {
          mismatches.push(n)
        }
        client.delete_object(bucket, key) catch {
          err => errors.push("delete " + key + ": " + err.text())
        }
        ok_rounds.val += 1
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println(
    "LSTRESS2 8 路分片上传耗时 ms=" +
    elapsed.to_string() +
    " 完成=" +
    ok_rounds.val.to_string(),
  )
  lstress_cleanup(client, bucket, keys)
  assert_eq(errors, [])
  assert_eq(mismatches, [])
  assert_eq(ok_rounds.val, 8)
}

///|
async test "LSTRESS3 32 路并发 stat + 8 路并发列举真实端点：零错误、读数真实" {
  let env = match lstress_env() {
    None => {
      lstress_skip()
      return
    }
    Some(value) => value
  }
  let client = lstress_build(env) catch {
    err => fail("client build: " + err.text())
  }
  let bucket = env.2
  let tag = lstress_tag()
  let seed_key = tag + "/seed.txt"
  let seed_body = lstress_unit('s', 4096)
  let _ = client.put_object(bucket, seed_key, seed_body) catch {
    err => fail("seed put: " + err.text())
  }
  let errors : Array[String] = []
  let stats : Array[@oss.ObjectStat] = []
  let listings : Array[@oss.ObjectListing] = []
  let started = @auth.now_millis()
  @async.with_task_group() <| group => {
    for _ in 0..<32 {
      group.spawn_bg() <| () => {
        stats.push(client.stat_object(bucket, seed_key)) catch {
          err => errors.push("stat: " + err.text())
        }
      }
    }
    for _ in 0..<8 {
      group.spawn_bg() <| () => {
        listings.push(
          client.list_objects(bucket, prefix=tag + "/", max_keys=50),
        ) catch {
          err => errors.push("list: " + err.text())
        }
      }
    }
  }
  let elapsed = @auth.now_millis() - started
  println(
    "LSTRESS3 并发 stat+list 耗时 ms=" +
    elapsed.to_string() +
    " 列举数=" +
    listings.length().to_string(),
  )
  lstress_cleanup(client, bucket, [seed_key])
  assert_eq(errors, [])
  assert_eq(stats.length(), 32)
  assert_eq(listings.length(), 8)
  for stat in stats {
    assert_eq(stat.size, 4096L)
  }
  for listing in listings {
    assert_true(listing.objects.length() >= 1)
  }
}
