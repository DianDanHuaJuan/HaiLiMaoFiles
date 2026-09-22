import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/storage/storage_constants.dart';
import '../../../../core/storage/storage_root.dart';
import '../../../common/widgets/section_header.dart';
import '../../../common/widgets/settings_entry_tile.dart';

/// 设置页（Tab2）：分组列表（doc/04 §五）。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  void _comingSoon(BuildContext context, [String? label]) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(label ?? '建设中')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 112),
          children: [
            const SectionHeader(
              title: '设置',
              subtitle: '本机、传输与安全',
              large: true,
            ),
            const SizedBox(height: 24),
            const _GroupLabel('本机'),
            const SizedBox(height: 10),
            FutureBuilder<DeviceIdentity>(
              future: serviceLocator.deviceIdentityService.identity,
              builder: (context, snapshot) {
                final name = snapshot.data?.deviceName ?? '本机';
                final model = snapshot.data?.model ?? '';
                return SettingsEntryTile(
                  icon: Icons.smartphone_outlined,
                  title: name,
                  subtitle: model.isEmpty ? '设备名称与型号' : model,
                  onTap: () => _comingSoon(context, '设备详情建设中'),
                );
              },
            ),
            const SizedBox(height: 24),
            const _GroupLabel('传输'),
            const SizedBox(height: 10),
            FutureBuilder<StorageRoot>(
              future: serviceLocator.storageRootStore().ensureCurrent(),
              builder: (context, snapshot) {
                final root = snapshot.data;
                final subtitle =
                    root?.displayName ?? StorageConstants.displayPathLabel;
                return SettingsEntryTile(
                  icon: Icons.folder_outlined,
                  title: '共享位置',
                  subtitle: subtitle,
                  onTap: () => _showShareLocationSheet(context, root),
                );
              },
            ),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.swap_horiz_outlined,
              title: '传输列表',
              subtitle: '进行中与历史任务',
              onTap: () => _comingSoon(context, '传输列表建设中（阶段 2）'),
            ),
            const SizedBox(height: 24),
            const _GroupLabel('备份'),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.backup_outlined,
              title: '自动备份',
              subtitle: '建设中',
              onTap: () => _comingSoon(context, '备份功能建设中'),
            ),
            const SizedBox(height: 24),
            const _GroupLabel('网络'),
            const SizedBox(height: 10),
            ValueListenableBuilder<String>(
              valueListenable: serviceLocator.hostAddressListenable,
              builder: (context, address, _) => SettingsEntryTile(
                icon: Icons.lan_outlined,
                title: '局域网地址',
                subtitle: address,
                onTap: () => context.go(RoutePaths.overview),
              ),
            ),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.hub_outlined,
              title: 'NAS 文件共享',
              subtitle: '阶段 3 接入',
              onTap: () => _comingSoon(context, 'NAS 开关将在阶段 3 接入'),
            ),
            const SizedBox(height: 24),
            const _GroupLabel('安全'),
            const SizedBox(height: 10),
            ValueListenableBuilder<List<Peer>>(
              valueListenable: serviceLocator.pairedPeers,
              builder: (context, peers, _) => SettingsEntryTile(
                icon: Icons.security_outlined,
                title: '已配对设备',
                subtitle: peers.isEmpty ? '暂无' : '共 ${peers.length} 台',
                onTap: () => context.go(RoutePaths.devices),
              ),
            ),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.password_outlined,
              title: '配对密码',
              subtitle: '在概览页查看与复制',
              onTap: () => context.go(RoutePaths.overview),
            ),
            const SizedBox(height: 24),
            const _GroupLabel('关于'),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.info_outline,
              title: '关于铥棒文件',
              subtitle: '版本与开源许可',
              onTap: () => _comingSoon(context, '关于页建设中'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showShareLocationSheet(
    BuildContext context,
    StorageRoot? root,
  ) async {
    final display = root?.displayName ?? StorageConstants.displayPathLabel;
    final pathHint = root?.uriOrPath ?? '';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '共享位置',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  '接收文件只写入当前共享根；不自动切换磁盘。更换位置（含 OTG/SAF）将在后续接入。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 16),
                Material(
                  color: const Color(0xFFEAF3EC),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.folder, color: Color(0xFF3D8A5A)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                display,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                        if (pathHint.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            pathHint,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton(
                  onPressed: () {
                    Navigator.of(sheetContext).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('更换共享位置（SAF）将在阶段 4 接入')),
                    );
                  },
                  child: const Text('更换位置（占位）'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
            color: const Color(0xFF8B867C),
          ),
    );
  }
}
