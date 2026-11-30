# 整体架构注意事项

开发新功能前请先扫一眼相关小节，避免踩已踩过的坑。

相关规划：[`peer_device_model_and_status_plan.md`](./peer_device_model_and_status_plan.md)。

---

## 对端 WS 会话（显式 leave）

### 策略

| 行为 | 是否断出站 WS |
|------|----------------|
| 进入聊天 / 对端 NAS 文件 | `PeerWsSession.enter(fp)` 建连（换 peer 先断旧） |
| 回到**设备列表** | **必须** `leaveToDevicesList()`（推荐 `goToDevicesList(context)`） |
| 切到概览 / 设置 Tab | **不断开**（IndexedStack 保活，便于继续收 `peer.status`） |
| 已在设备 Tab 再点底栏「设备」 | `goBranch(initialLocation: true)` 会重置到列表 → **须 leave** |
| 无显式 leave | 约 **5 分钟** idle（`RealtimeSessionService.idleTimeout`）兜底断开 |

「已连接」UI = **本机出站会话** ∨ **对端入站 registry**，与 HTTPS/NAS HTTP 无关。

### 禁止

- **不要**在启动时 `router.routerDelegate` / `GoRouterState` 全局监听来推断「是否在设备列表」。
  - `StatefulShell` + 启动瞬间 `matches` 可能为空 → `Bad state: No element`。
- **不要**只写 `context.go(RoutePaths.devices)` / `pop` 回列表而忘记 leave。
- **不要**在 `dispose` 里无条件 `disconnect`：切 Tab 会 dispose 子树时误杀会话（业务需要保活）。

### 正确入口

```dart
// 回设备列表并断对端 WS
await goToDevicesList(context);
// 或
await serviceLocator.peerWsSession().leaveToDevicesList();
context.go(RoutePaths.devices);
```

实现：`lib/app/router/peer_session_navigation.dart`、`lib/core/realtime/peer_ws_session.dart`。

预览磁盘缓存：对端 NAS 随会话 leave 清理；聊天互传则「下载后立刻清缓存、再点走 localPath」。细则见 [`对端NAS预览缓存策略.md`](./对端NAS预览缓存策略.md)（§A NAS / §B 聊天）。

### 当前已挂钩的离开点（改导航时对照）

| 入口 | 文件 |
|------|------|
| 聊天 AppBar / 系统返回 | `device_chat_page.dart`（`PopScope` + `BackButton`） |
| 对端文件根返回 | `device_files_page.dart`（`PopScope` + 返回键，`!isSelf` 根目录） |
| 底栏再点「设备」重置列表 | `home_shell_page.dart` |
| 概览「空伙伴」去设备列表 | `overview_page.dart` |
| 设置「已配对设备」 | `settings_page.dart` |

### 遗漏风险清单（加功能必查）

新增任何「离开对端业务面 → 设备列表」路径时，逐项自问：

1. **是否只 `go(devices)` / `pop` / `goBranch` 而未 leave？**  
   → 对端会一直显示「已连接」，本机继续推 `peer.status`，直到 idle 兜底。
2. **系统返回 / 手势返回是否与 AppBar 返回一致？**  
   → 应用 `PopScope`（或等价）拦截，勿只改 `leading`。
3. **新子路由 / Deep link / 通知点击是否绕过现有页面？**  
   → 落地到列表或离开 peer 时同样要 leave；进 peer 要用 `enter`。
4. **从概览/设置「跳进」对端业务再退出，是否走了统一 helper？**  
   → 统一 `goToDevicesList`，避免复制半套逻辑。
5. **换 peer（A 聊天 → B 文件）是否只靠 `enter`？**  
   → `enter` 已处理 switch；不要额外在中间强制 leave 除非产品要求回列表。
6. **本机文件页（`isSelf`）不要误 leave**；返回见下方 **PopScope 铁律**。  
7. **新「连接态」UI 是否误用 HTTP/announce 当「已连接」？**  
   → 连接灯只认 WS session / inbound registry。
8. **测试是否覆盖：进 chat/files → 回列表后对端「已连接」消失（或本端 `isConnected==false`）？**  
   → 漏挂钩时最容易只测「能进页」而漏「能断连」。

### 与 status 通道的关系

- 有出站/入站 WS 才推/收 `peer.status`；列表页无会话时动态区为「—」属预期。
- 切到概览仍可看伙伴卡动态，因为会话刻意不断；回列表后应断开。

### 出站 / 入站事件对称（聊天互传）

业务 WS = 聊天 + NAS 文件 + status **共用**。详见 [`聊天互传路线综合策略.md`](./聊天互传路线综合策略.md)。

| 方向 | 处理方 |
|------|--------|
| 入站 hub（对端连入 `/ws`） | `RealtimeHub.onEvent` → `OfferAcceptService.handleInboundEvent` |
| 出站 session（本机连出） | `OfferAcceptService.attachSessionEvents`（全局，DI 就绪时挂一次） |

**禁止**只在 `DeviceChatCubit` / 某一 Page 里订阅 `realtimeSession().events` 处理 chat/offer。  
文件页只负责 UI（气泡 + 星号未读）；入库靠全局管道。

---

## PopScope 铁律（防整 App 卡死）

`PopScope(canPop: false)` 会拦截系统/手势返回并调用 `onPopInvoked(didPop: false)`。  
若回调里再 `Navigator.pop` / `maybePop`，会再次进入 `onPopInvoked` → **同步死循环，整 App 卡死**。

| 做法 | 结果 |
|------|------|
| `canPop: false` + 回调里 `go` / `goToDevicesList` / 改 Cubit 状态 | ✅ |
| `canPop: true`（允许路由自己 pop）+ AppBar 用 `context.pop()` | ✅ |
| `canPop: false` + 回调或 AppBar 路径最终 `maybePop`/`pop` | ❌ 卡死 |
| 一律 `canPop: false` 再在「可退出」分支里 `maybePop` | ❌ 已踩坑（本机文件页） |

参考实现：

- **文件页**：仅在「上一级目录 / 外置面 / 对端根须 leave」时 `canPop: false`；**本机路由根** `canPop: true`，交给 Navigator。见 `device_files_page.dart`。
- **聊天页**：始终拦截，回调只 `goToDevicesList`（内部是 `go`）。见 `device_chat_page.dart`。
- **画廊全屏**：`canPop: !isVideoFullscreen`，拦截时只退全屏、不 pop。见 `gallery_page.dart`。

写新页时对照上表；code review 看到 `PopScope` + `maybePop` 同函数即红旗。

---

## 其它约定（摘要）

- **Announce / info / peer.status** 职责分离：见 peer 模型规划文档；勿把电量等遥测塞进 announce。
- **Static（brand/model）持久化，Runtime 仅内存**：断线后动态区清空显示。
- **改路由表时**：优先显式业务 leave，不要恢复全局 `bindRouter` 式监听。
- **聊天互传能力与 NAS 落地**：见 [`聊天互传路线综合策略.md`](./聊天互传路线综合策略.md)。
- **文件浏览网格滑动流畅性**（缩略图按格刷新 / 滚动 settle / batch）：见 [`文件预览滑动流畅性优化方案.md`](./文件预览滑动流畅性优化方案.md)。
- **正式接收/下载落点**：仅 `Download/HaiLiMaoFiles/{图片|视频|文档|其他}/`（`ShareReceivePaths`）；查看原图与聊天气泡预览走缓存；废弃新写入 `inbox/<fp>/` 与「下载原图→Pictures」。
