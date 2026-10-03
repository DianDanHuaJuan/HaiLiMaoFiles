import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../../../../core/file_provider/file_provider.dart';
import '../../../../core/file_provider/file_thumbnail_loader.dart';
import '../../../../core/file_provider/local_file_provider.dart';
import '../../../../core/file_provider/remote_peer_file_provider.dart';
import '../../../../core/storage/media_library_service.dart';
import '../../../../core/storage/storage_root.dart';
import '../../../preview/gallery_launcher.dart';
import '../../application/file_browse_facade.dart';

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
    this.gridMode = true,
    this.selectionMode = false,
    this.selected = const {},
    this.hasMore = false,
    this.total = 0,
    this.error,
    this.busy = false,
  });

  final bool loading;
  final bool loadingMore;
  final List<FileEntry> entries;
  final String rootId;
  final String rootDisplayName;
  final String path;
  final FileCategoryFilter category;
  final ShareSourceFilter source;
  final bool gridMode;
  final bool selectionMode;
  final Set<String> selected;
  final bool hasMore;
  final int total;
  final String? error;
  final bool busy;

  List<FileEntry> get mediaEntries => entries
      .where((e) => !e.isDirectory && (e.isImage || e.isVideo))
      .toList(growable: false);

  List<String> get breadcrumbSegments =>
      path.isEmpty ? const [] : path.split('/').where((s) => s.isNotEmpty).toList();

  List<FileEntry> get visibleEntries =>
      entries.where(category.matches).toList();

  DeviceFilesState copyWith({
    bool? loading,
    bool? loadingMore,
    List<FileEntry>? entries,
    String? rootId,
    String? rootDisplayName,
    String? path,
    FileCategoryFilter? category,
    ShareSourceFilter? source,
    bool? gridMode,
    bool? selectionMode,
    Set<String>? selected,
    bool? hasMore,
    int? total,
    String? error,
    bool clearError = false,
    bool? busy,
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
        gridMode: gridMode ?? this.gridMode,
        selectionMode: selectionMode ?? this.selectionMode,
        selected: selected ?? this.selected,
        hasMore: hasMore ?? this.hasMore,
        total: total ?? this.total,
        error: clearError ? null : (error ?? this.error),
        busy: busy ?? this.busy,
      );
}

