# mldong/moon-oss

阿里云对象存储（OSS）**原生协议**客户端的 MoonBit 版，签名走官方推荐的 V4
（`OSS4-HMAC-SHA256`）。它不认识存储核心层的 `FileInfo`，也不依赖任何上层——纯对象操作、
备份、静态站发布都可以直接用。

OSS 的 S3 兼容层与原生协议不是同一套形状：兼容层的对象写入是通的，实测只有 canned ACL 写
被桶策略拒（403 `AccessDenied`）；而原生协议这一族（`x-oss-*` 头、V4 查询串签名、
`x-oss-copy-source`）本来就与 SigV4 不同名、不同形状。

## 装法

先取源码（想在本仓源码树里跑测试与示例就要这一步；只装了包的消费工程不用 clone，按下面三条 `moon add` 装完，测试与示例在 `.mooncakes/mldong/moon-oss/` 里也能跑，见下文）：

```bash
git clone https://github.com/mldong/moon-oss
cd moon-oss && moon update
```

`moon update` 刷新注册表索引；跳过它时，本地索引陈旧会把 `moon check` 报成
`module was not found in the registry`——那是索引旧了，不是依赖没上架。

> **clone 本仓的开发者不要执行下面三条 `moon add`**：依赖已写进本仓 `moon.mod`，`moon check` /
> `moon test` 会自动解析；在仓根跑 `moon add mldong/moon-oss` 反而会悄悄给自己添一条自引用 import。

把 moon-oss 当**依赖**的消费工程，在自己的 MoonBit 工程里照这三条装（还没有工程就先 `moon new` 一个）：

```bash
moon add mldong/moon-oss
moon add mldong/moon-hutool
moon add moonbitlang/async
```

后两件是直接依赖，要单独装：MoonBit 不会把传递依赖暴露成可 import 的包，少了它们，
`@transport` 或 `async` 相关的代码在 `moon check` 时会报 `package ... is not imported`。
版本号不用手写，`moon add` 会从注册表解析。

把要用的包写进消费工程的 `moon.pkg`（别名可按自己习惯改，下面与本文示例一致。`@utf8` 是下文
示例编码请求体用的，末行 `moonbitlang/async` 只在写 `async test` 时需要——`Client` 上的操作
方法都是 async 的；入口写成 `async fn main`（见下节）时别带这一行，带了会报 `unused_package`）：

```moonbit
import {
  "mldong/moon-oss/oss" @sdk,
  "mldong/moon-oss/auth" @ossauth,
  "mldong/moon-oss/config" @ossconfig,
  "mldong/moon-oss/error" @osserror,
  "mldong/moon-hutool/http" @transport,
  "moonbitlang/core/encoding/utf8" @utf8,
  "moonbitlang/async",
}

supported_targets = "wasm+native"
```

装完先跑一遍 `moon check --target wasm`：它照你 `moon.pkg` 里那份 import 真解析一次。
本库随当前最新工具链验证；浏览器与移动端用 `wasm` 档，服务端用 `native` 档。
native 档要系统 C 编译器，工具链按 cc/gcc/clang 找，一台都没有时报
`no system C compiler found`；Windows 上塞 MinGW 的 gcc 会被上游异步运行时以 `#error` 拒，
MSVC 本机未验——native 的权威读数在 CI，ubuntu 上两档都跑。

## 最小用法

