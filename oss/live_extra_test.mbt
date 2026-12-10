///|
// 新增能力的真桶档：缺 OSS_* 时整段 SKIP；有凭据时只写本轮自命名前缀，测量段红也先清扫再判红。

///|
fn extra_env() -> (String, String, String, String)? {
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
        @env.get_env_var("OSS_REGION").unwrap_or(""),
        @env.get_env_var("OSS_BUCKET").unwrap_or(""),
      ),
    )
  }
}

///|
fn extra_skip() -> Unit {
  println("SKIP live OSS extra checks, OSS_* not supplied")
  println("SKIP IS NOT A PASS: new OSS methods were not measured by this run.")
}

///|
fn extra_build(
  env : (String, String, String, String),
) -> @oss.Client raise @error.OssError {
  let credentials = @auth.Credentials::new(env.0, env.1)
  let config = @config.Config::new(
    "https://oss-" + env.2 + ".aliyuncs.com",
    env.2,
    credentials,
  )
  let client = @oss.Client::new(config, @transport.AsyncHttpTransport::new())
  // 与 live_test 的 build 同款：公网间歇 timeout 在腿内消化（传输层 3 次＋退避抖动）
  client.with_retry(@oss.RetryPolicy::{
    max_attempts: 3,
    base_delay_ms: 500,
    max_delay_ms: 5000,
    jitter: true,
  })
}

///|
fn extra_tag() -> String {
  "moonfs-" + @auth.now_millis().to_string()
}

///|
fn extra_bytes(text : String) -> Bytes {
  @utf8.encode(text.clamped_view())
}

///|
fn extra_text(data : Bytes) -> String {
  @utf8.decode_lossy(data.exact_view())
}

///|
fn extra_status(err : @error.OssError) -> Int32 {
  match err {
    @error.OssError::Service(d) => d.status
    _ => -1
  }
}

///|
fn extra_has_tag(
  tags : Array[@oss.ObjectTag],
  key : String,
  value : String,
) -> Bool {
  let mut found = false
  for tag in tags {
    if tag.key == key && tag.value == value {
      found = true
    }
  }
  found
}

