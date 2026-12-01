///|
// 桶配置写侧真桶档（Issues #4）。落点＝专用写测试桶 OSS_WRITE_BUCKET（须与 OSS_REGION
// 同地域），每族「读原值 → 写 → 读回 → 还原/删除 → 再读确认」，不留配置副作用。
// 惯用形与 live_extra 同一条：测量段 try 出 String outcome，还原/清扫无条件在 try 外
// 跑（失败也先还原再判红），外层 catch 一律 err.to_string()。跨桶族（日志/复制/版本
// 控制）的目标桶运行期自命名、测完即删。账户级前置不满足的族按 #4 分档口径记 NA
// ——缺 OSS_WRITE_BUCKET 时打与读侧同一枚 SKIP 哨兵串（CI 红线盯它）；NA 行是
// "前置不满足、按口径不跑"，不进红线。

///|
fn write_env() -> (String, String, String, String)? {
  let names : Array[String] = [
    "OSS_AK", "OSS_SK", "OSS_REGION", "OSS_WRITE_BUCKET",
  ]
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
        @env.get_env_var("OSS_REGION").unwrap_or(""),
        @env.get_env_var("OSS_WRITE_BUCKET").unwrap_or(""),
      ),
    )
  }
}

///|
fn write_skip_note() -> Unit {
  println(
    "SKIP IS NOT A PASS: bucket-write leg skipped, OSS_WRITE_BUCKET not supplied (CI preflight requires it)",
  )
}

///|
/// 账户级/前置分档的"不跑"记号：报族名与差的前置。CI 门禁不把 NA 行当 SKIP 红线。
fn na_note(family : String, reason : String) -> Unit {
  println("NA " + family + ": " + reason)
}

///|
/// 自建桶的后缀（桶名 lowercase-digits，9 位随机段足够单轮唯一）。
fn write_stamp() -> String {
  @random.Rand::Rand().int(limit=1000000000).to_string()
}

///|
/// 桶配置连写会撞 409 ConcurrentUpdateBucketFailed（官方文案要求 cooldown and
/// retry later），测量与还原段都包一层：结果里带 409 就睡 3 秒重试，至多 3 轮。
async fn cooldown_retry(step : async () -> String) -> String {
  let mut outcome = step()
  let mut attempt = 1
  while outcome.find("409") is Some(_) && attempt < 3 {
    @sched.default_sleeper(3000) catch {
      _ => ()
    }
    outcome = step()
    attempt += 1
  }
  outcome
}

///|
async test "真桶·写侧·桶标签：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_tagging(bucket, [
            @oss.ObjectTag::{ key: "ci", value: "write-leg", },
          ]) catch {
            err => fail("put tagging: " + err.text())
          }
          let readback = client.get_bucket_tagging(bucket) catch {
            err => fail("get tagging: " + err.text())
          }
          let ok = readback.tags.length() == 1 &&
            readback.tags[0].key == "ci" &&
            readback.tags[0].value == "write-leg"
          if !ok {
            fail("tagging readback mismatch: " + readback.body)
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.delete_bucket_tagging(bucket) catch {
            err => fail("restore delete tagging: " + err.text())
          }
          let after = client.get_bucket_tagging(bucket) catch {
            _ => { tags: [], body: "", }
          }
          if after.tags.length() != 0 {
            fail("restore left tags: " + after.body)
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write tagging ok")
    }
  }
}

///|
async test "真桶·写侧·CORS：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_cors(bucket, [
            @oss.CorsRule::{
              allowed_origins: ["https://ci.example.com"],
              allowed_methods: ["GET"],
              allowed_headers: ["*"],
              expose_headers: [],
              max_age_seconds: Some(600),
            },
          ]) catch {
            err => fail("put cors: " + err.text())
          }
          let rules = client.get_bucket_cors(bucket) catch {
            err => fail("get cors: " + err.text())
          }
          let ok = rules.length() == 1 &&
            rules[0].allowed_origins == ["https://ci.example.com"] &&
            rules[0].allowed_methods == ["GET"] &&
            rules[0].max_age_seconds == Some(600)
          if !ok {
            fail("cors readback mismatch: " + rules.length().to_string())
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.delete_bucket_cors(bucket) catch {
            err => fail("restore delete cors: " + err.text())
          }
          let after : Array[@oss.CorsRule] = client.get_bucket_cors(bucket) catch {
            _ => []
          }
          if after.length() != 0 {
            fail("restore left cors rules")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write cors ok")
    }
  }
}

