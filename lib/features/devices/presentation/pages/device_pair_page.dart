import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/network/peer_address.dart';
import '../../../../core/pairing/pairing_payload.dart';
import '../../data/datasources/pairing_remote_data_source.dart';
import '../cubits/pairing_flow_cubit.dart';
import 'pairing_qr_scanner_page.dart';

/// 连接/配对页（对齐旧客户端 ServerConnectForm）：
/// 展示对端基础信息 + 同页扫码入口 + 可直接键入的配对密码。
class DevicePairPage extends StatelessWidget {
  const DevicePairPage({super.key, required this.device});

  final OnlinePeer device;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => PairingFlowCubit(
        hostService: serviceLocator.pairingHostService(),
        clientService: serviceLocator.pairingClientService(),
        deviceIdentityService: serviceLocator.deviceIdentityService,
        transport: const PairingRemoteDataSource(),
        onPaired: (peer) => serviceLocator.onPairingSettled(peer),
      ),
      child: _DevicePairView(device: device),
    );
  }
}

class _DevicePairView extends StatefulWidget {
  const _DevicePairView({required this.device});

  final OnlinePeer device;

  @override
  State<_DevicePairView> createState() => _DevicePairViewState();
}

class _DevicePairViewState extends State<_DevicePairView> {
  late final TextEditingController _passwordController;
  late final String _host;
  late final int _port;

  @override
  void initState() {
    super.initState();
    _passwordController = TextEditingController();
    final parsed = PeerAddress.tryParse(widget.device.address);
    _host = parsed?.host ?? '';
    _port = parsed?.port ?? defaultHostPort;
  }

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _openScanner() async {
    final raw = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const PairingQrScannerPage()),
    );
    if (!mounted || raw == null || raw.isEmpty) return;

    final payload = PairingPayload.decode(raw);
    if (payload == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法识别的二维码，请扫描对方连接码')),
      );
      return;
    }
    if (payload.fingerprint != widget.device.fingerprint) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('二维码与当前设备不一致，请确认扫的是该设备')),
      );
      return;
    }

    final cubit = context.read<PairingFlowCubit>();
    cubit.startScan();
    await cubit.handleScanned(raw);
  }

  void _submitPassword() {
    final password = _passwordController.text.trim();
    if (password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请输入配对密码')),
      );
      return;
    }
    if (_host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('设备地址无效，请重新搜索')),
      );
      return;
    }
    context.read<PairingFlowCubit>().startPassword();
    context.read<PairingFlowCubit>().submitPassword(
          password: password,
          host: _host,
          port: _port,
        );
  }

  @override
  Widget build(BuildContext context) {
    final primary = const Color(0xFF3D8A5A);
    final fp = widget.device.fingerprint;
    final fpShort =
        fp.length >= 8 ? '${fp.substring(0, 8)}…' : fp;

    return BlocConsumer<PairingFlowCubit, PairingFlowState>(
      listener: (context, state) {
        if (state is PairingFlowSuccess) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('配对成功：${state.peerName}')),
          );
          Navigator.of(context).pop(true);
        }
      },
      builder: (context, state) {
        final busy = state is PairingFlowRunning;
        final failed = state is PairingFlowFailed ? state.message : null;

        return Scaffold(
          backgroundColor: const Color(0xFFF7F5F0),
          appBar: AppBar(
            title: const Text('连接设备'),
            backgroundColor: const Color(0xFFF7F5F0),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              children: [
                Text(
                  '扫码最快完成配对；也可直接输入对方配对密码。',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: const Color(0xFF8B867C),
                      ),
                ),
                const SizedBox(height: 16),
                _DeviceInfoCard(
                  name: widget.device.name,
                  model: widget.device.model,
                  address: widget.device.address,
                  fingerprintShort: fpShort,
                ),
                if (failed != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF1F0),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      failed,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
                if (busy) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEAF3EC),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Row(
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF3D8A5A),
                          ),
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '正在配对…',
                            style: TextStyle(
                              color: Color(0xFF3D8A5A),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: FilledButton.icon(
                    onPressed: busy ? null : _openScanner,
                    icon: const Icon(Icons.qr_code_scanner_rounded),
                    label: Text(busy ? '正在连接…' : '扫描连接二维码'),
                    style: FilledButton.styleFrom(
                      backgroundColor: primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Row(
                  children: [
                    const Expanded(child: Divider(color: Color(0xFFD7E6D7))),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '或输入配对密码',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: const Color(0xFF8B867C),
                            ),
                      ),
                    ),
                    const Expanded(child: Divider(color: Color(0xFFD7E6D7))),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _passwordController,
                  enabled: !busy,
                  obscureText: false,
                  keyboardType: TextInputType.visiblePassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submitPassword(),
                  decoration: InputDecoration(
                    labelText: '配对密码',
                    hintText: '对方概览页展示的密码',
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: OutlinedButton(
                    onPressed: busy ? null : _submitPassword,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: primary,
                      side: BorderSide(color: primary),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text('用密码配对'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DeviceInfoCard extends StatelessWidget {
  const _DeviceInfoCard({
    required this.name,
    required this.model,
    required this.address,
    required this.fingerprintShort,
  });

  final String name;
  final String model;
  final String address;
  final String fingerprintShort;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFFEAF3EC),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.devices_rounded,
              color: Color(0xFF3D8A5A),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? '未知设备' : name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1A1918),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    if (model.trim().isNotEmpty) model.trim(),
                    address,
                    fingerprintShort,
                  ].join(' · '),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8B867C),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
