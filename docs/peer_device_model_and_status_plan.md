# 伙伴设备模型与 WS 状态通道规划

> 状态：**已按决策落地**（schema v7 brand + announce brand + PeerRuntimeStore + peer.status / get + 伙伴卡分区 UI）  
> 范围：已配对设备的唯一模型、静态资料持久化、WS 轻量状态推送、概览/伙伴卡分区刷新  
> 不在本文：把遥测（电量/内存/存储）塞进 announce 或 `/api/v1/info`

---

## 1. 目标与边界

### 1.1 目标

1. **配对即建模**：任一设备完成配对后，本机为其建立且仅维护 **一个** 设备模型（主键 = 证书指纹）。之后所有通道只 **更新该模型的字段**。
2. **静态与动态分离**：品牌、型号持久化；离线打开设备卡仍可见。周期 `peer.status` **完全省略 `static` 键**。
3. **动态遥测走 WS**：在 **业务 WS 已连接** 期间，「5 秒周期 + 显著变化即时推」；并支持 `peer.status.get`（展开/下拉刷新）。
4. **UI 分区渲染**：按订阅区域局部刷新；静态区不监听 Runtime。

### 1.2 通道边界

| 通道 | 做什么 | 不做什么 |
|------|--------|----------|
| UDP announce | 在线线索、地址、`name`/`model`/`brand`、`nas`/`pend` | 电量/内存/存储/外置遥测 |
| `GET /api/v1/info` | 身份 + `caps`（进页分流） | 替代 status 遥测 |
| WS `peer.status` | Runtime 推送；首帧可带 `static` 一次 | 承担发现/未配对浏览 |
| Runtime 存储 | **仅内存** | 不入库；断线/杀进程后动态区显示「—」 |

---

## 2. 已确认决策

| # | 议题 | 结论 |
|---|------|------|
| 1 | 何时维持 WS | **A**：仅业务需要时建连（聊天/传文件等）；有连才推/收 status |
| 2 | brand/model 来源 | **announce 带 brand**（`model` 已有）→ 未配对可见；配对写入 `peers`；WS **仅首帧**可带 `static` 补全；周期帧省略 `static` |
| 3 | Runtime 断线持久化 | **A**：只活在内存；离线/杀进程动态区「—」；Static 仍持久 |
| 4 | 显著变化阈值 | 电量变化 ≥ **1%** 立即推；**存储/内存变化不触发**突变推（仍随 5s 周期走）；充电态翻转、外置插拔 **立即推** |
| 5 | 外置形状 | **A**：单槽 `externalPresent` + total/avail |
| 6 | `peer.status.get` | **B**：要。展开卡片/进详情拉一帧；**下拉刷新也拉一帧** |
| 7 | 存储形态 | **C**：Static（含 `brand`）进 `peers` 表；Runtime 纯内存 Store |
| 8 | 事件命名 | 事件名 **`peer.status`**；周期/突变帧 **完全省略 `static` 键**；静态只靠 **首帧推送**（及 announce/配对写入） |

---

## 3. 决策 2 补充：announce 加 brand 会不会很重？

### 3.1 现状

announce **已经携带 `model`**（以及 `fp`、`name`、`host`、`port` 等）。未配对阶段其实已能看到型号；缺的是 **`brand`**。

### 3.2 增量估算

| 项 | 大致字节 |
|----|----------|
| 现有整包（含 64 字符指纹） | 常见约 **180–280 B**（随 name/model 长度变） |
| 新增 `"brand":"samsung"` 一类 | 约 **+15–25 B**（品牌串通常很短） |
| UDP/组播舒适区 | 远小于常见安全上限（数百～千字节级） |

结论：**只加 brand 不会「大大增加」载荷**；相对指纹字段可以忽略。  
仍禁止往 announce 塞电量/内存/存储——那些才是臃肿和高频变化源。

### 3.3 推荐写法（规划）

- announce 增加可选字段 `brand`（短字符串；空则对端显示「—」）。
- 未配对发现列表：展示 announce 的 brand + model。
- 配对成功：把当时已知的 brand/model 写入 `peers`（之后离线卡片仍可读）。
- 若配对时 brand 仍空：WS 首帧 `static` 补一次并入库；之后周期不再带。

---

## 4. 设备模型（唯一真相源）

### 4.1 分层

```
PeerDevice（唯一模型，按 fingerprint）
├── Static（持久，peers 表）  name / brand / model / secret / …
├── Link（推导/缓存）         已连接 | 在线 | 离线；地址；nas
└── Runtime（仅内存）         电量/充电/内存/存储/外置；断线丢弃→UI「—」
```

### 4.2 Runtime 字段

| 字段 | 说明 |
|------|------|
| `batteryPercent` | 0–100 |
| `isCharging` | bool |
| `memTotalBytes` / `memAvailBytes` | 随 5s 周期更新；变化本身不触发突变推 |
| `storageTotalBytes` / `storageAvailBytes` | 同上 |
| `externalPresent` | 插拔变化 → 立即推 |
| `externalTotalBytes` / `externalAvailBytes` | 单槽；无外置则 present=false |
| `runtimeUpdatedAt` | 收到/生成时间 |

