import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../core/identity/device_emoji_presets.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../common/widgets/section_header.dart';

/// 本机展示身份：别名改名 + emoji（不改 Device ID）。
class DeviceIdentityPage extends StatefulWidget {
  const DeviceIdentityPage({super.key});

  @override
  State<DeviceIdentityPage> createState() => _DeviceIdentityPageState();
}

class _DeviceIdentityPageState extends State<DeviceIdentityPage> {
  static const _presets = DeviceEmojiPresets.list;

  DeviceIdentity? _identity;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final identity = await serviceLocator.deviceIdentityService.identity;
    if (!mounted) return;
    setState(() {
      _identity = identity;
      _loading = false;
    });
  }

  Future<void> _rename() async {
    final current = _identity?.deviceName ?? '';
    final next = await AppDialog.prompt(
      context,
      title: '设备别名',
      initial: current,
      hint: '给本机起个好认的名字',
    );
    if (next == null || next == current) return;
    await serviceLocator.deviceIdentityService.rename(next);
    await serviceLocator.publishLocalIdentityDisplay();
    await _reload();
  }

  Future<void> _pickEmoji(String emoji) async {
    if (_identity?.emoji == emoji) return;
    await serviceLocator.deviceIdentityService.setEmoji(emoji);
    await serviceLocator.publishLocalIdentityDisplay();
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final identity = _identity;
    final emoji = identity?.emoji ?? '';
    final name = identity?.deviceName ?? '';

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 112),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back),
                ),
                const Expanded(
                  child: SectionHeader(title: '设备身份'),
                ),
                const SizedBox(width: 48),
              ],
            ),
            const SizedBox(height: 20),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              Center(
                child: Container(
                  width: 88,
                  height: 88,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF3EC),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: Text(
                    emoji.isEmpty ? '🙂' : emoji,
                    style: const TextStyle(fontSize: 44),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Material(
                color: const Color(0xFFFCFBF9),
                elevation: 1.5,
                shadowColor: Colors.black.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => unawaited(_rename()),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '设备别名',
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(color: const Color(0xFF8B867C)),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                name.isEmpty ? '未设置' : name,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1A1918),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.edit_outlined,
                          size: 20,
                          color: Color(0xFF8B867C),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '选择头像',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 12),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 6,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                children: [
                  for (final item in _presets)
                    Material(
                      color: item == emoji
                          ? const Color(0xFFEAF3EC)
                          : const Color(0xFFFCFBF9),
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => unawaited(_pickEmoji(item)),
                        child: Center(
                          child: Text(item, style: const TextStyle(fontSize: 26)),
                        ),
                      ),
                    ),
                ],
              ),
              if ((identity?.model ?? '').isNotEmpty) ...[
                const SizedBox(height: 28),
                Text(
                  '型号 ${identity!.model}'
                  '${identity.brand.isEmpty ? '' : ' · ${identity.brand}'}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: const Color(0xFF8B867C),
                      ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
