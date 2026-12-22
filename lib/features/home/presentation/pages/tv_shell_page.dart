import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/tv/tv_column_region.dart';
import '../../../../core/tv/tv_shell_nav.dart';
import '../../../transfer/presentation/widgets/transfer_live_hint.dart';

/// Android TV 壳：对齐 Windows 左栏（概览 / 设备 / 设置）。
///
/// 焦点模型（与 Windows 三列一致）：
/// - 每一竖列是独立 [TvColumnRegion]：上下只在本列，左右离开到邻列。
/// - 不包 [FocusScope]，否则 dpad 无法跨栏找到候选焦点。
class TvShellPage extends StatefulWidget {
  const TvShellPage({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  State<TvShellPage> createState() => _TvShellPageState();
}

class _TvShellPageState extends State<TvShellPage> {
  final GlobalKey<DpadRegionState> _navRegionKey = GlobalKey<DpadRegionState>();
  late final List<FocusNode> _navFocusNodes = List<FocusNode>.generate(
    3,
    (i) => FocusNode(debugLabel: 'tv_nav_$i'),
  );
  var _didInitialNavFocus = false;

  @override
  void initState() {
    super.initState();
    TvShellNavBridge.focusSideNav = _focusNavColumn;
    // 冷启动不要恢复到上次侧栏记忆，确保落在「概览」。
    DpadRegionState.clearPersistentMemory('tv_side_nav');
    _applyVisibility(widget.navigationShell.currentIndex);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNavTab(0, force: true);
      // Dpad 自身 restore 可能晚一帧抢焦，再钉一次概览。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _focusNavTab(0, force: true);
        _didInitialNavFocus = true;
      });
    });
  }

  @override
  void dispose() {
    TvShellNavBridge.focusSideNav = null;
    for (final n in _navFocusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant TvShellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    TvShellNavBridge.focusSideNav = _focusNavColumn;
    if (oldWidget.navigationShell.currentIndex !=
        widget.navigationShell.currentIndex) {
      _applyVisibility(widget.navigationShell.currentIndex);
    }
  }

  void _applyVisibility(int index) {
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

  void _selectTab(int index) {
    final resetDevices =
        index == 1 && index == widget.navigationShell.currentIndex;
    widget.navigationShell.goBranch(
      index,
      initialLocation: index == widget.navigationShell.currentIndex,
    );
    if (resetDevices) {
      unawaited(serviceLocator.peerWsSession().leaveToDevicesList());
    }
    _applyVisibility(index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNavTab(index, force: true);
    });
  }

  void _focusNavTab(int index, {bool force = false}) {
    if (!mounted) return;
    final i = index.clamp(0, _navFocusNodes.length - 1);
    final node = _navFocusNodes[i];
    if (!force && identical(FocusManager.instance.primaryFocus, node)) {
      return;
    }
    node.requestFocus();
  }

  void _focusNavColumn() {
    if (!mounted) return;
    if (!_didInitialNavFocus) {
      _focusNavTab(0, force: true);
      return;
    }
    _focusNavTab(widget.navigationShell.currentIndex, force: true);
  }

  bool _focusIsInNav() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return false;
    return _navFocusNodes.contains(primary);
  }

  KeyEventResult _onShellKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.browserBack) {
      if (!_focusIsInNav()) {
        _focusNavColumn();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final index = widget.navigationShell.currentIndex;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onShellKey,
      child: Scaffold(
        backgroundColor: const Color(0xFFF5F4F1),
        body: Padding(
          padding: EdgeInsets.fromLTRB(
            16 + pad.left,
            12 + pad.top,
            16 + pad.right,
            12 + pad.bottom,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TvColumnRegion(
                regionKey: _navRegionKey,
                memoryKey: 'tv_side_nav',
                debugLabel: 'tv_side_nav',
                enter: DpadEnterBehavior.entry,
                leftEdge: DpadEdgeBehavior.stop,
                rightEdge: DpadEdgeBehavior.leave,
                child: _TvSideNav(
                  selectedIndex: index,
                  focusNodes: _navFocusNodes,
                  onSelect: _selectTab,
                ),
              ),
              const VerticalDivider(width: 1, color: Color(0xFFE7E3DA)),
              Expanded(
                child: ClipRect(child: widget.navigationShell),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvSideNav extends StatelessWidget {
  const _TvSideNav({
    required this.selectedIndex,
    required this.focusNodes,
    required this.onSelect,
  });

  final int selectedIndex;
  final List<FocusNode> focusNodes;
  final ValueChanged<int> onSelect;

  /// 对齐 Windows 112，略收一档避免 1080p 上偏胖。
  static const _width = 104.0;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return ColoredBox(
      color: Colors.white,
      child: SizedBox(
        width: _width,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 14),
          child: Column(
            children: [
              _TvNavButton(
                focusNode: focusNodes[0],
                icon: Icons.dns_outlined,
                label: '概览',
                selected: selectedIndex == 0,
                entry: true,
                autofocus: true,
                primary: primary,
                onSelect: () => onSelect(0),
              ),
              const SizedBox(height: 12),
              _TvNavButton(
                focusNode: focusNodes[1],
                icon: Icons.devices_outlined,
                label: '设备',
                selected: selectedIndex == 1,
                primary: primary,
                onSelect: () => onSelect(1),
              ),
              const SizedBox(height: 12),
              _TvNavButton(
                focusNode: focusNodes[2],
                icon: Icons.settings_outlined,
                label: '设置',
                selected: selectedIndex == 2,
                primary: primary,
                badge: const TransferLiveHint(size: 16, iconSize: 11),
                onSelect: () => onSelect(2),
              ),
              const Spacer(),
              Text(
                '海狸猫',
                style: TextStyle(
                  color: const Color(0xFF8B867C).withValues(alpha: 0.85),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvNavButton extends StatelessWidget {
  const _TvNavButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.primary,
    required this.onSelect,
    this.focusNode,
    this.autofocus = false,
    this.entry = false,
    this.badge,
  });

  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final bool selected;
  final Color primary;
  final VoidCallback onSelect;
  final bool autofocus;
  final bool entry;
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final color = selected ? primary : const Color(0xFF9C9B99);
    return DpadFocusable(
      focusNode: focusNode,
      autofocus: autofocus,
      entry: entry,
      onSelect: onSelect,
      effects: [
        const DpadScaleEffect(scale: 1.04),
        DpadBorderEffect(
          width: 2,
          color: primary,
          borderRadius: const BorderRadius.all(Radius.circular(14)),
        ),
      ],
      child: Material(
        color: selected ? const Color(0xFFE8F3EB) : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onSelect,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: double.infinity,
            height: 72,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 36,
                  height: 28,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Icon(icon, color: color, size: 24),
                      if (badge != null)
                        Positioned(
                          right: -2,
                          top: -2,
                          child: badge!,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// TV 上从深层页回到设备列表（侧栏「设备」语义）。
void tvGoDevicesList(BuildContext context) {
  context.go(RoutePaths.devices);
}