```moonbit
test "V4 的两条出口都由注入的时刻决定：Authorization 串与预签名查询串" {
  let credentials = @ossauth.Credentials::new("ak-example", "sk-example")
  let request = @ossauth.RequestToSign::{
    verb: "GET",
    canonical_uri: "/demo-bucket/note.txt",
    query: [("acl", "")],
    headers: [("x-oss-date", "20261018T064124Z")],
  }
  let signed = credentials.sign_at("cn-zhangjiakou", 1792305684000L, request)
  assert_eq(signed.scope, "20261018/cn-zhangjiakou/oss/aliyun_v4_request")
  assert_true(signed.authorization.has_prefix(
    "OSS4-HMAC-SHA256 Credential=ak-example/20261018/cn-zhangjiakou/oss/aliyun_v4_request",
  ))
  let presigned = credentials.presign_at(
    "cn-zhangjiakou",
    "20261018T064124Z",
    600L,
    request,
  )
  assert_true(presigned.query.contains("x-oss-signature="))
  let config = @ossconfig.Config::new(
    "https://oss-cn-zhangjiakou.aliyuncs.com",
    "cn-zhangjiakou",
    credentials,
  )
  assert_eq(config.host_of("demo-bucket"), "demo-bucket.oss-cn-zhangjiakou.aliyuncs.com")
  assert_eq(config.canonical_uri_of("demo-bucket", key="note.txt"), "/demo-bucket/note.txt")
  let _client = @sdk.Client::new(config, @transport.AsyncHttpTransport::new())
}

test "错误出口：每个公开方法都 raise OssError，四臂分得清" {
  let outcome = try {
    let _ = @ossauth.Credentials::new("", "sk-example")
    "no error"
  } catch {
    @osserror.OssError::BadParam(msg) => "oss bad-param: " + msg
    err => err.text()
  }
  assert_eq(outcome, "oss bad-param: access key is empty")
}

async test "Client 的调用形状：坏参数在本地就被拒，请求不会发出去" {
  let credentials = @ossauth.Credentials::new("ak-example", "sk-example")
  let config = @ossconfig.Config::new(
    "https://oss-cn-zhangjiakou.aliyuncs.com",
    "cn-zhangjiakou",
    credentials,
  )
  let client = @sdk.Client::new(config, @transport.AsyncHttpTransport::new())
  let outcome = try {
    let _ = client.delete_bucket("")
    "sent"
  } catch {
    @osserror.OssError::BadParam(msg) => "local reject: " + msg
    err => err.text()
  }
  assert_eq(outcome, "local reject: delete_bucket needs a bucket name")
}
```

上面三段都是 `test`。要真发请求得把 `Client` 放进程序入口：`moon.pkg` 里加一行
`pkgtype(kind: "executable")`（现成样本见 `examples/hello/moon.pkg`），入口写成 `async fn main`——
照「装法」那份 import 块（不带 `moonbitlang/async` 那行）再加下面这段，就能编译；这里用的是示例凭据与 `demo-bucket`，真运行会去请求端点并以失败退出（典型是服务端 403 `AccessDenied` 桶寻址报错），换成自己的凭据与桶名才会成功：

```moonbit
async fn main {
  let credentials = @ossauth.Credentials::new("ak-example", "sk-example") catch {
    err => abort(err.text())
  }
  let config = @ossconfig.Config::new(
    "https://oss-cn-zhangjiakou.aliyuncs.com",
    "cn-zhangjiakou",
    credentials,
  ) catch {
    err => abort(err.text())
  }
  let client = @sdk.Client::new(config, @transport.AsyncHttpTransport::new())
  let listing = client.list_objects("demo-bucket") catch {
    err => abort(err.text())
  }
  for o in listing.objects {
    println(o.key)
  }
}
```

时钟是入参而不是内部取 `now()`：这样"请求→签名"整条链能被钉成一份可复现的样本，
出问题时分得清是签名算错还是时钟漂移。真请求走 `Client` 上那些方法，它们自己读时钟。

凭据类型刻意不派生 `Debug` 与 `ToJson`：一个"打印出来看看"的调试语句就把密钥写进日志了。

所有公开方法都 `raise @osserror.OssError`，四臂各有含义：`BadParam`（参数在本地就被拒）、
`Network`（没连上）、`BadResponse`（2xx 但回包缺必需字段）、`Service`（服务端拒绝，带
status／`Code`／message／`x-oss-request-id`）。`text()` 把它拼成一行不含凭据的读数——只有
`status Code: message` 三样，request id 得从 `ServiceError.request_id` 取（HEAD 这类无响应体的
请求 `Code`／message 为空，`text()` 只剩 `404 : `）；
要按臂分别处理就在 `catch` 里按构造器匹配（上例 `err` 的类型就是 `@osserror.OssError`）。