///|
async fn extra_cleanup(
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
async fn extra_abort(
  client : @oss.Client,
  bucket : String,
  key : String,
  upload_id : String,
) -> Unit {
  if !upload_id.is_empty() {
    let _ = client.abort_multipart_upload(bucket, key, upload_id) catch {
      err => println("cleanup multipart " + key + ": " + err.text())
    }
  }
}

///|
async fn extra_get_status(
  client : @oss.Client,
  bucket : String,
  key : String,
  if_none_match~ : String,
) -> String {
  let _ = client.get_object(bucket, key, if_none_match~) catch {
    err => return "status:" + extra_status(err).to_string()
  }
  "ok"
}

///|
async fn extra_stat_status(
  client : @oss.Client,
  bucket : String,
  key : String,
) -> String {
  let _ = client.stat_object(bucket, key) catch {
    err => return "status:" + extra_status(err).to_string()
  }
  "ok"
}

///|
async test "真桶·标签/条件读/批量删除：自命名前缀，失败也清扫" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let exists = client.bucket_exists(bucket) catch {
        err => fail("bucket_exists: " + err.text())
      }
      if !exists {
        fail("bucket_exists returned false for the configured bucket")
      }
      let stamp = extra_tag()
      let k1 = stamp + "-tag-a.txt"
      let k2 = stamp + "-tag-b.txt"
      let keys : Array[String] = [k1, k2]
      let outcome = try {
        let _ = client.put_object(
          bucket,
          k1,
          extra_bytes("alpha"),
          content_type="text/plain",
        ) catch {
          err => fail("put a: " + err.text())
        }
        let _ = client.put_object(bucket, k2, extra_bytes("beta")) catch {
          err => fail("put b: " + err.text())
        }
        client.put_object_tagging(bucket, k1, [
          @oss.ObjectTag::{ key: "case", value: "tag", },
          @oss.ObjectTag::{ key: "env", value: "live", },
        ]) catch {
          err => fail("put tagging: " + err.text())
        }
        let tagging = client.get_object_tagging(bucket, k1) catch {
          err => fail("get tagging: " + err.text())
        }
        if tagging.tags.length() != 2 {
          fail("tag count: " + tagging.tags.length().to_string())
        }
        if !extra_has_tag(tagging.tags, "case", "tag") {
          fail("tag case missing: " + tagging.body)
        }
        let stat = client.stat_object(bucket, k1) catch {
          err => fail("stat: " + err.text())
        }
        let etag = match stat.etag {
          Some(value) => value
          None => fail("stat has no etag")
        }
        let got = client.get_object(bucket, k1, if_match=etag) catch {
          err => fail("conditional get: " + err.text())
        }
        if extra_text(got.body) != "alpha" {
          fail("conditional get body mismatch")
        }
        let blocked = extra_get_status(client, bucket, k1, if_none_match=etag)
        if blocked != "status:304" {
          fail("if-none-match expected 304, got " + blocked)
        }
        let deleted = client.delete_objects(bucket, keys) catch {
          err => fail("delete_objects: " + err.text())
        }
        if deleted.deleted.length() != 2 || deleted.errors.length() != 0 {
          fail(
            "delete_objects deleted=" +
            deleted.deleted.length().to_string() +
            " errors=" +
            deleted.errors.length().to_string(),
          )
        }
        let after = extra_stat_status(client, bucket, k1)
        if after != "status:404" {
          fail("deleted key still stat-able: " + after)
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_cleanup(client, bucket, keys)
      println("oss extra tagging/batch outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·分片复制与未完成分片列举：自命名前缀，失败也清扫" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let stamp = extra_tag()
      let src = stamp + "-copy-src.bin"
      let dst = stamp + "-copy-dst.bin"
      let keys : Array[String] = [src, dst]
      let mut upload_id = ""
      let payload = Bytes::from_array(Array::make(1048576, b'a'))
      let outcome = try {
        let _ = client.put_object(bucket, src, payload) catch {
          err => fail("put source: " + err.text())
        }
        upload_id = client.create_multipart_upload(bucket, dst) catch {
          err => fail("create multipart: " + err.text())
        }
        let listed = client.list_multipart_uploads(bucket, prefix=dst) catch {
          err => fail("list multipart: " + err.text())
        }
        let mut seen = false
        for upload in listed.uploads {
          if upload.key == dst && upload.upload_id == upload_id {
            seen = true
          }
        }
        if !seen {
          fail("multipart upload not listed: " + listed.body)
        }
        let part = client.upload_part_copy(
          bucket,
          src,
          bucket,
          dst,
          upload_id,
          1,
          copy_source_range="bytes=0-1048575",
        ) catch {
          err => fail("upload_part_copy: " + err.text())
        }
        let _ = client.complete_multipart_upload(bucket, dst, upload_id, [
          (1, part.etag),
        ]) catch {
          err => fail("complete: " + err.text())
        }
        upload_id = ""
        let stat = client.stat_object(bucket, dst) catch {
          err => fail("stat target: " + err.text())
        }
        if stat.size != 1048576L {
          fail("target size " + stat.size.to_string())
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_abort(client, bucket, dst, upload_id)
      extra_cleanup(client, bucket, keys)
      println("oss extra multipart outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·存储类/自动 MD5/版本与 CORS 读：自命名前缀，失败也清扫" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-opts.txt"
      let outcome = try {
        let _ = client.put_object(
          bucket,
          key,
          extra_bytes("opts payload"),
          content_type="text/plain",
          storage_class="Standard",
          compute_md5=true,
        ) catch {
          err => fail("put with storage class/md5: " + err.text())
        }
        let got = client.get_object(bucket, key) catch {
          err => fail("get after opts put: " + err.text())
        }
        if extra_text(got.body) != "opts payload" {
          fail("opts body mismatch")
        }
        let stat = client.stat_object(bucket, key) catch {
          err => fail("stat after opts put: " + err.text())
        }
        match stat.storage_class {
          Some(value) => assert_eq(value, "Standard")
          None => fail("stat has no storage class")
        }
        let listing = client.list_objects(bucket, prefix=key, max_keys=10) catch {
          err => fail("list after opts put: " + err.text())
        }
        let mut listed_class = ""
        for object in listing.objects {
          if object.key == key {
            listed_class = object.storage_class.unwrap_or("")
          }
        }
        assert_eq(listed_class, "Standard")
        let _ = client.get_bucket_versioning(bucket) catch {
          err => fail("get bucket versioning: " + err.text())
        }
        let _ = client.get_bucket_cors(bucket) catch {
          err => fail("get bucket cors: " + err.text())
        }
        let lifecycle = client.get_bucket_lifecycle(bucket) catch {
          err => fail("get bucket lifecycle: " + err.text())
        }
        println("oss lifecycle rules=" + lifecycle.length().to_string())
        let referer = client.get_bucket_referer(bucket) catch {
          err => fail("get bucket referer: " + err.text())
        }
        let policy = client.get_bucket_policy(bucket) catch {
          err => fail("get bucket policy: " + err.text())
        }
        let replication = client.get_bucket_replication(bucket) catch {
          err => fail("get bucket replication: " + err.text())
        }
        let inventories = client.list_bucket_inventories(bucket) catch {
          err => fail("list bucket inventories: " + err.text())
        }
        let acceleration = client.get_bucket_transfer_acceleration(bucket) catch {
          err => fail("get transfer acceleration: " + err.text())
        }
        let cnames = client.list_bucket_cnames(bucket) catch {
          err => fail("list bucket cnames: " + err.text())
        }
        let location = client.get_bucket_location(bucket) catch {
          err => fail("get bucket location: " + err.text())
        }
        let info = client.get_bucket_info(bucket) catch {
          err => fail("get bucket info: " + err.text())
        }
        let payer = client.get_bucket_request_payment(bucket) catch {
          err => fail("get request payment: " + err.text())
        }
        let group = client.get_bucket_resource_group(bucket) catch {
          err => fail("get bucket resource group: " + err.text())
        }
        println("oss resource group=" + group.unwrap_or("<none>"))
        println(
          "oss location=" +
          location.unwrap_or("<none>") +
          " bucket_region=" +
          info.region.unwrap_or("<none>") +
          " payer=" +
          payer.unwrap_or("<none>"),
        )
        println("oss cnames=" + cnames.length().to_string())
        println(
          "oss transfer acceleration configured=" +
          (acceleration is Some(_)).to_string(),
        )
        let missing_inventory = client.get_bucket_inventory(
          bucket, "moonfs-probe-missing",
        ) catch {
          err => fail("get missing inventory: " + err.text())
        }
        println(
          "oss inventories=" +
          inventories.length().to_string() +
          " missing=" +
          (missing_inventory is None).to_string(),
        )
        println(
          "oss bucket replication configured=" +
          (replication is Some(_)).to_string(),
        )
        println(
          "oss bucket policy configured=" + (policy is Some(_)).to_string(),
        )
        println(
          "oss referer whitelist=" + referer.referers.length().to_string(),
        )
        let server_crc = client.object_crc64(bucket, key) catch {
          err => fail("object crc64: " + err.text())
        }
        let local_crc = @oss.crc64_decimal(
          @oss.crc64_xz(extra_bytes("opts payload")),
        )
        match server_crc {
          Some(value) =>
            if value != local_crc {
              fail("crc64 mismatch: server=" + value + " local=" + local_crc)
            }
          None => fail("HEAD returned no crc64 header")
        }
        let _ = client.get_bucket_acl(bucket) catch {
          err => fail("get bucket acl: " + err.text())
        }
        let _ = client.get_bucket_tagging(bucket) catch {
          err => fail("get bucket tagging: " + err.text())
        }
        let _ = client.get_bucket_logging(bucket) catch {
          err => fail("get bucket logging: " + err.text())
        }
        let _ = client.get_bucket_website(bucket) catch {
          err => fail("get bucket website: " + err.text())
        }
        let _ = client.get_bucket_encryption(bucket) catch {
          err => fail("get bucket encryption: " + err.text())
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_cleanup(client, bucket, [key])
      println("oss extra opts outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·追加写：两次 append 读回拼接内容" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-append.txt"
      let outcome = try {
        let first = client.append_object(
          bucket,
          key,
          extra_bytes("hello"),
          position=0L,
          content_type="text/plain",
        ) catch {
          err => fail("append first: " + err.text())
        }
        println(
          "oss append next1=" + first.next_position.unwrap_or(-1L).to_string(),
        )
        let second = client.append_object(
          bucket,
          key,
          extra_bytes(" world"),
          position=first.next_position.unwrap_or(5L),
          content_type="text/plain",
        ) catch {
          err => fail("append second: " + err.text())
        }
        println(
          "oss append next2=" + second.next_position.unwrap_or(-1L).to_string(),
        )
        let got = client.get_object(bucket, key) catch {
          err => fail("get appended: " + err.text())
        }
        if extra_text(got.body) != "hello world" {
          fail("append body mismatch: " + extra_text(got.body))
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_cleanup(client, bucket, [key])
      println("oss extra append outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·PostObject V4/V1 表单：自命名前缀，失败也清扫" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let tag = extra_tag()
      let key = tag + "-post-v4.txt"
      let v1_key = tag + "-post-v1.txt"
      let outcome = try {
        // 默认档就是 V4（x-oss-signature-version 那一族）
        let post = client.post_object(
          bucket,
          key,
          extra_bytes("post payload"),
          content_type="text/plain",
          success_action_status=201,
        ) catch {
          err => fail("post_object v4: " + err.text())
        }
        if post.status != 201 {
          fail("post v4 status " + post.status.to_string())
        }
        if post.etag is None {
          fail("post v4 has no etag")
        }
        let got = client.get_object(bucket, key) catch {
          err => fail("get after v4 post: " + err.text())
        }
        if extra_text(got.body) != "post payload" {
          fail("post v4 body mismatch")
        }
        let legacy = client.post_object(
          bucket,
          v1_key,
          extra_bytes("post v1 payload"),
          content_type="text/plain",
          success_action_status=201,
          signature_version="v1",
        ) catch {
          err => fail("post_object v1: " + err.text())
        }
        if legacy.status != 201 {
          fail("post v1 status " + legacy.status.to_string())
        }
        let v1_got = client.get_object(bucket, v1_key) catch {
          err => fail("get after v1 post: " + err.text())
        }
        if extra_text(v1_got.body) != "post v1 payload" {
          fail("post v1 body mismatch")
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_cleanup(client, bucket, [key, v1_key])
      println("oss extra post outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·软链接：建链读目标，删链不删目标" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let tag = extra_tag()
      let target = tag + "-symlink-target.txt"
      let link = tag + "-symlink.txt"
      let outcome = try {
        let _ = client.put_object(
          bucket,
          target,
          extra_bytes("symlink target payload"),
        ) catch {
          err => fail("put target: " + err.text())
        }
        client.put_symlink(bucket, link, target) catch {
          err => fail("put_symlink: " + err.text())
        }
        let info = client.get_symlink(bucket, link) catch {
          err => fail("get_symlink: " + err.text())
        }
        match info.target {
          Some(value) => assert_eq(value, target)
          None => fail("symlink has no target header")
        }
        let got = client.get_object(bucket, link) catch {
          err => fail("get through symlink: " + err.text())
        }
        if extra_text(got.body) != "symlink target payload" {
          fail("symlink body mismatch")
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_cleanup(client, bucket, [link, target])
      println("oss extra symlink outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
fn auto_filler(total : Int32) -> Bytes {
  let block = "moon-auto-filler-0123456789abcdef-"
  let mut out = block
  while out.length() < total {
    out = out + out
  }
  @utf8.encode(out[0:total].to_owned())
}

///|
async test "真桶·一条式上传：超过阈值自动分片并合完" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-auto.bin"
      let seen : Array[Int32] = []
      let payload = auto_filler(256000)
      let outcome = try {
        let put = client.put_bytes_auto(
          bucket,
          key,
          payload,
          part_size=102400,
          threshold=102400,
          content_type="application/octet-stream",
          progress=Some(fn(sent, _total) { seen.push(sent) }),
        ) catch {
          err => fail("put_bytes_auto: " + err.text())
        }
        if put.etag.is_empty() {
          fail("auto upload returned an empty etag")
        }
        let got = client.get_object(bucket, key) catch {
          err => fail("get after auto upload: " + err.text())
        }
        if got.body.length() != payload.length() {
          fail(
            "auto upload size mismatch: " +
            got.body.length().to_string() +
            " != " +
            payload.length().to_string(),
          )
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      if outcome == "no-error" && seen.length() < 2 {
        fail(
          "progress callback fired fewer than twice: " +
          seen.length().to_string(),
        )
      }
      extra_cleanup(client, bucket, [key])
      println("moon-oss auto upload outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·翻页器：按前缀把所有对象翻完" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let root = extra_tag() + "-pager/"
      let keys = [root + "a.txt", root + "b.txt", root + "c.txt"]
      for key in keys {
        let _ = client.put_object(bucket, key, extra_bytes("pager")) catch {
          err => fail("put: " + err.text())
        }
      }
      let listing = client.list_all_objects(bucket, prefix=root, max_keys=1) catch {
        err => fail("list all: " + err.text())
      }
      let mut seen = 0
      for item in listing.objects {
        if item.key.has_prefix(root) {
          seen = seen + 1
        }
      }
      println("pager seen=" + seen.to_string())
      if seen != keys.length() {
        fail("pager missed objects: " + seen.to_string())
      }
      extra_cleanup(client, bucket, keys)
    }
  }
}

///|
async test "真桶·对象内查询 CSV：事件流真解出 Records，CRC 开着也走通" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-select.csv"
      let _ = client.put_object(
        bucket,
        key,
        extra_bytes("name,age\nalice,30\nbob,25\n"),
        content_type="text/csv",
      ) catch {
        err => fail("put csv: " + err.text())
      }
      let stream = client.select_object_csv(
        bucket, key, "SELECT * FROM OSSOBJECT",
      ) catch {
        err => fail("select: " + err.text())
      }
      println("select bytes=" + stream.length().to_string())
      if stream.length() == 0 {
        fail("select returned an empty event stream")
      }
      let decoded = @oss.select_decode(stream)
      let rows = @utf8.decode_lossy(decoded.payload)
      println(
        "select rows=" + rows + " end_status=" + decoded.end_status.to_string(),
      )
      if rows.find("alice,30") is None {
        fail("select_records must decode the alice row out of the real stream")
      }
      let crc_stream = client.select_object_csv(
        bucket,
        key,
        "SELECT * FROM OSSOBJECT",
        enable_payload_crc=true,
      ) catch {
        err => fail("select with crc: " + err.text())
      }
      let crc_rows = @oss.select_records(crc_stream)
      if @utf8.decode_lossy(crc_rows).find("bob,25") is None {
        fail("crc-enabled select must still decode the bob row")
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
async test "真桶·对象内查询 JSON：json/select 解出 Records，CRC 逐帧校验通过" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-select.json"
      let payload = "{\"name\":\"alice\",\"age\":30}\n{\"name\":\"bob\",\"age\":25}\n"
      let _ = client.put_object(
        bucket,
        key,
        extra_bytes(payload),
        content_type="application/json",
      ) catch {
        err => fail("put json: " + err.text())
      }
      let stream = client.select_object_json(
        bucket,
        key,
        "SELECT * FROM OSSOBJECT",
        json_type="LINES",
      ) catch {
        err => fail("json select: " + err.text())
      }
      let rows = @utf8.decode_lossy(@oss.select_records(stream))
      println("json select rows=" + rows)
      if rows.find("alice") is None {
        fail("json/select must decode the alice record out of the real stream")
      }
      let crc_stream = client.select_object_json(
        bucket,
        key,
        "SELECT * FROM OSSOBJECT",
        json_type="LINES",
        enable_payload_crc=true,
      ) catch {
        err => fail("json select with crc: " + err.text())
      }
      let crc_rows = @utf8.decode_lossy(@oss.select_records(crc_stream))
      if crc_rows.find("bob") is None {
        fail("crc-enabled json/select must still decode the bob record")
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
async test "真桶·断点续传：先传第一片，再带状态续完" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-resume.bin"
      let payload = auto_filler(256000)
      let part_size = 102400
      let upload_id = client.create_multipart_upload(bucket, key) catch {
        err => fail("create: " + err.text())
      }
      let first = client.upload_part(
        bucket,
        key,
        upload_id,
        1,
        payload[0:part_size].to_owned(),
      ) catch {
        err => fail("part1: " + err.text())
      }
      let resumed = client.put_bytes_resumable(
        bucket,
        key,
        payload,
        part_size~,
        threshold=part_size,
        resume_upload_id=upload_id,
        resume_offset=part_size,
        resume_parts=[(1, first)],
      ) catch {
        err => fail("resume upload: " + err.text())
      }
      if resumed.error is Some(_) {
        fail("resume upload error: " + resumed.error.unwrap())
      }
      let got = client.get_object(bucket, key) catch {
        err => fail("get after resume: " + err.text())
      }
      let ok = got.body.length() == payload.length()
      extra_cleanup(client, bucket, [key])
      if !ok {
        fail(
          "resume size mismatch: " +
          got.body.length().to_string() +
          " != " +
          payload.length().to_string(),
        )
      }
    }
  }
}

///|
async test "真桶·TransferManager：自动分片上传并清空状态" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-tm.bin"
      let payload = auto_filler(256000)
      let seen : Array[Int32] = []
      let manager = @oss.TransferManager::new(
        client,
        bucket,
        part_size=102400,
        threshold=102400,
        progress=Some(fn(sent, _total) { seen.push(sent) }),
      )
      let out = manager.upload(key, payload) catch {
        err => fail("manager upload: " + err.text())
      }
      if out.error is Some(_) {
        fail("manager upload error: " + out.error.unwrap())
      }
      if manager.state().upload_id != "" {
        fail("manager kept state after success")
      }
      let got = client.get_object(bucket, key) catch {
        err => fail("get after manager upload: " + err.text())
      }
      let ok = got.body.length() == payload.length() && seen.length() >= 2
      extra_cleanup(client, bucket, [key])
      if !ok {
        fail("manager upload mismatch")
      }
    }
  }
}

///|
async test "真桶·TransferManager 下载与跨桶搬运" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let tag = extra_tag()
      let src = tag + "-tm-src.bin"
      let dst = tag + "-tm-dst.bin"
      let payload = auto_filler(256000)
      let manager = @oss.TransferManager::new(
        client,
        bucket,
        part_size=102400,
        threshold=102400,
      )
      let outcome = try {
        let _ = client.put_object(bucket, src, payload) catch {
          err => fail("seed: " + err.text())
        }
        let downloaded = manager.download(src, chunk_size=102400) catch {
          err => fail("download: " + err.text())
        }
        if downloaded.body.length() != payload.length() {
          fail("download size mismatch")
        }
        let _ = manager.copy_to(
          src,
          bucket,
          dst,
          threshold=102400,
          part_size=102400,
        ) catch {
          err => fail("copy_to: " + err.text())
        }
        let copied = client.get_object(bucket, dst) catch {
          err => fail("get copied: " + err.text())
        }
        if copied.body.length() != payload.length() {
          fail("copied size mismatch")
        }
        "no-error"
      } catch {
        err => "measure: " + err.to_string()
      }
      extra_cleanup(client, bucket, [src, dst])
      println("oss tm download/copy outcome=" + outcome)
      if outcome != "no-error" {
        fail(outcome)
      }
    }
  }
}

///|
async test "真桶·图片处理：resize 与 format,webp 各取一次，读回 Content-Type" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-img.png"
      let _ = client.put_object(
        bucket,
        key,
        tiny_png(),
        content_type="image/png",
      ) catch {
        err => fail("put png: " + err.text())
      }
      // 1x1 源图不做放大档（默认 limit_1 会拦），缩到 1x1 证明 resize 管道真跑过。
      // 基础图片处理（缩放/格式转换）是 OSS 原生常开能力，出错就该红，没有"未开启"档。
      let process = @image.ImageProcess::new()
        .resize(w=Some(1), h=Some(1))
        .text()
      println("process=" + process)
      let resized = client.get_object(bucket, key, process~) catch {
        err => fail("resize: " + err.text())
      }
      println(
        "resize content-type=" +
        or_blank(resized.content_type) +
        " bytes=" +
        resized.body.length().to_string(),
      )
      let webp = client.get_object(
        bucket,
        key,
        process=@image.ImageProcess::new().format("webp").text(),
      ) catch {
        err => fail("format webp: " + err.text())
      }
      let webp_type = or_blank(webp.content_type)
      println(
        "webp content-type=" +
        webp_type +
        " bytes=" +
        webp.body.length().to_string(),
      )
      if webp_type.find("image/webp") is None {
        fail("format,webp must come back as image/webp")
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
fn tiny_png() -> Bytes {
  // 合法 1x1 RGBA PNG（70 字节，CRC 逐块验过）——手打错的字节会让服务端
  // 静默回原图，这一格曾被假绿过
  Bytes::from_array([
    137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0,
    0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156,
    99, 248, 207, 192, 240, 31, 0, 5, 0, 1, 255, 137, 153, 61, 29, 0, 0, 0, 0, 73,
    69, 78, 68, 174, 66, 96, 130,
  ])
}

///|
async test "真桶·B1·get_object_meta 回 ETag／大小／对象类型" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-meta.txt"
      let data = extra_bytes("meta probe")
      let put = client.put_object(bucket, key, data) catch {
        err => fail("put: " + err.text())
      }
      let meta = client.get_object_meta(bucket, key) catch {
        err => fail("get_object_meta: " + err.text())
      }
      println(
        "meta etag=" +
        or_blank(meta.etag) +
        " size=" +
        meta.content_length.to_string() +
        " type=" +
        or_blank(meta.object_type),
      )
      if meta.content_length != data.length().to_int64() {
        fail("objectMeta size mismatch")
      }
      if meta.etag.unwrap_or("") != put.etag {
        fail(
          "objectMeta etag mismatch: " + or_blank(meta.etag) + " != " + put.etag,
        )
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
async test "真桶·B1·seal_append_object 封存后 sealed-time 有值" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-seal.log"
      let first = client.append_object(bucket, key, extra_bytes("line1\n")) catch {
        err => fail("append 1: " + err.text())
      }
      let position = first.next_position.unwrap_or(0L)
      let _ = client.append_object(
        bucket,
        key,
        extra_bytes("line2\n"),
        position~,
      ) catch {
        err => fail("append 2: " + err.text())
      }
      // 账户/区域没开 Appendable 封存时服务端回 400 OperationNotSupported——
      // 与清单/自定义域/资源组同档，记 NA 不判红；其余错误照常红。
      let seal_outcome = Some(
        client.seal_append_object(bucket, key, position=position + 6L),
      ) catch {
        @error.OssError::Service(details) =>
          if details.code == "OperationNotSupported" {
            println(
              "NA seal: SealAppendable 未开通（" + details.code + "）",
            )
            None
          } else {
            fail("seal: " + details.message)
          }
        err => fail("seal: " + err.text())
      }
      match seal_outcome {
        Some(seal_result) => {
          println("sealed-time=" + or_blank(seal_result.sealed_time))
          if or_blank(seal_result.sealed_time).is_empty() {
            fail("seal_append_object must return x-oss-sealed-time")
          }
        }
        None => ()
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
async test "真桶·B1·list_objects_v1 用 marker 翻页列到本轮键" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-v1.txt"
      let _ = client.put_object(bucket, key, extra_bytes("v1")) catch {
        err => fail("put: " + err.text())
      }
      let page = client.list_objects_v1(bucket, prefix=key, max_keys=10) catch {
        err => fail("list_objects_v1: " + err.text())
      }
      println(
        "v1 objects=" +
        page.objects.length().to_string() +
        " truncated=" +
        page.is_truncated.to_string(),
      )
      let mut hit = false
      for item in page.objects {
        if item.key == key {
          hit = true
        }
      }
      if !hit {
        fail("list_objects_v1 did not return the key just written")
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
async test "真桶·B1·create_select_object_meta 建 CSV 元数据索引" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = extra_tag() + "-meta.csv"
      let _ = client.put_object(
        bucket,
        key,
        extra_bytes("name,size\na,1\nb,2\n"),
        content_type="text/csv",
      ) catch {
        err => fail("put csv: " + err.text())
      }
      let meta = client.create_select_object_meta(
        bucket,
        key,
        format="csv",
        overwrite_if_exists=true,
      ) catch {
        err => fail("create_select_object_meta: " + err.text())
      }
      println(
        "select meta status=" +
        meta.status.to_string() +
        " rows=" +
        meta.rows_count.to_string() +
        " cols=" +
        meta.columns_count.to_string() +
        " scanned=" +
        meta.total_scanned.to_string(),
      )
      if meta.status < 200 || meta.status >= 300 {
        fail("select meta failed: " + meta.error_message)
      }
      if meta.rows_count < 2L {
        fail("select meta rows_count should see the two data rows")
      }
      extra_cleanup(client, bucket, [key])
    }
  }
}

///|
async test "真桶·B2·桶统计与账号级公共访问阻断可读" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let stat = client.get_bucket_stat(bucket) catch {
        err => fail("get_bucket_stat: " + err.text())
      }
      println(
        "stat storage=" +
        stat.storage.to_string() +
        " objects=" +
        stat.object_count.to_string() +
        " mpu=" +
        stat.multipart_upload_count.to_string(),
      )
      if stat.storage < 0L || stat.object_count < 0L {
        fail("bucket stat returned negative counters")
      }
      let account_block = client.get_public_access_block() catch {
        err => fail("get_public_access_block: " + err.text())
      }
      println("account public-access-block=" + account_block.to_string())
    }
  }
}

///|
async test "真桶·B2·访问跟踪写读还原" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_access_monitor(bucket) catch {
        err => fail("get access monitor: " + err.text())
      }
      println("access monitor original=" + original)
      client.put_bucket_access_monitor(bucket, "Enabled") catch {
        err => fail("put access monitor: " + err.text())
      }
      let after = client.get_bucket_access_monitor(bucket) catch {
        err => fail("read back access monitor: " + err.text())
      }
      if after != "Enabled" {
        fail("access monitor readback mismatch: " + after)
      }
      client.put_bucket_access_monitor(bucket, original) catch {
        err => fail("restore access monitor: " + err.text())
      }
      println("bucket-write access-monitor ok")
    }
  }
}

///|
async test "真桶·B2·归档直读写读还原" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_archive_direct_read(bucket) catch {
        err => fail("get archive direct read: " + err.text())
      }
      println("archive direct read original=" + original.to_string())
      let put_outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_archive_direct_read(bucket, !original)
          "ok"
        } catch {
          err => err.text()
        }
      })
      if put_outcome != "ok" {
        fail("put archive direct read: " + put_outcome)
      }
      let after = client.get_bucket_archive_direct_read(bucket) catch {
        err => fail("read back archive direct read: " + err.text())
      }
      if after != !original {
        fail("archive direct read readback mismatch")
      }
      let restore_outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_archive_direct_read(bucket, original)
          "ok"
        } catch {
          err => err.text()
        }
      })
      if restore_outcome != "ok" {
        fail("restore archive direct read: " + restore_outcome)
      }
      println("bucket-write archive-direct-read ok")
    }
  }
}

