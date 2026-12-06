import 'package:flutter_test/flutter_test.dart';
import 'package:hailimaofiles/core/storage/storage_volumes.dart';

StorageVolumeInfo _vol({
  required String path,
  bool isPrimary = false,
  bool isRemovable = false,
  bool isEmulated = false,
  String description = '',
}) {
  return StorageVolumeInfo(
    path: path,
    description: description.isEmpty ? path : description,
    isPrimary: isPrimary,
    isRemovable: isRemovable,
    isEmulated: isEmulated,
    writable: true,
  );
}

void main() {
  group('StorageVolumeClassifier', () {
    test('canonicalPrimary prefers corrected isPrimary over emulated path', () {
      final emulated = _vol(
        path: '/storage/emulated/0',
        isPrimary: true,
        isEmulated: true,
      );
      final usb = _vol(
        path: '/storage/D4D488F4D488D9DE',
        isPrimary: false,
        isRemovable: true,
        description: '???',
      );
      expect(
        StorageVolumeClassifier.canonicalPrimary([emulated, usb])?.path,
        '/storage/emulated/0',
      );
    });

    test('OEM dual-primary: pick emulated even if USB listed first', () {
      final emulated = _vol(
        path: '/storage/emulated/0',
        isPrimary: true,
        isEmulated: true,
      );
      final usb = _vol(
        path: '/storage/D4D488F4D488D9DE',
        isPrimary: true,
        isRemovable: true,
      );
      // USB 在前：仍应选内置为主卷，USB 进 OTG。
      expect(
        StorageVolumeClassifier.canonicalPrimary([usb, emulated])?.path,
        '/storage/emulated/0',
      );
      expect(
        StorageVolumeClassifier.secondaryExternals([usb, emulated])
            .map((v) => v.path),
        ['/storage/D4D488F4D488D9DE'],
      );
    });

    test('USB with primary=true+removable still counted as OTG', () {
      final emulated = _vol(
        path: '/storage/emulated/0',
        isPrimary: true,
        isEmulated: true,
      );
      final usb = _vol(
        path: '/storage/D4D488F4D488D9DE',
        isPrimary: true, // OEM bug, not yet corrected
        isRemovable: true,
      );
      final otg = StorageVolumeClassifier.secondaryExternals([emulated, usb]);
      expect(otg, hasLength(1));
      expect(otg.single.path, '/storage/D4D488F4D488D9DE');
    });

    test('UUID storage path without removable flag still secondary', () {
      final emulated = _vol(
        path: '/storage/emulated/0',
        isPrimary: true,
        isEmulated: true,
      );
      final sd = _vol(
        path: '/storage/ABCD-1234',
        isPrimary: false,
        isRemovable: false,
        isEmulated: false,
      );
      final otg = StorageVolumeClassifier.secondaryExternals([emulated, sd]);
      expect(otg.map((v) => v.path), ['/storage/ABCD-1234']);
    });

    test('emulated shared path never listed as OTG', () {
      final only = [_vol(path: '/storage/emulated/0', isPrimary: true)];
      expect(StorageVolumeClassifier.secondaryExternals(only), isEmpty);
    });
  });
}
