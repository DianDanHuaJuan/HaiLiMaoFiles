import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';

/// TV 分栏焦点容器：上下只在本列移动，左右离开到相邻栏。
///
/// 侧栏 / 设备列表 / 设置菜单 / 详情等每一竖列包一层，遥控才会按列切换。
class TvColumnRegion extends StatelessWidget {
  const TvColumnRegion({
    super.key,
    required this.child,
    required this.memoryKey,
    this.regionKey,
    this.debugLabel,
    this.enter = DpadEnterBehavior.restore,
    this.leftEdge = DpadEdgeBehavior.leave,
    this.rightEdge = DpadEdgeBehavior.leave,
    this.upEdge,
    this.downEdge,
    this.onEdge,
  });

  final Widget child;
  final String memoryKey;
  final GlobalKey<DpadRegionState>? regionKey;
  final String? debugLabel;
  final DpadEnterBehavior enter;
  final DpadEdgeBehavior leftEdge;
  final DpadEdgeBehavior rightEdge;
  /// 覆盖默认「上下停」；例如概览顶栏「+」需 [DpadEdgeBehavior.leave]。
  final DpadEdgeBehavior? upEdge;
  final DpadEdgeBehavior? downEdge;
  final ValueChanged<TraversalDirection>? onEdge;

  @override
  Widget build(BuildContext context) {
    return DpadRegion(
      key: regionKey,
      memoryKey: memoryKey,
      debugLabel: debugLabel ?? memoryKey,
      enter: enter,
      verticalEdge: DpadEdgeBehavior.stop,
      leftEdge: leftEdge,
      rightEdge: rightEdge,
      upEdge: upEdge,
      downEdge: downEdge,
      onEdge: onEdge,
      child: child,
    );
  }
}

/// 空态 / 只读详情栏的落焦锚点，保证左右键能进入该列。
class TvFocusAnchor extends StatelessWidget {
  const TvFocusAnchor({
    super.key,
    required this.child,
    this.onSelect,
    this.entry = false,
  });

  final Widget child;
  final VoidCallback? onSelect;
  final bool entry;

  @override
  Widget build(BuildContext context) {
    return DpadFocusable(
      entry: entry,
      onSelect: onSelect,
      effects: const [
        DpadScaleEffect(scale: 1.02),
        DpadBorderEffect(
          width: 2,
          color: Color(0xFF3D8A5A),
          borderRadius: BorderRadius.all(Radius.circular(12)),
        ),
      ],
      child: child,
    );
  }
}
