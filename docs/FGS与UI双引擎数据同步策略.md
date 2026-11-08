# FGS 与 UI 双引擎数据同步策略

> 配套：[FGS和UI双引擎交互策略.md](./FGS和UI双引擎交互策略.md)（权威分工与专用 IPC）  
> 背景：两套 FlutterEngine 不共享 Dart 堆；`SharedPreferences` 各有内存缓存。配置类曾出现「UI 已改、FGS 仍用旧值」（如存储根）。  
> **本文定稿：冷 / 热两条总线，禁止把高频交互态塞进磁盘配置总线。**

---

## 1. 目标与非目标

### 目标

- **统一持久配置源头**：磁盘上的版本化冷快照；UI / FGS 各持内存副本。
- **新配置字段默认可同步**：写入走统一 `commit`，不必为每个设置加一条专用 IPC。
- **高频交互不拖垮运行时**：未读等走热增量 IPC，不写冷 generation、不整表刷配置。
- 与现有薄 IPC 并存：配对票、presence、传输忙闲等**专用通道不变**。

### 非目标

- 不把文件字节、缩略图、Bearer 鉴权走同步总线。
- 不做 CRDT / 原生 DataModel / 通用 RPC。
- 不要求杀进程后仍保留未读红点（默认可丢）。

---

## 2. 两条总线总览

| 总线 | 名称 | 载体 | 频率 | 跨引擎方式 |
|------|------|------|------|------------|
| **冷** | SharedReplica | 磁盘 prefs（+ generation）+ 两侧内存副本 | 设置级，很少 | `shared_replica_changed {generation, reason}` → 对侧 `reload` + 整表替换副本 + 钩子 |
| **热** | RuntimeMirror | **仅内存** | 可较高 | 增量事件（如 `unread_changed`）；**禁止** bump 冷 generation |

```text
                    ┌──────────────┐
   稀改配置写 ──────►│ SharedReplica│── generation++ ──► IPC ──► 对侧整表替换
                    │  (磁盘 SoT)  │
                    └──────────────┘

   高频交互写 ──────►│ RuntimeMirror│── delta IPC ────────► 对侧合并内存
                    │  (不落盘)    │
                    └──────────────┘

   运行时权威 ──────► 专用 IPC（票 / presence / busy…）  （本文不改语义）
```

---

## 3. 冷总线（SharedReplica）— 负责哪些数据

**进入冷总线的条件**：用户很少改；NAS ON 时 FGS 必须与 UI 一致；丢了或滞后会导致错误落盘 / 错误 ACL / 错误身份广播。

| 数据 | 磁盘位置（现状/目标） | 备注 |
|------|----------------------|------|
| 存储根 currentId + roots | `storage.*` prefs | commit 后 FGS 必须跟到新 path |
| NAS 共享范围 mode/folders | `nas.share_scope_*` | FGS HTTP ACL |
| 设备显示名 / emoji | `identity.name_override` / `identity.emoji` | 影响 announce / 出码展示 |
| 优选 IPv4 | `network.preferred_ipv4` | 影响 FGS announce host |
| NAS 开关 | `nas.service_enabled` | 与 KeepAlive 并存；terminate 仍可 `syncFromStore` |
| 监听端口 | `host.listen_port` | 改端口仍以重启 FGS 为准；可进 generation 便于对齐 |
| `shared_replica.generation` | prefs int | 冷总线单调版本 |

**冷总线不负责**（见 §4 / §5）：未读、票、在线表、连接缓存、媒体 LRU。

### 冷总线协议

- 事件：`shared_replica_changed`
- 载荷：`{ event, generation: int, reason: String }`
- 写侧：`SharedReplicaStore.commit(reason)` → 持久化业务键（各 Store 已写盘）→ `generation++` → 更新本侧副本世代 → 若对侧 Engine 存活则 IPC
- 收侧：若 `generation <= local` 忽略；否则 `KeyValueStore.reload()` → 刷新本侧世代 → 执行 **apply 钩子**（按 reason 或全量安全钩子）：
  - 存储根：下次 `ensureCurrent` 已会 `_syncFromDiskIfNeeded`；可主动丢弃陈旧假设
  - 身份：重读 name/emoji，打补丁 `_cached`，FGS `announceNow`
  - 优选 IP：`refreshLocalAddress` + announce
  - 共享范围：仅依赖 reload 后的 prefs 读（无二级 cache 时）
  - peers 名册（可选 reason）：`refreshPairedPeers` + `reloadPaired`

### 写入口纪律