`Client` 上的操作方法都是 async 的，调用形状就是上面第三段：参数不合法在本地就被
`BadParam` 拒、不发请求。公开方法全集的完整签名以包内 `oss/pkg.generated.mbti` 为准
（随包发布，装好后就在 `.mooncakes/mldong/moon-oss/oss/` 下）。

## 可运行示例

仓里带一个不需要凭据、不发请求的示例：

```bash
moon run --target wasm examples/hello
```

这条命令在**本仓根目录**跑。只装了包的消费工程没有 `examples/` 目录——示例随包发布，
落在 `.mooncakes/mldong/moon-oss/` 下，进那个目录跑同一条命令即可。

它把一条请求钉成可复现的签名样本，依次打印 scope、Authorization、预签名查询串、
桶的虚主机名与规范化资源路径。

## 对象操作（离线可跑）

传输层是注入的（`Client::new` 的第二个参数），所以对象面能在离线用例里跑完整一轮：下面这个桩
只记下每条请求的方法与 URL，并按方法回一份最小应答。真请求的形状与此相同，只是把传输换成
`@transport.AsyncHttpTransport::new()`、凭据换成自己的。

```moonbit
/// 桩：记请求、回最小应答。测试侧专用，不随包发布。
priv struct StubBody {
  data : Bytes
  mut sent : Bool
  mut closed : Bool
}

impl @transport.ResponseBody for StubBody with fn read(self, _max_bytes) {
  if self.closed {
    raise @transport.TransportError::InvalidResponse("closed stub body")
  }
  if self.sent {
    return None
  }
  self.sent = true
  Some(self.data)
}

impl @transport.ResponseBody for StubBody with fn close(self) {
  self.closed = true
}

fn verb_text(verb : @transport.Method) -> String {
  match verb {
    Get => "GET"
    Head => "HEAD"
    Put => "PUT"
    Post => "POST"
    Delete => "DELETE"
    Patch => "PATCH"
    Options => "OPTIONS"
  }
}

priv struct Stub {
  sent : Array[String]
}

impl @transport.Transport for Stub with fn send(self, request) {
  let verb = verb_text(request.http_method)
  self.sent.push("\{verb} \{request.url}")
  let (headers, data) = if verb == "GET" {
    ([@transport.Header::{ name: "content-length", value: "5" }], @utf8.encode("hello"))
  } else if verb == "PUT" {
    ([@transport.Header::{ name: "etag", value: "\"stub-etag\"" }], @utf8.encode(""))
  } else {
    ([], @utf8.encode(""))
  }
  let body : &@transport.ResponseBody = StubBody::{
    data,
    sent: false,
    closed: false,
  }
  { status: 200, headers, body }
}

async test "对象面：桶名进主机名、键进路径，方法名原样" {
  let credentials = @ossauth.Credentials::new("ak-example", "sk-example")
  let config = @ossconfig.Config::new(
    "https://oss-cn-zhangjiakou.aliyuncs.com",
    "cn-zhangjiakou",
    credentials,
  )
  let stub = Stub::{ sent: [] }
  let client = @sdk.Client::new(config, stub)
  let put = client.put_object("demo", "note.txt", @utf8.encode("hello"))
  assert_eq(put.etag, "\"stub-etag\"")
  let got = client.get_object("demo", "note.txt")
  assert_eq(got.body, @utf8.encode("hello"))
  client.delete_object("demo", "note.txt")
  assert_eq(stub.sent, [
    "PUT https://demo.oss-cn-zhangjiakou.aliyuncs.com/note.txt",
    "GET https://demo.oss-cn-zhangjiakou.aliyuncs.com/note.txt",
    "DELETE https://demo.oss-cn-zhangjiakou.aliyuncs.com/note.txt",
  ])
}
```

桩之外的部分就是真接入的形状：`put_object`／`get_object`／`delete_object` 的参数是
（桶, 键, 内容），可选参数一律 `名字~`。要拿签名样本不发请求，用上一节那两条注入时刻的入口。

