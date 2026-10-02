import 'package:flutter/material.dart';

import 'app/app.dart';
import 'app/bootstrap.dart';

Future<void> main() async {
  await bootstrap();
  // 网格场景：收紧全局 ImageCache，大预览走 PreviewDiskCache。
  PaintingBinding.instance.imageCache.maximumSize = 80;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;
  runApp(const DiuBangApp());
  scheduleDeferredStartup();
}
