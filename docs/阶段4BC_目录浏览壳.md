# 阶段 4B+C · 目录数据面 + 浏览壳

> 对照「文件浏览移植规划」阶段 B / C；2026-10-01。

## B · 数据面（已落地）

| 项 | 位置 |
|---|---|
| `ShareReader.listDirectory` / `deleteEntry` | `lib/core/storage/share_reader.dart` |
| `file_list` 支持 `rootId`+`path`、返回目录 | `FileListHandler` |
| `file_content` 支持 `path` | `FileContentHandler` |
| `batch-delete` 走 ShareReader | `BatchDeleteHandler` |
| `FileProvider` 本机/远程 | `lib/core/file_provider/` |

## C · 浏览壳（已落地）

| 项 | 位置 |
|---|---|
| `DeviceFilesCubit` | 本机来源筛选 / 分类 / 面包屑 / 多选删除 |
| `DeviceFilesPage` | 网格·列表切换、筛选条、面包屑、进入目录、批量删除 |
| 预览 / 上传 / 下载 | **延后** Stage D–F（点文件暂 SnackBar 提示） |

## 验收

- [ ] 本机 files：可进子目录；面包屑回退；分类筛选目录仍可见
- [ ] 对端 files（对方开 NAS）：列表 + 进目录 + 多选删除
- [ ] `flutter test test/features/nas/file_list_handler_test.dart test/core/file_provider/`

## 下阶段

D–F 已落（见 `阶段4DF_预览上传下载.md`）。
