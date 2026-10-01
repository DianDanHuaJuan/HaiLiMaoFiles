import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/file_provider/file_entry.dart';
import '../../../../core/file_provider/file_provider.dart';
import '../../../../core/file_provider/local_file_provider.dart';
import '../../../../core/file_provider/nas_top_root.dart';
import '../../../../core/file_provider/remote_peer_file_provider.dart';
import '../../../../core/storage/media_library_service.dart';
import '../../../../core/storage/storage_root.dart';

class DeviceFilesState {
  const DeviceFilesState({
    this.loading = true,
    this.entries = const [],
    this.rootId = '',
    this.rootDisplayName = '',
    this.path = '',
    this.topRoot = NasTopRoot.fs,
    this.category = FileCategoryFilter.all,
    this.source = ShareSourceFilter.current,
    this.gridMode = true,
    this.selectionMode = false,
    this.selected = const {},
    this.error,
    this.busy = false,
  });

  final bool loading;
  final List<FileEntry> entries;
  final String rootId;
  final String rootDisplayName;
  final String path;
  final NasTopRoot topRoot;
  final FileCategoryFilter category;
  final ShareSourceFilter source;
  final bool gridMode;
  final bool selectionMode;
  final Set<String> selected;
  final String? error;
  final bool busy;

  bool get isLibraryRoot => topRoot == NasTopRoot.library;

  List<FileEntry> get mediaEntries => entries
      .where((e) => !e.isDirectory && (e.isImage || e.isVideo))
      .toList(growable: false);

  List<String> get breadcrumbSegments =>
      path.isEmpty ? const [] : path.split('/').where((s) => s.isNotEmpty).toList();

  List<FileEntry> get visibleEntries =>
      entries.where(category.matches).toList();

  DeviceFilesState copyWith({
    bool? loading,
    List<FileEntry>? entries,
    String? rootId,
    String? rootDisplayName,
    String? path,
    NasTopRoot? topRoot,
    FileCategoryFilter? category,
    ShareSourceFilter? source,
    bool? gridMode,
    bool? selectionMode,
    Set<String>? selected,
    String? error,
    bool clearError = false,
    bool? busy,
  }) =>
      DeviceFilesState(
        loading: loading ?? this.loading,
        entries: entries ?? this.entries,
        rootId: rootId ?? this.rootId,
        rootDisplayName: rootDisplayName ?? this.rootDisplayName,
        path: path ?? this.path,
        topRoot: topRoot ?? this.topRoot,
        category: category ?? this.category,
        source: source ?? this.source,
        gridMode: gridMode ?? this.gridMode,
        selectionMode: selectionMode ?? this.selectionMode,
        selected: selected ?? this.selected,
        error: clearError ? null : (error ?? this.error),
        busy: busy ?? this.busy,
      );
}

class DeviceFilesCubit extends Cubit<DeviceFilesState> {
  DeviceFilesCubit({
    required this.isSelf,
    this.peerId,
    this.peerTitle,
  }) : super(
          DeviceFilesState(
            // 对端默认进原机图库（与用户预期一致）；本机默认共享目录。
            topRoot: isSelf ? NasTopRoot.fs : NasTopRoot.library,
          ),
        );

  final bool isSelf;
  final String? peerId;
  final String? peerTitle;

  late final FileProvider _provider;
  List<StorageRoot> _localRoots = const [];