## 怎么跑测试

```bash
moon test --target wasm 2>&1 | tee wasm-test.txt
grep -c 'SKIP IS NOT A PASS' wasm-test.txt   # 必须是 0
```

> 上面两条是 POSIX 写法；Windows 在 Git Bash 里跑（PowerShell / cmd 没有 `tee`、`grep`）。
> 不想装 Git Bash 就分两步：`moon test --target wasm > wasm-test.txt 2>&1`，
> 再 `Select-String -Path wasm-test.txt -Pattern 'SKIP IS NOT A PASS' | Measure-Object`。

用例分两档：离线件与真桶冒烟档。真桶档读 `OSS_AK`、`OSS_SK`、`OSS_BUCKET`、`OSS_REGION`、
`OSS_WRITE_BUCKET` 五个环境变量（最后一件是桶配置写侧专用的测试桶，与读侧的对象桶分开）。
这五个值都来自你自己的阿里云账号——开通 OSS、建桶、生成 AK/SK 见
<https://help.aliyun.com/zh/oss/>；写侧桶建议单独建一个，别与读侧对象混用。
缺凭据时它打印 `SKIP IS NOT A PASS` 而不是静默通过，CI 里出现这行直接判红：**退出码仍是 0、
`Total tests` 仍把跳过算成通过**，只有上面那条 `grep` 能判死。
**没有 OSS 账号时到不了绿**：离线件会全绿、`Total tests` 一样是满的，但写侧与真桶腿会打 SKIP 行，
上面那条 `grep` 必然非 0。那是缺凭据的预期结果，不是仓库坏了；要看真实判据就配上五个变量再跑一遍。
**本机已经配着 `OSS_*` 的话**：这些用例会直接用它们打真实端点（读侧会真列举、真读写对象），不会跳。
只想跑离线档就先 `unset OSS_AK OSS_SK OSS_BUCKET OSS_REGION`（cmd 里是逐条 `set OSS_AK=`），再跑同一条命令。
真桶腿打的是公网端点，首跑可能间歇红在 `oss network: timeout`（位置不固定，复跑即绿是常态）；
本地跑红了先原样复跑一次再查代码，CI 侧同一档最多重试 3 次、次数进 run summary。
CI 的 verify job 同时跑 `wasm` 与 `native` 两档，并断言用例条数；`README 代码块`、生成接口
与零告警也各有一道闸。只装了包、没 clone 仓的消费工程，也可以进
`.mooncakes/mldong/moon-oss/` 目录跑同一条 `moon test --target wasm`，验证装到的这一代
（离线档不需要凭据）。
本地要验 native 档，把命令里的 `--target wasm` 换成 `--target native`（需要系统 C 编译器，
Windows 没装 MSVC 时失败；两档的权威读数在 CI）。

那三道闸在 clone 里可以照跑（脚本在 `.github/scripts/`，不进发布包；同样要在 Git Bash 里跑，
PowerShell / cmd 跑不了这两条 `bash`；脚本里用 `python` 跑 README import 自检与抽块，本机要有 `python`）：

```bash
export MOON_HOME=<你的 moon 安装目录>
bash .github/scripts/readme-check.sh          # 最小用法/对象/图片 test 块真编译真跑；async 入口骨架只真编译
bash .github/scripts/readme-package-check.sh  # 按「装法」装注册表那代再跑一遍
moon info --target wasm && git diff --exit-code -- '*pkg.generated.mbti'
```

## 寻址风格没有开关

OSS 只收虚主机风格（`https://<桶>.oss-<区域>.aliyuncs.com/<键>`），path 风格一律回
403 `SecondLevelDomainForbidden`（真桶现读）。没有可选项的东西不做成配置——
接入方以为关掉它就能绕过，反而多一类错。

签名里那条"规范化资源路径"因此与 URL 形状无关，它按**请求目标**算：服务级 `/`、
桶级 `/<桶>/`、对象级 `/<桶>/<键>`。这一条与 AWS SigV4 相反，照 SigV4 抄会全线 403。

