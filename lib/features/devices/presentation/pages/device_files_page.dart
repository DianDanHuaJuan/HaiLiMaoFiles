import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../../../../core/file_provider/file_thumbnail_loader.dart';
import '../../../../features/preview/presentation/pages/gallery_page.dart';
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

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DeviceFilesCubit, DeviceFilesState>(
      builder: (context, state) {
        final cubit = context.read<DeviceFilesCubit>();
        final scheme = Theme.of(context).colorScheme;
        final title = cubit.isSelf
            ? '本机文件'
            : (cubit.peerTitle?.trim().isNotEmpty == true
                ? cubit.peerTitle!
                : '对端文件');

        return Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            elevation: 0,
            leading: state.selectionMode
                ? IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: cubit.exitSelection,
                  )
                : IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () {
                      if (state.path.isNotEmpty) {
                        cubit.goUp();
                      } else {
                        Navigator.of(context).maybePop();
                      }
                    },
                  ),
            title: Text(
              state.selectionMode ? '已选 ${state.selected.length}' : title,
            ),
            actions: [
              if (state.selectionMode) ...[
                if (cubit.canDownload)
                  IconButton(
                    tooltip: '下载',
                    onPressed: state.selected.isEmpty || state.busy
                        ? null
                        : () => _downloadSelected(context),
                    icon: const Icon(Icons.download_outlined),
                  ),
                if (cubit.canDelete)
                  IconButton(
                    tooltip: '删除',
                    onPressed: state.selected.isEmpty || state.busy
                        ? null
                        : () => _confirmDelete(context),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ] else ...[
                IconButton(
                  tooltip: '传输列表',
                  onPressed: () => context.push(RoutePaths.transfers),
                  icon: const Icon(Icons.swap_horiz_outlined),
                ),
                IconButton(
                  tooltip: '多选',
                  onPressed: cubit.enterSelection,
                  icon: const Icon(Icons.checklist),
                ),
                IconButton(
                  tooltip: '刷新',
                  onPressed: state.loading ? null : cubit.refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ],
          ),
          floatingActionButton: cubit.canUpload && !state.selectionMode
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
              if (cubit.isSelf) _SourceFilterBar(state: state),
              _BreadcrumbBar(state: state),
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 4, 24, 12),
                child: _CategoryFilterBar(),
              ),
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
                              '当前目录为空',
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          )
                        : _GridBody(
                            entries: state.visibleEntries,
                            hasMore: state.hasMore,
                            loadingMore: state.loadingMore,
                          ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final cubit = context.read<DeviceFilesCubit>();
    final n = cubit.state.selected.length;
    final ok = await AppDialog.confirm(
      context,
      title: '删除确认',
      message: cubit.isSelf
          ? '将从本机共享区删除 $n 项，不可恢复。继续？'
          : '将从对端共享区删除 $n 项，不可恢复。继续？',
      okLabel: '删除',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    final deleted = await cubit.deleteSelected();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已删除 $deleted 项')),
    );
  }

  Future<void> _downloadSelected(BuildContext context) async {
    final cubit = context.read<DeviceFilesCubit>();
    final n = await cubit.downloadSelected();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已加入下载 $n 项'),
        action: SnackBarAction(
          label: '查看',
          onPressed: () => context.push(RoutePaths.transfers),
        ),
      ),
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
  if (entry.isImage || entry.isVideo) {
    // 优先当前可见媒体；若类型识别失败导致 mediaEntries 为空，至少带上当前项。
    var media = cubit.state.mediaEntries;
    if (media.isEmpty) {
      media = cubit.state.visibleEntries
          .where((e) => !e.isDirectory && (e.isImage || e.isVideo))
          .toList(growable: false);
    }
    if (media.isEmpty) {
      media = [entry];
    } else if (!media.any(
      (e) =>
          e.rootId == entry.rootId && e.relativePath == entry.relativePath,
    )) {
      media = [entry, ...media];
    }
    // 仅 seed 当前格子已缓存的缩略图，禁止整库预拉。
    final seed = <String, Uint8List>{};
    final cached = FileThumbnailLoader.instance.peek(
      entry,
      isSelf: cubit.isSelf,
      peerFingerprint: cubit.peerId,
    );
    if (cached != null && cached.isNotEmpty) {
      seed['${entry.rootId}|${entry.relativePath}'] = cached;
      seed[entry.relativePath] = cached;
    }
    await openGalleryPreview(
      context: context,
      mediaFiles: media,
      current: entry,
      isSelf: cubit.isSelf,
      peerFingerprint: cubit.peerId,
      thumbnails: seed,
    );
    return;
  }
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

class _SourceFilterBar extends StatelessWidget {
  const _SourceFilterBar({required this.state});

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

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    FileThumbnailLoader.instance.cache.addListener(_onCache);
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
    FileThumbnailLoader.instance.cache.removeListener(_onCache);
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
    FileThumbnailLoader.instance.requestVisibleRange(
      entries: widget.entries,
      firstIndex: first,
      lastIndex: last,
      isSelf: cubit.isSelf,
      peerFingerprint: cubit.peerId,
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
            child: _ThumbOrIcon(
              entry: entry,
              isSelf: cubit.isSelf,
              peerId: cubit.peerId,
            ),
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
  const _ThumbOrIcon({
    required this.entry,
    required this.isSelf,
    required this.peerId,
  });

  final FileEntry entry;
  final bool isSelf;
  final String? peerId;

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
    final bytes = FileThumbnailLoader.instance.peek(
      entry,
      isSelf: isSelf,
      peerFingerprint: peerId,
    );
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
