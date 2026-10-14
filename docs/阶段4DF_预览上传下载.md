# 阶段 4D–F · 预览 / 上传 / 下载传输

> 2026-10-02 更新：双平面（MediaStore 媒体 + CurrentRoot 文件托底）；对端写入 `inbox/<peer>/`。

## 存储平面

| 平面 | 用途 | 说明 |
|------|------|------|
| **写** | 对端 NAS/WebDAV/互传接收 | `CurrentRoot/inbox/<peerFingerprint>/`，写后 `MediaScanner` 尽量进系统相册 |
| **读·媒体** | 照片/视频（+其他分类中的音频） | `rootId=library` → MediaStore（含 inbox 内已扫描媒体） |
| **读·文件** | 文档/其他/OTG 托底 | `rootId=fs` → CurrentRoot 目录树 |

## 文件浏览 UI

- 四分类：照片 / 视频 / 文档 / 其他
- 照片/视频：MediaStore；文档/其他：共享根（其他并入音频）
- 网格：4 列、正方形缩略图；不显示文件名与大小

## 预览

全屏画廊：黑底、右上关闭、横向滑动、手势缩放、media_kit 视频。

## NAS 开启权限

概览打开 NAS 时申请：相册 + 视频 + 存储 + 全部文件访问（远程删除 MediaStore 媒体依赖 MES）。

## 上传 / 下载

对端 FAB 上传 → 对端设备的 `inbox/<本机指纹>/`；多选下载；`TransfersPage`。
