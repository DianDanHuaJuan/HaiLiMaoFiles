# 海狸猫文件 P2P 合并实施规划

> 依据文档：《P2P对等架构合并方案.md》《P2P网络模型方案.md》《Syncthing式信任机制方案.md》（同目录，均已同步修订）
> 本文是**唯一实施基准**，后续变更只改本文档。
>
> **2026-09-01 重大修订**（覆盖 2026-08-30 版，矛盾处以本版为准）：
> ① 互传从 relay 附属功能提升为**设备间基础能力**，与 NAS 服务开关无关；
> ② **中转存储转发彻底移除**，互传固定纯 P2P 直连，对端离线时存发送方 outbox；
> ③ 发现机制主通道由 NSD/mDNS 改为**应用层 UDP 组播**（LocalSend 式）；
> ④ 实施计划由六阶段调整为**五阶段**。
>
> 基座仓库：`d:\tmp\diubangNASServer_Android`（包名 `com.diubang.nasserver` 不变，老服务端用户可覆盖安装）
> 移植来源：`D:\tmp\DiuBangNASClient`（应用壳、功能页 UI、备份调度、传输队列）

---

## 一、决策全集（2026-09-01）

| # | 决策项 | 结论 |
|---|---|---|
| 1 | 总体架构 | 方案 C：去角色化，「能力 + 授权」，每设备内置 HTTP 服务端与客户端 |
| 2 | 信任模型 | Syncthing 式单层信任：自签证书指纹即身份，peer 表（指纹 → 名称 + 授权） |
| 3 | 连接模型 | 无常连：设备列表零连接，进入设备主页才建立 1 条 WebSocket（TLS + 指纹校验），退出主页或空闲超时断开 |
| 4 | **互传定位** | **设备间基础功能：任何两台设备均可 P2P 直连互传，与 NAS 服务开关无关** |
| 5 | **中转** | **彻底移除**：删除服务器中转存储转发全套（store-and-forward），互传固定纯 P2P 直连；对端不在线时存发送方 outbox |
| 6 | Outbox | 纯元数据零拷贝：只存待发文件路径/大小/SHA-256/缩略图引用 + 目标 peer；无容量限制，有 TTL；过期/失败后记录转历史保留，不删除 |
| 7 | 通知与确认 | Offer-Accept：双方互联后对端才被告知有待收内容；缩略图免确认直发；原图/原视频/其他文件须接收方点击确认后才开始传输 |
| 8 | **待发感知** | UDP announce 的 `pend` 粗标志 + **pending 询问端点**（`GET /api/v1/transfer/pending`，mTLS + peer 表校验）：接收方上线/打开设备列表时对在线已配对设备瞬时询问 |
| 9 | **发现机制** | **应用层 UDP 组播 announce（LocalSend 式）为主通道 + NSD 兼容监听（仅显示旧版服务端、提示升级）+ 扫码/手动 IP 兜底** |
| 10 | **服务开关** | **仅控制 NAS 服务能力集**（文件浏览 `/dav/fs`、媒体库 `/dav/library`、缩略图、HLS、备份接收、dashboard）；互传、设备信息、配对是**常驻基础能力**，不受开关控制 |
| 11 | 配对 | NASPAIR4：单次扫码双向写 peer 表（扫码方在 enroll 请求中携带自己的指纹，被扫方同时写入本机 peer 表） |
| 12 | 旧版兼容 | **断代不兼容**：只认指纹认证（mTLS + peer 表），旧 JWT token / 设备注册表体系直接删除。**推论：旧 APP 与新 APP 双向不可互通**（旧 APP 过不了新认证，新 APP 无旧 token 也连不上旧服务端），所有设备需同批升级 |
| 13 | 基座仓库 | `diubangNASServer_Android`（服务端仓库）；客户端仓库作为移植来源 |
| 14 | 备份容错 | 备份执行时目标 peer 不在线 → 本次跳过并留失败记录，下个调度周期补跑 |
| 15 | 范围约束 | 仅局域网；不做公网穿透、打洞、公网中继（保留未来「家庭中枢」模式演进路径） |

### 修订记录（相对 2026-08-30 版）

- 决策 4/5：互传基础化 + 中转移除。早期「NAS 设备条件中转」「直连优先 + 中转混合」方案**作废**。
- 决策 8/9：待发感知与发现机制更新。原 NSD TXT `pend` 方案**作废**（Android NSD 不支持动态改 TXT，改字段须注销重注册导致列表抖动）。
- 决策 10：服务开关语义收窄——原「开关 = 启动本机 shelf 服务」改为「开关 = 挂载 NAS 路由集」；互传所需最小服务常驻。
- 五阶段计划取代六阶段计划（原阶段 3「FileProvider 聚合浏览」与阶段 5「备份对等化」合并为新阶段 4）。