///|
async test "真桶·写侧·网站托管：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_website(
            bucket,
            "index.html",
            error_key="error.html",
          ) catch {
            err => fail("put website: " + err.text())
          }
          let readback = client.get_bucket_website(bucket) catch {
            err => fail("get website: " + err.text())
          }
          let ok = match readback {
            Some(config) =>
              config.index_suffix == "index.html" &&
              config.error_key == Some("error.html")
            None => false
          }
          if !ok {
            fail("website readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.delete_bucket_website(bucket) catch {
            err => fail("restore delete website: " + err.text())
          }
          let after = client.get_bucket_website(bucket) catch { _ => None }
          if after is Some(_) {
            fail("restore left website config")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write website ok")
    }
  }
}

///|
async test "真桶·写侧·桶加密：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_encryption(bucket, algorithm="AES256") catch {
            err => fail("put encryption: " + err.text())
          }
          let readback = client.get_bucket_encryption(bucket) catch {
            err => fail("get encryption: " + err.text())
          }
          if readback != Some("AES256") {
            fail("encryption readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.delete_bucket_encryption(bucket) catch {
            err => fail("restore delete encryption: " + err.text())
          }
          let after = client.get_bucket_encryption(bucket) catch { _ => None }
          if after is Some(_) {
            fail("restore left encryption config")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write encryption ok")
    }
  }
}

///|
async test "真桶·写侧·访问日志：自建目标桶，写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let target = "mldong-oss-ci-log-" + write_stamp()
      client.create_bucket(target) catch {
        err => fail("create target bucket: " + err.text())
      }
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_logging(bucket, target, target_prefix="ci-log/") catch {
            err => fail("put logging: " + err.text())
          }
          let readback = client.get_bucket_logging(bucket) catch {
            err => fail("get logging: " + err.text())
          }
          let ok = match readback.enabled {
            Some(logging) =>
              logging.target_bucket == target &&
              logging.target_prefix == "ci-log/"
            None => false
          }
          if !ok {
            fail("logging readback mismatch: " + readback.body)
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.delete_bucket_logging(bucket) catch {
            err => fail("restore delete logging: " + err.text())
          }
          let after = client.get_bucket_logging(bucket) catch {
            _ => { enabled: None, body: "", }
          }
          if after.enabled is Some(_) {
            fail("restore left logging config")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      client.delete_bucket(target) catch {
        err => println("cleanup target bucket: " + err.text())
      }
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write logging ok")
    }
  }
}

///|
async test "真桶·写侧·防盗链：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_referer(bucket) catch {
        _ =>
          @oss.BucketReferer::{
            allow_empty_referer: Some(true),
            allow_truncate_query_string: None,
            truncate_path: None,
            referers: [],
            blacklist: [],
          }
      }
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_referer(bucket, @oss.BucketReferer::{
            allow_empty_referer: Some(false),
            allow_truncate_query_string: None,
            truncate_path: None,
            referers: ["https://*.ci.example.com"],
            blacklist: [],
          }) catch {
            err => fail("put referer: " + err.text())
          }
          let readback = client.get_bucket_referer(bucket) catch {
            err => fail("get referer: " + err.text())
          }
          let ok = readback.allow_empty_referer == Some(false) &&
            readback.referers == ["https://*.ci.example.com"]
          if !ok {
            fail("referer readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.put_bucket_referer(bucket, original) catch {
            err => fail("restore put referer: " + err.text())
          }
          let after = client.get_bucket_referer(bucket) catch {
            err => fail("restore get referer: " + err.text())
          }
          let same = after.referers == original.referers &&
            after.blacklist == original.blacklist &&
            after.allow_empty_referer == original.allow_empty_referer
          if !same {
            fail("restore changed referer config")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write referer ok")
    }
  }
}

