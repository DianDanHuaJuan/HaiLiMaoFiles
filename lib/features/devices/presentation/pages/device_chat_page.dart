import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/peer_session_navigation.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/task/transfer_task.dart';
import '../../../preview/gallery_launcher.dart';
import '../../application/chat_media_preview.dart';
import '../../application/chat_offer_media_cache.dart';
import '../../domain/entities/chat_message.dart';
import '../cubits/device_chat_cubit.dart';
import '../widgets/chat_bubble_widget.dart';
import '../widgets/offer_card_widget.dart';

bool _peerHasNas(String peerId) {
  for (final o in serviceLocator.peerRegistry().onlinePaired) {
    if (o.fingerprint == peerId) return o.nasService;
  }
  return false;
}

/// chat 子页：文字气泡 + 报价卡（阶段 2）。
class DeviceChatPage extends StatelessWidget {
  const DeviceChatPage({super.key, required this.peerId});

  final String peerId;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => DeviceChatCubit(peerId: peerId)..start(),
      child: _DeviceChatView(peerId: peerId),
    );
  }
}

class _DeviceChatView extends StatefulWidget {
  const _DeviceChatView({required this.peerId});

  final String peerId;

  @override
  State<_DeviceChatView> createState() => _DeviceChatViewState();
}

class _DeviceChatViewState extends State<_DeviceChatView> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // canPop:false 时回调里只用 goToDevicesList（go），禁止 pop/maybePop。
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        unawaited(goToDevicesList(context));
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(
            onPressed: () => unawaited(goToDevicesList(context)),
          ),
          title: FutureBuilder<Peer?>(
            future: serviceLocator
                .peerRepository()
                .then((r) => r.findByFingerprint(widget.peerId)),
            builder: (context, snapshot) =>
                Text(snapshot.data?.name ?? '聊天'),
          ),
          // 对端开启 NAS 时：文件夹入口在标题下方靠右（不再放 actions，亦无刷新键）。
          bottom: _peerHasNas(widget.peerId)
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(40),
                  child: _ChatNasFilesBar(peerId: widget.peerId),
                )
              : null,
        ),
        body: Column(
        children: [
          Expanded(
            child: BlocConsumer<DeviceChatCubit, DeviceChatState>(
              listener: (context, state) {
                if (state.error != null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(state.error!)),
                  );
                }
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (_scroll.hasClients) {
                    _scroll.jumpTo(_scroll.position.maxScrollExtent);
                  }
                });
              },
              builder: (context, state) {
                if (state.connecting && state.messages.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (state.messages.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        '发送文字或文件开始互传',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  itemCount: state.messages.length,
                  itemBuilder: (context, index) {
                    final msg = state.messages[index];
                    if (msg.kind == ChatMessageKind.offer) {
                      final task = state.tasksById[msg.body];
                      final canPreview = isChatMediaPreviewable(task) ||
                          canPullChatImagePreview(task);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: OfferCardWidget(
                          message: msg,
                          task: task,
                          busy: state.busy,
                          onOpenPreview: canPreview && task != null
                              ? () => unawaited(
                                    _openMediaPreview(context, state, task),
                                  )
                              : null,
                          onAccept: task == null ||
                                  msg.direction != ChatDirection.inbound ||
                                  (task.state != TransferTaskState.offered &&
                                      task.state != TransferTaskState.failed)
                              ? null
                              : () => context
                                  .read<DeviceChatCubit>()
                                  .acceptOffer(task.id),
                        ),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ChatBubbleWidget(message: msg),
                    );
                  },
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Material(
              color: Colors.white,
              elevation: 8,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '发送文件',
                      onPressed: () =>
                          context.read<DeviceChatCubit>().pickAndSendFiles(context),
                      icon: const Icon(Icons.attach_file),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        minLines: 1,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          hintText: '输入消息',
                          isDense: true,
                          border: OutlineInputBorder(),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                        onSubmitted: (_) => _send(context),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: () => _send(context),
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  void _send(BuildContext context) {
    final text = _controller.text;
    _controller.clear();
    context.read<DeviceChatCubit>().sendText(text);
  }

  Future<void> _openMediaPreview(
    BuildContext context,
    DeviceChatState state,
    TransferTask task,
  ) async {
    String? cachedPath;
    if (!isChatMediaPreviewable(task) && canPullChatImagePreview(task)) {
      try {
        cachedPath = await ChatOfferMediaCache().ensureOriginalCached(
          task: task,
        );
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
        return;
      }
    }
    final current = fileEntryFromTransferTask(
      task,
      overrideAbsolutePath: cachedPath,
    );
    if (current == null) return;
    final cachedMap = <String, String>{
      if (cachedPath != null) task.id: cachedPath,
    };
    var media = chatSessionMediaEntries(
      messages: state.messages,
      tasksById: state.tasksById,
      cachedPathsByTaskId: cachedMap,
    );
    if (media.isEmpty) media = [current];
    if (!context.mounted) return;
    await openGalleryPreview(
      context: context,
      mediaFiles: media,
      current: current,
      isSelf: true,
    );
  }
}

/// AppBar 标题下方靠右：回对端文件浏览。
class _ChatNasFilesBar extends StatelessWidget {
  const _ChatNasFilesBar({required this.peerId});

  final String peerId;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 8, bottom: 4),
        child: IconButton(
          tooltip: '文件',
          visualDensity: VisualDensity.compact,
          onPressed: () => context.go(RoutePaths.deviceFilesFor(peerId)),
          icon: const Icon(Icons.folder_outlined),
        ),
      ),
    );
  }
}
