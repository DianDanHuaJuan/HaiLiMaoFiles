# 阶段 3 · NAS 能力施工状态

> 对照 `03_施工规划.md` 阶段 3；持续更新。

## 已落地（2026-09-28）

| 项 | 说明 |
|---|---|
| 3.1 开关机架 | `NasServiceSwitch` + Cubit；概览首次开启确认；announce `nas` cap |
| nas_route_guard | 守卫 files/thumbnail/dashboard/backup/preview/profile/dav；关→503 |
| 3.3 API | file_list / content / upload / thumbnail / batch thumbnails / batch-delete / device profile / dashboard / backup preflight / preview hls |
| 3.2 WebDAV | PROPFIND / GET / HEAD / PUT / DELETE / MKCOL |
| 3.4 媒体 | `ThumbnailService`（图片 package:image；视频 Android loadThumbnail 桥）；HLS：有 ffmpeg 尝试转码，否则 `mode=direct` |
| 3.5 备份编目 | `BackupCatalogService` → 当前根下 `backup/<fp>/` |
| 3.6 系统信息 | `DashboardPayloadBuilder` + `SystemInfoService`；概览环图已接 LocalSystemStats |
| 3.7 控制 | 概览 NAS 下拉：开关 + **端口即时重启宿主** + **配对密码重生/复制** |
| files 子页 | **4B–F 已落地**：浏览壳 + 缩略图/预览 + 上传/下载 + 传输列表（见 `阶段4BC_目录浏览壳.md`、`阶段4DF_预览上传下载.md`） |

## 刻意延后

| 项 | 说明 |
|---|---|
| 3.8 前台服务 / 电池优化 | 按产品安排后做 |
| HLS 静态目录挂载 | 转码产物本阶段落临时目录；对外 playlist HTTP 挂载可阶段 4 补 |

## 双机冒烟

- [ ] A 开 NAS → B files 列表 + 缩略图 + 下载/上传
- [ ] A 关 → B 刷新失败；`/api/v1/files` 503
- [ ] A NAS 下拉改端口 → B 用新端口可达；重生密码后旧密码无法配对
- [ ] PUT /dav/x.bin 与 PROPFIND 可见

## 标签

建议完整冒烟后：`v0.4-phase3`（前台保活未做可在说明中注明）
