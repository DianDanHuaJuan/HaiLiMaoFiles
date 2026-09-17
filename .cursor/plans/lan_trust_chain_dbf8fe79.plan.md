---
name: LAN Trust Chain
overview: 定稿局域网轻量信任模型（借鉴原项目证书固定与 X25519 配对，用静态共享 secret 替代 JWT/HMAC），并把发现→配对→连接→ping 整条链路修到可双机初步验收。
todos:
  - id: auth-bearer
    content: 日常认证改为 Bearer secret + 指纹头；更新 PeerApiClient/中间件/测试
    status: completed
  - id: qr-x25519
    content: 扫码配对恢复 X25519 会话密钥；去掉 phase1TicketKey
    status: completed
  - id: addr-ux
    content: announce 回写地址、附近设备预填、概览在线交集、离线不可进详情
    status: completed
  - id: enroll-remote-ip
    content: 被扫方 enroll 写入对端连接 IP
    status: completed
  - id: doc-align
    content: doc/01 §六 对齐局域网轻量信任定案
    status: completed
isProject: false
---

# 局域网轻量信任方案 + 连接链路跑通

## 为何不能照搬原项目加密？

原双端是**非对称 C/S**，不是对等：


| 层    | 原服务端                               | 原客户端                          | 新对等 APP 为何不能原样搬                                     |
| ---- | ---------------------------------- | ----------------------------- | --------------------------------------------------- |
| 证书   | 自签 CA + leaf                       | 信任库存 CA PEM + 钉 leaf 指纹       | 对等双方都是「服务端」；已定案去 CA 层、单证书指纹=Device ID（决策 #2/#13）    |
| 日常认证 | Bearer JWT（签发/刷新/设备注册表）            | 带 token 调 API                 | 决策 #9 明确删 JWT 全家；对等无 owner 账号                       |
| 配对   | NASPAIR3：X25519→AES 加密 **JWT 令牌包** | 扫码后写 trusted_server + 拿 token | 目标改为双向写 **peer 表**，载荷是身份+共享密钥，不是 token              |
| mTLS | **未做**；TLS 只保服务端身份                 | `badCertificateCallback` 钉指纹  | 文档写过真 mTLS，但 dart:io + shelf **拿不到客户端证书**（现宿主注释已证实） |


**可以且应该借鉴的**（原项目已验证）：

- 客户端证书固定（`onBadCertificate` 比对指纹）——见原 [trusted_server_http_client_factory.dart](D:/tmp/DiuBangNASClient/lib/core/network/trusted_server_http_client_factory.dart)
- 扫码配对 X25519 + AES-GCM 加密 enroll——见原 [pairing_service.dart](D:/tmp/diubangNASServer_Android/lib/features/pairing/application/pairing_service.dart)
- 「announce 只当线索，身份以 TLS/表为准」不变式

**不该继续用的现状「方案 B」**：HMAC 时间窗签名对局域网过重；扫码静态 `phase1TicketKey` 比原项目还弱。

---

## 推荐方案：局域网三层轻量信任

```mermaid
sequenceDiagram
  participant A as DeviceA
  participant B as DeviceB
  Note over A,B: 配对一次
  A->>B: UDP announce 或扫码/密码
  A->>B: HTTPS enroll (X25519或PBKDF2密封)
  B-->>A: 密封应答含 shared_secret
  Note over A,B: 双方 peers 表各一行
  Note over A,B: 日常连接
  A->>B: TLS + 钉 B 证书指纹
  A->>B: Authorization Bearer secret + X-Peer-Fingerprint
  B-->>A: 查表比对 secret → 200 ping
```



1. **传输**：HTTPS，每设备一张自签 EC 证书；指纹=Device ID（现有 [tls_certificate_builder.dart](lib/core/identity/tls_certificate_builder.dart) 保留）。
2. **配对通道**（只发生一次）：
  - 扫码：恢复原项目式 **X25519 临时协商 → AES-GCM**（去掉静态密钥）；二维码带对端公钥；票据一次性。
  - 密码：现有 PBKDF2→AES-GCM 保留；密码路径 TOFU 可接受（局域网 + 短时密码）。
  - 结果：双方写入 `fingerprint / name / model / secret / lastSeenAddress`。
3. **日常认证**（替代 HMAC）：
  - 客户端：钉对端证书指纹 + `Authorization: Bearer <secret>` + `X-Peer-Fingerprint: <本机指纹>`。
  - 服务端：指纹查 peer 表 → 常数时间比对 secret → 注入 peer；删行即吊销。
  - 不做：JWT 过期刷新、HMAC 时间窗、真双向客户端证书。

威胁模型（局域网够用）：同网窃听靠 TLS；冒充靠证书钉扎；伪造请求靠 secret；伪造发现靠「announce 不授信」。

---

## 为初步可测要修的链路缺口

当前已有宿主/发现/配对 UI/ping，但真机测会卡在这些点：

- 扫码 enroll 用静态密钥 → 改为 X25519
- 日常认证用 HMAC → 改为 Bearer secret（改 [peer_fingerprint_middleware.dart](lib/core/auth/peer_fingerprint_middleware.dart)、[request_signer.dart](lib/core/auth/request_signer.dart)、[peer_api_client.dart](lib/core/network/peer_api_client.dart)）
- 点「附近设备」不预填 IP → [devices_page.dart](lib/features/devices/presentation/pages/devices_page.dart) + [pairing_sheet.dart](lib/features/devices/presentation/widgets/pairing_sheet.dart) 预填 host/port 并优先密码或直连配对
- 已配对 peer 的 `lastSeenAddress` 不随 announce 更新 → [service_locator.dart](lib/app/di/service_locator.dart) / [peer_registry.dart](lib/core/discovery/peer_registry.dart) 在线时回写地址（否则 ping 无拨）
- 被扫方写 peer 时地址为空 → enroll 用 `shelf.io.connection_info` 远端 IP 写入
- 概览「已连接」应显示 peer∩在线；设备列表离线灰显不可进详情
- interact 页保留「测试连接」ping 卡作为信任验收入口

验收剧本（双机同 Wi‑Fi）：开 APP → 附近出现 → 扫码或密码配对 → 双方列表出现 → 点设备 →「测试连接」成功 → 删 peer 后再 ping 失败。

---

## 实现范围（本轮只做信任链，不做互传/NAS）

- 改配对加密与日常认证为上述轻量模型
- 修发现地址回写与配对预填 UX
- 同步改相关单测（middleware / pairing / ping_e2e / host）
- 在 [doc/01_整体架构规划.md](doc/01_整体架构规划.md) §六 补一句：局域网定案为「TLS 钉指纹 + Bearer shared secret」，取代未落地的真 mTLS 与现 HMAC 方案 B