## 覆盖的族

对象读写与删除、条件读（Range）、列举（ListObjects V2，含前缀／分隔符／续页符）、
手动分片五步、分片复制与未完成分片列举、预签名 GET 与 PUT、对象 ACL 读写、服务级列桶、
批量删除、对象标签、条件请求、自动 Content-MD5 与 CRC64 读回、存储类、追加写、软链接、
表单上传（V4 默认，V1 兼容）、归档解冻，以及桶 CRUD 与桶配置（ACL／版本／CORS／标签／
日志／网站／加密／生命周期／防盗链）。

`?acl`／`?uploads` 这类**无值参数**在规范化查询串里只写键名、不带 `=`——又是与 SigV4
相反的一处，两处形状都各有真桶读数钉着。

## 开发进度

排法按消费方需要什么，不按协议里有什么。状态词：**已实现**（有公开件；真桶读数，或只有离线件／真桶 NA 的原因，都写在括号里）、
**已实现（离线件）**（有公开件与离线用例，真桶未覆盖，原因见括号）、**部分实现**（子集真桶跑过，其余只有离线件）、
**待开发**（公开面里零命中）、**不适用**（协议里没这一族）。

| 要的那一格 | 本 SDK 的件 | 状态 |
|---|---|---|
| 上传 / 下载 / 删除 / 存在 | `put_object` `get_object` `delete_object` `stat_object` | 已实现 |
| 用户元数据读写 | `metadata~`（`x-oss-meta-*`，写了能读回） | 已实现 |
| 单层列举／翻页 | `list_objects`、`list_all_objects`（自动翻到底） | 已实现 |
| 手动分片五步 | `create_multipart_upload` `upload_part` `list_parts` `complete_multipart_upload` `abort_multipart_upload` | 已实现 |
| 预签名 GET 与 PUT | `presigned_get_url` `presigned_put_url` | 已实现 |
| 同平台复制 | `copy_object`（移动＝复制＋`delete_object`） | 已实现 |
| 对象 ACL 读写 | `put_object_acl` `get_object_acl` | 已实现 |
| 服务级列桶 | `list_buckets` | 已实现 |
| 批量删除 | `delete_objects` | 已实现 |
| 对象标签三件 | `put_object_tagging` `get_object_tagging` `delete_object_tagging` | 已实现 |
| 分片复制／未完成分片 | `upload_part_copy` `list_multipart_uploads` | 已实现 |
| 条件请求（含复制源条件） | `if_match~` 等可选参数 | 已实现 |
| 自动 MD5 / CRC64 读回 | `compute_md5~` `content_md5~` `object_crc64` `crc64_xz` | 已实现 |
| 存储类写入与回读 | `storage_class~`；`ObjectInfo`/`ObjectStat.storage_class` | 已实现 |
| 追加写／归档解冻 | `append_object` `restore_object` | 部分实现（解冻仅离线件） |
| 表单上传 | `post_object`（V4 默认，V1 兼容） | 已实现 |
| 软链接 | `put_symlink` `get_symlink` | 已实现 |
| 对象内查询（CSV / JSON） | `select_object_csv` / `select_object_csv_records` / `select_object_json` / `select_object_json_records`（官方帧协议解码，可选逐帧 CRC 校验） | 已实现 |
| Select 元数据索引 | `create_select_object_meta`（`csv/meta`、`json/meta`，解 Meta 帧取行/列/切分数） | 已实现（真桶 CSV） |
| 对象元数据（`HEAD ?objectMeta`） | `get_object_meta`（ETag／大小／可访问时间／版本号／CRC64／转储时间） | 已实现 |
| 列出版本（含删除标记） | `list_object_versions`（`?versions`，键标记＋版本标记成对翻页） | 已实现（离线件；真桶需多版本桶） |
| ListObjects V1 | `list_objects_v1`（`marker`／`NextMarker` 续页，与 V2 并存） | 已实现 |
| 追加写封存 | `seal_append_object`（`?seal&position=N`，N 为期望对象长度） | 已实现（离线件＋真桶探针 NA：账户未开通 SealAppendable） |
| 清理解冻副本 | `clean_restored_object`（`?cleanRestoredObject`） | 已实现（离线件；需已解冻对象） |
| CORS 预检 | `option_object`（`OPTIONS` ＋ `Origin`／`Access-Control-Request-Method`） | 已实现（离线件；需桶 CORS 规则） |
| 桶基础 | `create_bucket` `delete_bucket` `bucket_exists` | 已实现 |
| 桶配置读 | ACL／版本／CORS／标签／日志／网站／加密／生命周期／防盗链／策略／复制／清单／传输加速／自定义域／区域／桶信息／请求者付费／资源组 | 已实现 |
| 桶配置写 | 上述各族 `put_*` / `delete_*`（写读还原真桶档，含跨桶复制与桶加密/复制两处协议形状修复） | 已实现（清单/自定义域/资源组三族写侧需账户级前置，真桶档记 NA） |
| 桶统计（`?stat`） | `get_bucket_stat`（存储量/对象数/未完成分片/各存储类用量） | 已实现 |
| 策略公开态（`?policyStatus`） | `get_bucket_policy_status`（无策略时服务端回 404 `NoSuchBucketPolicy`） | 已实现 |
| 访问跟踪（`?accessmonitor`） | `get_bucket_access_monitor` `put_bucket_access_monitor` | 已实现（写读还原真桶绿） |
| 归档直读（`?bucketArchiveDirectRead`） | `get_bucket_archive_direct_read` `put_bucket_archive_direct_read` | 已实现（写读还原真桶绿） |
| 公共访问阻断（`?publicAccessBlock`） | 桶级 `get/put/delete_bucket_public_access_block`；账号级 `get/put/delete_public_access_block` | 已实现（桶级写读删真桶绿；账号级读真桶绿，写删离线件未真跑） |
| HTTPS 配置（`?httpsConfig`） | `get_bucket_https_config` `put_bucket_https_config`（TLS 版本＋可选加密套件） | 已实现（写读真桶绿） |
| 存储配额（`?quota`） | `get/put/delete_bucket_storage_quota` | 已实现（账号未开配额能力，真桶回 403 `BucketStorageQuotaDisabled`，记 NA） |
| 覆盖写规则（`?overwriteConfig`） | `get/put/delete_bucket_overwrite_config` | 已实现（写读删真桶绿） |
| 自定义日志字段（`?userDefinedLogFieldsConfig`） | `get/put/delete_user_defined_log_fields_config` | 已实现（写读删真桶绿） |
| 秒级复制 RTC（`?rtc`） | `put_bucket_rtc`（按复制规则 ID 开／关） | 已实现（离线件；真桶需已有复制规则） |
| 图片样式（`?style`） | `put_style` `get_style` `list_style` `delete_style` | 已实现（写读列删真桶绿） |
| 地域清单（`?regions`） | `describe_regions` | 已实现（真桶回 36 条） |
| 复制位置与进度 | `get_bucket_replication_location` `get_bucket_replication_progress` | 已实现（位置真桶回 61 条；进度需已有规则） |
| CNAME 令牌（`?cname&comp=token`） | `create_cname_token` `get_cname_token` | 已实现（离线件；真桶要域名归属校验） |
| 持久化处理（`POST` 表单） | `process_object`（`x-oss-process` 落盘，回执 JSON） | 已实现（账号未开持久化处理，真桶 405 记 NA） |
| 桶合规锁（`?worm`） | `get_bucket_worm` | 已实现（未建锁回 `None`，真桶绿） |
| 元数据索引状态（`?metaQuery`） | `get_meta_query_status` | 已实现（未开通回 `None`，真桶绿） |
| 访问点清单（`?accessPoint`） | `list_access_points` | 已实现（空表真桶绿） |
| 冗余转换清单（`?redundancyTransition`） | `list_bucket_data_redundancy_transition` | 已实现（空表真桶绿） |
| 大文件"一条式"上传（自动切分片） | `put_bytes_auto`（超阈值自动切分片，失败回收，`progress~` 按片回调） | 已实现 |
| 断点续传／传输管理器 | `put_bytes_resumable`（含 `compute_md5~` 每片带 Content-MD5）、`TransferManager`（上传/分片下载/跨桶搬运均带阈值/进度回调） | 已实现 |
| 请求层重试 | `RetryPolicy`＋`Client::with_retry`（指数退避＋封顶＋抖动；`POST` 与流式体永不重发；等待与随机源可注入；默认关闭） | 已实现 |
| 图片处理（`x-oss-process`） | `image` 包构造器＋`get_object` / `presigned_get_url` 的 `process~` | 已实现 |
| STS 临时凭据（`x-oss-security-token`） | `Credentials::with_security_token`（请求头、预签名查询串、PostObject 表单字段与 policy 条件） | 部分实现（缺 STS 凭据真桶） |