merge：只更新 payload 中出现的字段。

### 4.3 生命周期

```
announce 可见（含未配对）
  → 发现层展示 brand/model（不入库，除非已配对）

配对成功
  → 确保 peers 行；写入 name/brand/model/…
  → Runtime 空

业务 WS 握手成功
  → 首帧：可含 static（补全）+ runtime
  → 之后：仅 runtime（无 static 键）；5s + 突变规则
  → apply → 内存 Runtime；Static 仅在首帧/配对路径写库

peer.status.get（展开 / 下拉刷新）
  → 对端回一帧（等同即时 runtime 快照；是否带 static 仅当请求方仍缺 Static）

WS 断开
  → 清空该 fp 的内存 Runtime（或整表 drop）
  → UI 动态区「—」；品牌/型号仍从 peers 读

解除配对
  → 删 peers 行 + 丢弃内存 Runtime
```

---

## 5. WS 协议

### 5.1 事件

envelope：`{ v, type, id, ts, payload }`，`type = peer.status`。

**首帧（连上后主动推一次）——可含 static：**

```json
{
  "fp": "<sender fingerprint>",
  "static": { "brand": "...", "model": "..." },
  "runtime": {
    "batteryPercent": 87,
    "isCharging": true,
    "memTotalBytes": 0,
    "memAvailBytes": 0,
    "storageTotalBytes": 0,
    "storageAvailBytes": 0,
    "externalPresent": false,
    "externalTotalBytes": 0,
    "externalAvailBytes": 0
  },
  "updatedAtMs": 0
}
```

**周期帧 / 突变帧——禁止出现 `static` 键：**

```json
{
  "fp": "<sender fingerprint>",
  "runtime": { "...": "..." },
  "updatedAtMs": 0
}
```

### 5.2 `peer.status.get`

- 请求：轻量（如 `{ "fp": "<self>", "want": "runtime" }` 或对称 ping 式）；具体子 type 实现时可定为 `peer.status.get` 请求 + `peer.status` 响应，或同 type 带 `op: get|push`。
- 触发：**展开伙伴卡 / 进详情**、**用户下拉刷新**（在已连接前提下；未连接则提示不可刷新动态或忽略）。
- 响应：一帧完整 `runtime`；若本地 Static 仍缺 brand，响应可附带一次 `static`（仅此例外，与首帧同类）。

### 5.3 发送侧规则（已拍板）

| 机制 | 行为 |
|------|------|
| 周期 | 有业务 WS 连接时每 **5s** 推 runtime（无 static） |
| 电量 | 相对上次已推值变化 ≥ **1** 个百分点 → 立即推 |
| 充电态 | 翻转 → 立即推 |
| 外置插拔 | `externalPresent` 变化 → 立即推 |
| 存储/内存 | **不**因变化单独推；只等 5s 周期 |
| 停推 | 无业务 WS 时停止 |

---

## 6. UI 分区刷新

| 区域 | 数据 | 刷新触发 |
|------|------|----------|
| A 标题：名称、连接态 | Static.name + Link | 改名、连接态变化 |
| B 品牌、型号 | peers Static | 首次写入后基本不变；**离线仍显示** |
| C IP / NAS | Link + announce | 地址、nas |
| D 电量/充电/三环等 | 内存 Runtime | status / get；断线变「—」 |
| E 折叠头 | 不因 Runtime 整卡重建 | 仅展开子树挂 D |

下拉刷新：在已连接时发 `peer.status.get`，只驱动 D 区（及若 Static 补全则 B 一次）。

---

## 7. 与「已连接」的关系

- **已连接** = 业务 WS 存在 → 才有 Runtime 推送/get。  
- **在线（仅 announce）**：可见 brand/model（announce 或已入库 Static）；动态区「—」。  
- **离线**：入库 Static 仍可见；Runtime「—」。

不因概览要看电量而后台常驻 WS（决策 1-A）。

---

## 8. 实施阶段

1. **peers + brand**：表/实体加 `brand`；announce 编解码加 `brand`；配对写入。  
2. **内存 Runtime Store** + merge API；断线清空。  
3. **本机采集**：电量/充电 + 既有存储/内存/外置 → 快照。  
4. **WS**：`peer.status` 首帧/周期/突变；`peer.status.get`；双端对称。  
5. **UI**：伙伴卡分区订阅；下拉刷新接线；未连接动态「—」。

---

## 9. 验收标准

1. 每 fingerprint 仅一条设备模型；Static 在 `peers`，Runtime 仅内存。  
2. 未配对阶段 announce 可见 brand+model；载荷仅多短字段 brand。  
3. 配对后离线仍见品牌/型号；周期 status **无** `static` 键。  
4. 已连接：约 5s 更新 runtime；电量 ±1%、充电/外置插拔可即时到模型；纯存储/内存抖动不额外推包。  
5. 展开与下拉刷新在已连接时触发 get。  
6. 仅 Runtime 变化时 B 区与折叠头不整卡重建。

---

## 10. 下一步

决策已闭合。实现前无需再开决策会；若实现时 `peer.status.get` 的 wire 子字段（独立 type vs `op`）可按最小改动选定，不改变本文语义。
