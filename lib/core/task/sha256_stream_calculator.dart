import 'dart:io';

import 'package:crypto/crypto.dart';

/// 流式 SHA-256（互传校验）。
class Sha256StreamCalculator {
  const Sha256StreamCalculator();

  Future<String> hashFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  Future<String> hashBytes(List<int> bytes) async {
    return sha256.convert(bytes).toString();
  }
}
