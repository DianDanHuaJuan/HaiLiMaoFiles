# 海狸猫文件

局域网 **对等** 文件互传与 NAS（Flutter Android 应用）：每台设备既可作客户端，也可开启本机 NAS 服务供其它已配对设备浏览与收发文件。无需独立 NAS 服务器。

**版本：** 2.0.0（见 `pubspec.yaml`）· **applicationId：** `com.hailimaofiles`

> Windows 桌面版见同系列仓库（构建与安装包说明在对应仓的 README / `packaging/windows`）。

## 功能特性

- **局域网发现**：UDP 组播发现附近设备；已配对设备可通过 HTTPS 探活保持在线状态
- **设备配对**：连接码 / 扫码 / 密码配对；信任基于 TLS 证书钉扎与配对共享密钥（非账号体系）
- **对称互传**：已配对设备之间点对点传文件（聊天会话内互传等）
- **本机 NAS**：一键开启 HTTPS 文件服务，对端可浏览目录、预览图片/视频、上传下载
- **共享落盘**：默认写入公共目录 `Download/HaiLiMaoFiles`（图片 / 视频 / 文档 / 其它）
- **异地组网兼容**：不内置穿透；可在 Tailscale / 蒲公英 / ZeroTier / WireGuard 等虚拟局域网上，通过「异地组网添加」填对方虚拟 IP + 连接码完成配对与访问
- **备份**：支持将本机内容备份到已配对对端（能力随版本演进，以应用内为准）

## 环境要求

- Flutter SDK，兼容 **Dart ^3.10.7**（见 `pubspec.yaml`）
- Android 工具链（本仓以 **Android** 为主）
- 真机或模拟器；局域网功能建议使用真机并处于同一网络（或同一虚拟局域网）

## 快速开始

1. 克隆仓库并进入目录后安装依赖：

   ```bash
   flutter pub get
   ```

2. 连接设备后直接运行：

   ```bash
   flutter run
   ```

3. 或构建 Debug APK：

   ```bash
   flutter build apk --debug
   ```

   输出：`build/app/outputs/flutter-apk/app-debug.apk`  
   （`applicationId`：`com.hailimaofiles`）

### 构建网络说明

若 Gradle 依赖下载失败或很慢，可在 `android/gradle.properties` 中开启本地 HTTP 代理相关开关（若项目已提供 `localProxyEnabled` 等项），将端口设为 Clash 等的 **HTTP/mixed** 端口（勿填 SOCKS）。

## 安全提示

- 切勿提交签名密钥库、本机私密配置或任何生产凭据。
- 设备间通信使用自签证书 + 配对密钥；请在可信网络或已组好的虚拟局域网中使用。
- 应用不提供账号云同步；配对与信任关系保存在本机。

## 与旧版项目的关系

旧版 [DiuBangNASClient](https://github.com/DianDanHuaJuan/DiuBangNASClient) 为「独立 NAS 服务端 + 客户端」模式。本项目改为 **设备对等**：无需单独服务端进程，包名与数据目录均已更换，**不能**与旧版覆盖安装或自动继承数据。

## 许可证

- 本项目源代码：**Apache License 2.0**（[`LICENSE`](LICENSE)、[`licenses/Apache-2.0.txt`](licenses/Apache-2.0.txt)、[`NOTICE`](NOTICE)）
- **商标**：Apache-2.0 不授予「海狸猫文件」等商标权，详见 `NOTICE`
- **LGPL 第三方**（media_kit / libmpv / FFmpeg 等）：[`THIRD_PARTY.md`](THIRD_PARTY.md)、[`licenses/LGPL-2.1.txt`](licenses/LGPL-2.1.txt)

## 第三方代码

- [`third_party/media_kit_libs_android_video`](third_party/media_kit_libs_android_video) — 视频相关原生库（Dart 包装为 MIT；捆绑的 libmpv/FFmpeg 为 LGPL，见 `THIRD_PARTY.md`）
