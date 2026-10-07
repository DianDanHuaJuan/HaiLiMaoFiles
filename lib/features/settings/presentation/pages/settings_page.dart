import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../app/ui/app_sheet.dart';
import '../../../../core/common/app_exception.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/storage/storage_constants.dart';
import '../../../../core/storage/storage_root.dart';
import '../../../../core/storage/storage_volumes.dart';
import '../../../common/widgets/section_header.dart';
import '../../../common/widgets/settings_entry_tile.dart';

/// 设置页（Tab2）：分组列表（doc/04 §五）。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int _rootEpoch = 0;

  void _comingSoon(BuildContext context, [String? label]) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(label ?? '建设中')),
    );
  }

  void _bumpRoot() {
    if (mounted) setState(() => _rootEpoch++);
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
              key: ValueKey(_rootEpoch),
              future: serviceLocator.storageRootStore().ensureCurrent(),
              builder: (context, snapshot) {
                final root = snapshot.data;
                final subtitle =
                    root?.displayName ?? StorageConstants.displayPathLabel;
                return SettingsEntryTile(
                  icon: Icons.folder_outlined,
                  title: '共享位置',
                  subtitle: subtitle,
                  onTap: () => unawaited(_showShareLocationSheet(context)),
                );
              },
            ),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.swap_horiz_outlined,
              title: '传输列表',
              subtitle: '进行中与历史任务',
              onTap: () => context.push(RoutePaths.transfers),
            ),
            const SizedBox(height: 24),
            const _GroupLabel('备份'),
            const SizedBox(height: 10),
            SettingsEntryTile(
              icon: Icons.backup_outlined,
              title: '文件备份',
              subtitle: '立即备份图片与视频到 NAS 设备',
              onTap: () => context.push(RoutePaths.backupPlans),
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
              subtitle: '在概览本机卡开关',
              onTap: () => context.go(RoutePaths.overview),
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

  Future<void> _showShareLocationSheet(BuildContext context) async {
    final changed = await AppSheet.show<bool>(
      context: context,
      heightFactor: 0.78,
      builder: (sheetContext) => _ShareLocationSheet(
        onChanged: () => Navigator.of(sheetContext).pop(true),
      ),
    );
    if (changed == true) {
      _bumpRoot();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('共享位置已更新')),
        );
      }
    }
  }
}

class _ShareLocationSheet extends StatefulWidget {
  const _ShareLocationSheet({required this.onChanged});

  final VoidCallback onChanged;

  @override
  State<_ShareLocationSheet> createState() => _ShareLocationSheetState();
}

