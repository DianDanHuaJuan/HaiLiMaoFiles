import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/common/app_logger.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../../../../core/storage/storage_root_store.dart';
import '../../../../core/file_provider/file_provider.dart';
import '../../../../core/file_provider/file_thumbnail_loader.dart';
import '../../../../core/file_provider/local_file_provider.dart';
import '../../../../core/file_provider/remote_peer_file_provider.dart';
import '../../../../core/file_provider/share_category_files.dart';
import '../../../../core/protocol/nas_api_paths.dart';
import '../../../../core/storage/external_volume_browser.dart';
import '../../../../core/storage/media_library_service.dart';
import '../../../../core/storage/share_receive_paths.dart';
import '../../../../core/storage/storage_root.dart';
import '../../../../core/storage/storage_volumes.dart';
import '../../../../core/storage/windows_sensitive_paths.dart';
import '../../../preview/gallery_launcher.dart';
import '../../application/file_browse_facade.dart';

/// 文件页访问方式：媒体墙 / 目录树（定案：取代系统/外置）。
enum BrowseAccessMode { mediaWall, directoryTree }

/// 目录树锚点：共享根 / 卷内 / 卷选择层。
enum DirectoryTreeAnchor { shareRoot, volume, volumePicker }

class DeviceFilesState {
  const DeviceFilesState({
    this.loading = true,
    this.loadingMore = false,
    this.entries = const [],
    this.rootId = '',
    this.rootDisplayName = '',
    this.path = '',
    this.category = FileCategoryFilter.photo,
    this.source = ShareSourceFilter.current,
    this.accessMode = BrowseAccessMode.mediaWall,
    this.treeAnchor = DirectoryTreeAnchor.shareRoot,
    this.treePickerOtgOnly = false,
    this.externalVolumes = const [],
    this.externalVolumePath,
    this.gridMode = true,
    this.selectionMode = false,
    this.selected = const {},
    this.hasMore = false,
    this.total = 0,
    this.error,
    this.busy = false,
    this.blockedDirectoryMessage,
    this.shareAbsolutePath,
  });

  final bool loading;
  final bool loadingMore;
  final List<FileEntry> entries;
  final String rootId;
  final String rootDisplayName;
  final String path;
  final FileCategoryFilter category;
  final ShareSourceFilter source;
  final BrowseAccessMode accessMode;
  final DirectoryTreeAnchor treeAnchor;
  final bool treePickerOtgOnly;
  final List<StorageVolumeInfo> externalVolumes;
  final String? externalVolumePath;
  final bool gridMode;
  final bool selectionMode;
  final Set<String> selected;
  final bool hasMore;
  final int total;
  final String? error;
  final bool busy;
  /// 点入 Windows 敏感目录时置位，由页面弹窗后 clear。
  final String? blockedDirectoryMessage;
  /// 当前共享根绝对路径（用于从共享根顶上退到所在盘父目录）。
  final String? shareAbsolutePath;

  bool get isDirectoryTree => accessMode == BrowseAccessMode.directoryTree;

  /// 迁移期兼容：目录树 ≈ 旧外置面。
  bool get isExternalSurface => isDirectoryTree;

  List<FileEntry> get mediaEntries => entries
      .where((e) => !e.isDirectory && (e.isImage || e.isVideo))
      .toList(growable: false);

  List<String> get breadcrumbSegments =>
      path.isEmpty ? const [] : path.split('/').where((s) => s.isNotEmpty).toList();

  /// 目录树不过滤分类；媒体墙仍按分类。
  List<FileEntry> get visibleEntries =>
      isDirectoryTree ? entries : entries.where(category.matches).toList();

  bool get volumesLookWindowsLike =>
      externalVolumes.any((v) => RegExp(r'^[A-Za-z]:').hasMatch(v.path));

  StorageVolumeInfo? get primaryVolume =>
      StorageVolumeClassifier.canonicalPrimary(externalVolumes);

  List<StorageVolumeInfo> get otgVolumes =>
      StorageVolumeClassifier.secondaryExternals(externalVolumes);

  /// 目录树展示「系统存储 / OTG」下拉（无 OTG 时仅展示系统存储）。
  bool get showOtgToggle => isDirectoryTree;

  /// OTG 段仅在存在外置/可移动卷且非 Windows 盘符列表时可用。
  bool get otgAvailable =>
      isDirectoryTree && !volumesLookWindowsLike && otgVolumes.isNotEmpty;

  /// 系统返回是否应消费「上一级」。磁盘列表为最终闸口。
  bool get canGoUp {
    if (!isDirectoryTree) return path.isNotEmpty;
    if (path.isNotEmpty) return true;
    if (treeAnchor == DirectoryTreeAnchor.volumePicker) return false;
    if (treeAnchor == DirectoryTreeAnchor.volume) return true;
    // 共享根顶：有绝对路径即可上退到盘内父目录。
    return shareAbsolutePath != null && shareAbsolutePath!.isNotEmpty;
  }

  /// 路径行展示用（纯文案，不是可点切换段）。
  String get treePathLabel {
    if (treeAnchor == DirectoryTreeAnchor.volumePicker) {
      return treePickerOtgOnly
          ? '选择 OTG'
          : (volumesLookWindowsLike ? '选择磁盘' : '选择存储');
    }
    final root = rootDisplayName.isEmpty
        ? (treeAnchor == DirectoryTreeAnchor.shareRoot ? '共享根' : '存储')
        : rootDisplayName;
    if (path.isEmpty) return root;
    return '$root / ${breadcrumbSegments.join(' / ')}';
  }

  DeviceFilesState copyWith({
    bool? loading,
    bool? loadingMore,
    List<FileEntry>? entries,
    String? rootId,
    String? rootDisplayName,
    String? path,
    FileCategoryFilter? category,
    ShareSourceFilter? source,
    BrowseAccessMode? accessMode,
    DirectoryTreeAnchor? treeAnchor,
    bool? treePickerOtgOnly,
    List<StorageVolumeInfo>? externalVolumes,
    Object? externalVolumePath = _sentinel,
    bool? gridMode,
    bool? selectionMode,
    Set<String>? selected,
    bool? hasMore,
    int? total,
    String? error,
    bool clearError = false,
    bool? busy,
    Object? blockedDirectoryMessage = _sentinel,
    Object? shareAbsolutePath = _sentinel,
  }) =>
      DeviceFilesState(
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        entries: entries ?? this.entries,
        rootId: rootId ?? this.rootId,
        rootDisplayName: rootDisplayName ?? this.rootDisplayName,
        path: path ?? this.path,
        category: category ?? this.category,
        source: source ?? this.source,
        accessMode: accessMode ?? this.accessMode,
        treeAnchor: treeAnchor ?? this.treeAnchor,
        treePickerOtgOnly: treePickerOtgOnly ?? this.treePickerOtgOnly,
        externalVolumes: externalVolumes ?? this.externalVolumes,
        externalVolumePath: identical(externalVolumePath, _sentinel)
            ? this.externalVolumePath
            : externalVolumePath as String?,
        gridMode: gridMode ?? this.gridMode,
        selectionMode: selectionMode ?? this.selectionMode,
        selected: selected ?? this.selected,
        hasMore: hasMore ?? this.hasMore,
        total: total ?? this.total,
        error: clearError ? null : (error ?? this.error),
        busy: busy ?? this.busy,
        blockedDirectoryMessage: identical(blockedDirectoryMessage, _sentinel)
            ? this.blockedDirectoryMessage
            : blockedDirectoryMessage as String?,
        shareAbsolutePath: identical(shareAbsolutePath, _sentinel)
            ? this.shareAbsolutePath
            : shareAbsolutePath as String?,
      );
}