### 派生设计结论

- **删除面**：中转存储（staging/seal/TTL 72h/20GB 配额/清扫器）、`/dav/relay` 中转路由、JWT 签发校验全套、refresh token、设备注册表、旧服务器列表信任逻辑、客户端 relay 下载拉取侧。
- **聊天式互传无需写授权**：接收方点击确认 = 同意写入本地，offer 只需发送方对「被报价文件集」的读权限；per-peer **写授权**仅用于备份场景。
- **每设备常驻最小 HTTP 服务**：仅互传端点 + 设备信息 + 配对端点，不含 NAS 路由——这是纯直连互传的物理基础，也使 UDP 发现监听 socket 无额外进程代价。
- **无常连的已知情代价**：远端事件无推送，仅在双方互联会话内通告 + 设备列表 pend 角标/询问端点补偿。架构不阻塞未来恢复单条推送通道。

---

## 二、目标架构（四层）

```
┌────────────────────────────────────────────────────┐
│ UI 层：设备列表 · 聊天互传页 · 文件浏览 · 备份 · 设置  │
├────────────────────────────────────────────────────┤
│ 互传层（基础能力，永远在线，与开关无关）                │
│ offer-accept · outbox · 聊天消息 · 收件箱 · 缩略图    │
│ 走: P2P 直连（WebDAV PUT/GET/Range + WS 事件）        │
├────────────────────────────────────────────────────┤
│ NAS 能力层（服务开关控制启停）                         │
│ 文件浏览/dav/fs · 媒体库/dav/library · 缩略图/HLS     │
│ 备份接收目标 · dashboard · 设备管理                    │
├────────────────────────────────────────────────────┤
│ 公共平台层（每设备常驻）                              │
│ 最小 HTTP+S 服务（互传端点+设备信息+配对） · mTLS 指纹  │
│ peer 表 · UDP announce 发现 · realtime WS · dio 栈    │
└────────────────────────────────────────────────────┘
```

**要点**：每设备始终运行极小 shelf 服务（互传端点 + `/api/v1/info` + 配对，不含 NAS 路由）；开关开启才挂载 NAS 路由集 + 前台服务 + announce 的 `cap` 标志升级。**互传不依赖任何设备开开关**。

---

## 三、发现层设计（2026-09-01 新增）

### 3.1 三层通道

```
① 主通道：UDP 组播 announce（LocalSend 式）
② 兼容通道：NSD 监听（仅显示旧版服务端，提示"需升级"，不参与新设备发现；
   新 APP 自身不注册 NSD——断代后无旧消费者）
③ 兜底：扫码配对（含 IP）+ 手动输 IP（AP 隔离场景，现有路径保留）
```

### 3.2 announce 消息（组播 JSON）

```
组播地址：224.0.0.x 段（LocalSend 验证的 Android 兼容段），固定 UDP 端口
{
  "fn": "客厅的旧手机",       ← 设备名（人类可读）
  "id": "P56XX-XXXX-...",    ← 指纹（Device ID）
  "v": 2,                    ← 协议版本
  "cap": "f,d,b",            ← 能力标志（含 NAS 服务开关状态）
  "pend": true,               ← 我的 outbox 有待发内容（粗标志）
  "port": 8443, "proto": "https"
}
```

### 3.3 生命周期

| 时机 | 动作 |
|---|---|
| App 启动 / 进入前台 | 发 announce（触发其他设备回应自己的身份 → 新设备秒见全网） |
| 周期心跳 | 每 30~60s 重发；**90s 未见即判离线** |
| 状态变化 | `pend` 跃变（0↔n）、服务开关切换 → 立即重发（几十字节，成本为零） |

### 3.4 待发感知链路

```
A 的 outbox 有待发给 B
  ├─ A 的 announce: pend=true（列表页快速感知）
  └─ B 上线/打开设备列表 → 对每台在线已配对设备
        GET /api/v1/transfer/pending?for=<我的指纹>
        ← { count: 2, totalBytes: 15728640 }（mTLS + peer 表校验）
  B 点击 A → 建连进聊天页 → offer manifest 明细 + 缩略图
```

角标数据源以**询问端点为准**（精确、私密、实时），`pend` 仅做快速预感。

