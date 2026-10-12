import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import 'dart:async';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/peer_session_navigation.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../cubits/device_files_cubit.dart';

/// 设备文件浏览页（本机 / 对端共享区）。
///
/// 网格与四分类对齐原 DiuBangNASClient FileListView / FileCategoryFilter。
class DeviceFilesPage extends StatelessWidget {
  const DeviceFilesPage({
    super.key,
    required this.isSelf,
    this.peerId,
    this.peerTitle,
  });

  final bool isSelf;
  final String? peerId;
  final String? peerTitle;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => DeviceFilesCubit(
        isSelf: isSelf,
        peerId: peerId,
        peerTitle: peerTitle,
      )..start(),
      child: const _DeviceFilesView(),
    );
  }
}

class _DeviceFilesView extends StatelessWidget {
  const _DeviceFilesView();

  /// 浏览层是否应「吃掉」返回（上一级目录 / 退出外置面）。
  bool _consumeBrowseBack(DeviceFilesCubit cubit, DeviceFilesState state) {
    if (state.path.isNotEmpty ||
        (state.isExternalSurface &&
            state.externalVolumePath != null &&
            state.externalVolumes.length > 1)) {
      cubit.goUp();
      return true;
    }
    if (state.isExternalSurface) {
      cubit.setSurface(LocalBrowseSurface.local);
      return true;
    }
    return false;
  }

  /// 需要拦截系统返回时为 true。本机路由根交给 Navigator pop，避免
  /// `canPop: false` + `pop/maybePop` 死循环。
  bool _interceptSystemBack(DeviceFilesCubit cubit, DeviceFilesState state) {
    if (state.path.isNotEmpty) return true;
    if (state.isExternalSurface) return true;
    // 对端根：须 leave + go，不能裸 pop。
    return !cubit.isSelf;
  }

  void _handleBack(BuildContext context, DeviceFilesState state) {
    final cubit = context.read<DeviceFilesCubit>();
    if (_consumeBrowseBack(cubit, state)) return;
    if (!cubit.isSelf) {
      unawaited(goToDevicesList(context));
      return;
    }
    // 本机根：与 PopScope(canPop: true) 一致，只 pop 一次。
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(RoutePaths.devices);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DeviceFilesCubit, DeviceFilesState>(
      builder: (context, state) {
        final cubit = context.read<DeviceFilesCubit>();
        final scheme = Theme.of(context).colorScheme;
        final intercept = _interceptSystemBack(cubit, state);

        return PopScope(
          // 铁律：canPop==false 时，onPopInvoked 内禁止再 pop/maybePop。
          canPop: !intercept,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            // 此处只做浏览消费或 goToDevicesList（go），绝不 pop。
            if (_consumeBrowseBack(cubit, state)) return;
            if (!cubit.isSelf) {
              unawaited(goToDevicesList(context));
            }
          },
          child: Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => _handleBack(context, state),
            ),
            title: Text(cubit.appBarTitle),
            actions: [
              IconButton(
                tooltip: '刷新',
                onPressed: state.loading ? null : cubit.refresh,
                icon: const Icon(Icons.refresh),
              ),
              if (!cubit.isSelf && cubit.peerId != null)
                _PeerChatAction(peerId: cubit.peerId!),
            ],
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(56),
              child: _SurfaceBar(state: state),
            ),
          ),
          floatingActionButton: cubit.canUpload && !state.isExternalSurface
              ? FloatingActionButton(
                  onPressed: state.busy ? null : () => _upload(context),
                  child: state.busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.upload),
                )
              : null,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (state.isExternalSurface &&
                  state.externalVolumes.length > 1 &&
                  state.externalVolumePath != null)
                _ExternalVolumeChips(state: state),
              if (!state.isExternalSurface || state.externalVolumePath != null)
                _BreadcrumbBar(state: state),
              if (state.isExternalSurface)
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    '外置文件按文件夹浏览，不会加入手机系统相册。',
                    style: TextStyle(fontSize: 12, color: Color(0xFF8B867C)),
                  ),
                )
              else
                const Padding(
                  padding: EdgeInsets.fromLTRB(24, 4, 24, 12),
                  child: _CategoryFilterBar(),
                ),
              if (cubit.isSelf &&
                  !state.isExternalSurface &&
                  !state.category.isMediaLibraryCategory)
                _SourceFilterBar(state: state),
              if (state.error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    state.error!,
                    style: TextStyle(color: scheme.error, fontSize: 13),
                  ),
                ),
              Expanded(
                child: state.loading
                    ? const Center(child: CircularProgressIndicator())
                    : state.visibleEntries.isEmpty
                        ? Center(
                            child: Text(
                              state.isExternalSurface &&
                                      state.externalVolumes.isEmpty
                                  ? '未检测到外置存储'
                                  : '当前目录为空',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          )
                        : state.isExternalSurface
                            ? _ExternalListBody(
                                entries: state.visibleEntries,
                              )
                            : _GridBody(
                                entries: state.visibleEntries,
                                hasMore: state.hasMore,
                                loadingMore: state.loadingMore,
                              ),
              ),
            ],
          ),
        ),
        );
      },
    );
  }

  Future<void> _upload(BuildContext context) async {
    final cubit = context.read<DeviceFilesCubit>();
    final result =
        await serviceLocator.localPickFacade().pickWithChooser(context);
    if (result == null || result.items.isEmpty) return;
    final files = [
      for (final item in result.items)
        if (item.localPath.isNotEmpty)
          (
            path: item.localPath,
            name: item.displayName.isNotEmpty
                ? item.displayName
                : p.basename(item.localPath),
            size: item.size,
          ),
    ];
    if (files.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未选到可读文件')),
        );
      }
      return;
    }
    final n = await cubit.uploadPicked(files);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已加入上传 $n 项'),
        action: SnackBarAction(
          label: '查看',
          onPressed: () => context.push(RoutePaths.transfers),
        ),
      ),
    );
  }
}

