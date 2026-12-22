import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

/// Android TV / Leanback 形态检测（双壳开关）。
///
/// 须在 [bootstrap] 内、[runApp] 前调用 [ensureInitialized]。
/// 调试可用 `--dart-define=FORCE_TV_UI=true` 强制走 TV 壳。
class TvUi {
  TvUi._();

  static const bool _forceTv = bool.fromEnvironment(
    'FORCE_TV_UI',
    defaultValue: false,
  );

  static bool _ready = false;
  static bool _isTv = false;

  /// 是否使用 TV 壳与 10ft 交互裁剪。
  static bool get isTv => _isTv;

  static bool get isReady => _ready;

  static Future<void> ensureInitialized() async {
    if (_ready) return;
    if (_forceTv) {
      _isTv = true;
      _ready = true;
      return;
    }
    if (kIsWeb || !Platform.isAndroid) {
      _isTv = false;
      _ready = true;
      return;
    }
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      final features = info.systemFeatures;
      _isTv = features.contains('android.software.leanback') ||
          features.contains('android.software.leanback_only') ||
          features.contains('android.hardware.type.television');
    } catch (_) {
      _isTv = false;
    }
    _ready = true;
  }
}
