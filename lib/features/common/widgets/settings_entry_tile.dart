import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';

import '../../../core/tv/tv_ui.dart';

/// 比设备卡略缩一号：上下 15 + 标题行 + 5 + 副标题行。
const double _kSettingsRowHeight =
    15 + (15 * 1.2) + 5 + (12 * 1.25) + 15;

/// 分组容器：轻微悬浮；行间居中约 3/4 宽细线。
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  /// 比 scaffold `#F5F4F1` 更白一点，仍低于纯白。
  static const Color _surface = Color(0xFFFCFBF9);
  static const Color _divider = Color(0xFFE7E3DA);

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final tv = TvUi.isTv;
    // TV：勿 clip，否则 Dpad 焦点描边被裁掉。
    return Material(
      color: _surface,
      elevation: tv ? 0 : 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: tv ? Clip.none : Clip.antiAlias,
      child: Padding(
        // TV：给焦点环留出外扩空间。
        padding: tv ? const EdgeInsets.symmetric(vertical: 4) : EdgeInsets.zero,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              children[i],
              if (i < children.length - 1)
                const Align(
                  child: FractionallySizedBox(
                    widthFactor: 0.75,
                    child: Divider(
                      height: 1,
                      thickness: 1,
                      color: _divider,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 设置行：高度 / 标题字号对齐设备卡；放入 [SettingsGroup] 内使用。
class SettingsEntryTile extends StatelessWidget {
  const SettingsEntryTile({
    super.key,
    required this.title,
    required this.onTap,
    this.icon,
    this.leading,
    this.trailing,
    this.subtitle,
    this.selected = false,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool selected;

  /// 标题与右箭头之间的可选提示（如传输 live 角标）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tv = TvUi.isTv;
    final iconBox = tv ? 34.0 : 42.0;
    final row = Material(
      color: selected ? const Color(0xFFEAF3EC) : Colors.transparent,
      borderRadius: BorderRadius.circular(tv ? 10 : 0),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tv ? 10 : 0),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: tv ? 48 : _kSettingsRowHeight,
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, tv ? 8 : 0, 10, tv ? 8 : 0),
            child: Row(
              children: [
                leading ??
                    Container(
                      width: iconBox,
                      height: iconBox,
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF3EC),
                        borderRadius: BorderRadius.circular(tv ? 9 : 11),
                      ),
                      child: Icon(
                        icon,
                        size: tv ? 18 : 22,
                        color: const Color(0xFF3D8A5A),
                      ),
                    ),
                SizedBox(width: tv ? 10 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tv ? 13 : 15,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: selected
                              ? const Color(0xFF2F6B45)
                              : const Color(0xFF1A1918),
                        ),
                      ),
                      if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: tv ? 11 : 12,
                            height: 1.25,
                            color: const Color(0xFF8B867C),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  trailing!,
                  const SizedBox(width: 6),
                ],
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: tv ? 16 : 20,
                  color: Colors.black.withValues(alpha: selected ? 0.45 : 0.32),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!tv) return row;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: DpadFocusable(
        onSelect: onTap,
        effects: const [
          DpadScaleEffect(scale: 1.02),
          DpadBorderEffect(
            width: 2,
            color: Color(0xFF3D8A5A),
            borderRadius: BorderRadius.all(Radius.circular(10)),
          ),
        ],
        child: row,
      ),
    );
  }
}