class _ShareLocationSheetState extends State<_ShareLocationSheet> {
  StorageRoot? _current;
  List<StorageRoot> _history = const [];
  List<StorageVolumeInfo> _volumes = const [];
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final store = serviceLocator.storageRootStore();
      final current = await store.ensureCurrent();
      final history = await store.historyRoots();
      final volumes = await serviceLocator.switchShareRoot().listVolumes();
      if (!mounted) return;
      setState(() {
        _current = current;
        _history = history.where((r) => !r.revoked).toList(growable: false);
        _volumes = volumes;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<bool> _ensureManageStorage() async {
    final result =
        await serviceLocator.permissionService().requestAllStorageForNas();
    if (result.manageExternalOk) return true;
    if (!mounted) return false;
    final open = await AppDialog.confirm(
      context,
      title: '需要全部文件访问权限',
      message: '切换到外置 U 盘 / 公共目录需要「所有文件访问」权限。请在系统设置中开启后重试。',
      cancelLabel: '取消',
      okLabel: '去设置',
    );
    if (open) {
      await serviceLocator.permissionService().openAppSettings();
    }
    return false;
  }

  Future<void> _runSwitch(Future<StorageRoot> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      widget.onChanged();
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFolder() async {
    if (!await _ensureManageStorage()) return;
    final path = await serviceLocator.deviceFileService().pickDirectory();
    if (path == null || path.isEmpty || !mounted) return;
    await _runSwitch(
      () => serviceLocator.switchShareRoot().toDirectory(path),
    );
  }

  Future<void> _useVolume(StorageVolumeInfo vol) async {
    if (!vol.writable) {
      setState(() => _error = '该卷只读，无法作为共享写根');
      return;
    }
    if (!await _ensureManageStorage()) return;
    if (!mounted) return;
    final label = vol.description.trim().isEmpty ? vol.path : vol.description;
    final ok = await AppDialog.confirm(
      context,
      title: vol.isExternal ? '使用外置存储' : '使用本机存储',
      message: '将在「$label」下创建 ${StorageConstants.folderName} 作为共享写根。'
          '旧位置仍可在文件浏览的「外置/历史」中查看。\n\n${vol.path}',
      okLabel: '切换',
    );
    if (!ok || !mounted) return;
    await _runSwitch(
      () => serviceLocator.switchShareRoot().toDirectory(
            vol.path,
            displayName: vol.isExternal
                ? 'U盘/${StorageConstants.folderName}'
                : null,
          ),
    );
  }

  Future<void> _useHistory(StorageRoot root) async {
    if (!await _ensureManageStorage()) return;
    await _runSwitch(
      () => serviceLocator.switchShareRoot().toExisting(root),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final external =
        _volumes.where((v) => v.isExternal && v.writable).toList();
    final internal =
        _volumes.where((v) => v.isPrimary && v.writable).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('共享位置', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            '接收文件只写入当前共享根，不自动切盘。可改到外置 OTG U 盘；'
            '切换后旧根仍可浏览。需「所有文件访问」权限。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            _CurrentRootCard(root: _current),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: const Color(0xFFB3261E),
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : () => unawaited(_pickFolder()),
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.folder_open),
              label: Text(_busy ? '正在切换…' : '选择文件夹'),
            ),
            if (external.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                '外置存储（OTG / SD）',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ...external.map(
                (v) => _VolumeTile(
                  volume: v,
                  enabled: !_busy,
                  onTap: () => unawaited(_useVolume(v)),
                ),
              ),
            ],
            if (internal.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '本机存储',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ...internal.map(
                (v) => _VolumeTile(
                  volume: v,
                  enabled: !_busy,
                  onTap: () => unawaited(_useVolume(v)),
                ),
              ),
            ],
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                '历史位置',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ..._history.map(
                (r) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.history),
                  title: Text(r.displayName),
                  subtitle: Text(
                    r.uriOrPath,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: TextButton(
                    onPressed:
                        _busy ? null : () => unawaited(_useHistory(r)),
                    child: const Text('设为当前'),
                  ),
                ),
              ),
            ],
            if (!_loading &&
                external.isEmpty &&
                _volumes.isEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '未检测到可枚举的存储卷。插入 OTG U 盘后下拉关闭再打开本页，'
                '或用「选择文件夹」手动指定。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _CurrentRootCard extends StatelessWidget {
  const _CurrentRootCard({required this.root});

  final StorageRoot? root;

  @override
  Widget build(BuildContext context) {
    final display = root?.displayName ?? StorageConstants.displayPathLabel;
    final pathHint = root?.uriOrPath ?? '';
    return Material(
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
                const Text(
                  '当前',
                  style: TextStyle(
                    color: Color(0xFF3D8A5A),
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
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
    );
  }
}

class _VolumeTile extends StatelessWidget {
  const _VolumeTile({
    required this.volume,
    required this.onTap,
    required this.enabled,
  });

  final StorageVolumeInfo volume;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: enabled,
      leading: Icon(
        volume.isExternal ? Icons.usb : Icons.phone_android,
        color: const Color(0xFF3D8A5A),
      ),
      title: Text(
        volume.description.isEmpty ? volume.path : volume.description,
      ),
      subtitle: Text(
        volume.path,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: enabled ? onTap : null,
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
