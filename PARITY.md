# moon-oss · 官方 OSS SDK 对标台账

> 协议基线：[OSS API 参考](https://help.aliyun.com/zh/oss/developer-reference/)
> 参考实现：`aliyun/alibabacloud-oss-go-sdk-v2@v1.6.1`（2026-10-16）；交叉核对 Java `3.18.5`（2026-01-30）
> 本仓版本：`mldong/moon-oss@0.25.6`
> 当前公开面：130 个 `Client::` 方法（0.25.6，2026-12-17 复核；方法集与 0.25.1 相同）
> 状态：按基线逐行复核，证据列指向测试文件与真桶读数日期

## 1. 当前公开面

| ID | 能力族 | 官方操作 | 我们的方法 | 档 | 状态 | 证据/备注 |
|---|---|---|---|---|---|---|
| OSS-OBJ-001 | 对象 CRUD | PutObject / GetObject / HeadObject / DeleteObject / PutObjectCopy | `put_object` `get_object` `stat_object` `delete_object` `copy_object` | P0 | 真桶已验证 | `oss/live_test.mbt`、`oss/live_object_test.mbt`（2026-10-22 真桶绿） |
| OSS-OBJ-002 | 列举 | GetBucketV2（ListObjectsV2） | `list_objects` | P0 | 真桶已验证 | `oss/live_test.mbt`（2026-10-22 真桶绿） |
| OSS-OBJ-003 | 批量删除 | DeleteObjects | `delete_objects` | P0 | 真桶已验证 | `oss/delete_ops_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 真桶绿） |
| OSS-OBJ-004 | 表单上传（扩展） | PostObject | `post_object`（V4 默认，V1 兼容） | P3 | 真桶已验证 | 官方 Go V2 SDK 未暴露 PostObject；本仓作为浏览器表单扩展实现，V4 与 V1 均真桶绿（2026-10-22） |
| OSS-OBJ-005 | 对象标签 | Put/Get/DeleteObjectTagging | `put_object_tagging` `get_object_tagging` `delete_object_tagging` | P0 | 真桶已验证 | `oss/tagging_ops_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 真桶绿） |
| OSS-OBJ-007 | 条件请求 | If-Match/If-None-Match + If-Modified-Since/If-Unmodified-Since + 复制源条件 | `put_object` `get_object` `stat_object` `delete_object` `copy_object` `upload_part_copy` 的可选参数 | P0 | 真桶已验证 | `oss/object_options_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 真桶绿） |
| OSS-OBJ-013 | 校验和 | CRC64 读回（`x-oss-hash-crc64ecma`） | `crc64_xz` `crc64_decimal` `object_crc64` | P0 | 真桶已验证 | `oss/checksum_ops_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 与真桶头逐位相同） |
| OSS-MPU-001 | 分片 | Initiate / UploadPart / ListParts / Complete / Abort | `create_multipart_upload` `upload_part` `list_parts` `complete_multipart_upload` `abort_multipart_upload` | P0 | 真桶已验证 | `oss/live_test.mbt`（2026-10-22 真桶绿） |
| OSS-MPU-002 | 分片复制 | UploadPartCopy | `upload_part_copy` | P0 | 真桶已验证 | `oss/multipart_extra_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 真桶绿） |
| OSS-MPU-003 | 未完成分片 | ListMultipartUploads | `list_multipart_uploads` | P0 | 真桶已验证 | `oss/multipart_extra_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 真桶绿） |
| OSS-PRE-001 | 预签名 | 查询串 V4 签名（GET/PUT） | `presigned_get_url` `presigned_put_url` | P0 | 真桶已验证 | `oss/live_test.mbt`（2026-10-22 真桶绿） |
| OSS-ACL-001 | 对象 ACL | GetObjectACL / PutObjectACL | `get_object_acl` `put_object_acl` | P0 | 真桶已验证 | `oss/live_test.mbt`（2026-10-22 真桶绿）；canned 三档 |
| OSS-BKT-001 | 服务级列举 | ListBuckets | `list_buckets` | P1 | 真桶已验证 | `oss/live_test.mbt`（2026-10-22 真桶绿） |
| OSS-BKT-002 | 桶基础 | PutBucket / DeleteBucket / HeadBucket | `create_bucket` `delete_bucket` `bucket_exists` | P1 | 真桶已验证 | `bucket_exists` 2026-10-22 真桶绿；建/删桶 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）：自命名桶整个生命周期） |
| OSS-BKT-003 | 桶 ACL | GetBucketACL / PutBucketACL | `get_bucket_acl` `put_bucket_acl` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿；写 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）；公共档被账户级 Block Public Access 拒，闭环用同值写读环，对象 ACL 腿同款处置） |
| OSS-BKT-005 | 版本控制 | GetBucketVersioning / PutBucketVersioning | `get_bucket_versioning` `put_bucket_versioning` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿；写 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）：自建桶 Enabled 写读，随桶删除还原——版本控制无关闭档，不碰共享桶） |
| OSS-OBJ-012 | 归档解冻 | RestoreObject | `restore_object` | P1 | 已实现 | `oss/restore_ops_wbtest.mbt`；真桶待补（需归档对象） |
| OSS-BKT-004 | CORS | Get/Put/DeleteBucketCORS | `get_bucket_cors` `put_bucket_cors` `delete_bucket_cors` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿（无配置回空）；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）） |
| OSS-OBJ-014 | 对象元数据（HEAD ?objectMeta） | GetObjectMeta | `get_object_meta` | P1 | 已实现 | 离线桩测 `oss/extra_ops_test.mbt`；真桶 2026-12-09 绿 |
| OSS-OBJ-015 | 列出版本（含删除标记） | ListObjectVersions | `list_object_versions` | P1 | 已实现 | 离线件；真桶需多版本桶（专用桶可开） |
| OSS-OBJ-016 | ListObjects V1 | ListObjects（V1） | `list_objects_v1` | P1 | 真桶已验证 | 2026-12-09 真桶绿（marker/NextMarker） |
| OSS-OBJ-017 | 追加写封存 | SealAppendObject | `seal_append_object` | P1 | 已实现（真桶 NA） | `?seal&position=N`；账户回 `OperationNotSupported: SealAppendable`，按 NA 档记 |
| OSS-OBJ-018 | 清理解冻副本 | CleanRestoredObject | `clean_restored_object` | P1 | 已实现 | 离线件；真桶需已解冻对象 |
| OSS-OBJ-019 | CORS 预检（OPTIONS） | OptionsObject | `option_object` | P1 | 已实现 | 离线件；真桶需桶 CORS 规则 |
| OSS-OBJ-020 | Select 元数据索引 | CreateSelectObjectMeta | `create_select_object_meta` | P1 | 真桶已验证 | 2026-12-09 真桶绿：CSV 索引 status=200、rows=3、cols=2；帧型 8388614/8388615 |

## 2. 缺口台账

### P0 · 数据面核心

| ID | 官方操作 | 我们的方法 | 状态 | 备注 |
|---|---|---|---|---|
| OSS-OBJ-006 | x-oss-storage-class（存储类） | 写入 `put_object`/`copy_object`/`create_multipart_upload`；回读 `stat_object`/`list_objects` | 真桶已验证 | 2026-10-22 真桶绿；`ObjectStat`/`ObjectInfo` 已加 `storage_class` 字段，需抬版本 |
| OSS-OBJ-008 | Content-MD5 / CRC64 | `put_object` / `upload_part` 收 `content_md5~` 或 `compute_md5~`；读回 `object_crc64` | 真桶已验证 | 自动 MD5 2026-10-22 真桶绿；CRC64 读回见 OSS-OBJ-013（CRC-64/XZ，与桶侧响应头逐位相同） |

### P1 · 控制面与厂商数据面扩展

| ID | 能力/官方操作 | 我们的方法 | 档 | 状态 | 证据/备注 |
|---|---|---|---|---|---|
| OSS-OBJ-009 | 追加写（AppendObject） | `append_object` | P1 | 真桶已验证 | `oss/append_ops_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22） |
| OSS-OBJ-010 | 软链接（Put/GetSymlink） | `put_symlink` `get_symlink` | P1 | 真桶已验证 | `oss/symlink_ops_wbtest.mbt`、`oss/live_extra_test.mbt`（2026-10-22 建链读目标、经链接取回正文） |
| OSS-OBJ-011 | 对象内查询（SelectObject） | `select_object_csv` `select_object_csv_records` `select_object_json` `select_object_json_records` `select_records` `select_decode` `select_verify_crc` | P1 | 已实现 | 2026-12-01 真桶绿：CSV 与 JSON（LINES）真解出 Records、`enable_payload_crc` 逐帧校验通过。解码器按官方帧协议（Version/Frame-Type/Payload-Length/Header-Checksum/Payload/Payload-Checksum，Data=8388609、Continuous=8388612、End=8388613）；`OutputRawData=false` 显式钉帧模式——真桶实测不指定时服务端直接回裸数据（旧版"已解出 Records"实为裸数据误读，本轮拆穿并修）；`Options`（跳行容忍度）可选下发；压缩官方枚举仅 None|GZIP（BZIP2 不在 SelectObject 枚举里） |
| OSS-BKT-006 | 桶标签（Get/Put/DeleteBucketTagging） | `get_bucket_tagging` `put_bucket_tagging` `delete_bucket_tagging` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）） |
| OSS-BKT-007 | 桶日志（Get/Put/DeleteBucketLogging） | `get_bucket_logging` `put_bucket_logging` `delete_bucket_logging` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）：自建目标桶，测完即删） |
| OSS-BKT-008 | 生命周期（Get/Put/DeleteBucketLifecycle） | `get_bucket_lifecycle` `put_bucket_lifecycle` `delete_bucket_lifecycle` | P1 | 真桶已验证 | 读 2026-10-22 真桶绿（1 条规则）；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）） |
| OSS-BKT-015 | 防盗链（Referer） | `get_bucket_referer` `put_bucket_referer` | P1 | 真桶已验证 | 读 2026-10-22 真桶绿（白名单 0 条）；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）） |
| OSS-BKT-013 | 网站托管（Get/Put/DeleteBucketWebsite） | `get_bucket_website` `put_bucket_website` `delete_bucket_website` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）；桶配置连写会撞 409 冷却，腿内带 cooldown 重试） |
| OSS-BKT-009 | 复制（Get/Put/DeleteBucketReplication） | `get_bucket_replication` `put_bucket_replication` `delete_bucket_replication` | P1 | 真桶已验证 | 读 2026-10-22 真桶绿（未配置回 None）；写删 2026-12-01 真桶绿并拆穿两处协议形状——put 需 `PrefixSet` 包裹＋小写枚举（裸 `Prefix` 回 400 MalformedXML）、delete 需 `ReplicationRules` 根（`ReplicationConfiguration` 根回 400）；put 后 starting、删后 closing 是异步过渡态 |
| OSS-BKT-017 | 清单（Inventory 四件） | `put_bucket_inventory` `get_bucket_inventory` `delete_bucket_inventory` `list_bucket_inventories` | P1 | 部分真桶 | 真桶 list 空表 404 落空数组、缺失 id 回 None（2026-10-22）；写记 NA（PutBucketInventory 需 RAM 角色 ARN，见写侧档分档说明） |
| OSS-BKT-014 | 服务端加密（Get/Put/DeleteBucketEncryption） | `get_bucket_encryption` `put_bucket_encryption` `delete_bucket_encryption` | P1 | 真桶已验证 | GET 2026-10-22 真桶绿；写读还原 2026-12-01 真桶绿并拆穿根元素——OSS 用 `ServerSideEncryptionRule`（S3 形两种根都回 400 MalformedXML） |
| OSS-BKT-010 | 桶策略（Get/Put/DeleteBucketPolicy） | `get_bucket_policy` `put_bucket_policy` `delete_bucket_policy` | P1 | 真桶已验证 | 读 2026-10-22 真桶绿（未配置回 None）；写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）；公共放行策略被账户级 Block Public Access 拒，闭环用 Deny 语句） |
| OSS-BKT-016 | 对象锁（Object Lock） | — | P1 | 不纳入 | 官方 Go V2 基线无 Object Lock API（走 WORM 另一族） |
| OSS-BKT-011 | 传输加速（Get/PutBucketTransferAcceleration） | `get_bucket_transfer_acceleration` `put_bucket_transfer_acceleration` | P1 | 真桶已验证 | 读 2026-10-22 真桶绿（未配置回 None）；写读还原 2026-12-01 真桶绿（disabled 档写读，不开加速不烧钱） |
| OSS-BKT-018 | 自定义域（List/Put/DeleteCname） | `list_bucket_cnames` `put_bucket_cname` `delete_bucket_cname` | P1 | 部分真桶 | 读 2026-10-22 真桶绿（1 条 CNAME）；写记 NA（需域名 TXT 归属校验，无法在 CI 自动完成，见写侧档分档说明） |
| OSS-BKT-019 | 资源组（Get/PutBucketResourceGroup） | `get_bucket_resource_group` `put_bucket_resource_group` | P1 | 部分真桶 | 读 2026-10-22 真桶绿（rg-acfmw…）＋2026-12-01 只读探针真桶绿；写记 NA（需资源组 ID，见写侧档分档说明） |
| OSS-BKT-012 | 区域/桶信息/请求者付费（Location/Info/RequestPayment） | `get_bucket_location` `get_bucket_info` `get_bucket_request_payment` `put_bucket_request_payment` | P1 | 真桶已验证 | 三项读 2026-10-22 真桶绿（location/region=oss-cn-zhangjiakou、payer=BucketOwner）；请求者付费写读还原 2026-12-01 真桶绿（`oss/live_bucket_write_test.mbt`（2026-12-01 写侧真桶档，专用桶 mldong-write-test）） |
| OSS-BKT-020 | QoS | — | P1 | 不纳入 | 官方 Go V2 基线无 QoS 方法 |

### P2 · 便利/安全层

| ID | 能力 | 状态 | 备注 |
|---|---|---|---|
| OSS-SEC-001 | STS 临时凭据（`x-oss-security-token`） | 部分实现 | 请求头 + 预签名查询串（`security-token`）+ PostObject 表单字段与 policy 条件都已接；缺 STS 凭据未真桶 |
| OSS-CNV-001 | 传输管理器（上传/下载/跨桶搬运）：`TransferManager::upload` `download` `copy_to`（持阈值/进度/续传状态） | 真桶已验证 | 2026-10-24 真桶绿：分片上传+进度、分片 Range 下载拼接、跨桶分片复制 |
| OSS-CNV-002 | TransferManager / 分页器 / 重试策略 | 已实现 | 翻页器、进度回调（`progress~`）、断点续传（`put_bytes_resumable`，含 `compute_md5~` 每片 Content-MD5）、`TransferManager` 上传/分片下载/跨桶搬运均已落且真桶绿（`live_extra_test.mbt` 三条「真桶·…」腿）；请求层重试已落：`RetryPolicy`＋`Client::with_retry`（默认关闭；可重试＝传输层 `Network`/`Timeout` 与 408/429/5xx，`POST` 与流式体永不重发；指数退避＋封顶＋可选抖动，等待与随机源显式注入；耗尽的最终错误带尝试次数）——重发/退避语义钉在离线桩测（`retry_test.mbt`），真桶腿开着策略走通（`live_object_test.mbt`「重试策略开着走通」） |

### P3 · 可选模块

| ID | 能力 | 状态 | 备注 |
|---|---|---|---|
| OSS-EXT-001 | 图片处理（`x-oss-process` image/style） | 已实现 | `image` 扩展包：`ImageProcess::new().resize/crop/rotate/quality/format/auto_orient/style().text()`；`get_object(process~)`、`presigned_get_url(process~)`。2026-12-01 真桶绿：1x1 PNG 上 `resize,w_1,h_1` 与 `format,webp` 各取一次（webp 回 `image/webp`）；构造器输出逐字对齐官方示例（resize `p_50`、crop 起点/九宫格），越界与未知值构造期拒。范围：不做本地转码；水印/二维码/文档处理/LiveChannel 不覆盖；crop 的 g_face/g_auto（需 IMM 绑定）与相对质量明确不做 |
| OSS-EXT-002 | LiveChannel | 未开始 | 独立产品线 |
| OSS-EXT-003 | Vectors / Tables / AI VibeFlow | 未开始 | 独立产品线，不计入存储 SDK |

### P2 · B2/B3 已落地项（逐项；其余 B2/B3 操作按 §5.2 组表暂缓）

| 官方操作 | 我们的方法 | 状态 | 证据/备注 |
|---|---|---|---|
| GetBucketStat | `get_bucket_stat` | 真桶已验证 | 真桶读数见 `live_extra_test.mbt` B2 腿（storage/objects/mpu） |
| GetBucketPolicyStatus | `get_bucket_policy_status` | 已实现 | 离线件；真桶接口可读 |
| GetBucketAccessMonitor | `get_bucket_access_monitor` | 真桶已验证 | 写读还原真桶绿 |
| PutBucketAccessMonitor | `put_bucket_access_monitor` | 真桶已验证 | 同上 |
| GetBucketHttpsConfig | `get_bucket_https_config` | 真桶已验证 | 写读 TLS 两档真桶绿 |
| PutBucketHttpsConfig | `put_bucket_https_config` | 真桶已验证 | 同上 |
| GetBucketPublicAccessBlock | `get_bucket_public_access_block` | 真桶已验证 | 桶级写读删真桶绿 |
| PutBucketPublicAccessBlock | `put_bucket_public_access_block` | 真桶已验证 | 同上 |
| DeleteBucketPublicAccessBlock | `delete_bucket_public_access_block` | 真桶已验证 | 同上 |
| GetPublicAccessBlock | `get_public_access_block` | 真桶已验证 | 账号级读真桶绿 |
| PutPublicAccessBlock | `put_public_access_block` | 已实现 | 离线件；账号级写未真跑 |
| DeletePublicAccessBlock | `delete_public_access_block` | 已实现 | 离线件；账号级删未真跑 |
| GetBucketArchiveDirectRead | `get_bucket_archive_direct_read` | 真桶已验证 | 写读还原真桶绿 |
| PutBucketArchiveDirectRead | `put_bucket_archive_direct_read` | 真桶已验证 | 同上 |
| GetBucketStorageQuota | `get_bucket_storage_quota` | 已实现 | 真桶 403 `BucketStorageQuotaDisabled` 记 NA |
| PutBucketStorageQuota | `put_bucket_storage_quota` | 已实现 | 离线件；账号未开配额 |
| DeleteBucketStorageQuota | `delete_bucket_storage_quota` | 已实现 | 离线件；账号未开配额 |
| GetBucketOverwriteConfig | `get_bucket_overwrite_config` | 真桶已验证 | 写读删真桶绿 |
| PutBucketOverwriteConfig | `put_bucket_overwrite_config` | 真桶已验证 | 同上 |
| DeleteBucketOverwriteConfig | `delete_bucket_overwrite_config` | 真桶已验证 | 同上 |
| GetUserDefinedLogFieldsConfig | `get_user_defined_log_fields_config` | 真桶已验证 | 写读删真桶绿 |
| PutUserDefinedLogFieldsConfig | `put_user_defined_log_fields_config` | 真桶已验证 | 同上 |
| DeleteUserDefinedLogFieldsConfig | `delete_user_defined_log_fields_config` | 真桶已验证 | 同上 |
| PutBucketRtc | `put_bucket_rtc` | 已实现 | 离线件；真桶需已有复制规则 |
| PutStyle | `put_style` | 真桶已验证 | 写读列删真桶绿 |
| GetStyle | `get_style` | 真桶已验证 | 同上 |
| ListStyle | `list_style` | 真桶已验证 | 同上 |
| DeleteStyle | `delete_style` | 真桶已验证 | 同上 |
| DescribeRegions | `describe_regions` | 真桶已验证 | 真桶回 36 条 |
| GetBucketReplicationLocation | `get_bucket_replication_location` | 真桶已验证 | 真桶回 61 条 |
| GetBucketReplicationProgress | `get_bucket_replication_progress` | 已实现 | 离线件；真桶需已有复制规则 |
| CreateCnameToken | `create_cname_token` | 已实现 | 离线件；真桶需域名归属校验 |
| GetCnameToken | `get_cname_token` | 已实现 | 离线件；真桶需域名归属校验 |
| ProcessObject | `process_object` | 已实现 | 离线件＋真桶 405 记 NA |
| GetBucketWorm | `get_bucket_worm` | 真桶已验证 | 未建锁回 `None`，真桶绿 |
| GetMetaQueryStatus | `get_meta_query_status` | 真桶已验证 | 未开通回 `None`，真桶绿 |
| ListAccessPoints | `list_access_points` | 真桶已验证 | 空表真桶绿 |
| ListBucketDataRedundancyTransition | `list_bucket_data_redundancy_transition` | 真桶已验证 | 空表真桶绿 |

## 3. 不适用/边界

| 项 | 结论 | 理由 |
|---|---|---|
| Path-style 寻址 | 不适用 | OSS 仅收 virtual-hosted；真桶实测 path 一律 403 |
| 细粒度 ACL grant | 待复核 | 官方 S3 兼容表只列三档 canned ACL；原生 grant 面按基线再确认 |
| 桶创建/删除 | 纳入 P1，但不对 file-storage 门面开放 | 账号级动作，误用代价高 |
| README 的 S3 写入侧表述 | 已修正（2026-12-01） | 原 `README.md:7` 写“S3 兼容层写入侧会被授权层拒”；现按实测改为对象写入通、仅 canned ACL 写 403 |

## 4. 下一批

上一批（0.21.0，2026-12-01 发布）四件已全部落地：请求层重试策略、SelectObject 的 JSON 输入与 CRC 校验、
`x-oss-process` 图片处理扩展包、桶配置写侧真桶档（11 族写→读回→还原闭环）。下一批按现读缺口排：

1. STS 临时凭据真桶档：请求头与预签名查询串两条出口都已接，缺一次带真实 STS 凭据的端点复跑（OSS-SEC-001）。
2. 三族写侧的账户级前置：清单需 RAM 角色 ARN、自定义域需 CNAME 的 TXT 归属校验、资源组需可用资源组 ID；
   前置补齐后把 OSS-BKT-017/018/019 从「部分真桶」抬到写侧闭环。
3. 细粒度 ACL grant 面按 Go/Java 基线复核（§3 现记「待复核」）。
4. 工具链工装：已随 0.21.1 收口——CI 的 SKIP 哨兵改查 wasm／native 两档输出，写侧缺
   `OSS_WRITE_BUCKET` 也打同一枚哨兵串，承重读数并入 13 行 `bucket-write <族> ok`；
   README 补错误四臂接法、写桶变量、复跑提示与示例工作目录前提。
5. 明确不做：LiveChannel、Vectors／Tables／AI VibeFlow 属独立产品线，不计入存储 SDK。

## 5. 与 Go v1.6.1 的全量对照（2026-12-09 现读）

口径：拉 `aliyun/alibabacloud-oss-go-sdk-v2@v1.6.1` 源码树，扫 `oss/api_op_*.go` 里全部
`func (c *Client) Xxx(` ＝ **164 个官方方法**；本仓公开面按**该日时点**从 `oss/pkg.generated.mbti`
现读＝ **85 个 `Client::` 方法**。逐名比对后：**12 个只是命名不同（已覆盖）**，**90 个真缺口**。
（另有一处语义差：官方 `ListObjects`＝V1，本仓 `list_objects` 走的是 V2。）
**本节是 0.21.1 时点的快照**：0.22.0–0.25.0 又补了 45 个方法（B1 7＋B2 两批 33＋进阶读侧 5），
现读公开面 130——缺口数要按文首那行与 §5.2 各组「已补齐」标注重算，别直接拿下面这 90 减 85。

### 5.1 已覆盖但命名不同（12）

| 官方 | 本仓 | 官方 | 本仓 |
|---|---|---|---|
| `DeleteMultipleObjects` | `delete_objects` | `SelectObject` | `select_object_csv`/`_json` |
| `HeadObject` | `stat_object` | `ListCname` | `list_bucket_cnames` |
| `InitiateMultipartUpload` | `create_multipart_upload` | `PutCname` | `put_bucket_cname` |
| `PutBucket` | `create_bucket` | `DeleteCname` | `delete_bucket_cname` |
| `GetBucketTags` | `get_bucket_tagging` | `ListBucketInventory` | `list_bucket_inventories` |
| `PutBucketTags` | `put_bucket_tagging` | `DeleteBucketTags` | `delete_bucket_tagging` |

### 5.2 真缺口（90），按族分组

| 组 | 官方操作 | 前置／可测性 | 建议批次 |
|---|---|---|---|
| G1 对象面补齐（6） | `GetObjectMeta` `SealAppendObject` `CleanRestoredObject` `OptionObject` `CreateSelectObjectMeta` `ListObjectVersions` | 前四项本机桶可测；后两项需对象（Select）／多版本桶 | B1 |
| G2 处理与管道（5） | `ProcessObject` `AsyncProcessObject` `InvokeOperation` `WriteGetObjectResponse` `DoDataPipeLineAction` | 前两项可测（`x-oss-process` 持久化）；后三项要开通数据管道／FC 访问点 | 前两项归 B2，后三项不纳入 |
| G3 桶统计与安全态（6） | `GetBucketStat` `GetBucketPolicyStatus` `GetBucketAccessMonitor` `PutBucketAccessMonitor` `GetBucketHttpsConfig` `PutBucketHttpsConfig` | 全部可测（写侧走专用测试桶） | **G3 六项已全部补齐：前四项 0.23.0，HttpsConfig 两件写读真桶绿** |
| G4 公共访问阻断（6） | `GetBucketPublicAccessBlock` `PutBucketPublicAccessBlock` `DeleteBucketPublicAccessBlock` `GetPublicAccessBlock` `PutPublicAccessBlock` `DeletePublicAccessBlock` | 桶级可测；账号级三个要账号管理员权限 | **已补齐（0.23.0）：桶级写读删真桶绿；账号级读真桶绿，写删未真跑（离线件）** |
| G5 桶配置补齐（12） | `GetBucketArchiveDirectRead` `PutBucketArchiveDirectRead` `GetBucketStorageQuota` `PutBucketStorageQuota` `DeleteBucketStorageQuota` `GetBucketOverwriteConfig` `PutBucketOverwriteConfig` `DeleteBucketOverwriteConfig` `GetUserDefinedLogFieldsConfig` `PutUserDefinedLogFieldsConfig` `DeleteUserDefinedLogFieldsConfig` `PutBucketRtc` | 均可测（写侧专用桶，RTC 记 NA 或 disable 档） | **已补齐（0.24.0）：配额写侧因账号未开记 NA；RTC 走离线件（`bucket_misc_test.mbt`，真桶需已有复制规则）** |
| G6 样式/区域/复制/CNAME 令牌（9） | `PutStyle` `GetStyle` `ListStyle` `DeleteStyle` `DescribeRegions` `GetBucketReplicationLocation` `GetBucketReplicationProgress` `CreateCnameToken` `GetCnameToken` | 样式四件可测；区域与复制两件可测；CNAME 令牌要域名 | **已补齐（0.24.0）：样式/区域/位置真桶绿** |
| G7 访问点 AccessPoint（19） | `CreateAccessPoint` `ListAccessPoints` `GetAccessPoint` `DeleteAccessPoint` `Get/Put/DeleteAccessPointPolicy` `Get/Put/DeleteAccessPointPublicAccessBlock` `Create/Get/Delete/ListAccessPointsForObjectProcess` `Get/PutAccessPointConfigForObjectProcess` `Get/Put/DeleteAccessPointPolicyForObjectProcess` | 要账户开通访问点且区域支持；多数只能离线件 | B3 |
| G8 WORM/对象锁（11） | `InitiateBucketWorm` `AbortBucketWorm` `CompleteBucketWorm` `ExtendBucketWorm` `GetBucketWorm` `Get/PutBucketObjectWormConfiguration` `Get/PutObjectRetention` `Get/PutObjectLegalHold` | 要合规 Retention 能力；写侧一次性不可逆，只能离线件＋读侧探针 | B3 |
| G9 MetaQuery/元数据表（10） | `OpenMetaQuery` `CloseMetaQuery` `GetMetaQueryStatus` `DoMetaQuery` `DoMetaQueryAction` `Create/Get/DeleteBucketMetadataConfiguration` `UpdateBucketMetadataInventoryTableConfiguration` `UpdateBucketMetadataJournalTableConfiguration` | 要开通 MetaQuery（按量计费）；离线件为主 | B3 |
| G10 冗余转换（5） | `CreateBucketDataRedundancyTransition` `GetBucketDataRedundancyTransition` `ListBucketDataRedundancyTransition` `DeleteBucketDataRedundancyTransition` `ListUserDataRedundancyTransition` | 要同城冗余账户能力；且转换按量计费 | B3 |
| G11 云盒（1） | `ListCloudBoxes` | 要购买云盒；普通账号回空表或拒绝 | B3 |

### 5.3 批次计划

- **B1 对象面补完（7 项）—— 已完成**（0.22.0，2026-12-09）：G1 六件＋`ListObjects` V1 全部落地，
  离线 8 条＋真桶 4 条；`seal_append_object` 因账户未开 SealAppendable 记 NA。
- **B2 桶级配置补完**（33 项：G3+G4+G5+G6）：一条 JSON/XML 读写链，写侧沿用「写→读回→还原」
  与 `cooldown_retry`；桶级 G4 写读删真桶绿，账号级 `get_public_access_block` 真桶读绿，
  `put/delete_public_access_block` 保留离线件未真跑。
- **B3 企业能力**（46 项：G7–G11）：全部要账户级开通或计费，先出离线件＋读侧探针，
  写侧记 NA 并在 README 进度表逐条标注。
- **B4 处理与管道**（3 项）：`InvokeOperation`/`WriteGetObjectResponse`/`DoDataPipeLineAction` 属数据管道与 FC 产品线，不纳入；`ProcessObject`/`AsyncProcessObject` 两件随 B2 一起做。

### 5.4 账号能力探针（2026-12-09 现读，决定 B2/B3 能不能真跑）

拿仓库凭据对现有桶逐族打只读入口，**状态码即能力读数**（404/405 多表示"接口在、当前没配置"，
403 才是"能力没开或没权限"）：

| 族 | 现读 | 含义 |
|---|---|---|
| `?stat` / `?policyStatus` / `?accessmonitor` / `?publicAccessBlock` | 200 | 可直接实现并真桶验 |
| `?bucketArchiveDirectRead` / `?style` / `?replicationLocation` / `?redundancyTransition` | 200 | 同上 |
| `?httpsConfig` / `?overwriteConfig` / `?userDefinedLogFieldsConfig` | 404 NoSuch… | 接口在、桶上未配置，写读可验 |
| `?replicationProgress` | 404 NoSuchReplicationConfiguration | 需先配复制规则再读 |
| `?worm` | 404 NoSuchWORMConfiguration | 接口在；建锁不可逆，需专用桶 |
| `?objectWorm` | 405 ObjectWormNotSupported | 桶级对象锁不支持 |
| `?legalHold` / `?retention` | 404 NoSuch…Configuration | 接口在、对象未设，可写读 |
| `?metaQuery` | 404 MetaQueryNotExist | 接口在，`OpenMetaQuery` 按量计费 |
| `?quota` | 403 BucketStorageQuotaDisabled | 账号未开配额，写侧记 NA |
| `?cloudboxes` | 403 AccessDenied | 无云盒，记 NA |
| `?accessPoint`（服务级） | 200 | 账号支持访问点，可继续 |
| `?regions`（服务级） | 200 | 可读 |
| `?publicAccessBlock`（账号级） | 200 | 只读真桶绿；写删保留离线件未真跑 |

### 5.5 按"CI 可测"收口（2026-12-09，owner 口径）

owner 定调："保证 CI 可测；需要额外人员/额外配置的，暂时不考虑。"据此把剩余缺口分两档：

- **已实现且 CI 可验**（本轮新增）：`process_object`（持久化处理，账号 405 → NA）、
  `get_bucket_worm`（未建锁 → None）、`get_meta_query_status`（未开通 → None）、
  `list_access_points`／`list_bucket_data_redundancy_transition`（空表可验）。
- **暂不纳入（需额外配置/付费/不可逆）**：`InitiateBucketWorm` 等 WORM 写侧（合规锁不可逆）、
  `OpenMetaQuery`（按量计费）、`CreateAccessPoint` 系列（需访问点开通与 VPC）、
  `CreateBucketDataRedundancyTransition`（计费且改写冗余类型）、`AsyncProcessObject`（需 IMM）、
  `ListCloudBoxes`（需购买云盒）、存储配额写侧（账号未开）、
  `InvokeOperation`／`WriteGetObjectResponse`／`DoDataPipeLineAction`（数据管道与 FC 产品线）。
  这些在 README 进度表里不占"待开发"，按"暂缓"记。