class DeviceFilesCubit extends Cubit<DeviceFilesState>
    implements FileBrowseFacade {
  DeviceFilesCubit({
    required this.isSelf,
    this.peerId,
    this.peerTitle,
  }) : super(const DeviceFilesState());

  static const pageSize = 120;

  final bool isSelf;
  final String? peerId;
  final String? peerTitle;

  late final FileProvider _provider;
  List<StorageRoot> _localRoots = const [];

  @override
  Listenable get thumbCacheListenable => FileThumbnailLoader.instance.cache;

  @override
  void requestVisibleThumbs({
    required List<FileEntry> entries,
    required int firstIndex,
    required int lastIndex,
  }) {
    FileThumbnailLoader.instance.requestVisibleRange(
      entries: entries,
      firstIndex: firstIndex,
      lastIndex: lastIndex,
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
    }
    await refresh();
  }

  Future<void> refresh() async {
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
      if (isSelf) {
        await _refreshLocal(reset: true);
      } else {
        await _refreshRemote(reset: true);
      }
    } catch (e) {
      emit(state.copyWith(loading: false, loadingMore: false, error: '$e'));
    }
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

    StorageRoot root;
    switch (state.source) {
      case ShareSourceFilter.current:
        root = current;
      case ShareSourceFilter.history:
        root = _localRoots.firstWhere(
          (r) => r.id != current.id,
          orElse: () => current,
        );
      case ShareSourceFilter.all:
        if (state.path.isEmpty) {
          final merged = <FileEntry>[];
          for (final r in _localRoots) {
            merged.addAll(await local.list(rootId: r.id, path: ''));
          }
          if (state.category == FileCategoryFilter.other) {
            merged.addAll(await _libraryAudioEntries());
          }
          merged.sort((a, b) {
            if (a.isDirectory != b.isDirectory) {
              return a.isDirectory ? -1 : 1;
            }
            return b.modifiedAtMs.compareTo(a.modifiedAtMs);
          });
          emit(
            state.copyWith(
              loading: false,
              loadingMore: false,
              entries: merged,
              rootId: current.id,
              rootDisplayName: '全部来源',
              hasMore: false,
              total: merged.length,
              clearError: true,
            ),
          );
          return;
        }
        root = _localRoots.firstWhere(
          (r) => r.id == state.rootId,
          orElse: () => current,
        );
    }

    final rootId = state.rootId.isEmpty ||
            state.rootId == MediaLibraryService.rootId
        ? root.id
        : state.rootId;
    final resolved = _localRoots.firstWhere(
      (r) => r.id == rootId,
      orElse: () => root,
    );
    final entries =
        List<FileEntry>.from(await local.list(rootId: resolved.id, path: state.path));
    if (state.category == FileCategoryFilter.other && state.path.isEmpty) {
      entries.addAll(await _libraryAudioEntries());
      entries.sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
    }
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: entries,
        rootId: resolved.id,
        rootDisplayName: resolved.displayName,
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
    var entries = await remote.list(
      rootId: 'fs',
      path: state.path,
    );
    if (state.category == FileCategoryFilter.other && state.path.isEmpty) {
      final audio = await remote.list(
        rootId: MediaLibraryService.rootId,
        path: 'audio',
      );
      entries = [...entries, ...audio]
        ..sort((a, b) => b.modifiedAtMs.compareTo(a.modifiedAtMs));
    }
    var resolvedRoot = 'fs';
    for (final e in entries) {
      if (e.rootId != MediaLibraryService.rootId) {
        resolvedRoot = e.rootId;
        break;
      }
    }
    emit(
      state.copyWith(
        loading: false,
        loadingMore: false,
        entries: entries,
        rootId: resolvedRoot,
        rootDisplayName: entries.isNotEmpty
            ? (entries.first.rootDisplayName.isEmpty
                ? '共享区'
                : entries.first.rootDisplayName)
            : '共享区',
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

  Future<List<FileEntry>> _libraryAudioEntries() async {
    final assets = await serviceLocator.mediaLibraryService().listFiltered(
          path: 'audio',
        );
    return [for (final a in assets) a.toFileEntry()];
  }

  Future<void> setCategory(FileCategoryFilter category) async {
    final wasMedia = state.category.isMediaLibraryCategory;
    final isMedia = category.isMediaLibraryCategory;
    emit(
      state.copyWith(
        category: category,
        path: wasMedia != isMedia ? '' : state.path,
        rootId: wasMedia != isMedia ? '' : state.rootId,
        selectionMode: false,
        selected: {},
        hasMore: false,
        total: 0,
      ),
    );
    await refresh();
  }

  Future<void> setSource(ShareSourceFilter source) async {
    emit(state.copyWith(source: source, path: '', rootId: '', hasMore: false));
    await refresh();
  }

  void toggleGridMode() {
    emit(state.copyWith(gridMode: !state.gridMode));
  }

  void enterSelection() {
    emit(state.copyWith(selectionMode: true, selected: {}));
  }

  void exitSelection() {
    emit(state.copyWith(selectionMode: false, selected: {}));
  }

  void toggleSelect(FileEntry entry) {
    if (entry.isDirectory) return;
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
    emit(
      state.copyWith(
        rootId: entry.rootId,
        rootDisplayName: entry.rootDisplayName,
        path: entry.relativePath,
        selectionMode: false,
        selected: {},
        hasMore: false,
      ),
    );
    await refresh();
  }

  Future<void> goUp() async {
    if (state.path.isEmpty) return;
    final parts = state.breadcrumbSegments;
    final parent = parts.length <= 1
        ? ''
        : parts.sublist(0, parts.length - 1).join('/');
    emit(state.copyWith(path: parent, selectionMode: false, selected: {}, hasMore: false));
    await refresh();
  }

  Future<void> goBreadcrumb(int index) async {
    if (index < 0) {
      emit(state.copyWith(path: '', selectionMode: false, selected: {}, hasMore: false));
    } else {
      final parts = state.breadcrumbSegments.take(index + 1).join('/');
      emit(state.copyWith(path: parts, selectionMode: false, selected: {}, hasMore: false));
    }
    await refresh();
  }

  Future<int> deleteSelected() async {
    final keys = state.selected.toList();
    if (keys.isEmpty) return 0;
    emit(state.copyWith(busy: true));
    var n = 0;
    try {
      for (final key in keys) {
        final parts = key.split('|');
        if (parts.length < 2) continue;
        final rootId = parts.first;
        final rel = parts.sublist(1).join('|');
        final bool ok;
        if (isSelf && rootId == MediaLibraryService.rootId) {
          ok = await serviceLocator.mediaLibraryService().deleteByRelativePath(rel);
        } else {
          ok = await _provider.delete(rootId: rootId, relativePath: rel);
        }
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

  Future<int> downloadSelected() async {
    if (!canDownload) return 0;
    final entries = selectedEntries().where((e) => !e.isDirectory).toList();
    if (entries.isEmpty) return 0;
    emit(state.copyWith(busy: true));
    var n = 0;
    try {
      final nas = serviceLocator.nasTransferService();
      for (final e in entries) {
        await nas.enqueueDownload(
          peerFingerprint: peerId!,
          rootId: e.rootId,
          relativePath: e.relativePath,
          fileName: e.name,
          sizeBytes: e.sizeBytes,
        );
        n++;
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
      for (final f in files) {
        await nas.enqueueUpload(
          peerFingerprint: peerId!,
          localPath: f.path,
          fileName: f.name,
          sizeBytes: f.size,
        );
        n++;
      }
      emit(state.copyWith(busy: false));
      return n;
    } catch (e) {
      emit(state.copyWith(busy: false, error: '$e'));
      return n;
    }
  }
}
