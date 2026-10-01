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
import '../../../../core/file_provider/nas_top_root.dart';
import '../../../../features/preview/presentation/pages/gallery_page.dart';
import '../cubits/device_files_cubit.dart';

/// 设备文件浏览页（本机 / 对端共享区）。
///
/// Stage C–F：网格壳 + 缩略图 + 预览 + 上传/下载。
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
          appBar: AppBar(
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
                  tooltip: state.gridMode ? '列表' : '网格',
                  onPressed: cubit.toggleGridMode,
                  icon: Icon(
                    state.gridMode
                        ? Icons.view_list_outlined
                        : Icons.grid_view_outlined,
                  ),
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
              const _TopRootBar(),
              if (cubit.isSelf && !state.isLibraryRoot)
                _FilterBar(state: state),
              if (!state.isLibraryRoot) _BreadcrumbBar(state: state),
              if (state.isLibraryRoot)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    '原机图库（只读扁平列表）',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ),
              if (!state.isLibraryRoot) _CategoryBar(state: state),
              if (state.error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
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
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                state.isLibraryRoot
                                    ? '原机目录暂无图片/视频\n请确认已授予相册权限'
                                    : '共享目录暂无文件\n可切换到「原机目录」浏览图库',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: scheme.onSurfaceVariant,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          )
                        : state.gridMode
                            ? _GridBody(entries: state.visibleEntries)
                            : _ListBody(entries: state.visibleEntries),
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
    await openGalleryPreview(
      context: context,
      mediaFiles: cubit.state.mediaEntries,
      current: entry,
      isSelf: cubit.isSelf,
      peerFingerprint: cubit.peerId,
    );
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content: Text('该类型暂不支持预览')),
  );
}

class _TopRootBar extends StatelessWidget {
  const _TopRootBar();

  @override
  Widget build(BuildContext context) {
    final cubit = context.watch<DeviceFilesCubit>();
    final selected = cubit.state.topRoot;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            for (final root in NasTopRoot.values) ...[
              GestureDetector(
                onTap: () => cubit.switchTopRoot(root),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: selected == root
                        ? Theme.of(context).colorScheme.primary
                        : Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: selected == root
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFE0E0E0),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    root.label,
                    style: TextStyle(
                      color: selected == root
                          ? Colors.white
                          : const Color(0xFF6D6C6A),
                      fontSize: 13,
                      fontWeight:
                          selected == root ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ),
              if (root != NasTopRoot.values.last) const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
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

class _CategoryBar extends StatelessWidget {
  const _CategoryBar({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final c in FileCategoryFilter.values)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  label: Text(c.label),
                  selected: state.category == c,
                  onSelected: (_) => cubit.setCategory(c),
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
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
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

class _GridBody extends StatelessWidget {
  const _GridBody({required this.entries});

  final List<FileEntry> entries;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 0.78,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) => _EntryTile(
        entry: entries[index],
        dense: true,
      ),
    );
  }
}

class _ListBody extends StatelessWidget {
  const _ListBody({required this.entries});

  final List<FileEntry> entries;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) => _EntryTile(
        entry: entries[index],
        dense: false,
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.dense});

  final FileEntry entry;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<DeviceFilesCubit>();
    final state = cubit.state;
    final scheme = Theme.of(context).colorScheme;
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

    final icon = _iconFor(entry);
    final subtitle = entry.isDirectory ? '文件夹' : entry.sizeLabel;

    if (dense) {
      return Material(
        color: selected
            ? scheme.primary.withValues(alpha: 0.12)
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _ThumbOrIcon(
                          entry: entry,
                          isSelf: cubit.isSelf,
                          peerId: cubit.peerId,
                          fallback: icon,
                        ),
                      ),
                      if (state.selectionMode && !entry.isDirectory)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: Icon(
                            selected
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            size: 20,
                            color: selected
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                Text(
                  entry.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: scheme.onSurface),
                ),
                Text(
                  subtitle,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ListTile(
      selected: selected,
      leading: SizedBox(
        width: 44,
        height: 44,
        child: _ThumbOrIcon(
          entry: entry,
          isSelf: cubit.isSelf,
          peerId: cubit.peerId,
          fallback: icon,
        ),
      ),
      title: Text(entry.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      trailing: state.selectionMode && !entry.isDirectory
          ? Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            )
          : entry.isDirectory
              ? const Icon(Icons.chevron_right)
              : null,
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }

  IconData _iconFor(FileEntry e) {
    if (e.isDirectory) return Icons.folder_outlined;
    if (e.isImage) return Icons.image_outlined;
    if (e.isVideo) return Icons.videocam_outlined;
    const docs = {
      'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'txt',
    };
    if (docs.contains(e.extension)) return Icons.description_outlined;
    const audio = {'mp3', 'wav', 'aac', 'flac', 'm4a', 'ogg'};
    if (audio.contains(e.extension)) return Icons.audiotrack_outlined;
    return Icons.insert_drive_file_outlined;
  }
}

class _ThumbOrIcon extends StatelessWidget {
  const _ThumbOrIcon({
    required this.entry,
    required this.isSelf,
    required this.peerId,
    required this.fallback,
  });

  final FileEntry entry;
  final bool isSelf;
  final String? peerId;
  final IconData fallback;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (entry.isDirectory || (!entry.isImage && !entry.isVideo)) {
      return Center(child: Icon(fallback, color: scheme.primary, size: 36));
    }
    return FutureBuilder<Uint8List?>(
      future: FileThumbnailLoader.instance.load(
        entry: entry,
        isSelf: isSelf,
        peerFingerprint: peerId,
      ),
      builder: (context, snap) {
        final bytes = snap.data;
        if (bytes == null || bytes.isEmpty) {
          return Center(child: Icon(fallback, color: scheme.primary, size: 36));
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.memory(
            bytes,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
          ),
        );
      },
    );
  }
}
