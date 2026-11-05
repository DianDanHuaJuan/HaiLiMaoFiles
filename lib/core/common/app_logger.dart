import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// Unified debug logging entry (merges server + dio debug logging,
/// doc/02 §3.2 core/common). Later phases' shelf middleware and
/// dio interceptor route their output through this logger.
abstract final class AppLogger {
  /// 局域网互见排障：release 也落盘/控制台（过夜复现用；查完可关）。
  static const lanDbgAlways = true;

  static void log(
    String message, {
    required String scope,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> details = const <String, Object?>{},
  }) {
    // 配对/连接排障：debug 与 profile 都打到控制台；lan_dbg 过夜复现 release 也打。
    if (kReleaseMode && !(lanDbgAlways && scope == 'lan_dbg')) {
      return;
    }
    final payload = <String, Object?>{
      'scope': scope,
      ...details,
    };
    final rendered = '[$scope] $message details=${jsonEncode(payload)}';
    developer.log(
      rendered,
      name: 'diubangwenjian.$scope',
      error: error,
      stackTrace: stackTrace,
    );
    // ignore: avoid_print — 实测排障需要 flutter run 终端必见
    print(rendered);
  }
}
