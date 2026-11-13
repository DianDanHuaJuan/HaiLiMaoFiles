import 'package:diubangwenjian/core/storage/external_volume_browser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeVolumePath dual rules', () {
    test('Windows drive roots canonicalize to X:/', () {
      expect(ExternalVolumeBrowser.normalizeVolumePath('C:'), 'C:/');
      expect(ExternalVolumeBrowser.normalizeVolumePath('C:/'), 'C:/');
      expect(ExternalVolumeBrowser.normalizeVolumePath(r'C:\'), 'C:/');
      expect(ExternalVolumeBrowser.normalizeVolumePath('c:'), 'C:/');
      expect(ExternalVolumeBrowser.normalizeVolumePath('/C:/'), 'C:/');
    });

    test('Windows non-root keeps drive + path', () {
      expect(
        ExternalVolumeBrowser.normalizeVolumePath(r'C:\Users'),
        'C:/Users',
      );
      expect(
        ExternalVolumeBrowser.normalizeVolumePath('D:/data/'),
        'D:/data',
      );
    });

    test('Android /storage paths stay POSIX (trailing slash stripped only)', () {
      expect(
        ExternalVolumeBrowser.normalizeVolumePath('/storage/XXXX-XXXX'),
        '/storage/XXXX-XXXX',
      );
      expect(
        ExternalVolumeBrowser.normalizeVolumePath('/storage/XXXX-XXXX/'),
        '/storage/XXXX-XXXX',
      );
      expect(
        ExternalVolumeBrowser.normalizeVolumePath('/storage/emulated/0'),
        '/storage/emulated/0',
      );
    });

    test('isSameVolumePath bridges C: and C:/ without touching Android', () {
      final b = ExternalVolumeBrowser();
      expect(b.isSameVolumePath('C:', 'C:/'), isTrue);
      expect(b.isSameVolumePath(r'C:\', 'C:/'), isTrue);
      expect(
        b.isSameVolumePath('/storage/AAAA-BBBB', '/storage/AAAA-BBBB/'),
        isTrue,
      );
      expect(
        b.isSameVolumePath('/storage/AAAA-BBBB', 'C:/'),
        isFalse,
      );
    });

    test('rootIdFor uses Windows rule only for drive paths', () {
      final b = ExternalVolumeBrowser();
      expect(b.rootIdFor('C:/'), 'extvol:C:/');
      expect(b.rootIdFor('C:'), 'extvol:C:/');
      expect(
        b.rootIdFor('/storage/XXXX-XXXX'),
        'extvol:/storage/XXXX-XXXX',
      );
    });
  });
}