### 3.5 安全不变式（吸取 CVE-2025-54792 教训）

**UDP/NSD 收到的信息只当"线索"，不当"事实"**：可进设备列表展示，但身份以 TLS 握手时对 peer 表的指纹校验为准——伪造 announce 无法通过连接期校验，LocalSend 式源 IP 欺骗在本架构下无效。

### 3.6 Android 实施要点

- **MulticastLock**：Android WiFi 芯片默认过滤组播包，经 platform channel 调 `WifiManager.MulticastLock.acquire()`，随常驻最小服务持有；
- **Dart 实现**：`dart:io` 的 `RawDatagramSocket`（bind + joinMulticast），无第三方依赖；
- 电量：心跳几十字节/30s，监听 socket 随常驻最小服务存活。

---

## 四、模块划分与代码归属

| 模块 | 内容 | 来源 | 处置 |
|---|---|---|---|
| **公共平台层** | 最小 HTTP 服务、TLS 身份、peer 表、配对 NASPAIR4、UDP announce 发现、realtime | 服务端现有 + 新增 UDP 层 | 改造：常驻最小服务 + 路由按开关挂载 |
| **互传模块** | offer/accept/receipt 事件、outbox、聊天消息、收件箱 UI、缩略图、pending 询问端点 | 双侧 relay 剥离重组 | 服务端 relay handler（PUT/GET/Range/SHA-256）→ 互传核心；客户端聊天页 UI → 移植；**删**：中转存储、TTL 72h、20GB 配额、清扫器、relay 下载拉取侧 |
| **NAS 能力层** | 文件浏览、媒体库、缩略图、HLS 预览、备份接收、dashboard、设备管理 | 服务端现有 | 打包为开关控制的能力集，路由级启停；**去除原 relay 互传功能** |
| **客户端功能** | 文件浏览 UI、预览播放、传输队列、备份发起、下载 | 客户端现有 | 移植，与 NAS 能力层对接 |

互传协议（offer-accept、outbox 纯元数据、TTL 留档、缩略图免确认/原件点收）沿用已定案结论。

---

## 五、五阶段实施计划

### 阶段 1：身份与信任层

**目标**：每设备拥有密码学身份，peer 表落地，双向扫码配对可用，认证换血为指纹校验。

**工作项**：

1. **设备身份升级**：leaf 证书即设备身份，`leafSha256` 升级为 Device ID（身份主键）。评估砍掉 CA 层改纯单证书自签（Syncthing 式）——倾向砍掉，实施时定。现有 [server_tls_certificate_builder.dart](../lib/core/tls/server_tls_certificate_builder.dart)、[server_tls_manager.dart](../lib/core/tls/server_tls_manager.dart)。
2. **peer 表数据层**（SQLite）：对端指纹(PK) · 名称 · 授权（可读根目录集/备份写目录/方向） · 历史地址 · 配对时间。参考客户端 [trusted_server_store.dart](../../D:/tmp/DiuBangNASClient/lib/core/network/trusted_server_store.dart) 的字段结构（其反向化）。
3. **NASPAIR4 配对**：二维码含本机 Device ID + baseUrl + 设备名 + 能力标志；扫码方 enroll 请求携带自己的指纹/公钥/设备信息；被扫方验证后写入本机 peer 表并返回自己 profile → 扫码方写入本机 peer 表。复用 [pairing_service.dart](../lib/features/pairing/application/pairing_service.dart) 的 X25519/AES 加密通道，升级载荷字段。
4. **认证中间件换血**：[bearer_auth_middleware.dart](../lib/core/auth/bearer_auth_middleware.dart) 改为 mTLS 指纹校验（握手取对端证书 → 计算指纹 → 查 peer 表）。**删除**：JWT 签发校验（[device_token_service.dart](../lib/core/device_registry/device_token_service.dart)）、refresh token、设备注册表（[device_store.dart](../lib/core/device_registry/device_store.dart)）、owner 凭据体系。

**验证标准**：两台设备互扫一次码双方 peer 表各有一条记录；未配对设备的任何 HTTP/WS 请求被立即拒绝；删 peer 条目后连接立即被拒（吊销）。

---

### 阶段 2：互传基础（含 UDP 发现层）

**目标**：任何两台设备**开箱即互传**（不开 NAS 开关），发现、outbox、offer-accept 全链路跑通。

**工作项**：

