import 'dart:math';

/// 本机 / 对端展示用 emoji 预置（设置页与首次安装共用）。
abstract final class DeviceEmojiPresets {
  static const list = <String>[
    '😀', '😎', '🤖', '🐱', '🐶', '🐼', '🦊', '🐸',
    '🐯', '🦁', '🐨', '🐵', '🦄', '🐝', '🌸', '🍀',
    '⭐', '🔥', '💡', '📱', '💻', '🏠', '🎵', '🎮',
  ];

  static String random([Random? random]) {
    final r = random ?? Random();
    return list[r.nextInt(list.length)];
  }
}
