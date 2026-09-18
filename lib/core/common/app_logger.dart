import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:math';

import 'package:flutter/foundation.dart';

/// Unified debug logging entry (merges server + dio debug logging,
/// doc/02 §3.2 core/common). Later phases' shelf middleware and
/// dio interceptor route their output through this logger.
abstract final class AppLogger {
  static const String debugRequestIdHeader = 'x-diubang-debug-request-id';

  static final Random _random = Random.secure();

  /// Creates a request id for end-to-end log correlation.
  static String createDebugRequestId() {
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final suffix = _random.nextInt(1 << 20).toRadixString(16);
    return 'req-$timestamp-$suffix';
  }

  static void log(
    String message, {
    required String scope,
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> details = const <String, Object?>{},
  }) {
    // 配对/连接排障：debug 与 profile 都打到控制台，方便 flutter run 抓取
    if (kReleaseMode) {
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