1. **常驻最小 shelf 服务**：互传端点（PUT/GET/Range/SHA-256，从 relay handler 剥离）+ `GET /api/v1/info`（设备信息，TLS 但不查 peer 表）+ 配对端点；**不含任何 NAS 路由**。
2. **UDP announce 发现层**：`RawDatagramSocket` 组播收发 + platform channel 申请 MulticastLock + 心跳/90s 超时判定 + `pend` 字段广播（详见第三节设计）。
3. **客户端栈移植**：dio 基座（[nas_api_client.dart](../../D:/tmp/DiuBangNASClient/lib/core/network/nas_api_client.dart)）、WebDAV 客户端（[webdav_file_protocol_client.dart](../../D:/tmp/DiuBangNASClient/lib/core/protocol/webdav_file_protocol_client.dart)）、realtime 客户端（[realtime_session_service.dart](../../D:/tmp/DiuBangNASClient/lib/core/realtime/realtime_session_service.dart)——**改造**：删自动重连常连逻辑，改设备主页生命周期绑定 + 空闲 5 分钟超时）。
4. **设备列表页 + 聊天互传页**：移植 device_chat_page 页面族；设备列表 = UDP announce 在线状态 + peer 表配对状态 + `pend` 角标 + NSD 兼容监听（旧设备提示升级）。
5. **outbox 元数据表**（SQLite）：目标 peer 指纹 · 源文件路径 · 文件名 · 大小 · mtime · SHA-256 · 缩略图引用 · 创建/过期时间；状态机 `pending → delivered / expired / failed / cancelled`，终态记录保留。参考客户端传输队列存储（[transfer_local_data_source.dart](../../D:/tmp/DiuBangNASClient/lib/features/transfer/data/datasources/transfer_local_data_source.dart)）。
6. **offer-accept 协议 + pending 询问端点**：realtime WS envelope 新增 offer/accept/receipt 事件（扩展 [realtime_event.dart](../../D:/tmp/DiuBangNASClient/lib/core/realtime/realtime_event.dart) 模式）；`GET /api/v1/transfer/pending`。
7. **收件箱与传输**：接收侧确认后 GET 拉取（复用 [DioPathDownloadService](../../D:/tmp/DiuBangNASClient/lib/core/network/dio_path_download_service.dart) + Range 续传）；发送前重校验源文件（存在 + 大小/mtime 未变）；接收大文件时前台服务保活（复用 BackupWorker 模式）；完成确认握手（B 回执 → A 才标记 delivered）。
8. **TTL 清扫**：定期扫描 outbox 过期项转 expired（仅改状态，不删记录）。

**验证标准**：
- 两台设备均不开 NAS 开关，完成全部互传流程；
- A 发文件时 B 离线 → A 的 outbox 挂起；B 上线 → 设备列表见 `pend` 角标 → 连入看到报价（缩略图已自动到位）→ 确认 → 完整收到（SHA-256 通过）→ 双端 delivered；
- 传输中断网 → 恢复后 Range 续传；
- TTL 过期 → expired，记录可见；源文件挂起期间被删 → failed 留档；
- 未配对设备 announce 可见于列表，但连接被拒。

---

### 阶段 3：服务开关与 NAS 能力集

**目标**：开关开启的设备提供完整 NAS 服务器功能（不含互传——互传已在阶段 2 全员具备）。

**工作项**：

1. **开关路由挂载**：开关开启 → 挂载 NAS 路由集（`/dav/fs`、`/dav/library`、缩略图、HLS、备份接收、dashboard）+ 前台服务；关闭 → 卸载路由，announce `cap` 降级。**原服务端 relay 互传功能不迁入 NAS 能力集**（已剥离为基础层）。
2. **管理页并入**：服务器管理页/设备管理页/dashboard/设置页与新导航整合；服务开关在首页显著位置。
3. **应用壳合并收尾**：客户端路由/DI/主题全部并入，双仓库 UI 共存无冲突。

**验证标准**：开关全功能 NAS（文件浏览/媒体库/预览/备份接收），关仅互传；开关切换实时生效；现有服务端功能不回归。

---

### 阶段 4：文件访问对等化与备份

**目标**：聚合浏览（本机 + MediaStore + 在线 peer）+ 备份闭环。

**工作项**：

