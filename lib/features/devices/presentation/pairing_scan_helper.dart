import 'package:flutter/material.dart';

import '../../../app/di/service_locator.dart';
import '../data/datasources/pairing_remote_data_source.dart';
import 'cubits/pairing_flow_cubit.dart';
import 'pages/pairing_qr_scanner_page.dart';
import 'peer_landing.dart';

/// 右上角「+」：全屏扫码 → 直接 enroll → 落地 chat/files。
Future<void> pairByScanningQr(BuildContext context) async {
  // rootNavigator：盖住三 Tab 壳底栏，真正全屏扫码。
  final raw = await Navigator.of(context, rootNavigator: true).push<String>(
    MaterialPageRoute(builder: (_) => const PairingQrScannerPage()),
  );
  if (!context.mounted || raw == null || raw.isEmpty) return;

  final cubit = PairingFlowCubit(
    hostService: serviceLocator.pairingHostService(),
    clientService: serviceLocator.pairingClientService(),
    deviceIdentityService: serviceLocator.deviceIdentityService,
    transport: const PairingRemoteDataSource(),
    onPaired: (peer) => serviceLocator.onPairingSettled(peer),
  );

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(
      child: Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: Color(0xFF3D8A5A)),
              SizedBox(height: 16),
              Text('正在配对…'),
            ],
          ),
        ),
      ),
    ),
  );

  late final PairingFlowState result;
  try {
    cubit.startScan();
    await cubit.handleScanned(raw);
    result = cubit.state;
  } finally {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    await cubit.close();
  }

  if (!context.mounted) return;
  if (result is PairingFlowSuccess) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('配对成功：${result.peerName}')),
    );
    await openPairedPeer(
      context,
      result.peerFingerprint,
      requireOnline: false,
    );
  } else if (result is PairingFlowFailed) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message)),
    );
  }
}
