import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../core/device/battery_optimization.dart';
import '../../../../core/device/presence_keep_alive.dart';
import '../../../../core/device/vendor_info.dart';

/// 后台保活与省电设置引导页（doc/后台保活改进优化方案.md §4.4/§4.5）：
/// 保活服务状态 / 电池优化豁免 / 通知权限 / 厂商针对性步骤。
class KeepAliveGuidePage extends StatefulWidget {
  const KeepAliveGuidePage({super.key});

  @override
  State<KeepAliveGuidePage> createState() => _KeepAliveGuidePageState();
}

class _KeepAliveGuidePageState extends State<KeepAliveGuidePage> {
  static const _surface = Color(0xFFFCFBF9);
  static const _muted = Color(0xFF8B867C);
  static const _ink = Color(0xFF1A1918);
  static const _primary = Color(0xFF3D8A5A);
  static const _warn = Color(0xFFB3261E);

  VendorInfo _vendor = VendorInfo.empty;
  bool? _batteryIgnored;
  Map<String, bool>? _presence;
  bool _notifGranted = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final vendor = await VendorInfo.load();
    final ignored = await BatteryOptimization.isIgnoring();
    final presence = await PresenceKeepAlive.state();
    final notif =
        await serviceLocator.permissionService().checkNotificationPermission();
    if (!mounted) return;
    setState(() {
      _vendor = vendor;
      _batteryIgnored = ignored;
      _presence = presence;
      _notifGranted = notif;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    await _reload();
  }

  Future<void> _reEnable() => _run(() async {
        await PresenceKeepAlive.reEnable();
        await PresenceKeepAlive.setStandby(true);
      });

  Future<void> _requestIgnore() => _run(() async {
        final direct = await BatteryOptimization.requestIgnore();
        // false = ROM 屏蔽弹窗、已回退详情页；null = 连回退都失败
        if (direct == null) {
          await BatteryOptimization.openAppDetails();
        }
      });

  Future<void> _requestNotification() => _run(() async {
        await serviceLocator.permissionService().requestNotificationPermission();
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final userDisabled = _presence?['userDisabled'] ?? false;
    final guides = vendorPowerGuides(_vendor.vendor);
    return Scaffold(
      backgroundColor: _surface,
      appBar: AppBar(
        title: const Text('后台保活与省电'),
        backgroundColor: _surface,
        foregroundColor: _ink,
        elevation: 0,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Text(
              '完成下方设置后，熄屏期间已配对设备才能持续向你发送文件。'
              '你的机型识别为：${_vendor.displayName}。',
              style: theme.textTheme.bodySmall?.copyWith(color: _muted),
            ),
            const SizedBox(height: 16),
            _SectionCard(
              icon: Icons.wifi_lock_outlined,
              title: '前台保活服务',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        userDisabled ? Icons.cancel_outlined : Icons.check_circle,
                        size: 18,
                        color: userDisabled ? _warn : _primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          userDisabled
                              ? '待机保活已关闭（曾从通知栏停止）'
                              : '运行中 · 熄屏保持在线可互传',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: userDisabled ? _warn : _ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '可在系统通知栏点「停止保活」临时关闭；在此可重新开启。',
                    style: theme.textTheme.bodySmall?.copyWith(color: _muted),
                  ),
                  if (userDisabled) ...[
                    const SizedBox(height: 12),
                    _ActionButton(
                      label: '重新开启保活',
                      onPressed: _busy ? null : () => unawaited(_reEnable()),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            _SectionCard(
              icon: Icons.battery_saver_outlined,
              title: '电池优化豁免',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _batteryIgnored == true
                            ? Icons.check_circle
                            : Icons.error_outline,
                        size: 18,
                        color: _batteryIgnored == true ? _primary : _warn,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _batteryIgnored == null
                              ? '当前设备暂不支持检测'
                              : _batteryIgnored == true
                                  ? '已豁免，后台运行不受系统省电限制'
                                  : '未豁免：系统可能熄屏后冻结本应用',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _batteryIgnored == true ? _ink : _warn,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_batteryIgnored == false) ...[
                    const SizedBox(height: 12),
                    _ActionButton(
                      label: '一键豁免',
                      onPressed: _busy ? null : () => unawaited(_requestIgnore()),
                    ),
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                                BatteryOptimization.openAppDetails(),
                              ),
                      child: const Text(
                        '跳过弹窗，手动到应用详情页设置',
                        style: TextStyle(fontSize: 12, color: _muted),
                      ),
                    ),
                  ],
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => unawaited(
                              BatteryOptimization.openBatterySaverSettings(),
                            ),
                    child: const Text(
                      '打开系统电池设置',
                      style: TextStyle(fontSize: 12, color: _primary),
                    ),
                  ),
                ],
              ),
            ),
            if (!_notifGranted) ...[
              const SizedBox(height: 12),
              _SectionCard(
                icon: Icons.notifications_outlined,
                title: '通知权限',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '通知权限未开启：部分机型会因此限制后台运行。',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _warn,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _ActionButton(
                      label: '去开启通知权限',
                      onPressed: _busy
                          ? null
                          : () => unawaited(_requestNotification()),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            _SectionCard(
              icon: Icons.phone_android_outlined,
              title: '${_vendor.displayName} · 针对性设置',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (guideIndex, guide)
                      in guides.indexed) ...[
                    if (guideIndex > 0) const SizedBox(height: 14),
                    Text(
                      guide.title,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final (index, step) in guide.steps.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${index + 1}. ',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: _primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Expanded(
                              child: Text(
                                step,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: _ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 引导分区卡片（应用内一致的浅色卡片风格）。
class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: const Color(0xFF3D8A5A)),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1A1918),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: const Color(0xFFEAF3EC),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(
              label,
              style: const TextStyle(
                color: Color(0xFF2F6B47),
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