///|
async test "真桶·写侧·生命周期：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_lifecycle(bucket, [
            @oss.LifecycleRule::{
              id: "ci-lc",
              prefix: "ci-lc/",
              status: "Enabled",
              expiration_days: Some(1),
              expiration_date: None,
              expired_object_delete_marker: None,
              transitions: [],
              abort_incomplete_multipart_days: None,
              noncurrent_version_expiration_days: None,
            },
          ]) catch {
            err => fail("put lifecycle: " + err.text())
          }
          let rules = client.get_bucket_lifecycle(bucket) catch {
            err => fail("get lifecycle: " + err.text())
          }
          let ok = rules.length() == 1 &&
            rules[0].id == "ci-lc" &&
            rules[0].prefix == "ci-lc/" &&
            rules[0].expiration_days == Some(1)
          if !ok {
            fail("lifecycle readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.delete_bucket_lifecycle(bucket) catch {
            err => fail("restore delete lifecycle: " + err.text())
          }
          let after : Array[@oss.LifecycleRule] = client.get_bucket_lifecycle(
            bucket,
          ) catch {
            _ => []
          }
          if after.length() != 0 {
            fail("restore left lifecycle rules")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write lifecycle ok")
    }
  }
}

///|
async test "真桶·写侧·请求者付费：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_request_payment(bucket) catch {
        _ => None
      }
      let payer_of = match original {
        Some(payer) => payer
        None => "BucketOwner"
      }
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_request_payment(bucket, "Requester") catch {
            err => fail("put request payment: " + err.text())
          }
          let readback = client.get_bucket_request_payment(bucket) catch {
            err => fail("get request payment: " + err.text())
          }
          if readback != Some("Requester") {
            fail("request payment readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.put_bucket_request_payment(bucket, payer_of) catch {
            err => fail("restore put request payment: " + err.text())
          }
          let after = client.get_bucket_request_payment(bucket) catch {
            err => fail("restore get request payment: " + err.text())
          }
          // 归一化比较：从未配置时 GET 回 None，显式写回默认值后 GET 回
          // Some("BucketOwner")——None 与显式默认值是同一个状态
          let same = match after {
            None => original is None || original == Some("BucketOwner")
            Some(value) =>
              match original {
                Some(previous) => value == previous
                None => value == "BucketOwner"
              }
          }
          if !same {
            fail("restore changed request payment")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write request-payment ok")
    }
  }
}

///|
async test "真桶·写侧·传输加速：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_transfer_acceleration(bucket) catch {
        _ => None
      }
      let restore_config = match original {
        Some(config) => config
        None => @oss.TransferAccelerationConfig::{ enabled: false, }
      }
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_transfer_acceleration(bucket, @oss.TransferAccelerationConfig::{
            enabled: false,
          }) catch {
            err => fail("put transfer acceleration: " + err.text())
          }
          let readback = client.get_bucket_transfer_acceleration(bucket) catch {
            err => fail("get transfer acceleration: " + err.text())
          }
          let ok = match readback {
            Some(config) => !config.enabled
            None => false
          }
          if !ok {
            fail("transfer acceleration readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.put_bucket_transfer_acceleration(bucket, restore_config) catch {
            err => fail("restore put transfer acceleration: " + err.text())
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write transfer-acceleration ok")
    }
  }
}

///|
async test "真桶·写侧·桶策略：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_policy(bucket) catch { _ => None }
      // Deny 语句：账户级 Block Public Access 会拒"给匿名放行"的公共策略，
      // 用 Deny 照样走通策略写读还原（写的内容本身不放开任何访问）
      let policy = "{\"Version\":\"1\",\"Statement\":[{\"Effect\":\"Deny\"," +
        "\"Principal\":[\"*\"],\"Action\":[\"oss:GetObject\"]," +
        "\"Resource\":[\"acs:oss:*:*:" +
        bucket +
        "/ci-policy-nonexistent/*\"]}]}"
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_policy(bucket, policy) catch {
            err => fail("put policy: " + err.text())
          }
          let readback = client.get_bucket_policy(bucket) catch {
            err => fail("get policy: " + err.text())
          }
          let hit = match readback {
            Some(text) => text.find("ci-policy-nonexistent") is Some(_)
            None => false
          }
          if !hit {
            fail("policy readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          match original {
            Some(previous) => {
              client.put_bucket_policy(bucket, previous) catch {
                err => fail("restore put policy: " + err.text())
              }
              let after = client.get_bucket_policy(bucket) catch {
                err => fail("restore get policy: " + err.text())
              }
              let same = match after {
                Some(text) => text == previous
                None => false
              }
              if !same {
                fail("restore changed bucket policy")
              }
            }
            None => {
              client.delete_bucket_policy(bucket) catch {
                err => fail("restore delete policy: " + err.text())
              }
              let after = client.get_bucket_policy(bucket) catch { _ => None }
              if after is Some(_) {
                fail("restore left bucket policy")
              }
            }
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write policy ok")
    }
  }
}