完整对标台账（官方基线、P0–P3、逐项证据）：[PARITY.md](PARITY.md)。

## 图片处理（x-oss-process）

处理动作在 OSS 服务端实时发生：`get_object` 与 `presigned_get_url` 都认 `process~` 参数，
参数串用 `image` 包的构造器拼（纯拼串，不做本地编解码；越界与未知值在构造期就拒）。
要用它，把 `"mldong/moon-oss/image" @image,` 加进你 `moon.pkg` 的 import 块：

```moonbit
test "图片处理参数与预签名：构造器拼串，x-oss-process 进签名" {
  let process = @image.ImageProcess::new()
    .auto_orient()
    .resize(w=Some(320))
    .quality(90)
    .format("webp")
    .text()
  assert_eq(
    process,
    "image/auto-orient,1/resize,w_320/quality,q_90/format,webp",
  )
  let credentials = @ossauth.Credentials::new("ak-example", "sk-example")
  let config = @ossconfig.Config::new(
    "https://oss-cn-hangzhou.aliyuncs.com",
    "cn-hangzhou",
    credentials,
  )
  let client = @sdk.Client::new(config, @transport.AsyncHttpTransport::new())
  let url = client.presigned_get_url("demo", "pic.jpg", process~)
  assert_true(
    url.find(
        "x-oss-process=image%2Fauto-orient%2C1%2Fresize%2Cw_320%2Fquality%2Cq_90%2Fformat%2Cwebp",
      )
      is Some(_),
  )
}
```

