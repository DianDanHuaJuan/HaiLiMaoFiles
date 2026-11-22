# Windows 缩略图与预览图生成：规划与施工方案

> 安卓仓指针。**正文以 Windows 仓为准**：  
> `D:\tmp\DiuBangWenJian_Windows\docs\Windows缩略图与预览图生成规划和施工方案.md`

Windows 作 NAS 主机时：按需生成必须；grid+preview 落盘于共享根 `.thumbs`；全局生成闸；远程浏览请求优先于空闲预热；预热并发为 ⌊CPU 逻辑核心/2⌋（clamp 1～4）。HTTP 契约仍为 `GET /api/v1/thumbnail?type=grid|preview`。修订原 [`缩略图与预览图缓存方案.md`](./缩略图与预览图缓存方案.md) 中「preview 服务端不落盘」「不做空闲预热」两条（**仅 Windows 主机侧**）。
