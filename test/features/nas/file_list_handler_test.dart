import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shelf/shelf.dart';

import 'package:diubangwenjian/core/auth/peer_fingerprint_middleware.dart';
import 'package:diubangwenjian/core/common/key_value_store.dart';
import 'package:diubangwenjian/core/identity/peer.dart';
import 'package:diubangwenjian/core/storage/media_library_service.dart';
import 'package:diubangwenjian/core/storage/share_reader.dart';
import 'package:diubangwenjian/core/storage/storage_root.dart';
import 'package:diubangwenjian/core/storage/storage_root_store.dart';
import 'package:diubangwenjian/features/nas/application/nas_service_switch.dart';
import 'package:diubangwenjian/features/nas/data/api/handlers/file_list_handler.dart';
import 'package:diubangwenjian/features/nas/data/share_path_resolver.dart';

void main() {
  late Directory tempDir;
  late KeyValueStore store;
  late StorageRootStore roots;
  late ShareReader reader;

  final peer = Peer(
    fingerprint: 'ab' * 32,
    name: 'peer',
    model: 'test',
    pairedAt: 0,
    secret: 'cd' * 32,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    store = KeyValueStore(sharedPreferences: prefs);
    tempDir = await Directory.systemTemp.createTemp('nas_files_');
    roots = StorageRootStore(keyValueStore: store);
    await roots.setCurrent(
      StorageRoot(
        id: 'test_root',
        kind: StorageRootKind.path,
        uriOrPath: tempDir.path,
        displayName: 'Download/diubangfiles',
        addedAtMs: 1,
      ),
    );
    reader = ShareReader(rootStore: roots);
    await File(p.join(tempDir.path, 'hello.txt')).writeAsString('hi');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('NasServiceSwitch 开关持久化', () async {
    final sw = NasServiceSwitch(store: store);
    expect(sw.isEnabled, isFalse);
    await sw.setEnabled(true);
    expect(sw.isEnabled, isTrue);
    expect(store.getBool(NasServiceSwitch.enabledKey), isTrue);
  });

  test('FileListHandler 返回共享根文件', () async {
    final resolver = SharePathResolver(rootStore: roots);
    final handler = FileListHandler(
      shareReader: reader,
      resolver: resolver,
      mediaLibrary: MediaLibraryService(),
    ).handler;
    final response = await handler(
      Request(
        'GET',
        Uri.parse('http://localhost/api/v1/files?rootId=fs'),
        context: {peerKey: peer},
      ),
    );
    expect(response.statusCode, 200);
    final body = await response.readAsString();
    expect(body, contains('hello.txt'));
    expect(body, contains('test_root'));
  });

  test('FileListHandler 支持子目录 path', () async {
    final sub = Directory(p.join(tempDir.path, 'album'));
    await sub.create();
    await File(p.join(sub.path, 'a.jpg')).writeAsString('x');
    final resolver = SharePathResolver(rootStore: roots);
    final handler = FileListHandler(
      shareReader: reader,
      resolver: resolver,
      mediaLibrary: MediaLibraryService(),
    ).handler;
    final response = await handler(
      Request(
        'GET',
        Uri.parse('http://localhost/api/v1/files?rootId=fs&path=album'),
        context: {peerKey: peer},
      ),
    );
    expect(response.statusCode, 200);
    final body = await response.readAsString();
    expect(body, contains('a.jpg'));
    expect(body, contains('"isDirectory":false'));
  });
}