支持的动作：`resize`（p/w/h/l/s/模式/limit/color）、`crop`（w/h/x/y/九宫格）、`rotate`、
`quality`（绝对质量）、`format`（jpg/png/bmp/webp/gif/tiff/heic/avif）、`auto-orient`、
`style`（独立前缀，必须独占）。水印、二维码、文档处理等其它 `x-oss-process` 族不在本包。

## 与 S3 客户端的分工

同一个桶既能被 `moon-s3`（走 S3 兼容层）打到也能被本仓打到，但结论不互借：兼容层的对象写入
是通的，实测只在 canned ACL 写那一格被桶策略拒过（403）；本仓全程走原生协议。
判"某个形状 OSS 认不认"，这里只认真桶读数。

## 许可与参考来源

Apache-2.0（见 [LICENSE](LICENSE)）。仓库：<https://github.com/mldong/moon-oss>。
参考对象是阿里云 OSS 官方 API 参考（<https://help.aliyun.com/zh/oss/developer-reference/>）；
参考实现基线取官方 Go SDK `aliyun/alibabacloud-oss-go-sdk-v2`（Apache-2.0，
<https://github.com/aliyun/alibabacloud-oss-go-sdk-v2>），并交叉核对 Java SDK。操作命名、参数
形状与行为口径按官方文档与参考实现确定，协议细节以真桶实测为准；代码全部为 MoonBit 原创，
未移植或翻译任何第三方源码。依赖只有官方异步运行时 `moonbitlang/async` 与自维护工具库
`mldong/moon-hutool`（Apache-2.0）。
