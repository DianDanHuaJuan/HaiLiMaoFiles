import 'package:flutter/material.dart';

/// 全项目唯一 Modal 底栏入口。见 `doc/统一底栏弹窗机制.md`。
abstract final class AppSheet {
  static const _radius = BorderRadius.vertical(top: Radius.circular(20));

  /// - [useRootNavigator]：盖住 Shell 底栏，避免内容被导航栏裁切。
  /// - [isScrollControlled]：按内容增高，避免默认约半屏裁切。
  /// - 底部补 `padding.bottom`：`useSafeArea` 不抬底部，需自行避开手势条。
  static Future<T?> show<T>({
    required BuildContext context,
    required WidgetBuilder builder,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: _radius),
      clipBehavior: Clip.antiAlias,
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 220),
        reverseDuration: Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (sheetContext) {
        final mq = MediaQuery.of(sheetContext);
        return Padding(
          padding: EdgeInsets.only(
            bottom: mq.viewInsets.bottom + mq.padding.bottom,
          ),
          child: builder(sheetContext),
        );
      },
    );
  }
}
