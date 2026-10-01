import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/task/transfer_task.dart';
import '../../application/offer_accept_service.dart';
import '../../domain/entities/chat_message.dart';

class DeviceChatState {
  const DeviceChatState({
    this.messages = const [],
    this.tasksById = const {},
    this.connecting = false,
    this.busy = false,
    this.error,
  });

  final List<ChatMessage> messages;
  final Map<String, TransferTask> tasksById;
  final bool connecting;
  final bool busy;
  final String? error;

  DeviceChatState copyWith({
    List<ChatMessage>? messages,
    Map<String, TransferTask>? tasksById,
    bool? connecting,
    bool? busy,
    String? error,
    bool clearError = false,
  }) =>
      DeviceChatState(
        messages: messages ?? this.messages,
        tasksById: tasksById ?? this.tasksById,
        connecting: connecting ?? this.connecting,
        busy: busy ?? this.busy,
        error: clearError ? null : (error ?? this.error),
      );
}

class DeviceChatCubit extends Cubit<DeviceChatState> {
  DeviceChatCubit({required this.peerId}) : super(const DeviceChatState());

  final String peerId;
  OfferAcceptService? _offers;
  StreamSubscription? _changesSub;
  StreamSubscription? _wsSub;

  Future<void> start() async {
    emit(state.copyWith(connecting: true, clearError: true));
    try {
      await serviceLocator.ensureTransferStack();
      await serviceLocator.ensureHostRunning();
      _offers = await serviceLocator.offerAcceptService();
      await _offers!.expireOffers();
      await serviceLocator.realtimeSession().connect(peerId);
      _wsSub ??= serviceLocator.realtimeSession().events.listen((event) {
        unawaited(_offers!.handleInboundEvent(peerId, event));
      });
      await _offers!.syncPendingFromPeer(peerId);
      await _reload();
      _changesSub ??= _offers!.changes.listen((_) => _reload());
    } catch (e) {
      emit(state.copyWith(error: e.toString()));
    } finally {
      emit(state.copyWith(connecting: false));
    }
  }

  Future<void> _reload() async {
    final chat = await serviceLocator.chatRepository();
    final messages = await chat.messagesFor(peerId);
    final store = await serviceLocator.transferTaskStore();
    final tasks = <String, TransferTask>{};
    for (final m in messages) {
      if (m.kind != ChatMessageKind.offer) continue;
      final t = await store.findById(m.body);
      if (t != null) tasks[t.id] = t;
    }
    if (!isClosed) {
      emit(state.copyWith(messages: messages, tasksById: tasks));
    }
  }

  Future<void> sendText(String text) async {
    final offers = _offers;
    if (offers == null) return;
    emit(state.copyWith(busy: true, clearError: true));
    try {
      await offers.sendText(peerFingerprint: peerId, text: text);
      await _reload();
    } catch (e) {
      emit(state.copyWith(error: e.toString()));
    } finally {
      emit(state.copyWith(busy: false));
    }
  }

  Future<void> pickAndSendFiles(BuildContext context) async {
    final offers = _offers;
    if (offers == null) return;
    final picked = await serviceLocator.localPickFacade().pickWithChooser(context);
    if (picked == null || picked.isEmpty) return;
    final files = <File>[
      for (final item in picked.items) File(item.localPath),
    ];
    if (files.isEmpty) return;

    emit(state.copyWith(busy: true, clearError: true));
    try {
      await offers.sendFiles(peerFingerprint: peerId, files: files);
      await _reload();
      if (picked.unavailableCount > 0) {
        emit(
          state.copyWith(
            error: '有 ${picked.unavailableCount} 个文件无法访问，已跳过',
          ),
        );
      }
    } catch (e) {
      emit(state.copyWith(error: e.toString()));
    } finally {
      emit(state.copyWith(busy: false));
    }
  }

  Future<void> acceptOffer(String taskId) async {
    final offers = _offers;
    if (offers == null) return;
    emit(state.copyWith(busy: true, clearError: true));
    try {
      await offers.acceptOffer(taskId);
      await _reload();
    } catch (e) {
      emit(state.copyWith(error: e.toString()));
      await _reload();
    } finally {
      emit(state.copyWith(busy: false));
    }
  }

  Future<void> refresh() async {
    final offers = _offers;
    if (offers == null) return;
    await offers.syncPendingFromPeer(peerId);
    await _reload();
  }

  @override
  Future<void> close() async {
    await _changesSub?.cancel();
    await _wsSub?.cancel();
    return super.close();
  }
}