1. **FileProvider 统一接口**：`localFs` / `mediaStore` / `remotePeer` 三 source。服务端现有 `DavResource` + `DavContentReader` 抽象（[composite_dav_resource_resolver.dart](../lib/features/webdav/resolvers/composite_dav_resource_resolver.dart) 的 `DavSourceType`）加 `remotePeer` 第三源。
2. **文件浏览 UI 移植**：file_browser 页面族（cubit/widgets）移植，数据源改接 FileProvider；路径模型扩展 peer 维度（`peer://<deviceId>/...`）。remotePeer 源仅对 `cap` 含文件服务的在线 peer 可用（即开了开关的设备）。
3. **备份对等化**：备份计划指向 peer（目标须为开开关设备）；per-peer 写授权（peer 表「备份写目录」字段）；原生调度移植（[BackupExecutionWorker.kt](../../D:/tmp/DiuBangNASClient/android/app/src/main/kotlin/com/diubang/nasclient/BackupExecutionWorker.kt) 等 9 个 Kotlin 文件 + AlarmManager）；目标离线 → 本次失败留记录，下周期补跑；双向备份同一模块参数化。

**验证标准**：本机/MediaStore/在线 peer 三源并列浏览；A 备份到 B（B 开开关）定时完整到达；B 离线时 run 失败留记录、下周期补跑成功；越权写入被拒；peer 离线其文件树标记离线而非报错。

---

### 阶段 5：清理收尾

**工作项**：

1. **死代码清除**：JWT/注册表/owner 凭据、relay 中转全套（[relay_temp_storage_manager.dart](../lib/features/relay/data/relay_temp_storage_manager.dart)、TTL/配额/清扫器、`/dav/relay` 中转路由）、客户端旧登录/服务器列表流程、旧 unified_node 双份实现合拢。
2. **导航重组**：「设备」（peer 列表+聊天互传）·「我的文件」（聚合）·「传输」·「备份」·「设置」。
3. **应用身份**：改名「海狸猫文件S」→「海狸猫文件」，图标/启动页；manifest 权限终检（MANAGE_EXTERNAL_STORAGE + 相机 + specialUse 前台服务 + 电池优化豁免声明）。
4. **测试补齐**：peer 表 CRUD、配对双向写表、指纹认证拒绝路径、outbox 状态机全转移、UDP 发现（含伪造 announce 被拒）、备份离线补跑。

**验证标准**：`flutter analyze` 零引用残留；全量测试通过；两台真机完成全流程冒烟（配对→互传→开关 NAS→聚合浏览→备份）。

---

## 六、阶段依赖

```
阶段1(信任) ──▶ 阶段2(互传基础+UDP发现) ──▶ 阶段3(服务开关+NAS能力) ──▶ 阶段5(清理)
                        │                                                 ▲
                        └────────────▶ 阶段4(文件对等+备份) ───────────────┘
```

- 阶段 2 是核心里程碑：完成后即达成「设备间开箱互传」；
- 阶段 3 与 4 可部分并行（NAS 能力集与 FileProvider 无强耦合）；
- 每阶段结束 APP 均可运行（渐进式，无长期分支断裂）。

---

## 七、风险与预案

| 风险 | 影响 | 预案 |
|---|---|---|
| mTLS 在 Dart shelf 侧取对端证书的实现成本 | 阶段 1 可能受阻 | 备选：TLS 层自签证书校验承担（SecurityContext + onBadCertificate 比对指纹），双端已有类似机制 |
| UDP 伪造 announce（CVE-2025-54792 同类） | 设备列表被污染 | 安全不变式：announce 只当线索，连接期 mTLS 指纹校验兜底 |
| 组播被路由器/AP 丢弃或限速 | 发现失效 | 90s 心跳超时判离线 + 扫码/手动 IP 兜底（保留）；AP 隔离场景本就靠兜底 |
| MulticastLock 各 ROM 兼容差异 | 个别设备收不到组播 | NSD 监听作补充显示 + 扫码兜底；设备手动添加 |
| 无常连导致新内容感知弱 | 体验争议 | pend 角标 + 询问端点补偿；未来可加单条推送通道 |
| 双端状态漂移（delivered 争议） | 数据一致性 | receipt 握手 + 双端都以对方回执为准 |
| 移植 UI 的 DI 冲突 | 阶段 2/3 工期 | 以服务端 DI 为骨架，客户端依赖逐个挂载 |
| 厂商杀进程导致 outbox/传输中断 | 可靠性 | 前台服务 + WorkManager 重试 + Range 续传三层兜底 |

---

## 八、仓库处置

- **`diubangNASServer_Android`**：唯一活跃仓库，五阶段全部在此实施。
- **`DiuBangNASClient`**：只读移植来源；阶段 5 验收后归档。
- 三份设计文档与本文档同步修订，本文档为唯一实施基准。