业务禁止「只 `setString` 不 commit」。NAS OFF 时 commit 只更新本机世代（IPC 空操作）。

---

## 4. 热总线（RuntimeMirror）— 负责哪些数据

**进入热总线的条件**：交互频繁；杀进程丢失可接受；跨引擎只要「当前会话一致」。

| 数据 | 权威/内存 | 事件 | 备注 |
|------|-----------|------|------|
| 聊天未读红点（peer fp 集合） | 两侧内存 Set；**不写 SharedReplica** | `unread_changed {fingerprint, op: mark\|clear}` | FGS 入站 mark → UI；UI clear/mark → FGS |
| 当前正在查看的 peer | **仅 UI** | 无 | 用于抑制当前会话点星 |
| peers 名册脏标记（解绑等） | SQLite 已是盘真相 | `peers_dirty` 或复用/合并 `pairing_settled` | **不**把整表塞进冷 JSON；轻量通知对侧重载 SQLite 视图 |
| （预留）其它会话 UX 位 | 内存 | 新 delta 事件 | 禁止改 cold generation |

### 热总线协议（未读）

- `op=mark`：对侧 Set 加入 fp（已在 viewing 则 UI 可忽略）
- `op=clear`：对侧 Set 去掉 fp
- 接收侧设 `fromRemote`，**禁止回声**再发 IPC
- 可合并同 fp 连续 mark；**不得**触发存储根/身份全量钩子

---

## 5. 明确不进任一同步总线的数据

| 数据 | 原因 |
|------|------|
| 配对 ticket / 密码轮次 | 运行时权威，专用 `begin_display_round` |
| presence 在线/附近表 | 专用 `presence_snapshot` |
| transfer_busy / idle | 通知文案 |
| HTTP/WS/Dio 连接与运行时表 | 进程内 |
| 缩略图内存 LRU、MediaLibrary TTL 缓存 | 本地性能缓存 |
| 聊天正文 / 传输任务行 | SQLite 业务表（非配置总线） |
| TLS 私钥材料 | Secure Storage；不经 JSON 副本广播 |

---

## 6. 与「专用运行时 IPC」的关系

| 通道 | 文档 |
|------|------|
| 配对 / presence / 发现控制 / 用户终止 | [FGS和UI双引擎交互策略.md](./FGS和UI双引擎交互策略.md) |
| 冷配置 / 热未读 | **本文** |

专用通道**不要**改造成冷 generation。冷/热总线**不要**承载票与在线权威。

---

## 7. 抗频繁变动（热车道）

1. 冷车道只收设置级键；apply 不做拆宿主、不清票、不重建 UDP（除非 reason 明确要求 announce）。
2. 热车道只传增量；HTTP 读路径只碰内存副本/已 reload 的 prefs，不在每请求上 commit。
3. 未读永不 `generation++`。
4. 两侧 IPC 事件名分家，apply 路径分家。

---

## 8. 验收

### 冷

- [ ] NAS ON：改存储路径 → 下一文件落入新目录（有 `shared_replica_changed` / synced 日志）
- [ ] NAS ON：改共享范围 → FGS 列表/下载 ACL 立即符合新政
- [ ] NAS ON：改设备名/emoji → 随后 announce 为新值
- [ ] NAS ON：改优选 IP → FGS announce host 更新
- [ ] 配对中 / 大文件传输中改名或改路径：传输可完成；再配仍成功（失效未拆运行时）

### 热

- [ ] NAS ON：对端发消息 → UI 列表红点亮；点进聊天清除 → FGS 侧不再重复脏点（会话内）
- [ ] 杀进程后未读可丢失（接受）
- [ ] 高频 mark 不导致存储根/发现抖动

### 回归

- [ ] NAS OFF：设置与未读行为与改前一致
- [ ] 扫码/密码配对、presence 列表仍走专用 IPC

---

## 9. 实现落点（施工索引）

| 组件 | 路径 |
|------|------|
| 契约事件 | `lib/core/nas/nas_runtime_task_contract.dart` |
| 冷世代 + commit/apply | `lib/core/nas/shared_replica_store.dart` |
| IPC 收发扩展 | `lib/core/nas/nas_runtime_ipc.dart`、`nas_runtime_task_handler.dart` |
| Apply 钩子装配 | `lib/app/di/service_locator.dart` |
| 未读热同步 | `lib/features/devices/application/chat_unread_store.dart` |

业务 Store 在持久化成功后调用 `sharedReplicaStore.commit(reason: …)`；未读只走热 IPC。