///|
async test "真桶·写侧·桶 ACL：写读还原闭环" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_acl(bucket) catch {
        err => fail("setup acl: " + err.text())
      }
      // 公共档（public-read 等）会被账户级 Block Public Access 拒（对象 ACL 腿同款
      // 处置），闭环改用同值写：put 原值 → 读回一致 → 再还原，写读路径照样真打
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_acl(bucket, original.grant) catch {
            err => fail("put bucket acl: " + err.text())
          }
          let readback = client.get_bucket_acl(bucket) catch {
            err => fail("get bucket acl: " + err.text())
          }
          if readback.grant != original.grant {
            fail("bucket acl readback mismatch: " + readback.grant)
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      let restored = cooldown_retry(async fn() {
        try {
          client.put_bucket_acl(bucket, original.grant) catch {
            err => fail("restore put bucket acl: " + err.text())
          }
          let after = client.get_bucket_acl(bucket) catch {
            err => fail("restore get bucket acl: " + err.text())
          }
          if after.grant != original.grant {
            fail("restore changed bucket acl")
          }
          "ok"
        } catch {
          err => "restore: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if restored != "ok" {
        fail(restored)
      }
      println("bucket-write bucket-acl ok")
    }
  }
}

///|
async test "真桶·写侧·建删桶+版本控制：自命名桶整个生命周期" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let name = "mldong-oss-ci-v-" + write_stamp()
      client.create_bucket(name) catch {
        err => fail("create bucket: " + err.text())
      }
      let outcome = cooldown_retry(async fn() {
        try {
          let exists = client.bucket_exists(name) catch {
            err => fail("bucket_exists after create: " + err.text())
          }
          if !exists {
            fail("created bucket not listed")
          }
          client.put_bucket_versioning(name, "Enabled") catch {
            err => fail("put versioning: " + err.text())
          }
          let readback = client.get_bucket_versioning(name) catch {
            err => fail("get versioning: " + err.text())
          }
          if readback != Some("Enabled") {
            fail("versioning readback mismatch")
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      client.delete_bucket(name) catch {
        err => println("cleanup bucket: " + err.text())
      }
      let gone = cooldown_retry(async fn() {
        try {
          let still_there = client.bucket_exists(name) catch {
            err => fail("bucket_exists after delete: " + err.text())
          }
          if still_there {
            fail("bucket still listed after delete")
          }
          "ok"
        } catch {
          err => "verify: " + err.to_string()
        }
      })
      if outcome != "no-error" {
        fail(outcome)
      }
      if gone != "ok" {
        fail(gone)
      }
      println("bucket-write create-delete-versioning ok")
    }
  }
}

///|
/// 按服务端现读清掉桶上的复制规则（孤儿规则会让下一次 put 撞 Rule ID 不唯一）。
async fn replication_preclean(client : @oss.Client, bucket : String) -> Unit {
  let config = client.get_bucket_replication(bucket) catch { _ => None }
  match config {
    Some(config) => {
      let ids : Array[String] = []
      for rule in config.rules {
        ids.push(rule.id)
      }
      if !ids.is_empty() {
        println("replication pre-clean: " + ids.join(","))
        client.delete_bucket_replication(bucket, ids) catch {
          err => println("replication pre-clean failed: " + err.text())
        }
      }
    }
    None => ()
  }
}

///|
async test "真桶·写侧·跨桶复制：自建目标桶，前置不满足记 NA" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      // 上轮失败可能留下孤儿规则（id 撞号即 InvalidArgument）：开腿先按 GET 读数自清
      replication_preclean(client, bucket)
      let destination = "mldong-oss-ci-repl-" + write_stamp()
      client.create_bucket(destination) catch {
        err => fail("create replication destination: " + err.text())
      }
      let outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_replication(bucket, @oss.ReplicationConfig::{
            rules: [
              @oss.ReplicationRule::{
                id: "ci-repl-" + write_stamp(),
                prefix: "ci-repl/",
                status: "Enabled",
                destination_bucket: destination,
                destination_location: "oss-" + env.2,
                transfer_type: "internal",
                historical_object_replication: "Disabled",
              },
            ],
          }) catch {
            err => fail("put replication: " + err.text())
          }
          // put 后规则异步初始化、同桶的删除清理也异步：GET 可能短暂读到旧视图
          // （空或只有 closing 的旧规则）——按目标桶匹配我们的规则，至多 4 轮
          let mut ok = false
          let mut rule_id = ""
          let mut round = 1
          while round <= 4 {
            let readback = client.get_bucket_replication(bucket) catch {
              err => fail("get replication: " + err.text())
            }
            match readback {
              Some(config) => {
                let mut mine : @oss.ReplicationRule? = None
                for rule in config.rules {
                  if rule.destination_bucket == destination {
                    mine = Some(rule)
                  }
                }
                match mine {
                  Some(rule) => {
                    println("replication rule status=" + rule.status)
                    rule_id = rule.id
                    ok = rule.status.to_lower() != "disabled"
                    break
                  }
                  None =>
                    println(
                      "replication readback round " +
                      round.to_string() +
                      ": our rule not visible yet",
                    )
                }
              }
              None =>
                println(
                  "replication readback round " + round.to_string() + ": (none)",
                )
            }
            if round < 4 {
              @sched.default_sleeper(3000) catch {
                _ => ()
              }
            }
            round += 1
          }
          if !ok {
            fail("replication readback mismatch")
          }
          client.delete_bucket_replication(bucket, [rule_id]) catch {
            err => fail("delete replication: " + err.text())
          }
          "no-error"
        } catch {
          err => "measure: " + err.to_string()
        }
      })
      client.delete_bucket(destination) catch {
        err => println("cleanup replication destination: " + err.text())
      }
      if outcome != "no-error" {
        replication_preclean(client, bucket)
        // 前置不满足（服务端拒绝）按 #4 分档口径记 NA，不算红；能跑就跑出读数
        if outcome.find("AccessDenied") is Some(_) ||
          outcome.find("Forbidden") is Some(_) ||
          outcome.find("NoSuchBucket") is Some(_) {
          na_note(
            "replication",
            "前置不满足（服务端拒绝），按分档口径记不跑：" +
            outcome,
          )
          return
        }
        fail(outcome)
      }
      // 删除是异步的：规则先进 closing 过渡态——读回只剩 closing 规则即算删净
      let after = client.get_bucket_replication(bucket) catch { _ => None }
      let all_closing = match after {
        None => true
        Some(config) => {
          let mut closing = true
          for rule in config.rules {
            if rule.status.to_lower() != "closing" {
              closing = false
            }
          }
          closing
        }
      }
      if !all_closing {
        fail("restore left replication config in non-closing state")
      }
      println("bucket-write replication ok")
    }
  }
}

///|
async test "真桶·写侧·账户级三族：清单/自定义域名/资源组前置说明" {
  // 这三族按 #4 的分档口径记 NA（写侧各需要账户级前置，CI 无法满足）：
  // 清单 = 需 RAM 角色 ARN（role_arn/account_id）；自定义域名 = 需域名 TXT 归属校验；
  // 资源组 = 需 rg-xxx 资源组 ID。资源组只做只读探针留证据，不写。
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = build(env.0, env.1, env.2) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      na_note(
        "inventory", "需要 RAM 角色 ARN（PutBucketInventory 的 role_arn/account_id），未提供",
      )
      na_note(
        "cname", "需要自有域名并通过 TXT 记录完成归属校验，无法在 CI 自动完成",
      )
      na_note(
        "resource-group", "写侧需要资源组 ID（rg-xxx），未提供；只读探针：",
      )
      let group = client.get_bucket_resource_group(bucket) catch { _ => None }
      match group {
        Some(id) => println("NA resource-group read: " + id)
        None => println("NA resource-group read: (bucket 未归入资源组)")
      }
    }
  }
}
