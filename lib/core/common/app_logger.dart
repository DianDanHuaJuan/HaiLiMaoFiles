import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// Unified debug logging entry (merges server + dio debug logging,
/// doc/02 §3.2 core/common). Later phases' shelf middleware and
/// dio interceptor route their output through this logger.
///
/// 同时走 [debugPrint]，保证 `flutter run` / logcat 能看到 `I/flutter:` 行
///（仅 [developer.log] 时用户粘贴的 log 常漏掉业务日志）。
abstract final class AppLogger {
  static void log(
    String message, {
    required String scope,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> details = const <String, Object?>{},
  }) {
    if (kReleaseMode) return;
    final payload = <String, Object?>{
      'scope': scope,
      ...details,
    };
    final rendered = '[$scope] $message details=${jsonEncode(payload)}';
    debugPrint(rendered);
    if (error != null) {
      debugPrint('[$scope] error=$error');
    }
    developer.log(
      rendered,
      name: 'diubangwenjian.$scope',
      error: error,
      stackTrace: stackTrace,
    );
  }
}
