import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/common/key_value_store.dart';

/// 聊天未读（星号）：有 inbound 文字/报价即标记，进该 peer 聊天页清除。
///
/// 见 docs/聊天互传路线综合策略.md §3。
class ChatUnreadStore extends ChangeNotifier {
  ChatUnreadStore({KeyValueStore? keyValueStore}) : _kv = keyValueStore {
    _load();
  }

  static const _prefsKey = 'chat_unread_peers';

  final KeyValueStore? _kv;
  final Set<String> _unread = {};
  String? _viewingPeer;

  Set<String> get unreadPeers => Set.unmodifiable(_unread);

  bool hasUnread(String peerFingerprint) =>
      _unread.contains(peerFingerprint.trim());

  /// 聊天页可见时调用；同 peer 入站不点星，并清除已有未读。
  void setViewingPeer(String? peerFingerprint) {
    final fp = peerFingerprint?.trim();
    _viewingPeer = (fp == null || fp.isEmpty) ? null : fp;
    if (_viewingPeer != null) {
      clear(_viewingPeer!);
    }
  }

  /// 离开某聊天页时调用；若已切到另一 peer 的聊天则不动。
  void clearViewingIf(String peerFingerprint) {
    final fp = peerFingerprint.trim();
    if (_viewingPeer == fp) {
      _viewingPeer = null;
    }
  }

  void mark(String peerFingerprint) {
    final fp = peerFingerprint.trim();
    if (fp.isEmpty) return;
    if (_viewingPeer == fp) return;
    if (_unread.add(fp)) {
      _persist();
      notifyListeners();
    }
  }

  void clear(String peerFingerprint) {
    final fp = peerFingerprint.trim();
    if (fp.isEmpty) return;
    if (_unread.remove(fp)) {
      _persist();
      notifyListeners();
    }
  }

  void _load() {
    final raw = _kv?.getString(_prefsKey);
    if (raw == null || raw.isEmpty) return;
    for (final part in raw.split(',')) {
      final fp = part.trim();
      if (fp.isNotEmpty) _unread.add(fp);
    }
  }

  void _persist() {
    final kv = _kv;
    if (kv == null) return;
    unawaited(kv.setString(_prefsKey, _unread.join(',')));
  }
}