Future<void> openFilePreview(BuildContext context, FileEntry entry) async {
  final cubit = context.read<DeviceFilesCubit>();
  if (entry.isDirectory) return;
  final opened = await cubit.openMediaPreview(context, entry);
  if (opened || !context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('该类型暂不支持预览')),
  );
}

/// 对齐原客户端 FileCategoryFilter：四分类等宽卡片。
class _CategoryFilterBar extends StatelessWidget {
  const _CategoryFilterBar();

  IconData _icon(FileCategoryFilter c) => switch (c) {
        FileCategoryFilter.photo => Icons.photo_outlined,
        FileCategoryFilter.video => Icons.videocam_outlined,
        FileCategoryFilter.document => Icons.description_outlined,
        FileCategoryFilter.other => Icons.folder_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final cubit = context.watch<DeviceFilesCubit>();
    final selected = cubit.state.category;
    return Row(
      children: [
        for (final category in FileCategoryFilter.values)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                right: category != FileCategoryFilter.values.last ? 12 : 0,
              ),
              child: Material(
                color: selected == category
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => cubit.setCategory(category),
                  child: Container(
                    height: 56,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected == category
                            ? Theme.of(context).colorScheme.primary
                            : const Color(0xFFE0E0E0),
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _icon(category),
                          size: 20,
                          color: selected == category
                              ? Colors.white
                              : const Color(0xFF6D6C6A),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          category.label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: selected == category
                                ? FontWeight.w600
                                : FontWeight.normal,
                            color: selected == category
                                ? Colors.white
                                : const Color(0xFF6D6C6A),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 系统存储 / 外置存储切换（本机与对端文件页均显示）。
class _SurfaceBar extends StatelessWidget {
  const _SurfaceBar({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    final localSelected = state.surface == LocalBrowseSurface.local;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: _SurfaceToggle(
              selected: localSelected,
              icon: Icons.phone_android,
              label: '系统存储',
              onTap: () => cubit.setSurface(LocalBrowseSurface.local),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _SurfaceToggle(
              selected: !localSelected,
              icon: Icons.usb,
              label: '外置存储',
              onTap: () => cubit.setSurface(LocalBrowseSurface.external),
            ),
          ),
        ],
      ),
    );
  }
}

class _SurfaceToggle extends StatelessWidget {
  const _SurfaceToggle({
    required this.selected,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final bool selected;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected ? primary : const Color(0xFFF3F2EF),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? Colors.white : const Color(0xFF6D6C6A),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : const Color(0xFF6D6C6A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ExternalVolumeChips extends StatelessWidget {
  const _ExternalVolumeChips({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final v in state.externalVolumes)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(
                    v.description.isEmpty ? 'U盘' : v.description,
                  ),
                  selected: state.externalVolumePath == v.path,
                  onSelected: (_) => cubit.selectExternalVolume(v),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SourceFilterBar extends StatelessWidget {
  const _SourceFilterBar({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final s in ShareSourceFilter.values)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  label: Text(s.label),
                  selected: state.source == s,
                  onSelected: (_) => cubit.setSource(s),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 外置：列表式文件夹浏览（非媒体分类墙）。
class _ExternalListBody extends StatelessWidget {
  const _ExternalListBody({required this.entries});

  final List<FileEntry> entries;

  IconData _icon(FileEntry e) {
    if (e.isDirectory) return Icons.folder;
    if (e.isImage) return Icons.image_outlined;
    if (e.isVideo) return Icons.videocam_outlined;
    if (e.isAudio) return Icons.audiotrack;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    final scheme = Theme.of(context).colorScheme;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 100),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final selected = cubit.isSelected(entry);
        return ListTile(
          leading: Icon(
            _icon(entry),
            color: entry.isDirectory
                ? const Color(0xFF3D8A5A)
                : scheme.onSurfaceVariant,
          ),
          title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: entry.isDirectory
              ? const Text('文件夹')
              : Text(entry.sizeLabel),
          trailing: cubit.state.selectionMode && !entry.isDirectory
              ? Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: selected ? scheme.primary : null,
                )
              : entry.isDirectory
                  ? const Icon(Icons.chevron_right)
                  : null,
          onTap: () {
            if (cubit.state.selectionMode) {
              if (!entry.isDirectory) cubit.toggleSelect(entry);
              return;
            }
            if (entry.isDirectory) {
              cubit.openEntry(entry);
              return;
            }
            openFilePreview(context, entry);
          },
          onLongPress: () {
            if (!cubit.state.selectionMode && !entry.isDirectory) {
              cubit.enterSelection();
              cubit.toggleSelect(entry);
            }
          },
        );
      },
    );
  }
}

class _BreadcrumbBar extends StatelessWidget {
  const _BreadcrumbBar({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    final scheme = Theme.of(context).colorScheme;
    final segments = state.breadcrumbSegments;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            InkWell(
              onTap: () => cubit.goBreadcrumb(-1),
              child: Text(
                state.rootDisplayName.isEmpty ? '根目录' : state.rootDisplayName,
                style: TextStyle(
                  color: segments.isEmpty ? scheme.onSurface : scheme.primary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
            for (var i = 0; i < segments.length; i++) ...[
              Text(' / ', style: TextStyle(color: scheme.onSurfaceVariant)),
              InkWell(
                onTap: i == segments.length - 1
                    ? null
                    : () => cubit.goBreadcrumb(i),
                child: Text(
                  segments[i],
                  style: TextStyle(
                    color: i == segments.length - 1
                        ? scheme.onSurface
                        : scheme.primary,
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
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

/// 对齐原客户端：4 列、间距 4、正方形格子；视口驱动缩略图队列 + 触底 loadMore。
class _GridBody extends StatefulWidget {
  const _GridBody({
    required this.entries,
    required this.hasMore,
    required this.loadingMore,
  });

  final List<FileEntry> entries;
  final bool hasMore;
  final bool loadingMore;

  @override
  State<_GridBody> createState() => _GridBodyState();
}

class _GridBodyState extends State<_GridBody> {
  static const _crossAxisCount = 4;
  final _scroll = ScrollController();
  Listenable? _thumbCache;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _thumbCache = context.read<DeviceFilesCubit>().thumbCacheListenable;
    _thumbCache!.addListener(_onCache);
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestViewport());
  }

  @override
  void didUpdateWidget(covariant _GridBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entries.length != widget.entries.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _requestViewport());
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _thumbCache?.removeListener(_onCache);
    _scroll.dispose();
    super.dispose();
  }

  void _onCache() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    _requestViewport();
    if (!widget.hasMore || widget.loadingMore) return;
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 480) {
      context.read<DeviceFilesCubit>().loadMore();
    }
  }

  void _requestViewport() {
    if (!mounted || !_scroll.hasClients) return;
    final cubit = context.read<DeviceFilesCubit>();
    final extent = _scroll.position.viewportDimension;
    final offset = _scroll.offset;
    // 近似：正方形格子 + 间距 4；左右 padding 24*2。
    final width = MediaQuery.sizeOf(context).width - 48;
    final cell = (width - (_crossAxisCount - 1) * 4) / _crossAxisCount;
    if (cell <= 0) return;
    final rowH = cell + 4;
    final firstRow = (offset / rowH).floor().clamp(0, 1 << 20);
    final lastRow =
        ((offset + extent) / rowH).ceil().clamp(0, 1 << 20);
    final first = (firstRow * _crossAxisCount).clamp(0, widget.entries.length);
    final last = ((lastRow + 1) * _crossAxisCount - 1)
        .clamp(0, widget.entries.isEmpty ? 0 : widget.entries.length - 1);
    cubit.requestVisibleThumbs(
      entries: widget.entries,
      firstIndex: first,
      lastIndex: last,
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.entries.length + (widget.hasMore ? 1 : 0);
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 100),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _crossAxisCount,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
        childAspectRatio: 1,
      ),
      itemCount: count,
      itemBuilder: (context, index) {
        if (index >= widget.entries.length) {
          return const Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        return _EntryTile(entry: widget.entries[index]);
      },
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry});

  final FileEntry entry;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    final state = cubit.state;
    final selected = cubit.isSelected(entry);

    void onTap() {
      if (state.selectionMode) {
        if (!entry.isDirectory) cubit.toggleSelect(entry);
        return;
      }
      if (entry.isDirectory) {
        cubit.openEntry(entry);
        return;
      }
      openFilePreview(context, entry);
    }

    void onLongPress() {
      if (!state.selectionMode && !entry.isDirectory) {
        cubit.enterSelection();
        cubit.toggleSelect(entry);
      }
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: Colors.white,
            child: _ThumbOrIcon(entry: entry),
          ),
          if (state.selectionMode && !entry.isDirectory)
            Positioned(
              top: 4,
              right: 4,
              child: Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 20,
                color: selected
                    ? Theme.of(context).colorScheme.primary
                    : Colors.white70,
              ),
            ),
        ],
      ),
    );
  }
}

class _ThumbOrIcon extends StatelessWidget {
  const _ThumbOrIcon({required this.entry});

  final FileEntry entry;

  Color _bg() {
    if (entry.isDirectory) return const Color(0xFFEAF4EC);
    if (entry.isImage) return const Color(0xFFF1EFE7);
    if (entry.isVideo) return const Color(0xFFE9EEF7);
    const docs = {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'};
    if (docs.contains(entry.extension)) return const Color(0xFFF4ECE7);
    return const Color(0xFFF2F1EE);
  }

  Color _fg() {
    if (entry.isDirectory) return const Color(0xFF3D8A5A);
    if (entry.isImage) return const Color(0xFF9B7A48);
    if (entry.isVideo) return const Color(0xFF5777A8);
    const docs = {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx'};
    if (docs.contains(entry.extension)) return const Color(0xFFB5664C);
    return const Color(0xFF7C7974);
  }

  IconData _icon() {
    if (entry.isDirectory) return Icons.folder;
    if (entry.isImage) return Icons.image;
    if (entry.isVideo) return Icons.videocam;
    switch (entry.extension) {
      case 'pdf':
        return Icons.picture_as_pdf;
      case 'doc':
      case 'docx':
        return Icons.article;
      case 'xls':
      case 'xlsx':
        return Icons.grid_on;
      case 'ppt':
      case 'pptx':
        return Icons.slideshow;
      case 'zip':
      case 'rar':
      case '7z':
        return Icons.folder_zip;
      case 'mp3':
      case 'wav':
      case 'flac':
        return Icons.audio_file;
      default:
        return Icons.insert_drive_file;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (entry.isDirectory || (!entry.isImage && !entry.isVideo)) {
      return ColoredBox(
        color: _bg(),
        child: Center(child: Icon(_icon(), size: 32, color: _fg())),
      );
    }
    // 视口队列写入 LRU 后 notify；此处只读缓存，禁止 per-tile FutureBuilder。
    final bytes = context.read<DeviceFilesCubit>().peekThumb(entry);
    if (bytes == null || bytes.isEmpty) {
      return ColoredBox(
        color: _bg(),
        child: Center(child: Icon(_icon(), size: 32, color: _fg())),
      );
    }
    return Image.memory(
      bytes,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
    );
  }
}

/// 对端文件页 → 聊天入口；有未读时角标星号。
class _PeerChatAction extends StatelessWidget {
  const _PeerChatAction({required this.peerId});

  final String peerId;

  @override
  Widget build(BuildContext context) {
    final unread = serviceLocator.chatUnreadStore();
    return ListenableBuilder(
      listenable: unread,
      builder: (context, _) {
        final showStar = unread.hasUnread(peerId);
        return IconButton(
          tooltip: '聊天',
          onPressed: () => context.go(RoutePaths.deviceChatFor(peerId)),
          icon: Badge(
            isLabelVisible: showStar,
            label: const Text(
              '*',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
            backgroundColor: const Color(0xFFE53935),
            child: const Icon(Icons.chat_bubble_outline),
          ),
        );
      },
    );
  }
}