///|
async test "真桶·B2·桶级公共访问阻断写读删还原" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let original = client.get_bucket_public_access_block(bucket) catch {
        @error.OssError::Service(d) =>
          if d.code == "NoSuchPublicAccessBlockConfiguration" {
            false
          } else {
            fail("get bucket PAB: " + d.message)
          }
        err => fail("get bucket PAB: " + err.text())
      }
      println("bucket PAB original=" + original.to_string())
      if original {
        na_note(
          "bucket-public-access-block", "桶级已为 true，本轮不翻以免留下副作用",
        )
      } else {
        client.put_bucket_public_access_block(bucket, true) catch {
          err => fail("put bucket PAB: " + err.text())
        }
        let after = client.get_bucket_public_access_block(bucket) catch {
          err => fail("read back bucket PAB: " + err.text())
        }
        if !after {
          fail("bucket PAB readback mismatch")
        }
        client.delete_bucket_public_access_block(bucket) catch {
          err => fail("delete bucket PAB: " + err.text())
        }
        println("bucket-write public-access-block ok")
      }
    }
  }
}

///|
async test "真桶·B2·HTTPS 配置写读（TLS 两档）" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      // 桶配置连写会撞 409 ConcurrentUpdateBucketFailed，与写侧档同一条口径：测段包 cooldown 重试
      let put_outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_https_config(bucket, ["TLSv1.2", "TLSv1.3"])
          "ok"
        } catch {
          err => err.text()
        }
      })
      if put_outcome != "ok" {
        fail("put https config: " + put_outcome)
      }
      let config = client.get_bucket_https_config(bucket) catch {
        err => fail("get https config: " + err.text())
      }
      println(
        "https tls=" +
        config.tls_versions.join(",") +
        " cipher=" +
        config.cipher_enabled.to_string(),
      )
      if config.tls_versions.length() < 1 {
        fail("https config readback has no TLS version")
      }
      println("bucket-write https-config ok")
    }
  }
}

