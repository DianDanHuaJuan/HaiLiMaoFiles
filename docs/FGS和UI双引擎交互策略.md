# FGS 与 UI 双引擎交互策略

> 定稿背景：NAS 开启后 HTTP/发现迁入 `flutter_foreground_task` 第二 FlutterEngine，导致 UI 出码与 FGS 验票撕裂（扫码 403「密码错误或票据失效」）、设备列表空（UI PeerRegistry 收不到 announce）。  
> 产品约束见 [后台保活策略.md](./后台保活策略.md)。  
> 配置 / 未读跨引擎同步见 [FGS与UI双引擎数据同步策略.md](./FGS与UI双引擎数据同步策略.md)。  
> **本策略只描述双 Engine 如何分工与通信，不引入自启动哲学。**

---

## 1. 目标与非目标

### 目标

- NAS **开启且 FGS 存活**时：远端可发现、TLS 连接、浏览/传文件（完整宿主，禁止空壳通知）。
- 本机 UI：展码/密码、设备列表、开关控制 **表现正确**，与验票/发现同源。
- 通信面尽量薄：只同步「控制与展示」，业务流量仍直连 FGS 端口。

### 非目标

- 不把文件 API、缩略图、鉴权 Bearer 走 UI↔FGS 通道。
- 不做通用 RPC 总线 / 第三 Engine 信号量。
- 不靠 IPC「尽量保活」；保活见后台保活策略。

---

## 2. 分工（权威侧）

| 职责 | NAS OFF（仅 UI Engine） | NAS ON（FGS Engine + UI） |
|------|-------------------------|---------------------------|
| TLS HTTP 宿主（含 `/api/v1/pair/*`、文件/浏览） | UI | **仅 FGS** |
| UDP 发现 / announce | UI | **仅 FGS** |
| 配对 ticket / 密码展示轮次签发与校验 | UI | **仅 FGS** |
| peers / 证书 / secret（磁盘） | 共享存储，两侧可读 | 同左；**写入 enroll 在 FGS** |
| 出码 UI / 设备列表 UI | UI | UI（数据来自 FGS） |
| NAS 开关、通知忙闲文案 | UI 发起 | UI → FGS 命令 |

原则：**出码与验码必须同进程；发现与在线表权威必须同进程。**  
UI 在 NAS ON 时是遥控器 + 投影屏，不是第二套宿主。

---

## 3. 通道

基于已有 `FlutterForegroundTask.initCommunicationPort()`：

| 方向 | API | 载荷 |
|------|-----|------|
| UI → FGS | `sendDataToTask` | `Map`（`event` + 可选 `requestId` + 字段） |
| FGS → UI | `sendDataToMain` | 同上 |
| 启动态 | `saveData` / `getData` | `nas_runtime_state` / `nas_runtime_error`（已有） |

约定：

- 只传 JSON 友好类型（`String` / `num` / `bool` / `Map` / `List`）。
- 需要应答的命令带 `requestId`；FGS 原样回传。
- 无应答事件（如 presence 快照）可不带 `requestId`。

实现落点：

- 契约：`lib/core/nas/nas_runtime_task_contract.dart`
- UI 门面：`lib/core/nas/nas_runtime_ipc.dart`（请求–应答 Completer + 入站分发）
- FGS：`lib/core/nas/nas_runtime_task_handler.dart`

---

## 4. 事件表

### 4.1 已有（保留）

| event | 方向 | 含义 |
|-------|------|------|
| `transfer_busy` / `transfer_idle` | UI → FGS | 抬升/恢复通知文案 |
| `running` / `error` / `stopped` | FGS → UI | 运行态（可辅以 saveData） |

### 4.2 配对（本策略新增，根因修复）

| event | 方向 | 说明 |
|-------|------|------|
| `begin_display_round` | UI → FGS | 开始一轮 QR+密码；FGS 内 `refreshLocalAddress` 后 `beginDisplayRound` |
| `end_display_round` | UI → FGS | 关窗/过期作废 |
| `display_round_result` | FGS → UI | `{requestId, ok, password?, expiresAtMs?, payload?, error?}` |
| `pairing_settled` | FGS → UI | enroll 落库后通知 UI `refreshPairedPeers` |

NAS OFF：UI 仍直接调本机 `PairingHostService`，不走 IPC。

### 4.3 发现 / 在线（本策略新增）

| event | 方向 | 说明 |
|-------|------|------|
| `announce_now` | UI → FGS | 下拉刷新等；FGS `discoveryService.announceNow()` |
| `presence_snapshot` | FGS → UI | `{online:[…], nearby:[…]}`；UI `PeerRegistry` **整表替换**为权威快照 |
| `request_presence` | UI → FGS | 可选：进设备页时拉一次快照 |

快照字段与 `OnlinePeer` 对齐：`fingerprint/name/brand/model/emoji/address/lastSeenMillis/nasService`。

推送时机：registry 变化时 + 短周期兜底（避免漏订阅）；勿对每条 UDP 打满 IPC。

---

## 5. 时序要点

### 5.1 开启 NAS

1. UI 持久化 `nas.service_enabled=true`
2. UI `releaseUiHostForNasRuntime`（停本机 HTTP/UDP，丢 host 实例）
3. 启动 FGS → `startNasOwnedRuntime`（宿主+发现+有 peers 时传文件栈）
4. UI 挂上 `NasRuntimeIpc` 回调（若尚未挂）
5. FGS 就绪后推一帧 `presence_snapshot`

### 5.2 展码（NAS ON）

1. UI `begin_display_round` + `requestId`
2. FGS 签发 ticket/密码（写入 **FGS** `PairingTicketRegistry`）
3. `display_round_result` → UI 只展示
4. 对端 enroll → **FGS** HTTP 验票（同源）→ 403 根因消除
5. 成功 → FGS `onPairingSettled` + `pairing_settled` → UI 刷列表

### 5.3 关闭 NAS / 用户退出

1. UI `nas.service_enabled=false` 或用户关服务
2. `end_display_round`（若有）→ `stopService` → `restoreUiHostAfterNasRuntime`
3. Presence 待机壳按保活策略恢复（与本文件无关的空壳待机 ≠ NAS 运行时）

---

## 6. 可靠性与性能

- **远端浏览/互传**：不经 IPC，性能与 NAS OFF 时直连宿主同级。
- **IPC**：低频、小 JSON；失败应表现为「码出不来 / 列表暂时空」，而不是「假密码错误」。
- **磁盘真相**：peers/证书两侧共享；避免把 ephemeral 私钥长期 `saveData`。
- **禁止**：UI 在 FGS running 时本地 `beginDisplayRound`（必撕裂）。

---

## 7. 验收（与撕裂相关）

- [ ] NAS ON，本机出码，对端扫码：配对成功（不再 403 票据未知）
- [ ] NAS ON，密码路径：对端输码可配对
- [ ] NAS ON，双端亮屏同网：设备列表能互见（快照回灌）
- [ ] NAS OFF：行为与改前一致（本地宿主，无 IPC 配对）
- [ ] 关 NAS 后：UI 重新持有宿主，展码/发现仍正常

---

## 8. 与保活策略的边界

| 问题 | 文档 |
|------|------|
| 谁持有宿主、如何对上票与列表 | **本文** |
| 用户开/关、是否自启、尽量不被系统杀 | [后台保活策略.md](./后台保活策略.md) |