  Future<void> start() async {
    if (isSelf) {
      _provider = LocalFileProvider(
        shareReader: serviceLocator.shareReader(),
        rootStore: serviceLocator.storageRootStore(),
        mediaLibrary: serviceLocator.mediaLibraryService(),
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
    emit(state.copyWith(loading: true, clearError: true));
    try {
      if (isSelf) {
        await _refreshLocal();
      } else {
        await _refreshRemote();
      }
    } catch (e) {
      emit(state.copyWith(loading: false, error: '$e'));
    }
  }

  Future<void> switchTopRoot(NasTopRoot top) async {
    if (state.topRoot == top) return;
    emit(
      state.copyWith(
        topRoot: top,
        path: '',
        rootId: top == NasTopRoot.library ? MediaLibraryService.rootId : '',
        selectionMode: false,
        selected: {},
      ),
    );
    await refresh();
  }

  Future<void> _refreshLocal() async {
    final local = _provider as LocalFileProvider;

    if (state.topRoot == NasTopRoot.library) {
      final entries =
          await local.list(rootId: MediaLibraryService.rootId, path: '');
      emit(
        state.copyWith(
          loading: false,
          entries: entries,
          rootId: MediaLibraryService.rootId,
          rootDisplayName: MediaLibraryService.rootDisplayName,
          clearError: true,
        ),
      );
      return;
    }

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
          merged.sort((a, b) {
            if (a.isDirectory != b.isDirectory) {
              return a.isDirectory ? -1 : 1;
            }
            return b.modifiedAtMs.compareTo(a.modifiedAtMs);
          });
          emit(
            state.copyWith(
              loading: false,
              entries: merged,
              rootId: current.id,
              rootDisplayName: '全部来源',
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

    final rootId = state.rootId.isEmpty ? root.id : state.rootId;
    final resolved = _localRoots.firstWhere(
      (r) => r.id == rootId,
      orElse: () => root,
    );
    final entries =
        await local.list(rootId: resolved.id, path: state.path);
    emit(
      state.copyWith(
        loading: false,
        entries: entries,
        rootId: resolved.id,
        rootDisplayName: resolved.displayName,
        clearError: true,
      ),
    );
  }

  Future<void> _refreshRemote() async {
    final remote = _provider as RemotePeerFileProvider;
    if (state.topRoot == NasTopRoot.library) {
      final entries = await remote.list(
        rootId: MediaLibraryService.rootId,
        path: '',
      );
      emit(
        state.copyWith(
          loading: false,
          entries: entries,
          rootId: MediaLibraryService.rootId,
          rootDisplayName: MediaLibraryService.rootDisplayName,
          clearError: true,
        ),
      );
      return;
    }

    // fs：首次用 listDefault；之后用已解析 rootId
    if (state.rootId.isEmpty ||
        state.rootId == MediaLibraryService.rootId ||
        state.rootId == 'fs') {
      final page = await remote.listDefault(path: state.path);
      final display = page.items.isNotEmpty
          ? page.items.first.rootDisplayName
          : '共享目录';
      emit(
        state.copyWith(
          loading: false,
          entries: page.items,
          rootId: page.rootId,
          rootDisplayName: display.isEmpty ? '共享目录' : display,
          clearError: true,
        ),
      );
      return;
    }
    final entries =
        await remote.list(rootId: state.rootId, path: state.path);
    emit(
      state.copyWith(
        loading: false,
        entries: entries,
        rootDisplayName: entries.isNotEmpty
            ? entries.first.rootDisplayName
            : state.rootDisplayName,
        clearError: true,
      ),
    );
  }

  void setCategory(FileCategoryFilter category) {
    emit(state.copyWith(category: category));
  }

  Future<void> setSource(ShareSourceFilter source) async {
    emit(state.copyWith(source: source, path: '', rootId: ''));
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
    if (state.isLibraryRoot) return;
    emit(
      state.copyWith(
        rootId: entry.rootId,
        rootDisplayName: entry.rootDisplayName,
        path: entry.relativePath,
        selectionMode: false,
        selected: {},
      ),
    );
    await refresh();
  }

  Future<void> goUp() async {
    if (state.path.isEmpty || state.isLibraryRoot) return;
    final parts = state.breadcrumbSegments;
    final parent = parts.length <= 1
        ? ''
        : parts.sublist(0, parts.length - 1).join('/');
    emit(state.copyWith(path: parent, selectionMode: false, selected: {}));
    await refresh();
  }

  Future<void> goBreadcrumb(int index) async {
    if (state.isLibraryRoot) return;
    if (index < 0) {
      emit(state.copyWith(path: '', selectionMode: false, selected: {}));
    } else {
      final parts = state.breadcrumbSegments.take(index + 1).join('/');
      emit(state.copyWith(path: parts, selectionMode: false, selected: {}));
    }
    await refresh();
  }

  Future<int> deleteSelected() async {
    if (state.isLibraryRoot) return 0;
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
        final ok = await _provider.delete(rootId: rootId, relativePath: rel);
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

  bool get canUpload =>
      !isSelf && peerId != null && peerId!.isNotEmpty && !state.isLibraryRoot;

  bool get canDownload => !isSelf && peerId != null && peerId!.isNotEmpty;

  bool get canDelete => !state.isLibraryRoot;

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