const Object _sentinel = Object();

class DeviceFilesCubit extends Cubit<DeviceFilesState>
    implements FileBrowseFacade {
  DeviceFilesCubit({
    required this.isSelf,
    this.peerId,
    this.peerTitle,
    this.initialDirectoryTree = false,
  }) : super(const DeviceFilesState());

  static const pageSize = 120;

  final bool isSelf;
  final String? peerId;
  final String? peerTitle;

  /// 启动时切入目录树并停在当前共享根（设置页「打开当前存储位置」）。
  final bool initialDirectoryTree;

  late final FileProvider _provider;
  List<StorageRoot> _localRoots = const [];
  final ExternalVolumeBrowser _externalBrowser = ExternalVolumeBrowser();
  String? _loadedPeerName;

  /// AppBar 标题：本机固定；对端用设备名（访问方式由拨码切换，不进标题）。
  String get appBarTitle {
    if (isSelf) {
      return '本机文件';
    }
    final name = peerTitle?.trim().isNotEmpty == true
        ? peerTitle!.trim()
        : (_loadedPeerName?.trim().isNotEmpty == true
            ? _loadedPeerName!.trim()
            : null);
    return name ?? '设备';
  }

  bool get showOtgToggle => state.showOtgToggle;

  bool get otgAvailable => state.otgAvailable;

  StorageVolumeInfo? get primaryVolume => state.primaryVolume;

  List<StorageVolumeInfo> get otgVolumes => state.otgVolumes;

  @override
  Listenable get thumbCacheListenable => FileThumbnailLoader.instance.cache;

  @override
  void requestVisibleThumbs({
    required List<FileEntry> entries,
    required int firstIndex,
    required int lastIndex,
    bool allowPreload = true,
    int scrollBias = 0,
  }) {
    FileThumbnailLoader.instance.requestVisibleRange(
      entries: entries,
      firstIndex: firstIndex,
      lastIndex: lastIndex,
      isSelf: isSelf,
      peerFingerprint: peerId,
      allowPreload: allowPreload,
      scrollBias: scrollBias,
    );
  }

  @override
  Stream<void> watchThumb(FileEntry entry) {
    return FileThumbnailLoader.instance.watch(
      entry,
      isSelf: isSelf,
      peerFingerprint: peerId,
    );
  }

  @override
  Uint8List? peekThumb(FileEntry entry) {
    return FileThumbnailLoader.instance.peek(
      entry,
      isSelf: isSelf,
      peerFingerprint: peerId,
    );
  }

  @override
  Map<String, Uint8List> seedThumbnailsFor(FileEntry entry) {
    final seed = <String, Uint8List>{};
    final cached = peekThumb(entry);
    if (cached != null && cached.isNotEmpty) {
      seed['${entry.rootId}|${entry.relativePath}'] = cached;
      seed[entry.relativePath] = cached;
    }
    return seed;
  }

  /// 打开媒体画廊；非媒体返回 false（由 Page 提示）。
  Future<bool> openMediaPreview(BuildContext context, FileEntry entry) async {
    if (entry.isDirectory || (!entry.isImage && !entry.isVideo)) {
      return false;
    }
    if (entry.isVideo) {
      AppLogger.log(
        'openMediaPreview video',
        scope: 'video_diag',
        details: {
          'isSelf': isSelf,
          'peerId': peerId ?? '',
          'name': entry.name,
          'rootId': entry.rootId,
          'path': entry.relativePath,
          'absolutePath': entry.absolutePath ?? '',
          'accessMode': state.accessMode.name,
          'treeAnchor': state.treeAnchor.name,
          'externalVolumePath': state.externalVolumePath ?? '',
        },
      );
    }
    var media = state.mediaEntries;
    if (media.isEmpty) {
      media = state.visibleEntries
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
    await openGalleryPreview(
      context: context,
      mediaFiles: media,
      current: entry,
      isSelf: isSelf,
      peerFingerprint: peerId,
      thumbnails: seedThumbnailsFor(entry),
    );
    return true;
  }

  Future<void> start() async {
    if (isSelf) {
      _provider = LocalFileProvider(
        shareReader: serviceLocator.shareReader(),
        rootStore: serviceLocator.storageRootStore(),
      );
    } else {
      final id = peerId;
      if (id == null || id.isEmpty) {
        emit(state.copyWith(loading: false, error: '缺少对端指纹'));
        return;
      }
      _provider = RemotePeerFileProvider(
        peerFingerprint: id,
        api: serviceLocator.peerApiClient(),
      );
      try {
        final repo = await serviceLocator.peerRepository();
        final peer = await repo.findByFingerprint(id);
        _loadedPeerName = peer?.name;
        // 触发重建，使 AppBar 立刻显示设备名。
        emit(state.copyWith());
      } catch (_) {}
      // 与聊天同等：进入对端文件页即建立/保活业务 WS；并挂上全局收包管道。
      try {
        await serviceLocator.ensureTransferStack();
        await serviceLocator.offerAcceptService();
        await serviceLocator.peerWsSession().enter(id);
      } catch (_) {}
    }
    if (initialDirectoryTree && isSelf) {
      await setAccessMode(BrowseAccessMode.directoryTree);
      return;
    }
    await refresh();
  }

  /// 刷新世代：快速进/出/再进时只采纳最后一次结果，避免 singleflight 吞导航。
  var _refreshGen = 0;

  bool _isCurrentRefresh(int gen) => !isClosed && gen == _refreshGen;

  /// [probeVolumes]：纯换路径导航应 false；进目录模式 / 下拉刷新 / 选卷等为 true。
  Future<void> refresh({bool probeVolumes = true}) async {
    final gen = ++_refreshGen;
    await _refreshBody(gen: gen, probeVolumes: probeVolumes);
  }

  Future<void> _refreshBody({
    required int gen,
    required bool probeVolumes,
  }) async {
    if (!_isCurrentRefresh(gen)) return;
    emit(
      state.copyWith(
        loading: true,
        loadingMore: false,
        hasMore: false,
        total: 0,
        clearError: true,
      ),
    );
    try {
      if (state.isDirectoryTree) {
        if (probeVolumes) {
          try {
            await _probeExternalVolumes();
          } catch (_) {
            // 探测失败不阻断目录树；共享根仍可列。
          }
          if (!_isCurrentRefresh(gen)) return;
        }
        await _refreshDirectoryTree(gen);
      } else if (isSelf) {
        try {
          await _probeExternalVolumes();
        } catch (_) {}
        if (!_isCurrentRefresh(gen)) return;
        await _refreshLocal(reset: true);
        if (!_isCurrentRefresh(gen)) return;
      } else {
        await _refreshRemote(reset: true);
        if (!_isCurrentRefresh(gen)) return;
        try {
          await _probeExternalVolumes();
        } catch (_) {
          if (_isCurrentRefresh(gen)) {
            emit(state.copyWith(externalVolumes: const []));
          }
        }
      }
    } catch (e) {
      if (!_isCurrentRefresh(gen)) return;
      emit(state.copyWith(loading: false, loadingMore: false, error: '$e'));
    }
  }

  /// 换目录瞬间清空列表并亮起 loading，避免仍显示上一夹内容。
  void _beginDirectoryNav({
    String? path,
    String? rootId,
    String? rootDisplayName,
    DirectoryTreeAnchor? treeAnchor,
    bool? treePickerOtgOnly,
    Object? externalVolumePath = _sentinel,
    Object? blockedDirectoryMessage = _sentinel,
  }) {
    emit(
      state.copyWith(
        path: path,
        rootId: rootId,
        rootDisplayName: rootDisplayName,
        treeAnchor: treeAnchor,
        treePickerOtgOnly: treePickerOtgOnly,
        externalVolumePath: externalVolumePath,
        entries: const [],
        loading: true,
        loadingMore: false,
        hasMore: false,
        total: 0,
        selectionMode: false,
        selected: {},
        blockedDirectoryMessage: blockedDirectoryMessage,
        clearError: true,
      ),
    );
  }

  Future<List<StorageVolumeInfo>> _loadBrowsableVolumesOnce() async {
    return isSelf
        ? await _externalBrowser.listBrowsableVolumes()
        : await _listRemoteBrowsableVolumes();
  }

  Future<void> _probeExternalVolumes() async {
    AppLogger.log(
      'probeExternalVolumes start',
      scope: 'extvol_diag',
      details: {
        'isSelf': isSelf,
        'peerId': peerId ?? '',
        'prevSelected': state.externalVolumePath ?? '',
      },
    );
    var vols = await _loadBrowsableVolumesOnce();
    // 空列表常见于对端/本机枚举抖动：短延迟再探一次。
    if (vols.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      vols = await _loadBrowsableVolumesOnce();
    }
    AppLogger.log(
      'probeExternalVolumes done',
      scope: 'extvol_diag',
      details: {
        'count': vols.length,
        'vols': [
          for (final v in vols)
            {
              'path': v.path,
              'rootId': _externalBrowser.effectiveRootId(v),
              'desc': v.description,
              'primary': v.isPrimary,
              'removable': v.isRemovable,
            },
        ],
      },
    );
    emit(state.copyWith(externalVolumes: vols));
    final selected = state.externalVolumePath;
    if (state.isDirectoryTree &&
        state.treeAnchor == DirectoryTreeAnchor.volume &&
        selected != null &&
        selected.isNotEmpty &&
        !vols.any((v) => _externalBrowser.isSameVolumePath(v.path, selected))) {
      // 本机：卷表抖了但路径仍可达 → 不踢回共享根。
      if (isSelf && await _externalBrowser.isVolumeMounted(selected)) {
        AppLogger.log(
          'probeExternalVolumes selected missing but still reachable',
          scope: 'extvol_diag',
          details: {'selected': selected},
        );
        return;
      }
      // 对端/本机：仍空则视为暂时失败，勿误报「已移除」。
      if (vols.isEmpty) {
        AppLogger.log(
          'probeExternalVolumes empty after retry — keep volume anchor',
          scope: 'extvol_diag',
          details: {'selected': selected},
        );
        return;
      }
      AppLogger.log(
        'probeExternalVolumes selected missing → fallback shareRoot',
        scope: 'extvol_diag',
        details: {
          'selected': selected,
          'available': [for (final v in vols) v.path],
        },
      );
      await _applyShareRootAnchor(
        error: '存储卷已移除，已回到共享根',
      );
    }
  }

  Future<List<StorageVolumeInfo>> _listRemoteBrowsableVolumes() async {
    final id = peerId;
    if (id == null || id.isEmpty) {
      AppLogger.log(
        'listRemoteBrowsableVolumes skip empty peerId',
        scope: 'extvol_diag',
      );
      return const [];
    }
    AppLogger.log(
      'listRemoteBrowsableVolumes GET /storage/volumes',
      scope: 'extvol_diag',
      details: {'peerId': id},
    );
    final response = await serviceLocator.peerApiClient().get(
          id,
          NasApiPaths.storageVolumes,
          receiveTimeout: const Duration(seconds: 20),
        );
    if (response == null || response.statusCode != 200) {
      AppLogger.log(
        'listRemoteBrowsableVolumes HTTP fail',
        scope: 'extvol_diag',
        details: {
          'status': response?.statusCode,
          'nullResponse': response == null,
        },
      );
      throw Exception(
        response?.statusCode == 503
            ? '对端未开启 NAS'
            : '无法获取对端存储卷（请确认对端已更新）',
      );
    }
    final data = response.data;
    final map = data is Map
        ? Map<String, dynamic>.from(data)
        : <String, dynamic>{};
    final items = map['items'] as List<dynamic>? ?? const [];
    final raw = items.whereType<Map>().toList(growable: false);
    // 含主卷：目录树「根目录」需进入内部存储；不再过滤 !isPrimary。
    final parsed = raw
        .map((e) => StorageVolumeInfo.fromMap(e))
        .where((v) => v.path.isNotEmpty)
        .toList(growable: false);
    AppLogger.log(
      'listRemoteBrowsableVolumes parsed',
      scope: 'extvol_diag',
      details: {
        'httpCount': map['count'],
        'rawItems': [
          for (final e in raw)
            {
              'path': e['path'],
              'rootId': e['rootId'],
              'isPrimary': e['isPrimary'],
              'description': e['description'],
              'kind': e['kind'],
            },
        ],
        'parsedCount': parsed.length,
        'parsed': [
          for (final v in parsed)
            {
              'path': v.path,
              'rootId': v.rootId,
              'clientRootId': _externalBrowser.rootIdFor(v.path),
              'effectiveRootId': _externalBrowser.effectiveRootId(v),
              'desc': v.description,
              'primary': v.isPrimary,
            },
        ],
      },
    );
    return parsed;
  }

  Future<void> setAccessMode(BrowseAccessMode mode) async {
    if (mode == BrowseAccessMode.directoryTree) {
      AppLogger.log(
        'setAccessMode → directoryTree',
        scope: 'extvol_diag',
        details: {'isSelf': isSelf, 'peerId': peerId ?? ''},
      );
      if (isSelf) {
        try {
          await serviceLocator.permissionService().requestAllStorageForNas();
        } catch (_) {}
      }
      try {
        await _probeExternalVolumes();
      } catch (e) {
        AppLogger.log(
          'setAccessMode probe failed (continue shareRoot)',
          scope: 'extvol_diag',
          error: e,
        );
        // 卷探测失败仍进入共享根目录树。
      }
      await _applyShareRootAnchor();
      // 上面已探卷，刷新时不再重复探测。
      await refresh(probeVolumes: false);
      return;
    }

    emit(
      state.copyWith(
        accessMode: BrowseAccessMode.mediaWall,
        treeAnchor: DirectoryTreeAnchor.shareRoot,
        treePickerOtgOnly: false,
        externalVolumePath: null,
        path: '',
        rootId: '',
        rootDisplayName: '',
        selectionMode: false,
        selected: {},
        hasMore: false,
        clearError: true,
      ),
    );
    await refresh();
  }

  /// 兼容旧调用名。
  Future<void> setSurface(BrowseAccessMode mode) => setAccessMode(mode);

  Future<({String rootId, String displayName})> _shareRootIdentity() async {
    if (isSelf) {
      final local = _provider as LocalFileProvider;
      final current = await local.ensureCurrent();
      return (
        rootId: current.id,
        displayName:
            current.displayName.isEmpty ? '共享根' : current.displayName,
      );
    }
    return (rootId: 'fs', displayName: '共享根');
  }

  Future<void> _applyShareRootAnchor({String? error}) async {
    final id = await _shareRootIdentity();
    emit(
      state.copyWith(
        accessMode: BrowseAccessMode.directoryTree,
        treeAnchor: DirectoryTreeAnchor.shareRoot,
        treePickerOtgOnly: false,
        externalVolumePath: null,
        path: '',
        rootId: id.rootId,
        rootDisplayName: id.displayName,
        selectionMode: false,
        selected: {},
        hasMore: false,
        error: error,
        clearError: error == null,
      ),
    );
  }

  /// 「根目录」：安卓→主卷根；Windows→盘符列表。
  Future<void> goToVolumeRoot() async {
    if (!state.isDirectoryTree) return;
    final vols = state.externalVolumes;
    if (state.volumesLookWindowsLike ||
        vols.any((v) => RegExp(r'^[A-Za-z]:').hasMatch(v.path))) {
      _beginDirectoryNav(
        treeAnchor: DirectoryTreeAnchor.volumePicker,
        treePickerOtgOnly: false,
        externalVolumePath: null,
        path: '',
        rootId: '',
        rootDisplayName: '磁盘',
      );
      await refresh(probeVolumes: state.externalVolumes.isEmpty);
      return;
    }
    final primary = state.primaryVolume;
    if (primary == null) {
      emit(state.copyWith(error: '未找到内部存储卷'));
      return;
    }
    await selectExternalVolume(primary, fromOtgPicker: false);
  }

  Future<void> goToOtg() async {
    if (!state.isDirectoryTree) return;
    final otg = state.otgVolumes;
    if (otg.isEmpty) {
      emit(state.copyWith(error: '未检测到 OTG / 可移动存储'));
      return;
    }
    if (otg.length == 1) {
      await selectExternalVolume(otg.first, fromOtgPicker: false);
      return;
    }
    _beginDirectoryNav(
      treeAnchor: DirectoryTreeAnchor.volumePicker,
      treePickerOtgOnly: true,
      externalVolumePath: null,
      path: '',
      rootId: '',
      rootDisplayName: 'OTG',
    );
    await refresh(probeVolumes: state.externalVolumes.isEmpty);
  }

  Future<void> selectExternalVolume(
    StorageVolumeInfo volume, {
    bool? fromOtgPicker,
  }) async {
    final volPath =
        ExternalVolumeBrowser.normalizeVolumePath(volume.path);
    final rootId = volume.rootId.isNotEmpty
        ? volume.rootId
        : _externalBrowser.rootIdFor(volPath);
    AppLogger.log(
      'selectExternalVolume',
      scope: 'extvol_diag',
      details: {
        'rawPath': volume.path,
        'volPath': volPath,
        'rootId': rootId,
        'desc': volume.description,
        'isSelf': isSelf,
      },
    );
    _beginDirectoryNav(
      treeAnchor: DirectoryTreeAnchor.volume,
      treePickerOtgOnly: fromOtgPicker ?? state.treePickerOtgOnly,
      externalVolumePath: volPath,
      path: '',
      rootId: rootId,
      rootDisplayName:
          volume.description.isEmpty ? '存储' : volume.description,
    );
    await refresh(probeVolumes: false);
  }

  Future<void> _refreshDirectoryTree(int gen) async {
    switch (state.treeAnchor) {
      case DirectoryTreeAnchor.volumePicker:
        await _refreshVolumePicker(gen);
      case DirectoryTreeAnchor.volume:
        await _refreshVolumeListing(gen);
      case DirectoryTreeAnchor.shareRoot:
        await _refreshShareRootListing(gen);
    }
  }

  Future<void> _refreshVolumePicker(int gen) async {
    final source = state.treePickerOtgOnly
        ? state.otgVolumes
        : state.externalVolumes;
    if (source.isEmpty) {
      if (!_isCurrentRefresh(gen)) return;
      emit(
        state.copyWith(
          loading: false,
          entries: const [],
          hasMore: false,
          total: 0,
          error: state.treePickerOtgOnly
              ? '未检测到 OTG / 可移动存储'
              : '未检测到可浏览存储卷',
        ),
      );
      return;
    }
    final volumeEntries = [
      for (final v in source)
        FileEntry(
          name: v.description.isEmpty ? v.path : v.description,
          relativePath: '',
          rootId: _externalBrowser.effectiveRootId(v),
          rootDisplayName: state.treePickerOtgOnly ? 'OTG' : '存储',
          isDirectory: true,
          sizeBytes: 0,
          modifiedAtMs: 0,
          absolutePath: v.path,
        ),
    ];
    AppLogger.log(
      '_refreshVolumePicker',
      scope: 'extvol_diag',
      details: {
        'otgOnly': state.treePickerOtgOnly,
        'count': volumeEntries.length,
        'entries': [
          for (final e in volumeEntries)
            {
              'name': e.name,
              'rootId': e.rootId,
              'absolutePath': e.absolutePath,
            },
        ],
      },
    );
    if (!_isCurrentRefresh(gen)) return;
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: volumeEntries,
        rootId: '',
        rootDisplayName: state.treePickerOtgOnly ? 'OTG' : '存储',
        externalVolumePath: null,
        hasMore: false,
        total: volumeEntries.length,
        clearError: true,
      ),
    );
  }

  Future<void> _refreshVolumeListing(int gen) async {
    final vols = state.externalVolumes;
    var volPath = state.externalVolumePath;
    if (volPath == null || volPath.isEmpty) {
      AppLogger.log(
        '_refreshVolumeListing missing volPath → shareRoot',
        scope: 'extvol_diag',
      );
      if (!_isCurrentRefresh(gen)) return;
      await _applyShareRootAnchor(error: '存储卷不可用，已回到共享根');
      await _refreshShareRootListing(gen);
      return;
    }
    AppLogger.log(
      '_refreshVolumeListing enter',
      scope: 'extvol_diag',
      details: {
        'volPath': volPath,
        'statePath': state.path,
        'stateRootId': state.rootId,
        'volsCount': vols.length,
        'isSelf': isSelf,
      },
    );
    if (isSelf && !await _externalBrowser.isVolumeMounted(volPath)) {
      AppLogger.log(
        '_refreshVolumeListing not mounted → shareRoot',
        scope: 'extvol_diag',
        details: {'volPath': volPath},
      );
      if (!_isCurrentRefresh(gen)) return;
      await _applyShareRootAnchor(error: '存储卷已移除，已回到共享根');
      await _refreshShareRootListing(gen);
      return;
    }

    final label = vols
        .firstWhere(
          (v) => _externalBrowser.isSameVolumePath(v.path, volPath),
          orElse: () => StorageVolumeInfo(
            path: volPath,
            description: state.rootDisplayName,
            isPrimary: false,
            isRemovable: true,
            writable: true,
            rootId: state.rootId,
          ),
        )
        .description;

    final List<FileEntry> entries;
    StorageVolumeInfo? matched;
    for (final v in vols) {
      if (_externalBrowser.isSameVolumePath(v.path, volPath)) {
        matched = v;
        break;
      }
    }
    final requestRootId = matched != null
        ? _externalBrowser.effectiveRootId(matched)
        : (state.rootId.isNotEmpty
            ? state.rootId
            : _externalBrowser.rootIdFor(volPath));
    final listPath = state.path;
    if (isSelf) {
      AppLogger.log(
        '_refreshVolumeListing local listDirectory',
        scope: 'extvol_diag',
        details: {
          'volPath': volPath,
          'rel': listPath,
          'rootId': requestRootId,
        },
      );
      entries = await _externalBrowser.listDirectory(
        volumePath: volPath,
        volumeLabel: label.isEmpty ? '存储' : label,
        relativePath: listPath,
      );
    } else {
      final remote = _provider as RemotePeerFileProvider;
      AppLogger.log(
        '_refreshVolumeListing remote GET /files',
        scope: 'extvol_diag',
        details: {
          'rootId': requestRootId,
          'path': listPath,
          'volPath': volPath,
          'peerId': peerId ?? '',
        },
      );
      final page = await remote.listPage(
        rootId: requestRootId,
        path: listPath,
        limit: 0,
      );
      entries = page.items;
      AppLogger.log(
        '_refreshVolumeListing remote /files ok',
        scope: 'extvol_diag',
        details: {
          'rootId': page.rootId,
          'count': entries.length,
          'sample': [
            for (final e in entries.take(5))
              {
                'name': e.name,
                'rootId': e.rootId,
                'rel': e.relativePath,
                'dir': e.isDirectory,
              },
          ],
        },
      );
    }
    if (!_isCurrentRefresh(gen)) return;
    if (state.path != listPath ||
        state.externalVolumePath != volPath) {
      return;
    }
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: entries,
        rootId: requestRootId,
        rootDisplayName: label.isEmpty ? '存储' : label,
        externalVolumePath: volPath,
        hasMore: false,
        total: entries.length,
        clearError: true,
      ),
    );
  }

  Future<void> _refreshShareRootListing(int gen) async {
    final id = await _shareRootIdentity();
    if (!_isCurrentRefresh(gen)) return;
    final List<FileEntry> entries;
    String? shareAbs = state.shareAbsolutePath;
    // 列表前再读一次 path，避免 await 期间用户已切到别的目录。
    final listPath = state.path;
    if (isSelf) {
      final local = _provider as LocalFileProvider;
      final current = await local.ensureCurrent();
      if (!_isCurrentRefresh(gen)) return;
      shareAbs = current.uriOrPath.replaceAll('\\', '/');
      entries = await local.list(rootId: id.rootId, path: listPath);
    } else {
      final remote = _provider as RemotePeerFileProvider;
      final page = await remote.listPage(
        rootId: 'fs',
        path: listPath,
        limit: 0,
      );
      if (!_isCurrentRefresh(gen)) return;
      entries = page.items;
      if (page.rootAbsolutePath != null &&
          page.rootAbsolutePath!.trim().isNotEmpty) {
        shareAbs = page.rootAbsolutePath!.trim().replaceAll('\\', '/');
      }
    }
    if (!_isCurrentRefresh(gen)) return;
    // path 已变则丢弃本次结果（世代未变但 path 与开列时不一致极少见；世代已覆盖主路径）。
    if (state.path != listPath) return;
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: entries,
        rootId: id.rootId,
        rootDisplayName: id.displayName,
        treeAnchor: DirectoryTreeAnchor.shareRoot,
        externalVolumePath: null,
        shareAbsolutePath: shareAbs,
        hasMore: false,
        total: entries.length,
        clearError: true,
      ),
    );
  }

  Future<void> loadMore() async {
    if (state.loading || state.loadingMore || !state.hasMore) return;
    if (!state.category.isMediaLibraryCategory) return;
    emit(state.copyWith(loadingMore: true, clearError: true));
    try {
      if (isSelf) {
        await _emitLibraryEntries(append: true);
      } else {
        await _refreshRemoteLibrary(append: true);
      }
    } catch (e) {
      emit(state.copyWith(loadingMore: false, error: '$e'));
    }
  }

  Future<void> _refreshLocal({required bool reset}) async {
    if (state.category.isMediaLibraryCategory) {
      await _emitLibraryEntries(forceRefresh: true, append: false);
      return;
    }

    final local = _provider as LocalFileProvider;
    _localRoots = await local.roots(includeHistory: true);
    final current = await local.ensureCurrent();
    final roots = switch (state.source) {
      ShareSourceFilter.current => [current],
      ShareSourceFilter.history => [
          _localRoots.firstWhere(
            (r) => r.id != current.id,
            orElse: () => current,
          ),
        ],
      ShareSourceFilter.all => _localRoots,
    };
    final entries = <FileEntry>[];
    for (final root in roots) {
      entries.addAll(
        await collectShareCategoryFiles(
          listDirectory: (path) => local.list(rootId: root.id, path: path),
          include: state.category.matches,
        ),
      );
    }
    entries.sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
    final label = state.source == ShareSourceFilter.all
        ? '全部来源'
        : (roots.first.displayName.isEmpty ? '共享区' : roots.first.displayName);
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: entries,
        rootId: roots.first.id,
        rootDisplayName: label,
        path: '',
        hasMore: false,
        total: entries.length,
        clearError: true,
      ),
    );
  }

  Future<void> _refreshRemote({required bool reset}) async {
    if (state.category.isMediaLibraryCategory) {
      await _refreshRemoteLibrary(append: false);
      return;
    }

    final remote = _provider as RemotePeerFileProvider;
    final entries = await collectShareCategoryFiles(
      listDirectory: (path) => remote.list(rootId: 'fs', path: path),
      include: state.category.matches,
    );
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: entries,
        rootId: entries.isNotEmpty ? entries.first.rootId : 'fs',
        rootDisplayName: entries.isNotEmpty &&
                entries.first.rootDisplayName.isNotEmpty
            ? entries.first.rootDisplayName
            : '共享区',
        path: '',
        hasMore: false,
        total: entries.length,
        clearError: true,
      ),
    );
  }

  Future<void> _refreshRemoteLibrary({required bool append}) async {
    final remote = _provider as RemotePeerFileProvider;
    final kind =
        state.category == FileCategoryFilter.photo ? 'image' : 'video';
    final offset = append ? state.entries.length : 0;
    final page = await remote.listPage(
      rootId: MediaLibraryService.rootId,
      path: kind,
      offset: offset,
      limit: pageSize,
    );
    final next = append ? [...state.entries, ...page.items] : page.items;
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: next,
        rootId: MediaLibraryService.rootId,
        rootDisplayName: MediaLibraryService.rootDisplayName,
        hasMore: page.hasMore,
        total: page.total,
        clearError: true,
      ),
    );
  }

  Future<void> _emitLibraryEntries({
    bool forceRefresh = false,
    bool append = false,
  }) async {
    final kind =
        state.category == FileCategoryFilter.photo ? 'image' : 'video';
    final offset = append ? state.entries.length : 0;
    final page = await serviceLocator.mediaLibraryService().listPage(
          path: kind,
          offset: offset,
          limit: pageSize,
          forceRefresh: forceRefresh && !append,
        );
    final mapped = [for (final a in page.items) a.toFileEntry()];
    final next = append ? [...state.entries, ...mapped] : mapped;
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: next,
        rootId: MediaLibraryService.rootId,
        rootDisplayName: MediaLibraryService.rootDisplayName,
        hasMore: page.hasMore,
        total: page.total,
        clearError: true,
      ),
    );
  }

  Future<void> setCategory(FileCategoryFilter category) async {
    final wasMedia = state.category.isMediaLibraryCategory;
    final isMedia = category.isMediaLibraryCategory;
    emit(
      state.copyWith(
        loading: true,
        category: category,
        entries: const [],
        path: wasMedia != isMedia ? '' : state.path,
        rootId: wasMedia != isMedia ? '' : state.rootId,
        selectionMode: false,
        selected: {},
        hasMore: false,
        total: 0,
        clearError: true,
      ),
    );
    await refresh();
  }

  Future<void> setSource(ShareSourceFilter source) async {
    emit(
      state.copyWith(
        loading: true,
        source: source,
        entries: const [],
        path: '',
        rootId: '',
        selectionMode: false,
        selected: {},
        hasMore: false,
        total: 0,
        clearError: true,
      ),
    );
    await refresh();
  }

  void toggleGridMode() {
    emit(state.copyWith(gridMode: !state.gridMode));
  }

  void applyDragSelection(Set<String> keys) {
    if (state.selectionMode &&
        state.selected.length == keys.length &&
        state.selected.containsAll(keys)) {
      return;
    }
    emit(state.copyWith(selectionMode: true, selected: keys));
  }

  void enterSelection() {
    emit(state.copyWith(selectionMode: true, selected: {}));
  }

  void exitSelection() {
    emit(state.copyWith(selectionMode: false, selected: {}));
  }

  void selectEntry(FileEntry entry) {
    // 目录树允许多选文件夹；媒体墙仍只选文件。
    if (entry.isDirectory && !state.isDirectoryTree) return;
    if (entry.isDirectory &&
        state.treeAnchor == DirectoryTreeAnchor.volumePicker) {
      return;
    }
    final key = '${entry.rootId}|${entry.relativePath}';
    if (state.selected.contains(key)) return;
    emit(state.copyWith(selected: {...state.selected, key}));
  }

  void toggleSelect(FileEntry entry) {
    if (entry.isDirectory && !state.isDirectoryTree) return;
    if (entry.isDirectory &&
        state.treeAnchor == DirectoryTreeAnchor.volumePicker) {
      return;
    }
    final key = '${entry.rootId}|${entry.relativePath}';
    final next = Set<String>.from(state.selected);
    if (next.contains(key)) {
      next.remove(key);
    } else {
      next.add(key);
    }
    emit(state.copyWith(selected: next));
  }

  bool isSelected(FileEntry entry) =>
      state.selected.contains('${entry.rootId}|${entry.relativePath}');

  Future<void> openEntry(FileEntry entry) async {
    if (!entry.isDirectory) return;
    if (state.isDirectoryTree &&
        state.treeAnchor == DirectoryTreeAnchor.volumePicker) {
      final volPath = _externalBrowser.volumePathFromRootId(entry.rootId) ??
          entry.absolutePath;
      if (volPath != null && volPath.isNotEmpty) {
        StorageVolumeInfo? vol;
        for (final v in state.externalVolumes) {
          if (_externalBrowser.isSameVolumePath(v.path, volPath) ||
              (entry.rootId.isNotEmpty &&
                  v.rootId.isNotEmpty &&
                  v.rootId == entry.rootId)) {
            vol = v;
            break;
          }
        }
        vol ??= StorageVolumeInfo(
          path: volPath,
          description: entry.name,
          isPrimary: false,
          isRemovable: true,
          writable: true,
          rootId: entry.rootId,
        );
        AppLogger.log(
          'openEntry volume pick → selectExternalVolume',
          scope: 'extvol_diag',
          details: {
            'selectedPath': vol.path,
            'rootId': vol.rootId.isNotEmpty ? vol.rootId : entry.rootId,
            'otgOnly': state.treePickerOtgOnly,
          },
        );
        await selectExternalVolume(
          vol,
          fromOtgPicker: state.treePickerOtgOnly,
        );
        return;
      }
    }
    if (state.isDirectoryTree &&
        state.treeAnchor == DirectoryTreeAnchor.volume) {
      final volPath = _externalBrowser.volumePathFromRootId(entry.rootId);
      AppLogger.log(
        'openEntry volume dir',
        scope: 'extvol_diag',
        details: {
          'entry.name': entry.name,
          'entry.rootId': entry.rootId,
          'entry.relativePath': entry.relativePath,
          'decodedVolPath': volPath ?? '',
          'state.externalVolumePath': state.externalVolumePath ?? '',
        },
      );
    }
    // Windows 盘敏感目录：本机 Windows 或对端 Windows 卷均可拦。
    if (state.isDirectoryTree &&
        state.volumesLookWindowsLike &&
        isWindowsSensitiveDirectory(
          name: entry.name,
          absolutePath: entry.absolutePath,
        )) {
      final msg = '系统保护目录，无法进入：${entry.name}';
      emit(
        state.copyWith(
          blockedDirectoryMessage: msg,
          error: msg,
        ),
      );
      return;
    }
    AppLogger.log(
      'openEntry → refresh with entry path',
      scope: 'extvol_diag',
      details: {
        'rootId': entry.rootId,
        'path': entry.relativePath,
        'accessMode': state.accessMode.name,
        'treeAnchor': state.treeAnchor.name,
      },
    );
    _beginDirectoryNav(
      rootId: entry.rootId,
      rootDisplayName: entry.rootDisplayName.isNotEmpty
          ? entry.rootDisplayName
          : state.rootDisplayName,
      path: entry.relativePath,
      blockedDirectoryMessage: null,
    );
    await refresh(probeVolumes: false);
  }

  void clearBlockedDirectoryMessage() {
    if (state.blockedDirectoryMessage == null) return;
    emit(state.copyWith(blockedDirectoryMessage: null));
  }

  /// 上一级：只退 path；共享根顶→所在盘父目录；盘根→磁盘列表；仅磁盘列表为闸。
  Future<bool> goUp() async {
    if (state.path.isNotEmpty) {
      final parts = state.breadcrumbSegments;
      final parent = parts.length <= 1
          ? ''
          : parts.sublist(0, parts.length - 1).join('/');
      _beginDirectoryNav(path: parent);
      await refresh(probeVolumes: false);
      return true;
    }

    if (!state.isDirectoryTree) return false;

    // 最终闸口：Windows「我的电脑」多盘列表 / 多卷选择层。
    if (state.treeAnchor == DirectoryTreeAnchor.volumePicker) {
      return false;
    }

    // 某盘根 → 磁盘列表。
    if (state.treeAnchor == DirectoryTreeAnchor.volume) {
      _beginDirectoryNav(
        treeAnchor: DirectoryTreeAnchor.volumePicker,
        treePickerOtgOnly: false,
        externalVolumePath: null,
        path: '',
        rootId: '',
        rootDisplayName: state.volumesLookWindowsLike ? '磁盘' : '存储',
      );
      // 卷表已在内存则不必重探；空表时仍探一次。
      await refresh(probeVolumes: state.externalVolumes.isEmpty);
      return true;
    }

    // 共享根顶（某个磁盘下的文件夹）→ 进入该盘并停在共享根的父目录。
    if (state.treeAnchor == DirectoryTreeAnchor.shareRoot) {
      return _goUpFromShareRootTop();
    }
    return false;
  }

  Future<bool> _goUpFromShareRootTop() async {
    var abs = state.shareAbsolutePath?.trim();
    if (abs == null || abs.isEmpty) {
      if (isSelf) {
        try {
          final local = _provider as LocalFileProvider;
          abs = (await local.ensureCurrent()).uriOrPath.replaceAll('\\', '/');
        } catch (_) {}
      }
    }
    if (abs == null || abs.isEmpty) return false;

    if (state.externalVolumes.isEmpty) {
      try {
        await _probeExternalVolumes();
      } catch (_) {}
    }

    final sharePortable = ExternalVolumeBrowser.normalizeVolumePath(abs);
    StorageVolumeInfo? best;
    var bestLen = -1;
    for (final v in state.externalVolumes) {
      final vp = ExternalVolumeBrowser.normalizeVolumePath(v.path);
      if (vp.isEmpty) continue;
      final shareLower = sharePortable.toLowerCase();
      final volLower = vp.toLowerCase();
      final under = shareLower == volLower ||
          shareLower.startsWith(volLower.endsWith('/') ? volLower : '$volLower/');
      if (!under) continue;
      if (vp.length > bestLen) {
        best = v;
        bestLen = vp.length;
      }
    }
    if (best == null) {
      // 对端 Windows 但卷列表暂不可用：至少升到磁盘列表。
      if (state.volumesLookWindowsLike ||
          RegExp(r'^[A-Za-z]:').hasMatch(sharePortable)) {
        await goToVolumeRoot();
        return true;
      }
      return false;
    }

    final volPath = ExternalVolumeBrowser.normalizeVolumePath(best.path);
    var rel = sharePortable;
    final volLower = volPath.toLowerCase();
    final shareLower = sharePortable.toLowerCase();
    if (shareLower == volLower) {
      // 共享根就是盘根 → 直接磁盘列表。
      await goToVolumeRoot();
      return true;
    }
    if (shareLower.startsWith(volLower.endsWith('/') ? volLower : '$volLower/')) {
      rel = sharePortable.substring(volPath.endsWith('/') ? volPath.length : volPath.length + 1);
    }
    rel = rel.replaceAll('\\', '/');
    while (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    final segs = rel.split('/').where((s) => s.isNotEmpty).toList();
    final parentRel =
        segs.length <= 1 ? '' : segs.sublist(0, segs.length - 1).join('/');

    final rootId = best.rootId.isNotEmpty
        ? best.rootId
        : _externalBrowser.rootIdFor(volPath);
    _beginDirectoryNav(
      treeAnchor: DirectoryTreeAnchor.volume,
      treePickerOtgOnly: false,
      externalVolumePath: volPath,
      path: parentRel,
      rootId: rootId,
      rootDisplayName: best.description.isEmpty ? '存储' : best.description,
    );
    await refresh(probeVolumes: false);
    return true;
  }

  Future<void> goBreadcrumb(int index) async {
    if (state.isDirectoryTree &&
        index < 0 &&
        state.treeAnchor == DirectoryTreeAnchor.volume &&
        (state.treePickerOtgOnly || state.volumesLookWindowsLike)) {
      _beginDirectoryNav(
        treeAnchor: DirectoryTreeAnchor.volumePicker,
        externalVolumePath: null,
        path: '',
        rootId: '',
        rootDisplayName: state.treePickerOtgOnly ? 'OTG' : '磁盘',
      );
      await refresh(probeVolumes: state.externalVolumes.isEmpty);
      return;
    } else if (index < 0) {
      _beginDirectoryNav(path: '');
    } else {
      final parts = state.breadcrumbSegments.take(index + 1).join('/');
      _beginDirectoryNav(path: parts);
    }
    await refresh(probeVolumes: false);
  }

  Future<bool> deleteEntry(FileEntry entry) async {
    // 目录树可删文件夹；媒体墙仍拒目录。
    if (entry.isDirectory && !state.isDirectoryTree) return false;
    if (entry.isDirectory &&
        state.treeAnchor == DirectoryTreeAnchor.volumePicker) {
      return false;
    }
    emit(state.copyWith(busy: true, clearError: true));
    try {
      final ok = await _deleteKey(entry.rootId, entry.relativePath);
      emit(state.copyWith(busy: false));
      if (ok) await refresh();
      return ok;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return false;
    }
  }

  /// 目录树同目录重命名（文件或文件夹）。
  Future<bool> renameEntry(FileEntry entry, String newName) async {
    if (!state.isDirectoryTree) return false;
    if (state.treeAnchor == DirectoryTreeAnchor.volumePicker) return false;
    if (entry.rootId == 'library') return false;
    final to = newName.trim();
    if (to.isEmpty || to.contains('/') || to.contains('\\')) return false;
    final rel = entry.relativePath.replaceAll('\\', '/');
    if (rel.isEmpty) return false;
    final slash = rel.lastIndexOf('/');
    final parent = slash < 0 ? '' : rel.substring(0, slash);
    final from = slash < 0 ? rel : rel.substring(slash + 1);
    if (from.isEmpty) return false;
    if (from == to) return true;

    emit(state.copyWith(busy: true, clearError: true));
    try {
      final rootId = entry.rootId.isNotEmpty
          ? entry.rootId
          : (state.rootId.isNotEmpty
              ? state.rootId
              : (state.treeAnchor == DirectoryTreeAnchor.volume &&
                      state.externalVolumePath != null
                  ? _externalBrowser.rootIdFor(state.externalVolumePath!)
                  : 'fs'));
      if (isSelf &&
          rootId.startsWith(ExternalVolumeBrowser.rootIdPrefix)) {
        final vol = _externalBrowser.volumePathFromRootId(rootId) ??
            state.externalVolumePath;
        if (vol == null) {
          emit(state.copyWith(busy: false, error: '卷不可用'));
          return false;
        }
        final result = await _externalBrowser.renameEntry(
          volumePath: vol,
          parentRelativePath: parent,
          fromName: from,
          toName: to,
        );
        emit(state.copyWith(busy: false));
        if (!result.ok) {
          emit(state.copyWith(
            error: result.error == 'exists'
                ? '同名已存在'
                : (result.error ?? '重命名失败'),
          ));
          return false;
        }
        emit(state.copyWith(selectionMode: false, selected: {}));
        await refresh();
        return true;
      }
      final renamed = await _provider.rename(
        rootId: rootId,
        path: parent,
        from: from,
        to: to,
      );
      emit(state.copyWith(busy: false, selectionMode: false, selected: {}));
      if (renamed == null) {
        emit(state.copyWith(error: '重命名失败'));
        return false;
      }
      await refresh();
      return true;
    } on StateError catch (e) {
      emit(state.copyWith(
        busy: false,
        error: e.message == 'exists' ? '同名已存在' : '$e',
      ));
      return false;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return false;
    }
  }

  /// 目录树当前 cwd 下新建文件夹。
  Future<bool> createFolder(String name) async {
    if (!state.isDirectoryTree) return false;
    if (state.treeAnchor == DirectoryTreeAnchor.volumePicker) return false;
    final folderName = name.trim();
    if (folderName.isEmpty) return false;
    emit(state.copyWith(busy: true, clearError: true));
    try {
      final rootId = state.rootId.isNotEmpty
          ? state.rootId
          : (state.treeAnchor == DirectoryTreeAnchor.volume &&
                  state.externalVolumePath != null
              ? _externalBrowser.rootIdFor(state.externalVolumePath!)
              : 'fs');
      if (isSelf &&
          state.treeAnchor == DirectoryTreeAnchor.volume &&
          rootId.startsWith(ExternalVolumeBrowser.rootIdPrefix)) {
        final vol = _externalBrowser.volumePathFromRootId(rootId) ??
            state.externalVolumePath;
        if (vol == null) {
          emit(state.copyWith(busy: false, error: '卷不可用'));
          return false;
        }
        final result = await _externalBrowser.createDirectory(
          volumePath: vol,
          parentRelativePath: state.path,
          name: folderName,
        );
        emit(state.copyWith(busy: false));
        if (!result.ok) {
          emit(state.copyWith(
            error: result.error == 'exists' ? '同名已存在' : (result.error ?? '创建失败'),
          ));
          return false;
        }
        await refresh();
        return true;
      }
      final created = await _provider.mkdir(
        rootId: rootId,
        path: state.path,
        name: folderName,
      );
      emit(state.copyWith(busy: false));
      if (created == null) {
        emit(state.copyWith(error: '创建失败'));
        return false;
      }
      await refresh();
      return true;
    } on StateError catch (e) {
      emit(state.copyWith(
        busy: false,
        error: e.message == 'exists' ? '同名已存在' : '$e',
      ));
      return false;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return false;
    }
  }

  Future<int> deleteSelected() async {
    final keys = state.selected.toList();
    if (keys.isEmpty) return 0;
    emit(state.copyWith(busy: true, clearError: true));
    var n = 0;
    try {
      for (final key in keys) {
        final parts = key.split('|');
        if (parts.length < 2) continue;
        final rootId = parts.first;
        final rel = parts.sublist(1).join('|');
        final ok = await _deleteKey(rootId, rel);
        if (ok) n++;
      }
      emit(state.copyWith(busy: false, selectionMode: false, selected: {}));
      await refresh();
      return n;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return n;
    }
  }

  Future<bool> _deleteKey(String rootId, String rel) async {
    if (isSelf && rootId == MediaLibraryService.rootId) {
      return serviceLocator.mediaLibraryService().deleteByRelativePath(rel);
    }
    if (isSelf &&
        state.isDirectoryTree &&
        state.treeAnchor == DirectoryTreeAnchor.volume &&
        rootId.startsWith(ExternalVolumeBrowser.rootIdPrefix)) {
      final vol = _externalBrowser.volumePathFromRootId(rootId) ??
          state.externalVolumePath;
      if (vol == null) return false;
      return _externalBrowser.deleteEntry(volumePath: vol, relativePath: rel);
    }
    return _provider.delete(rootId: rootId, relativePath: rel);
  }

  List<FileEntry> selectedEntries() {
    final map = {
      for (final e in state.entries) '${e.rootId}|${e.relativePath}': e,
    };
    return [
      for (final k in state.selected)
        if (map[k] != null) map[k]!,
    ];
  }

  bool get canUpload => !isSelf && peerId != null && peerId!.isNotEmpty;

  bool get canDownload => !isSelf && peerId != null && peerId!.isNotEmpty;

  bool get canDelete => true;

  Future<bool> downloadEntry(FileEntry entry) async {
    if (!canDownload) return false;
    if (entry.isDirectory) {
      return (await enqueueFolderDownload(entry)) > 0;
    }
    return _enqueueFileDownload(entry);
  }

  Future<bool> _enqueueFileDownload(
    FileEntry entry, {
    String? localRelativeDir,
  }) async {
    if (!canDownload || entry.isDirectory) return false;
    try {
      await serviceLocator.nasTransferService().enqueueDownload(
        peerFingerprint: peerId!,
        rootId: entry.rootId,
        relativePath: entry.relativePath,
        fileName: entry.name,
        sizeBytes: entry.sizeBytes,
        localRelativeDir: localRelativeDir,
      );
      return true;
    } catch (e) {
      emit(state.copyWith(error: '$e'));
      return false;
    }
  }

  /// 递归列举文件夹并入队下载，本机落在 `下载/<夹名>/…` 保留相对结构。
  Future<int> enqueueFolderDownload(FileEntry folder) async {
    if (!canDownload || !folder.isDirectory) return 0;
    try {
      final files = await collectShareCategoryFiles(
        listDirectory: (path) => _provider.list(
          rootId: folder.rootId,
          path: path,
        ),
        include: (_) => true,
        startPath: folder.relativePath,
        maxDirs: 500,
        maxDepth: 16,
      );
      if (files.isEmpty) return 0;
      await ensureShareStorageReady();
      final prefix = folder.relativePath
          .replaceAll('\\', '/')
          .replaceAll(RegExp(r'/+$'), '');
      var n = 0;
      for (final file in files) {
        var rel = file.relativePath.replaceAll('\\', '/');
        if (prefix.isNotEmpty) {
          if (rel == prefix) continue;
          if (rel.startsWith('$prefix/')) {
            rel = rel.substring(prefix.length + 1);
          }
        }
        final slash = rel.lastIndexOf('/');
        final parent = slash < 0 ? '' : rel.substring(0, slash);
        final localDir = ShareReceivePaths.folderDownloadRelativeDir(
          folderName: folder.name,
          relativeParentUnderFolder: parent,
        );
        if (await _enqueueFileDownload(file, localRelativeDir: localDir)) {
          n++;
        }
      }
      return n;
    } catch (e) {
      emit(state.copyWith(error: '$e'));
      return 0;
    }
  }

  Future<int> downloadSelected() async {
    if (!canDownload) return 0;
    final entries = selectedEntries().toList();
    if (entries.isEmpty) return 0;
    emit(state.copyWith(busy: true, clearError: true));
    var n = 0;
    try {
      // 开下前只申请一次公共目录权限，避免并发任务各自 request 撞车。
      await ensureShareStorageReady();
      for (final entry in entries) {
        if (entry.isDirectory) {
          n += await enqueueFolderDownload(entry);
        } else if (await _enqueueFileDownload(entry)) {
          n++;
        }
      }
      emit(state.copyWith(busy: false, selectionMode: false, selected: {}));
      return n;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return n;
    }
  }

  Future<int> uploadPicked(
    List<({String path, String name, int size})> files,
  ) async {
    if (!canUpload || files.isEmpty) return 0;
    emit(state.copyWith(busy: true));
    var n = 0;
    try {
      final nas = serviceLocator.nasTransferService();
      final onVolume = state.isDirectoryTree &&
          state.treeAnchor == DirectoryTreeAnchor.volume &&
          state.externalVolumePath != null &&
          state.externalVolumePath!.isNotEmpty;
      final onShareTree = state.isDirectoryTree &&
          state.treeAnchor == DirectoryTreeAnchor.shareRoot;
      for (final f in files) {
        if (onVolume) {
          await nas.enqueueUpload(
            peerFingerprint: peerId!,
            localPath: f.path,
            fileName: f.name,
            sizeBytes: f.size,
            rootId: state.rootId.isNotEmpty
                ? state.rootId
                : _externalBrowser.rootIdFor(state.externalVolumePath!),
            directory: state.path,
          );
        } else if (onShareTree) {
          await nas.enqueueUpload(
            peerFingerprint: peerId!,
            localPath: f.path,
            fileName: f.name,
            sizeBytes: f.size,
            rootId: state.rootId.isNotEmpty ? state.rootId : 'fs',
            directory: state.path,
          );
        } else {
          // 媒体墙：一律落共享根四分类。
          await nas.enqueueUpload(
            peerFingerprint: peerId!,
            localPath: f.path,
            fileName: f.name,
            sizeBytes: f.size,
            rootId: null,
            directory: '',
          );
        }
        n++;
      }
      emit(state.copyWith(busy: false));
      if (n > 0 && state.isDirectoryTree) {
        await refresh();
      }
      return n;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return n;
    }
  }
}
