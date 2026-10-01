import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_view/photo_view.dart';

import '../preview_args.dart';

/// 图片预览（本机路径 / 内存字节）。
class ImagePreviewPage extends StatelessWidget {
  const ImagePreviewPage({super.key, required this.args});

  final PreviewArgs args;

  @override
  Widget build(BuildContext context) {
    ImageProvider? provider;
    if (args.hasLocalFile) {
      provider = FileImage(File(args.localPath!));
    } else if (args.hasBytes) {
      provider = MemoryImage(Uint8List.fromList(args.bytes!));
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(args.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: provider == null
          ? const Center(
              child: Text('无法打开图片', style: TextStyle(color: Colors.white70)),
            )
          : PhotoView(
              imageProvider: provider,
              minScale: PhotoViewComputedScale.contained,
              maxScale: PhotoViewComputedScale.covered * 3,
              backgroundDecoration: const BoxDecoration(color: Colors.black),
              loadingBuilder: (context, event) => const Center(
                child: CircularProgressIndicator(color: Colors.white),
              ),
              errorBuilder: (context, error, stackTrace) => const Center(
                child: Text('加载失败', style: TextStyle(color: Colors.white70)),
              ),
            ),
    );
  }
}