///|
async test "真桶·B2·覆盖写规则写读删" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let put_outcome = cooldown_retry(async fn() {
        try {
          client.put_bucket_overwrite_config(bucket, [
            @oss.OverwriteRule::{
              id: "moonfs-rule",
              action: "forbid",
              prefix: "moonfs-",
              suffix: "",
              principals: [],
            },
          ])
          "ok"
        } catch {
          err => err.text()
        }
      })
      if put_outcome != "ok" {
        fail("put overwrite config: " + put_outcome)
      }
      let config = client.get_bucket_overwrite_config(bucket) catch {
        err => fail("get overwrite config: " + err.text())
      }
      println("overwrite rules=" + config.rules.length().to_string())
      let mut found = false
      for rule in config.rules {
        if rule.id == "moonfs-rule" {
          found = true
        }
      }
      if !found {
        fail("overwrite config readback lost the rule")
      }
      let delete_outcome = cooldown_retry(async fn() {
        try {
          client.delete_bucket_overwrite_config(bucket)
          "ok"
        } catch {
          err => err.text()
        }
      })
      if delete_outcome != "ok" {
        fail("delete overwrite config: " + delete_outcome)
      }
      println("bucket-write overwrite-config ok")
    }
  }
}

///|
async test "真桶·B2·自定义日志字段写读删" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let put_outcome = cooldown_retry(async fn() {
        try {
          client.put_user_defined_log_fields_config(
            bucket,
            ["x-moonfs-trace"],
            ["moonfs"],
          )
          "ok"
        } catch {
          err => err.text()
        }
      })
      if put_outcome != "ok" {
        fail("put log fields: " + put_outcome)
      }
      let fields = client.get_user_defined_log_fields_config(bucket) catch {
        err => fail("get log fields: " + err.text())
      }
      println(
        "log fields headers=" +
        fields.headers.join(",") +
        " params=" +
        fields.parameters.join(","),
      )
      if fields.headers.length() < 1 {
        fail("log fields readback empty")
      }
      let delete_outcome = cooldown_retry(async fn() {
        try {
          client.delete_user_defined_log_fields_config(bucket)
          "ok"
        } catch {
          err => err.text()
        }
      })
      if delete_outcome != "ok" {
        fail("delete log fields: " + delete_outcome)
      }
      println("bucket-write log-fields ok")
    }
  }
}

