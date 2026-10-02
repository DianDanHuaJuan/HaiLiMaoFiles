import 'dart:convert';

import '../network/peer_api_client.dart';
import '../storage/storage_root.dart';
import '../../features/nas/data/api/handlers/file_list_handler.dart';
import '../../features/nas/data/api/handlers/media_and_mgmt_handlers.dart';
import 'file_entry.dart';
import 'file_provider.dart';

class RemotePeerFileProvider implements FileProvider {
  RemotePeerFileProvider({
    required this.peerFingerprint,
    required PeerApiClient api,
  }) : _api = api;

  final String peerFingerprint;
  final PeerApiClient _api;

  @override
  bool get isRemote => true;

  @override
  bool get canUpload => true;

  @override
  bool get canDownload => true;

  @override
  bool get canDelete => true;

  @override
  Future<List<StorageRoot>> roots({bool includeHistory = true}) async {
    // 远程根从第一次 list 的 rootId/display 推断；此处返回空，由 Cubit 用 list 结果补全。
    return const [];
  }

  @override
  Future<List<FileEntry>> list({
    required String rootId,
    String path = '',
  }) async {
    final page = await _fetch(rootId: rootId, path: path);
    return page.items;
  }

  /// 首次进入可不传 rootId。
  Future<({String rootId, List<FileEntry> items})> listDefault({
    String path = '',
  }) =>
      _fetch(rootId: '', path: path);

  Future<({String rootId, List<FileEntry> items})> _fetch({
    required String rootId,
    required String path,
  }) async {
    final response = await _api.get(
      peerFingerprint,
      FileListHandler.path,
      query: {
        if (rootId.isNotEmpty) 'rootId': rootId,
        if (path.isNotEmpty) 'path': path,
      },
      // MediaStore 全量列举可能较慢，避免 12s 默认超时误报不可达。
      receiveTimeout: const Duration(seconds: 60),
    );
    if (response == null) {
      throw Exception('对端不可达（拨号失败或超时）');
    }
    if (response.statusCode == 503) {
      throw Exception('对端未开启 NAS');
    }
    if (response.statusCode == 401) {
      throw Exception('对端拒绝访问，请重新配对');
    }
    if (response.statusCode != 200) {
      throw Exception('对端返回错误 HTTP ${response.statusCode}');
    }
    final map = _asMap(response.data);
    final resolvedRoot = map['rootId'] as String? ?? rootId;
    final items = (map['items'] as List<dynamic>? ?? const []);
    final entries = items.map((raw) {
      final m = Map<String, dynamic>.from(raw as Map);
      return FileEntry(
        name: m['name'] as String? ?? '',
        relativePath:
            m['relativePath'] as String? ?? m['name'] as String? ?? '',
        rootId: m['rootId'] as String? ?? resolvedRoot,
        rootDisplayName: m['rootDisplayName'] as String? ?? '',
        isDirectory: m['isDirectory'] == true,
        sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
        modifiedAtMs: (m['modifiedAtMs'] as num?)?.toInt() ?? 0,
        contentUri: m['contentUri'] as String?,
      );
    }).toList();
    return (rootId: resolvedRoot, items: entries);
  }

  @override
  Future<bool> delete({
    required String rootId,
    required String relativePath,
  }) async {
    final response = await _api.post(
      peerFingerprint,
      BatchDeleteHandler.path,
      body: {
        'items': [
          {'rootId': rootId, 'relativePath': relativePath, 'name': relativePath},
        ],
      },
    );
    if (response == null || response.statusCode != 200) return false;
    final map = _asMap(response.data);
    return ((map['deleted'] as num?)?.toInt() ?? 0) > 0;
  }

  Map<String, dynamic> _asMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    if (data is String) return jsonDecode(data) as Map<String, dynamic>;
    throw Exception('unexpected payload');
  }
}
