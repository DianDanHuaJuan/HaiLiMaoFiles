import 'package:flutter/material.dart';

/// Local file browser. Placeholder in phase 0; FileProvider
/// aggregation lands in phase 4 (doc/03 阶段4).
class FileBrowserPage extends StatelessWidget {
  const FileBrowserPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('我的文件')),
      body: const Center(child: Text('阶段 4 实现：本机/媒体库/远端聚合浏览')),
    );
  }
}