///|
async test "真桶·B2·样式写读列删" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let name = "moonfs-" + write_stamp()
      let put_outcome = cooldown_retry(async fn() {
        try {
          client.put_style(bucket, name, "image/resize,w_50")
          "ok"
        } catch {
          err => err.text()
        }
      })
      if put_outcome != "ok" {
        fail("put style: " + put_outcome)
      }
      let content = client.get_style(bucket, name) catch {
        err => fail("get style: " + err.text())
      }
      println("style content=" + content)
      if !content.contains("resize") {
        fail("style readback mismatch")
      }
      let all = client.list_style(bucket) catch {
        err => fail("list style: " + err.text())
      }
      println("styles=" + all.length().to_string())
      let delete_outcome = cooldown_retry(async fn() {
        try {
          client.delete_style(bucket, name)
          "ok"
        } catch {
          err => err.text()
        }
      })
      if delete_outcome != "ok" {
        fail("delete style: " + delete_outcome)
      }
      println("bucket-write style ok")
    }
  }
}

///|
async test "真桶·B2·地域清单与复制位置可读" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let regions = client.describe_regions() catch {
        err => fail("describe_regions: " + err.text())
      }
      println("regions=" + regions.length().to_string())
      if regions.length() < 1 {
        fail("describe_regions returned nothing")
      }
      let locations = client.get_bucket_replication_location(env.3) catch {
        err => fail("replication location: " + err.text())
      }
      println("replication locations=" + locations.length().to_string())
    }
  }
}

