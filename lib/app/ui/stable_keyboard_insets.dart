import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// 键盘动画的中间高度不传给子树。
///
/// 引擎仍会每帧更新上层 [MediaQuery]。这里只有本控件跟着重建。
/// Android 在动画开始时送来最终高度，输入区立刻摆到那里。
/// 没有这条通知时，仍用上一轮高度；再没有就等停稳。停稳后若有偏差再纠正一次。
class StableKeyboardInsets extends StatefulWidget {
  const StableKeyboardInsets({super.key, required this.child});

  final Widget child;

  @override
  State<StableKeyboardInsets> createState() => _StableKeyboardInsetsState();
}

class _StableKeyboardInsetsState extends State<StableKeyboardInsets> {
  static const _channel = MethodChannel('com.diubangwenjian/keyboard_inset');
  static const _settle = Duration(milliseconds: 80);

  /// 子树当前采用的键盘高度。
  double _committed = 0;

  /// 引擎最近一次报上来的高度。
  double _live = 0;

  /// 上一轮停稳后的键盘高度，供下一次一开始就摆到位。
  double _cached = 0;

  Timer? _settleTimer;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onNativeTarget);
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  /// Android 在动画 onStart 送来的最终高度，立刻摆到这个位置。
  Future<void> _onNativeTarget(MethodCall call) async {
    if (call.method != 'target') return;
    final raw = call.arguments;
    if (raw is! num) return;
    final height = raw.toDouble();
    if (height <= 0.5 || !mounted) return;
    _cached = height;
    _commit(height);
  }

  void _onLive(double live) {
    if ((live - _live).abs() < 0.5) return;
    final wasClosed = _live <= 0.5;
    _live = live;
    _settleTimer?.cancel();
    if (live <= 0.5) {
      _commit(0);
      return;
    }
    if (wasClosed && _cached > 0.5) {
      _commit(_cached);
    }
    _settleTimer = Timer(_settle, () {
      if (!mounted) return;
      _cached = _live;
      _commit(_live);
    });
  }

  void _commit(double next) {
    if ((next - _committed).abs() < 0.5) return;
    setState(() => _committed = next);
  }

  @override
  Widget build(BuildContext context) {
    return _FrozenKeyboardInsets(
      committedBottom: _committed,
      onLive: _onLive,
      child: widget.child,
    );
  }
}

class _FrozenKeyboardInsets extends StatelessWidget {
  const _FrozenKeyboardInsets({
    required this.committedBottom,
    required this.onLive,
    required this.child,
  });

  final double committedBottom;
  final ValueChanged<double> onLive;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final liveBottom = mq.viewInsets.bottom;
    WidgetsBinding.instance.addPostFrameCallback((_) => onLive(liveBottom));
    return MediaQuery(
      data: mq.copyWith(
        viewInsets: mq.viewInsets.copyWith(bottom: committedBottom),
      ),
      child: child,
    );
  }
}
