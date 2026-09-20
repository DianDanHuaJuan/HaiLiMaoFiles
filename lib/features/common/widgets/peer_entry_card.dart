import 'package:flutter/material.dart';

/// 设备/对等条目卡（仿旧客户端 ServerEntryCard：在线浅绿 / 离线灰）。
class PeerEntryCard extends StatelessWidget {
  const PeerEntryCard({
    super.key,
    required this.title,
    required this.primaryText,
    this.secondaryText,
    this.onTap,
    this.onLongPress,
    this.leadingIcon = Icons.smartphone_outlined,
    this.isOnline,
    this.statusLabel,
    this.trailing,
  });

  final String title;
  final String primaryText;
  final String? secondaryText;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final IconData leadingIcon;
  final bool? isOnline;
  final String? statusLabel;
  final Widget? trailing;

  bool get _isOffline => isOnline == false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleColor = _isOffline
        ? const Color(0xFF9E9E9E)
        : (theme.textTheme.titleMedium?.color ?? const Color(0xFF1A1918));
    final primaryColor =
        _isOffline ? const Color(0xFFB0B0B0) : const Color(0xFF6D6C6A);
    final secondaryColor =
        _isOffline ? const Color(0xFFBDBDBD) : const Color(0xFF9C9B99);

    final cardBackgroundColor = () {
      if (isOnline == null) return Colors.white;
      if (_isOffline) return const Color(0xFFF0F0F0);
      return const Color(0xFFE8F5E9);
    }();

    return Material(
      color: cardBackgroundColor,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.35),
              width: 1.5,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 18, 12, 18),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: _isOffline
                        ? const Color(0xFFE0E0E0)
                        : theme.colorScheme.secondary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    leadingIcon,
                    color: _isOffline
                        ? const Color(0xFFBDBDBD)
                        : theme.colorScheme.primary,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: titleColor,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (_isOffline)
                            _Pill(
                              label: '离线',
                              background: const Color(0xFFE0E0E0),
                              foreground: const Color(0xFF9E9E9E),
                            )
                          else if (statusLabel != null &&
                              statusLabel!.isNotEmpty)
                            _Pill(
                              label: statusLabel!,
                              background: theme.colorScheme.secondary,
                              foreground: theme.colorScheme.primary,
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        primaryText,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 15,
                          color: primaryColor,
                        ),
                      ),
                      if (secondaryText != null &&
                          secondaryText!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          secondaryText!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                            color: secondaryColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 4),
                  trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 12,
              color: foreground,
              fontWeight: FontWeight.w500,
            ),
      ),
    );
  }
}
