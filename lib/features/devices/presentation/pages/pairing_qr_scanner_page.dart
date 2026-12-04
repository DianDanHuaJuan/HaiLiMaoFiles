import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// 全屏扫码页（对齐旧客户端 QrScannerPage）：扫到即 pop 原始串。
class PairingQrScannerPage extends StatefulWidget {
  const PairingQrScannerPage({super.key});

  @override
  State<PairingQrScannerPage> createState() => _PairingQrScannerPageState();
}

class _PairingQrScannerPageState extends State<PairingQrScannerPage> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('扫码连接'),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            onDetect: (capture) {
              if (_handled) return;
              final raw = capture.barcodes.isNotEmpty
                  ? (capture.barcodes.first.rawValue ?? '').trim()
                  : '';
              if (raw.isEmpty) return;
              _handled = true;
              Navigator.of(context).pop(raw);
            },
          ),
          const Positioned(
            left: 24,
            right: 24,
            bottom: 36,
            child: Text(
              '请将摄像头对准对方的连接码',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFB8B8B8),
                fontSize: 14,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
