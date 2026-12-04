# 第三方组件与许可证

本项目源代码采用 **Apache License 2.0**（见根目录 `LICENSE`、`licenses/Apache-2.0.txt`、`NOTICE`）。

下列组件的许可证**独立于**本项目主协议，分发本应用二进制时须一并遵守其义务。

## LGPL 组件（须附带许可证与对应源码说明）

完整许可证文本：[`licenses/LGPL-2.1.txt`](licenses/LGPL-2.1.txt)

| 组件 | 用途 | 许可证 | 本仓位置 / 上游 |
|------|------|--------|-----------------|
| **libmpv**（及捆绑的 **FFmpeg** 库） | 视频预览播放（`media_kit` / `media_kit_video` / `media_kit_libs_android_video`） | LGPL-2.1+（以上游与预编译库声明为准） | Dart：pub.dev `media_kit*`；Android 原生库 fork：[`third_party/media_kit_libs_android_video`](third_party/media_kit_libs_android_video)（该目录 Dart 包装为 MIT，**原生 so 仍受 libmpv/FFmpeg 等 LGPL 约束**） |
| **FFmpeg**（可执行文件，仅 Windows 伴生仓） | 缩略图抽帧、HLS 转码等 | LGPL（本仓裁剪构建，无 GPL 编码器如 libx264） | 见 Windows 仓 `assets/ffmpeg.exe`、`tool/build_ffmpeg_lgpl_wsl.sh` |

### LGPL 合规要点（分发二进制时）

1. **保留许可证文本**：安装包或发布物中保留 `licenses/LGPL-2.1.txt`（或等价副本），并在本文件 / `NOTICE` 中指明 LGPL 组件。
2. **对应源码（Corresponding Source）**：
   - **libmpv / media_kit 原生库**：使用上游公开发布的源码与构建说明；本 fork 仅调整 Android 打包基线时，以 `third_party/media_kit_libs_android_video` 及上游 [media_kit](https://github.com/media-kit/media-kit) / [mpv](https://github.com/mpv-player/mpv) / [FFmpeg](https://ffmpeg.org/) 为准。如需向接收方提供本分发所用原生库的对应源码，请按上游版本标签获取，或联系本仓库维护者索取构建所用版本说明。
   - **Windows `ffmpeg.exe`**：使用本仓 `tool/build_ffmpeg_lgpl_wsl.sh` 自 FFmpeg 官方源码做 **LGPL 裁剪**交叉编译；请勿用网上 GPL 构建替换。对应源码为构建时所用的 FFmpeg 源码树（脚本默认指向本机 `/mnt/d/ffmpeg`）；接收方可按同脚本自行复现，或向维护者索取该次构建所用源码快照说明。
3. **动态链接 / 可替换**：本项目通过插件与独立可执行文件使用上述库，未将本项目 Apache-2.0 代码 relicensed 为 LGPL；修改 LGPL 库后，可按 LGPL 要求提供替换或再链接途径。
4. **勿混入 GPL 编码器**：Windows 自建 ffmpeg **禁止**链接 GPL-only 组件（如 libx264）。更换预编译包前须确认许可证仍为 LGPL。

## 其他第三方

| 组件 | 许可证 | 说明 |
|------|--------|------|
| `third_party/media_kit_libs_android_video`（Dart/插件包装） | MIT | 见该目录 `LICENSE`；**不含**对捆绑原生 LGPL 库的再授权 |
| Flutter / Dart 生态其它依赖 | 各包自有许可证 | 构建产物中的汇总见 Flutter `NOTICES` / `NOTICES.Z` |

商标、字号与图标不受 Apache-2.0 授予，见 `NOTICE`。
