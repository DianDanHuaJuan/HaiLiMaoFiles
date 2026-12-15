import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../transfer/presentation/widgets/transfer_live_hint.dart';
import '../grid_selection_chrome.dart';

/// 三导航壳：概览/设备/设置（doc/04 §1.1）。
/// 底栏视觉对齐旧客户端自定义导航（白底、72+inset、选中绿）。
class HomeShellPage extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  const HomeShellPage({super.key, required this.navigationShell});

  void _applyTabVisibility(int index) {
    final overview = index == 0;
    final devices = index == 1;
    if (serviceLocator.overviewVisible.value != overview) {
      serviceLocator.overviewVisible.value = overview;
    }
    serviceLocator.localBasics.setActive(overview);
    if (serviceLocator.devicesVisible.value != devices) {
      serviceLocator.devicesVisible.value = devices;
    }
  }

  @override
  Widget build(BuildContext context) {
    _applyTabVisibility(navigationShell.currentIndex);
    return Scaffold(
      extendBody: true,
      // 默认 true 会在键盘动画里逐帧压矮 body，并清掉子树的 viewInsets。
      // 聊天页因此整表重排。键盘避让交给当前页（聊天输入栏 / 配对页自己的 Scaffold）。
      resizeToAvoidBottomInset: false,
      body: navigationShell,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 16,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: ListenableBuilder(
          listenable: gridSelectionChrome,
          builder: (context, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (gridSelectionChrome.active)
                  // 不可 const：count 变化时需重建，否则删除确认文案会卡在首次数量。
                  const _GridSelectionActions(),
                _BottomNavigationBar(
                  selectedIndex: navigationShell.currentIndex,
                  onSelect: (index) {
                    // 已在「设备」Tab 再点一次：initialLocation 重置到列表，须结束对端 WS。
                    final resetDevicesList =
                        index == 1 && index == navigationShell.currentIndex;
                    navigationShell.goBranch(
                      index,
                      initialLocation: index == navigationShell.currentIndex,
                    );
                    if (resetDevicesList) {
                      unawaited(
                        serviceLocator.peerWsSession().leaveToDevicesList(),
                      );
                    }
                    _applyTabVisibility(index);
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _BottomNavigationBar extends StatelessWidget {
  const _BottomNavigationBar({
    required this.selectedIndex,
    required this.onSelect,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    // viewPadding：系统栏 inset 稳定；勿用 padding（immersive 时会变 0，退出抬底栏）。
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      height: 72 + bottomInset,
      decoration: const BoxDecoration(color: Colors.white),
      padding: EdgeInsets.fromLTRB(16, 10, 16, 10 + bottomInset),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _NavigationItem(
            icon: Icons.dns_outlined,
            label: '概览',
            selected: selectedIndex == 0,
            onTap: () => onSelect(0),
          ),
          _NavigationItem(
            icon: Icons.devices_outlined,
            label: '设备',
            selected: selectedIndex == 1,
            onTap: () => onSelect(1),
          ),
          _NavigationItem(
            icon: Icons.settings_outlined,
            label: '设置',
            selected: selectedIndex == 2,
            onTap: () => onSelect(2),
            // 有后台传输时在设置图标旁提示；点设置进页内「传输列表」。
            badge: const TransferLiveHint(size: 20, iconSize: 13),
          ),
        ],
      ),
    );
  }
}

class _NavigationItem extends StatelessWidget {
  const _NavigationItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected
        ? theme.colorScheme.primary
        : theme.textTheme.bodySmall?.color ?? const Color(0xFF9C9B99);

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: SizedBox(
        width: 64,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 36,
              height: 26,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  Icon(icon, color: color, size: 23),
                  if (badge != null)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: badge!,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GridSelectionActions extends StatelessWidget {
  const _GridSelectionActions();

  @override
  Widget build(BuildContext context) {
    final chrome = gridSelectionChrome;
    final count = chrome.count;
    final canAct = count > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Material(
        color: Colors.white,
        elevation: 4,
        shadowColor: const Color(0x33000000),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF8FCB9E)),
        ),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Expanded(
                child: _SelectionActionButton(
                  label: '下载',
                  foreground: const Color(0xFF5EAF78),
                  onPressed: canAct && chrome.canDownload
                      ? () => chrome.onDownload?.call()
                      : null,
                ),
              ),
              const _SelectionActionDivider(),
              Expanded(
                child: _SelectionActionButton(
                  label: '删除',
                  foreground: const Color(0xFFB64848),
                  onPressed: canAct
                      ? () async {
                          final selected = gridSelectionChrome.count;
                          final ok = await AppDialog.confirm(
                            context,
                            title: '删除已选文件？',
                            message: '将删除已选的 $selected 个文件。',
                            okLabel: '删除',
                            destructive: true,
                          );
                          if (ok) await chrome.onDelete?.call();
                        }
                      : null,
                ),
              ),
              const _SelectionActionDivider(),
              Expanded(
                child: _SelectionActionButton(
                  label: '取消',
                  foreground: const Color(0xFF8B867C),
                  onPressed: chrome.onCancel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SelectionActionButton extends StatelessWidget {
  const _SelectionActionButton({
    required this.label,
    required this.onPressed,
    this.foreground,
  });

  final String label;
  final VoidCallback? onPressed;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: foreground ?? const Color(0xFF1A1918),
        minimumSize: const Size.fromHeight(44),
        shape: const RoundedRectangleBorder(),
      ),
      child: Text(label),
    );
  }
}

class _SelectionActionDivider extends StatelessWidget {
  const _SelectionActionDivider();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 1,
      height: 16,
      child: ColoredBox(color: Color(0xFFD5D1C8)),
    );
  }
}