///|
async test "真桶·B3·process_object 落盘（saveas 到新键）" {
  match write_env() {
    None => write_skip_note()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let bucket = env.3
      let key = "moonfs-" + write_stamp() + "-src.png"
      let target = "moonfs-" + write_stamp() + "-out.png"
      let _ = client.put_object(
        bucket,
        key,
        tiny_png(),
        content_type="image/png",
      ) catch {
        err => fail("put png: " + err.text())
      }
      // saveas 的目标桶/键按官方要求做 Base64
      let process = "image/resize,w_1|sys/saveas,b_" +
        @base64.encode(@utf8.encode(bucket)) +
        ",o_" +
        @base64.encode(@utf8.encode(target))
      // 405 MethodNotAllowed ＝ 该桶/账号没开持久化处理（saveas 属数据加工族），
      // 与清单/自定义域同档记 NA；其余错误照常红。
      let outcome = Some(client.process_object(bucket, key, process)) catch {
        @error.OssError::Service(d) =>
          if d.status == 405 {
            na_note(
              "process-object", "持久化处理未开通（405 MethodNotAllowed）",
            )
            None
          } else {
            fail("process_object: " + d.message)
          }
        err => fail("process_object: " + err.text())
      }
      match outcome {
        Some(result) => {
          println(
            "process status=" +
            result.status +
            " object=" +
            result.object +
            " size=" +
            result.file_size.to_string(),
          )
          if result.status != "OK" {
            fail("process_object status not OK: " + result.body)
          }
          let stat = client.stat_object(bucket, target) catch {
            err => fail("saved object missing: " + err.text())
          }
          println("saved size=" + stat.size.to_string())
          println("bucket-write process-object ok")
        }
        None => ()
      }
      extra_cleanup(client, bucket, [key, target])
    }
  }
}

///|
async test "真桶·B3·WORM 与 MetaQuery 未配置时读成 None" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let worm = client.get_bucket_worm(env.3) catch {
        err => fail("get_bucket_worm: " + err.text())
      }
      println("worm configured=" + (worm is Some(_)).to_string())
      let meta = client.get_meta_query_status(env.3) catch {
        err => fail("get_meta_query_status: " + err.text())
      }
      println("metaquery configured=" + (meta is Some(_)).to_string())
    }
  }
}

///|
async test "真桶·B3·访问点与冗余转换清单可读" {
  match extra_env() {
    None => extra_skip()
    Some(env) => {
      let client = extra_build(env) catch {
        err => fail("setup: " + err.text())
      }
      let points = client.list_access_points() catch {
        err => fail("list_access_points: " + err.text())
      }
      println("access points=" + points.length().to_string())
      let tasks = client.list_bucket_data_redundancy_transition(env.3) catch {
        err => fail("redundancy transitions: " + err.text())
      }
      println("redundancy tasks=" + tasks.length().to_string())
    }
  }
}
