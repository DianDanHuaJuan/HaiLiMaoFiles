import 'package:flutter/foundation.dart';

// =============================================================================
// RESUME-DIAG 临时诊断日志
// 用途：flutter run 终端对照「NAS 端后台→回前台重建」与「对端感知已配对上线」
// 删除：问题解决后删除本文件，并 grep `ResumeDiag` / `RESUME-DIAG` 去掉全部调用
// =============================================================================

abstract final class ResumeDiag {
  static const tag = 'RESUME-DIAG';

  static DateTime? pausedAt;
  static DateTime? resumedAt;
  static int _seq = 0;

  static void markPaused() {
    pausedAt = DateTime.now();
    log('lifecycle.paused');
  }

  static void markResumed() {
    resumedAt = DateTime.now();
    final bg = pausedAt == null
        ? null
        : resumedAt!.difference(pausedAt!).inMilliseconds;
    log('lifecycle.resumed', {'bgMs': bg});
  }

  /// 回前台后 3 分钟内视为热窗口（卡 2～3 分钟时把这段打全）。
  static bool get isHot {
    final t = resumedAt;
    if (t == null) return false;
    return DateTime.now().difference(t) < const Duration(minutes: 3);
  }

  static int? get sinceResumeMs {
    final t = resumedAt;
    if (t == null) return null;
    return DateTime.now().difference(t).inMilliseconds;
  }

  static String shortFp(String? fp) {
    if (fp == null || fp.isEmpty) return '-';
    return fp.length <= 8 ? fp : fp.substring(0, 8);
  }

  static void log(String step, [Map<String, Object?> extra = const {}]) {
    if (kReleaseMode) return;
    _seq++;
    final buf = StringBuffer('$tag #$_seq $step');
    final sr = sinceResumeMs;
    if (sr != null) {
      buf.write(' +${sr}ms');
    }
    if (extra.isNotEmpty) {
      extra.forEach((k, v) {
        buf.write(' $k=$v');
      });
    }
    // ignore: avoid_print — 必须出现在 flutter run 终端
    print(buf.toString());
  }
}
