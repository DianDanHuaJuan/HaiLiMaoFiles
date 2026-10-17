import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import 'dart:async';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/peer_session_navigation.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../cubits/device_files_cubit.dart';
import '../../domain/category_download_run.dart';
import '../widgets/upload_floating_actions.dart';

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
      create: (_) =>
          DeviceFilesCubit(isSelf: isSelf, peerId: peerId, peerTitle: peerTitle)
            ..start(),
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
            ),
            body: Stack(
              children: [
                Positioned.fill(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 方案 D：图标+短文案软分段，白滑块选中；对端右侧聊天入口。
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                        child: Row(
                          children: [
                            _SlidingSurfaceToggle(
                              localSelected:
                                  state.surface == LocalBrowseSurface.local,
                              externalAvailable:
                                  state.externalVolumes.isNotEmpty,
                              onSelectLocal: () =>
                                  cubit.setSurface(LocalBrowseSurface.local),
                              onSelectExternal: () =>
                                  cubit.setSurface(LocalBrowseSurface.external),
                              onExternalUnavailable: () =>
                                  _showExternalUnavailableTip(
                                    context,
                                    isSelf: cubit.isSelf,
                                  ),
                            ),
                            const Spacer(),
                            if (!cubit.isSelf && cubit.peerId != null)
                              _PeerChatAction(peerId: cubit.peerId!),
                          ],
                        ),
                      ),
                      if (state.isExternalSurface &&
                          state.externalVolumes.length > 1 &&
                          state.externalVolumePath != null)
                        _ExternalVolumeChips(state: state),
                      // 根目录不再显示「系统存储」字样；有子路径时才出面包屑。
                      if (state.breadcrumbSegments.isNotEmpty)
                        _BreadcrumbBar(state: state),
                      if (state.isExternalSurface)
                        const Padding(
                          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
                          child: Text(
                            '外置文件按文件夹浏览，不会加入手机系统相册。',
                            style: TextStyle(
                              fontSize: 12,
                              color: Color(0xFF8B867C),
                            ),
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
                        child: RefreshIndicator(
                          color: const Color(0xFF3D8A5A),
                          onRefresh: cubit.refresh,
                          child: _FilesScrollBody(state: state),
                        ),
                      ),
                    ],
                  ),
                ),
                if (cubit.canUpload && cubit.peerId != null)
                  UploadFloatingActions(
                    peerId: cubit.peerId!,
                    showUploadAction:
                        !state.isExternalSurface && !state.selectionMode,
                    onUploadMediaTap: () => _upload(context, media: true),
                    onUploadFilesTap: () => _upload(context, media: false),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _upload(BuildContext context, {required bool media}) async {
    final cubit = context.read<DeviceFilesCubit>();
    final facade = serviceLocator.localPickFacade();
    final result = media
        ? await facade.pickMedia(context)
        : await facade.pickFiles();
    if (result.isEmpty) return;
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未选到可读文件')));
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
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('该类型暂不支持预览')));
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
    final engine = serviceLocator.categoryDownloadEngine();
    return ListenableBuilder(
      listenable: engine,
      builder: (context, _) {
        final selected = cubit.state.category;
        final run = engine.activeRun;
        return Row(
          children: [
            for (final category in FileCategoryFilter.values)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: category != FileCategoryFilter.values.last ? 12 : 0,
                  ),
                  child: _CategoryCard(
                    category: category,
                    selected: selected == category,
                    icon: _icon(category),
                    run: run != null &&
                            !cubit.isSelf &&
                            run.matches(
                              peerFingerprint: cubit.peerId ?? '',
                              category: category,
                              scopePath: category.isMediaLibraryCategory
                                  ? ''
                                  : cubit.state.path,
                            )
                        ? run
                        : null,
                    onTap: () => cubit.setCategory(category),
                    onLongPress: cubit.isSelf
                        ? null
                        : () => unawaited(
                              _onCategoryLongPress(context, category),
                            ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.selected,
    required this.icon,
    required this.onTap,
    this.onLongPress,
    this.run,
  });

  final FileCategoryFilter category;
  final bool selected;
  final IconData icon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final CategoryDownloadRun? run;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final fg = selected ? Colors.white : const Color(0xFF6D6C6A);
    return Material(
      color: selected ? primary : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          height: 64,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? primary : const Color(0xFFE0E0E0),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(height: 2),
              Text(
                category.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                  color: fg,
                ),
              ),
              if (run != null)
                Text(
                  run!.totalCount > 0
                      ? '${run!.successCount}/${run!.totalCount}'
                      : run!.status.label,
                  style: TextStyle(fontSize: 9, color: fg),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _onCategoryLongPress(
  BuildContext context,
  FileCategoryFilter category,
) async {
  final cubit = context.read<DeviceFilesCubit>();
  if (cubit.isSelf || cubit.peerId == null) return;
  final engine = serviceLocator.categoryDownloadEngine();
  await engine.bootstrap();
  if (!context.mounted) return;
  final scope = category.isMediaLibraryCategory ? '' : cubit.state.path;
  final active = engine.activeRun;
  if (active != null &&
      !active.matches(
        peerFingerprint: cubit.peerId!,
        category: category,
        scopePath: scope,
      )) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('请先继续或停止正在进行的「${active.category.label}」下载'),
      ),
    );
    return;
  }

  if (active == null) {
    final scopeHint = category.isMediaLibraryCategory
        ? '对端图库中的全部${category.label}'
        : '对端共享目录中的全部${category.label}';
    final ok = await AppDialog.confirm(
      context,
      title: '下载全部${category.label}？',
      message: '将在后台把$scopeHint逐个下载到本机。',
      okLabel: '下载',
    );
    if (!ok || !context.mounted) return;
    final err = await engine.start(
      peerFingerprint: cubit.peerId!,
      peerName: cubit.appBarTitle,
      category: category,
      scopePath: scope,
    );
    if (!context.mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
    return;
  }

  if (active.status == CategoryDownloadStatus.paused) {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${category.label}下载已中断'),
        content: Text(active.errorMessage ?? '可以继续，或停止这次下载。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'stop'),
            child: const Text('停止'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'continue'),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'stop') {
      await engine.stopActive();
      return;
    }
    final err = await engine.continueActive();
    if (!context.mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
    return;
  }

  final stop = await AppDialog.confirm(
    context,
    title: '停止下载${category.label}？',
    message: '还没开始传的文件会取消。已经下载到本机的会保留。',
    okLabel: '停止',
    destructive: true,
  );
  if (!stop || !context.mounted) return;
  await engine.stopActive();
}

void _showExternalUnavailableTip(BuildContext context, {required bool isSelf}) {
  final message = isSelf ? '未检测到外置存储' : '对端没有外置存储';
  showDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierColor: Colors.black26,
    builder: (dialogContext) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (dialogContext.mounted &&
            Navigator.of(dialogContext, rootNavigator: true).canPop()) {
          Navigator.of(dialogContext, rootNavigator: true).pop();
        }
      });
      return Center(
        child: Material(
          color: const Color(0xE61A1918),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            child: Text(
              message,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 方案 D：淡绿轨 + 白滑块；段内图标+短文案。无外置时「外置」置灰。
class _SlidingSurfaceToggle extends StatelessWidget {
  const _SlidingSurfaceToggle({
    required this.localSelected,
    required this.externalAvailable,
    required this.onSelectLocal,
    required this.onSelectExternal,
    required this.onExternalUnavailable,
  });

  final bool localSelected;
  final bool externalAvailable;
  final VoidCallback onSelectLocal;
  final VoidCallback onSelectExternal;
  final VoidCallback onExternalUnavailable;

  static const _trackH = 36.0;
  static const _pad = 3.0;
  static const _segW = 76.0;

  @override
  Widget build(BuildContext context) {
    // 无外置时滑块强制停在「系统」。
    final onLocal = localSelected || !externalAvailable;
    final thumbLeft = onLocal ? _pad : _pad + _segW;
    return SizedBox(
      width: _segW * 2 + _pad * 2,
      height: _trackH,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xFFEAF3EC),
          borderRadius: BorderRadius.circular(_trackH / 2),
        ),
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              left: thumbLeft,
              top: _pad,
              width: _segW,
              height: _trackH - _pad * 2,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular((_trackH - _pad * 2) / 2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
            Row(
              children: [
                SizedBox(
                  width: _segW + _pad,
                  child: _SlidingSegHit(
                    padding: const EdgeInsets.only(left: _pad),
                    icon: Icons.phone_android,
                    label: '系统',
                    selected: onLocal,
                    enabled: true,
                    onTap: onSelectLocal,
                  ),
                ),
                SizedBox(
                  width: _segW + _pad,
                  child: _SlidingSegHit(
                    padding: const EdgeInsets.only(right: _pad),
                    icon: Icons.usb,
                    label: '外置',
                    selected: !onLocal,
                    enabled: externalAvailable,
                    onTap: externalAvailable
                        ? onSelectExternal
                        : onExternalUnavailable,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SlidingSegHit extends StatelessWidget {
  const _SlidingSegHit({
    required this.icon,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.padding = EdgeInsets.zero,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final EdgeInsets padding;

  static const _on = Color(0xFF3D8A5A);
  static const _off = Color(0xFF8B867C);
  static const _disabled = Color(0xFFC5C2BA);

  @override
  Widget build(BuildContext context) {
    final color = !enabled ? _disabled : (selected ? _on : _off);
    return Padding(
      padding: padding,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Center(
            child: Opacity(
              opacity: enabled ? 1 : 0.85,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: color),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected && enabled
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 可下拉刷新的文件列表/网格（空态也可拉）。
class _FilesScrollBody extends StatelessWidget {
  const _FilesScrollBody({required this.state});

  final DeviceFilesState state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (state.loading && state.entries.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 160),
          Center(child: CircularProgressIndicator()),
        ],
      );
    }
    if (state.visibleEntries.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(
            height: 220,
            child: Center(
              child: Text(
                state.isExternalSurface && state.externalVolumes.isEmpty
                    ? '未检测到外置存储'
                    : '当前目录为空',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      );
    }
    if (state.isExternalSurface) {
      return _ExternalListBody(entries: state.visibleEntries);
    }
    return _GridBody(
      entries: state.visibleEntries,
      hasMore: state.hasMore,
      loadingMore: state.loadingMore,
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
                  label: Text(v.description.isEmpty ? 'U盘' : v.description),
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
      physics: const AlwaysScrollableScrollPhysics(),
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
                '根目录',
                style: TextStyle(
                  color: scheme.primary,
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
///
/// 滚动中关闭 preload、延迟 loadMore；缩略图按格 Stream 刷新（非整表 setState）。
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
  static const _scrollSettleDelay = Duration(milliseconds: 72);
  final _scroll = ScrollController();
  var _isScrollActive = false;
  var _pendingLoadMore = false;
  var _lastScrollOffset = 0.0;
  var _scrollBias = 0;
  Timer? _scrollSettleTimer;
  int? _lastFirst;
  int? _lastLast;
  bool? _lastAllowPreload;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrollMetrics);
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestViewport());
  }

  @override
  void didUpdateWidget(covariant _GridBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entries.length != widget.entries.length) {
      _lastFirst = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _requestViewport());
    }
  }

  @override
  void dispose() {
    _scrollSettleTimer?.cancel();
    _scroll.removeListener(_onScrollMetrics);
    _scroll.dispose();
    super.dispose();
  }

  bool _onScrollNotification(ScrollNotification n) {
    if (n is ScrollUpdateNotification || n is ScrollStartNotification) {
      _markScrollActive();
    }
    if (n is ScrollEndNotification) {
      _scheduleSettledScrollWork();
    }
    return false;
  }

  void _markScrollActive() {
    _scrollSettleTimer?.cancel();
    if (!_isScrollActive) {
      _isScrollActive = true;
    }
  }

  void _scheduleSettledScrollWork() {
    _scrollSettleTimer?.cancel();
    _scrollSettleTimer = Timer(_scrollSettleDelay, () {
      if (!mounted) return;
      _isScrollActive = false;
      _requestViewport(force: true);
      _maybeLoadMore(force: true);
    });
  }

  void _onScrollMetrics() {
    if (!_scroll.hasClients) return;
    final offset = _scroll.offset;
    if (offset > _lastScrollOffset + 0.5) {
      _scrollBias = 1;
    } else if (offset < _lastScrollOffset - 0.5) {
      _scrollBias = -1;
    }
    _lastScrollOffset = offset;
    _requestViewport();
    _maybeLoadMore();
  }

  void _maybeLoadMore({bool force = false}) {
    if (!widget.hasMore || widget.loadingMore) return;
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final nearEnd = pos.pixels >= pos.maxScrollExtent - 480;
    if (!nearEnd) {
      _pendingLoadMore = false;
      return;
    }
    if (_isScrollActive && !force) {
      _pendingLoadMore = true;
      return;
    }
    if (_pendingLoadMore || nearEnd) {
      _pendingLoadMore = false;
      context.read<DeviceFilesCubit>().loadMore();
    }
  }

  void _requestViewport({bool force = false}) {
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
    final lastRow = ((offset + extent) / rowH).ceil().clamp(0, 1 << 20);
    final first = (firstRow * _crossAxisCount).clamp(0, widget.entries.length);
    final last = ((lastRow + 1) * _crossAxisCount - 1).clamp(
      0,
      widget.entries.isEmpty ? 0 : widget.entries.length - 1,
    );
    final allowPreload = !_isScrollActive;
    if (!force &&
        _lastFirst == first &&
        _lastLast == last &&
        _lastAllowPreload == allowPreload) {
      return;
    }
    _lastFirst = first;
    _lastLast = last;
    _lastAllowPreload = allowPreload;
    cubit.requestVisibleThumbs(
      entries: widget.entries,
      firstIndex: first,
      lastIndex: last,
      allowPreload: allowPreload,
      scrollBias: _scrollBias,
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.entries.length + (widget.hasMore ? 1 : 0);
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: GridView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        cacheExtent: MediaQuery.sizeOf(context).height,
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
      ),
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

    return RepaintBoundary(
      child: GestureDetector(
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
      final parts = entry.relativePath
          .split('/')
          .where((s) => s.isNotEmpty)
          .toList();
      final label = entry.name.trim().isNotEmpty
          ? entry.name.trim()
          : (parts.isEmpty ? '' : parts.last);
      return ColoredBox(
        color: _bg(),
        child: Column(
          children: [
            Expanded(
              child: Center(child: Icon(_icon(), size: 28, color: _fg())),
            ),
            if (label.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 10,
                    height: 1.2,
                    color: Color(0xFF4B5563),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    final cubit = context.read<DeviceFilesCubit>();
    // 按格订阅 cache.updates；禁止整表 setState。
    return StreamBuilder<void>(
      stream: cubit.watchThumb(entry),
      builder: (context, _) {
        final bytes = cubit.peekThumb(entry);
        if (bytes == null || bytes.isEmpty) {
          return ColoredBox(
            color: _bg(),
            child: Center(child: Icon(_icon(), size: 32, color: _fg())),
          );
        }
        final width = MediaQuery.sizeOf(context).width - 48;
        final cell = (width - 3 * 4) / 4;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        // 只设一边：同时设 cacheWidth+cacheHeight 会按正方形强制解码（类似
        // BoxFit.fill），横/竖图会被拉扁；中心裁切交给 BoxFit.cover。
        final cachePx = (cell * dpr).round().clamp(64, 384);
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          width: double.infinity,
          height: double.infinity,
          cacheWidth: cachePx,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        );
      },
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
