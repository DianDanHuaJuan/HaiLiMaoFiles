import 'package:flutter/material.dart';

/// files 子页（/devices/self/files 与 /devices/:peerId/files，doc/04 §4.5）。
///
/// 同一页面两种数据源（路由参数决定）：self=本机聚合视图（纯浏览/预览）；
/// peer=远程（可上传/下载，写只进对端四分类接收目录）。
/// 阶段 4 接 FileProvider、四分类 Tab 与缩略图；当前结构占位。
class DeviceFilesPage extends StatelessWidget {
  const DeviceFilesPage({super.key, required this.isSelf});

  /// true=本机源（self 保留字路由）；false=远程 peer 源。
  final bool isSelf;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(isSelf ? '我的文件' : '对方文件')),
      body: Center(
        child: Text(
          isSelf ? '本机四分类浏览建设中（阶段 4）' : '远程四分类浏览建设中（阶段 4）',
        ),
      ),
    );
  }
}
