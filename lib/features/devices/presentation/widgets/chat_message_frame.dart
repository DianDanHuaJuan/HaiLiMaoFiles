import 'package:flutter/material.dart';

import '../../domain/entities/chat_message.dart';

/// 气泡外侧：头像 + 名称 + 时间（对齐原项目互传会话行布局）。
class ChatMessageFrame extends StatelessWidget {
  const ChatMessageFrame({
    super.key,
    required this.message,
    required this.senderName,
    required this.child,
  });

  final ChatMessage message;
  final String senderName;
  final Widget child;

  bool get _mine => message.direction == ChatDirection.outbound;

  @override
  Widget build(BuildContext context) {
    final nameStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
          color: const Color(0xFF9C9B99),
          fontWeight: FontWeight.w600,
        );
    final timeStyle = Theme.of(context).textTheme.labelSmall?.copyWith(
          color: const Color(0xFFB0AEAA),
        );

    final column = Column(
      crossAxisAlignment:
          _mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(
            left: _mine ? 0 : 4,
            right: _mine ? 4 : 0,
            bottom: 4,
          ),
          child: Text(senderName, style: nameStyle),
        ),
        child,
        Padding(
          padding: EdgeInsets.only(
            top: 4,
            left: _mine ? 0 : 4,
            right: _mine ? 4 : 0,
          ),
          child: Text(_formatTime(message.createdAtMs), style: timeStyle),
        ),
      ],
    );

    return Align(
      alignment: _mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.88,
        ),
        child: Row(
          mainAxisAlignment:
              _mine ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!_mine) ...[
              _ChatAvatar(name: senderName),
              const SizedBox(width: 8),
            ],
            Flexible(child: column),
            if (_mine) ...[
              const SizedBox(width: 8),
              _ChatAvatar(name: senderName),
            ],
          ],
        ),
      ),
    );
  }

  static String _formatTime(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final hm =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    final sameDay =
        dt.year == now.year && dt.month == now.month && dt.day == now.day;
    if (sameDay) return hm;
    return '${dt.month}/${dt.day} $hm';
  }
}

class _ChatAvatar extends StatelessWidget {
  const _ChatAvatar({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final label = _initial(name);
    final bg = _colorFor(name);
    return CircleAvatar(
      radius: 20,
      backgroundColor: bg,
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: 16,
        ),
      ),
    );
  }

  static String _initial(String name) {
    final t = name.trim();
    if (t.isEmpty) return '?';
    final runes = t.runes;
    if (runes.isEmpty) return '?';
    return String.fromCharCode(runes.first).toUpperCase();
  }

  static Color _colorFor(String name) {
    const palette = <Color>[
      Color(0xFF5B8C5A),
      Color(0xFF4A7C9B),
      Color(0xFFB07D4B),
      Color(0xFF8B6B9E),
      Color(0xFFC45C5C),
      Color(0xFF3D8A7A),
    ];
    var h = 0;
    for (final c in name.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return palette[h % palette.length];
  }
}
