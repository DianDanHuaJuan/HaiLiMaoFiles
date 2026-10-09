import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../app/ui/app_sheet.dart';
import '../../../../app/ui/app_sheet_body.dart';
import '../../../../app/ui/sheet_transition_gate.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/network/local_ipv4.dart';
import '../../../../core/pairing/pairing_payload.dart';
import '../../../common/widgets/section_header.dart';
import '../../../devices/presentation/pairing_scan_helper.dart';
import '../../../devices/presentation/peer_landing.dart';
import '../../../devices/presentation/widgets/pairing_sheet.dart';
import '../../../nas/presentation/cubits/nas_control_cubit.dart';
import '../cubits/overview_cubit.dart';

/// 概览 · 方案 A：身份头 + 胶囊操作 + 弱化指标 / 白底已连接列表。
class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => OverviewCubit(),
      child: const _OverviewView(),
    );
  }
}

class _OverviewView extends StatelessWidget {
  const _OverviewView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => context.read<OverviewCubit>().refresh(),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(14, 20, 14, 112),
            children: [
              const SectionHeader(
                title: '概览',
                trailing: _OverviewPairMenuButton(),
              ),
              const SizedBox(height: 16),
              const _LocalHeroCard(),
              const SizedBox(height: 14),
              const _ConnectedListCard(),
            ],
          ),
        ),
      ),
    );
  }
}

/// 概览标题右侧「+」：仿微信即时气泡（无动画、顶角、分隔项）。
class _OverviewPairMenuButton extends StatefulWidget {
  const _OverviewPairMenuButton();

  @override
  State<_OverviewPairMenuButton> createState() =>
      _OverviewPairMenuButtonState();
}

class _OverviewPairMenuButtonState extends State<_OverviewPairMenuButton> {
  final GlobalKey _anchorKey = GlobalKey();
  OverlayEntry? _entry;

  static const _menuWidth = 152.0;
  /// 贴近本机信息可点行的浅底，不用微信黑底。
  static const _menuColor = Color(0xFFFAF9F7);
  static const _dividerColor = Color(0xFFE7E3DA);
  static const _fgColor = Color(0xFF1A1918);
  static const _iconColor = Color(0xFF3D8A5A);
  static const _arrowH = 7.0;
  static const _arrowW = 14.0;

  @override
  void dispose() {
    _dismiss();
    super.dispose();
  }

  void _dismiss() {
    _entry?.remove();
    _entry = null;
  }

  void _toggle() {
    if (_entry != null) {
      _dismiss();
      return;
    }
    _show();
  }

  void _show() {
    final box = _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlayState = Overlay.maybeOf(context);
    if (box == null || !box.hasSize || overlayState == null) return;

    final origin = box.localToGlobal(Offset.zero);
    final btnSize = box.size;
    final screenW = MediaQuery.sizeOf(context).width;
    final btnCenterX = origin.dx + btnSize.width / 2;
    // 菜单右缘对齐加号右缘（仿微信）。
    var menuLeft = origin.dx + btnSize.width - _menuWidth;
    menuLeft = menuLeft.clamp(8.0, screenW - _menuWidth - 8);
    final menuTop = origin.dy + btnSize.height + 4;
    final arrowLeft = (btnCenterX - menuLeft - _arrowW / 2)
        .clamp(10.0, _menuWidth - _arrowW - 10);

    _entry = OverlayEntry(
      builder: (ctx) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _dismiss,
              ),
            ),
            Positioned(
              left: menuLeft,
              top: menuTop,
              child: Material(
                color: Colors.transparent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.only(left: arrowLeft),
                      child: CustomPaint(
                        size: const Size(_arrowW, _arrowH),
                        painter: const _MenuUpArrowPainter(color: _menuColor),
                      ),
                    ),
                    Container(
                      width: _menuWidth,
                      decoration: BoxDecoration(
                        color: _menuColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _dividerColor),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _menuItem(
                            // 与项目根目录 扫码02.svg 同构：四角框 + 中间扫描线
                            icon: Icons.qr_code_scanner,
                            label: '扫码连接',
                            onTap: () {
                              _dismiss();
                              unawaited(pairByScanningQr(context));
                            },
                          ),
                          const Divider(
                            height: 1,
                            thickness: 1,
                            color: _dividerColor,
                          ),
                          _menuItem(
                            icon: Icons.qr_code_2_outlined,
                            label: '连接码',
                            onTap: () {
                              _dismiss();
                              unawaited(
                                showPairingSheet(
                                  context,
                                  preferredMode: PairingSheetMode.qrShow,
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
    overlayState.insert(_entry!);
  }

  Widget _menuItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 48,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Icon(icon, size: 20, color: _iconColor),
              const SizedBox(width: 12),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  color: _fgColor,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 视觉 22×22，点击区约 36×36，略大于图标本身。
    return GestureDetector(
      onTap: _toggle,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: Container(
            key: _anchorKey,
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: const Color(0xFF1A1918),
                width: 1.25,
              ),
            ),
            child: const Icon(
              Icons.add,
              size: 14,
              color: Color(0xFF1A1918),
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuUpArrowPainter extends CustomPainter {
  const _MenuUpArrowPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width / 2, 0)
      ..lineTo(0, size.height)
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _MenuUpArrowPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 白底信息卡（与奶油脚手架形成对比）。
BoxDecoration get _surfaceCard => BoxDecoration(
  color: Colors.white,
  borderRadius: BorderRadius.circular(18),
  boxShadow: [
    BoxShadow(
      color: Colors.black.withValues(alpha: 0.06),
      blurRadius: 16,
      offset: const Offset(0, 6),
    ),
  ],
);

/// 本机信息栏：展示名/品牌/型号；可点 NAS 与局域网 IP。
class _LocalHeroCard extends StatefulWidget {
  const _LocalHeroCard();

  @override
  State<_LocalHeroCard> createState() => _LocalHeroCardState();
}

class _LocalHeroCardState extends State<_LocalHeroCard> {
  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OverviewCubit, OverviewState>(
      builder: (context, overview) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          decoration: _surfaceCard,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '本机信息',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1A1918),
                ),
              ),
              const SizedBox(height: 22),
              FutureBuilder<DeviceIdentity>(
                future: overview.identityFuture,
                builder: (context, snapshot) {
                  final identity = snapshot.data;
                  return Column(
                    children: [
                      _InfoDisplayRow(
                        icon: Icons.badge_outlined,
                        label: '本机名',
                        value: identity?.deviceName.trim().isNotEmpty == true
                            ? identity!.deviceName.trim()
                            : '—',
                        valueColor: const Color(0xFF3D8A5A),
                      ),
                      const SizedBox(height: 16),
                      _InfoDisplayRow(
                        icon: Icons.business_outlined,
                        label: '品牌',
                        value: identity?.brand.trim().isNotEmpty == true
                            ? identity!.brand.trim()
                            : '—',
                      ),
                      const SizedBox(height: 16),
                      _InfoDisplayRow(
                        icon: Icons.phone_android_outlined,
                        label: '型号',
                        value: identity?.model.trim().isNotEmpty == true
                            ? identity!.model.trim()
                            : '—',
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              ValueListenableBuilder<String>(
                valueListenable: serviceLocator.hostAddressListenable,
                builder: (context, address, _) {
                  return _ActionChip(
                    icon: Icons.wifi_outlined,
                    label: address.isNotEmpty && address != '0.0.0.0'
                        ? address
                        : '局域网 IP',
                    onTap: () => _showLocalAddressPicker(context),
                    onLongPress: () {
                      if (address.isNotEmpty && address != '0.0.0.0') {
                        Clipboard.setData(ClipboardData(text: address));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制 IP')),
                        );
                      }
                    },
                  );
                },
              ),
              const SizedBox(height: 16),
              const _NasServiceChip(),
              const SizedBox(height: 18),
              const Divider(height: 1, color: Color(0xFFE7E3DA)),
              const SizedBox(height: 18),
              ListenableBuilder(
                listenable: serviceLocator.localBasics,
                builder: (context, _) {
                  final stats = serviceLocator.localBasics.stats;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _CompactMetric(
                            title: '内存',
                            progress: stats.memUsedRatio,
                            percentLabel: stats.memTotalBytes > 0
                                ? '${(stats.memUsedRatio * 100).round()}%'
                                : '—',
                            sizeLabel: stats.memTotalBytes > 0
                                ? '${_formatBytes(stats.memUsedBytes)}/${_formatBytes(stats.memTotalBytes)}'
                                : '—/—',
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _CompactMetric(
                            title: '存储',
                            progress: stats.storageUsedRatio,
                            percentLabel: stats.storageTotalBytes > 0
                                ? '${(stats.storageUsedRatio * 100).round()}%'
                                : '—',
                            sizeLabel: stats.storageTotalBytes > 0
                                ? '${_formatBytes(stats.storageUsedBytes)}/${_formatBytes(stats.storageTotalBytes)}'
                                : '—/—',
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showLocalAddressPicker(BuildContext context) {
    return AppSheet.show<void>(
      context: context,
      heightFactor: 0.52,
      builder: (_) => const _LocalAddressSheetBody(),
    );
  }
}

/// 本机信息栏只读行：无灰底；左图标+标签，值靠右。
class _InfoDisplayRow extends StatelessWidget {
  const _InfoDisplayRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor = const Color(0xFF1A1918),
  });

  final IconData icon;
  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF3D8A5A)),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              color: Color(0xFF8B867C),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// NAS 胶囊：状态局限本组件，不触发身份/环区重建。
class _NasServiceChip extends StatelessWidget {
  const _NasServiceChip();

  /// 开启时在底栏之上申请权限，不关闭 NAS 弹窗。
  ///
  /// 依据：运行时权限（相册/视频）是 Activity 级系统对话框，叠在 Flutter 路由之上；
  /// `manageExternalStorage` 会跳转系统设置页，返回后 ModalBottomSheet 仍在栈上。
  /// 先前为避让而主动 pop 底栏是多余的。应用内确认框用 rootNavigator 盖在底栏上。
  Future<void> _setEnabled(
    BuildContext context,
    NasControlCubit cubit,
    bool value,
  ) async {
    if (!value) {
      await cubit.setEnabled(false);
      return;
    }

    final perm =
        await serviceLocator.permissionService().requestAllStorageForNas();
    if (!context.mounted) return;
    if (!perm.manageExternalOk) {
      final goSettings = await AppDialog.confirm(
        context,
        title: '需要全部文件访问权限',
        message:
            '为完整共享本机文件，请在系统设置中允许「所有文件访问 / 文件与媒体」。'
            '也可稍后在设置中授权。',
        okLabel: '去设置',
        cancelLabel: '仍然开启',
      );
      if (goSettings) {
        await serviceLocator.permissionService().openAppSettings();
        if (!context.mounted) return;
      }
    } else if (!perm.mediaOk) {
      await AppDialog.alert(
        context,
        title: '媒体权限未授予',
        message: '未获得相册/视频权限，对端可能看不到媒体文件。可在系统设置中开启后重试。',
      );
      if (!context.mounted) return;
    }

    if (cubit.state.needsFirstConfirm) {
      await cubit.ackFirstConfirm();
    }
    await cubit.setEnabled(true);
  }

  Future<void> _showNasDetailSheet(BuildContext context) {
    final cubit = serviceLocator.nasControlCubit();
    return AppSheet.show<void>(
      context: context,
      heightFactor: 0.42,
      builder: (sheetContext) {
        return BlocProvider.value(
          value: cubit,
          child: BlocBuilder<NasControlCubit, NasControlState>(
            builder: (context, state) {
              return AppSheetBody(
                title: 'NAS 服务',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Material(
                      color: const Color(0xFFF5F4F1),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.dns_outlined,
                              size: 22,
                              color: Color(0xFF3D8A5A),
                            ),
                            const SizedBox(width: 12),
                            const Expanded(
                              child: Text(
                                'NAS服务',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1A1918),
                                ),
                              ),
                            ),
                            Text(
                              state.enabled ? '开启' : '关闭',
                              style: const TextStyle(
                                fontSize: 14,
                                color: Color(0xFF8B867C),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Switch.adaptive(
                              value: state.enabled,
                              onChanged: (value) =>
                                  _setEnabled(context, cubit, value),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const _NasPasswordRow(),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider.value(
      value: serviceLocator.nasControlCubit(),
      child: BlocBuilder<NasControlCubit, NasControlState>(
        builder: (context, state) {
          return _ActionChip(
            icon: Icons.dns_outlined,
            label: state.enabled ? 'NAS 服务 · 开' : 'NAS 服务 · 关',
            onTap: () => _showNasDetailSheet(context),
          );
        },
      ),
    );
  }
}

class _NasPasswordRow extends StatefulWidget {
  const _NasPasswordRow();

  @override
  State<_NasPasswordRow> createState() => _NasPasswordRowState();
}

class _NasPasswordRowState extends State<_NasPasswordRow> {
  String _password = '····';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final host = await serviceLocator.pairingHostService();
    final pwd = await host.pairingPassword();
    if (mounted) setState(() => _password = pwd);
  }

  Future<void> _regenerate() async {
    final ok = await AppDialog.confirm(
      context,
      title: '重新生成配对密码？',
      message: '旧密码立即失效，需用新密码完成未完成的配对。',
      okLabel: '重新生成',
    );
    if (!ok) return;
    final host = await serviceLocator.pairingHostService();
    final pwd = await host.regeneratePairingPassword();
    if (mounted) setState(() => _password = pwd);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF5F4F1),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            const Icon(Icons.key_outlined, size: 22, color: Color(0xFF3D8A5A)),
            const SizedBox(width: 12),
            const Text('配对密码', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _password,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  letterSpacing: 1.2,
                ),
              ),
            ),
            IconButton(
              tooltip: '刷新',
              onPressed: _regenerate,
              icon: const Icon(Icons.refresh, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

/// 连接胶囊：先出轻壳滑入；进场动画结束后再刷 IP / 启宿主 / 绘 QR，
/// 避免重活与滑动抢帧（看起来像「瞬间弹出」）。
class _OverviewPairingSheetBody extends StatefulWidget {
  const _OverviewPairingSheetBody({required this.password});

  final String password;

  @override
  State<_OverviewPairingSheetBody> createState() =>
      _OverviewPairingSheetBodyState();
}

class _OverviewPairingSheetBodyState extends State<_OverviewPairingSheetBody> {
  Future<PairingPayload>? _payloadFuture;
  Animation<double>? _routeAnimation;
  bool _prepareStarted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animation = ModalRoute.of(context)?.animation;
    if (identical(animation, _routeAnimation)) return;

    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _routeAnimation = animation;

    if (animation == null ||
        animation.status == AnimationStatus.completed ||
        animation.value >= 1.0) {
      _startPrepare();
      return;
    }
    animation.addStatusListener(_onRouteStatus);
  }

  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      _startPrepare();
    }
  }

  void _startPrepare() {
    if (_prepareStarted) return;
    _prepareStarted = true;
    setState(() {
      _payloadFuture = _preparePayload();
    });
  }

  Future<PairingPayload> _preparePayload() async {
    await serviceLocator.localBasics.refresh(stats: false, address: true);
    await serviceLocator.ensureHostRunning();
    final host = await serviceLocator.pairingHostService();
    return host.buildQrPayload();
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final future = _payloadFuture;
    if (future == null) {
      // 进场中：只绘标题 + 密码条 + 轻量占位，保证滑动帧充足
      return AppSheetBody(
        title: '配对本机',
        subtitle: '对方可扫码，或在设备页输入下方密码',
        loading: true,
        footer: _buildPasswordRow(context),
        child: const SizedBox.shrink(),
      );
    }

    return FutureBuilder<PairingPayload>(
      future: future,
      builder: (context, snapshot) {
        final payload = snapshot.data;
        final ready = snapshot.connectionState == ConnectionState.done &&
            payload != null &&
            !snapshot.hasError;
        return AppSheetBody(
          title: '配对本机',
          subtitle: '对方可扫码，或在设备页输入下方密码',
          loading: !ready && !snapshot.hasError,
          errorText: snapshot.hasError
              ? '二维码生成失败：${snapshot.error ?? '未知错误'}'
              : null,
          onRetry: () => setState(() {
            _payloadFuture = _preparePayload();
          }),
          footer: _buildPasswordRow(context),
          child: ready
              ? SheetTransitionGate(
                  placeholder: const Center(child: CircularProgressIndicator()),
                  builder: (context) => RepaintBoundary(
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F4F1),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: QrImageView(
                            data: payload.encode(),
                            size: 168,
                            backgroundColor: const Color(0xFFF5F4F1),
                            errorCorrectionLevel: QrErrorCorrectLevel.M,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '${payload.host}:${payload.port}',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: const Color(0xFF8B867C),
                              ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        );
      },
    );
  }

  /// 密码复制条：常驻 footer（首帧即绘，不随 QR 加载态变化）。
  Widget _buildPasswordRow(BuildContext context) {
    return Material(
      color: const Color(0xFFF5F4F1),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          if (widget.password.isEmpty) return;
          Clipboard.setData(ClipboardData(text: widget.password));
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('已复制配对密码')));
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              const Icon(
                Icons.lock_outline,
                size: 20,
                color: Color(0xFF8B867C),
              ),
              const SizedBox(width: 10),
              Text(
                '配对密码',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: const Color(0xFF8B867C)),
              ),
              const Spacer(),
              Text(
                widget.password.isEmpty ? '…' : widget.password,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                  color: Color(0xFF1A1918),
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.copy, size: 16, color: Color(0xFF8B867C)),
            ],
          ),
        ),
      ),
    );
  }
}

/// IP 胶囊：先出壳，列表在 sheet 内加载；重检不关 sheet。
class _LocalAddressSheetBody extends StatefulWidget {
  const _LocalAddressSheetBody();

  @override
  State<_LocalAddressSheetBody> createState() => _LocalAddressSheetBodyState();
}

class _LocalAddressSheetBodyState extends State<_LocalAddressSheetBody> {
  List<LocalIpv4Candidate>? _candidates;
  bool _loading = true;
  Object? _error;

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
      await serviceLocator.localBasics.refresh(stats: false, address: true);
      final list = await serviceLocator.listLocalIpv4();
      if (!mounted) return;
      setState(() {
        _candidates = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = serviceLocator.hostAddress;
    final candidates = _candidates;
    return AppSheetBody(
      title: '本机IP地址',
      subtitle: '多网卡设备可能会有多个本机IP，请选择合适的地址。',
      loading: _loading,
      errorText: _error != null ? '检测失败：$_error' : null,
      onRetry: () => unawaited(_reload()),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('重新检测网卡'),
            onTap: _loading ? null : () => unawaited(_reload()),
          ),
        ],
      ),
      child: candidates == null || candidates.isEmpty
          ? const Center(child: Text('未发现可用 IPv4'))
          // 主体区高度恒定（固定高度档）——列表直接占满并内部滚动
          : ListView(
              children: [
                for (final c in candidates)
                  ListTile(
                    leading: Icon(
                      c.address == selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                    ),
                    title: Text(c.address),
                    subtitle: Text(c.interfaceName),
                    selected: c.address == selected,
                    onTap: () async {
                      await serviceLocator.selectLocalAddress(c.address);
                      if (context.mounted) Navigator.of(context).pop();
                    },
                  ),
              ],
            ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFFAF9F7),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: const Color(0xFF3D8A5A)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1A1918),
                  ),
                ),
              ),
              const Icon(Icons.expand_more, size: 18, color: Color(0xFF8B867C)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 指标：标题在上、环心百分比、下方具体容量如 3.4GB/11GB。
class _CompactMetric extends StatelessWidget {
  const _CompactMetric({
    required this.title,
    required this.progress,
    required this.percentLabel,
    required this.sizeLabel,
  });

  final String title;
  final double progress;
  final String percentLabel;
  final String sizeLabel;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF8B867C),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: 64,
          height: 64,
          child: CustomPaint(
            painter: _RingPainter(
              progress: progress.clamp(0.0, 1.0),
              color: const Color(0xFF3D8A5A),
              track: const Color(0xFFE8F3EB),
            ),
            child: Center(
              child: Text(
                percentLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3D8A5A),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          sizeLabel,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1A1918),
          ),
        ),
      ],
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.color,
    required this.track,
  });

  final double progress;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 3.5;
    const stroke = 5.0;

    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = track
        ..strokeWidth = stroke
        ..style = PaintingStyle.stroke,
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -3.141592653589793 / 2,
      2 * 3.141592653589793 * progress,
      false,
      Paint()
        ..color = color
        ..strokeWidth = stroke
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)}KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    final mb = bytes / (1024 * 1024);
    return mb >= 100
        ? '${mb.toStringAsFixed(0)}MB'
        : '${mb.toStringAsFixed(1)}MB';
  }
  final gb = bytes / (1024 * 1024 * 1024);
  return gb >= 100
      ? '${gb.toStringAsFixed(0)}GB'
      : '${gb.toStringAsFixed(1)}GB';
}

/// 下框：白底列表；仅概览可见时订阅，标题+列表同一套快照。
class _ConnectedListCard extends StatefulWidget {
  const _ConnectedListCard();

  @override
  State<_ConnectedListCard> createState() => _ConnectedListCardState();
}

class _ConnectedListCardState extends State<_ConnectedListCard> {
  List<Peer> _peers = const [];
  List<OnlinePeer> _online = const [];
  StreamSubscription<List<OnlinePeer>>? _onlineSub;
  bool _listening = false;

  @override
  void initState() {
    super.initState();
    serviceLocator.overviewVisible.addListener(_onVisibility);
    _onVisibility();
  }

  @override
  void dispose() {
    serviceLocator.overviewVisible.removeListener(_onVisibility);
    _stopListening();
    super.dispose();
  }

  void _onVisibility() {
    final visible = serviceLocator.overviewVisible.value;
    if (visible) {
      _startListening();
    } else {
      _stopListening();
    }
  }

  void _startListening() {
    if (_listening) return;
    _listening = true;
    _peers = List.unmodifiable(serviceLocator.pairedPeers.value);
    _online = List.unmodifiable(
      serviceLocator.peerRegistry().onlinePaired,
    );
    serviceLocator.pairedPeers.addListener(_onPeers);
    _onlineSub = serviceLocator
        .peerRegistry()
        .onlinePairedStream
        .listen(_onOnline);
    if (mounted) setState(() {});
  }

  void _stopListening() {
    if (!_listening) return;
    _listening = false;
    serviceLocator.pairedPeers.removeListener(_onPeers);
    unawaited(_onlineSub?.cancel() ?? Future.value());
    _onlineSub = null;
  }

  void _onPeers() {
    if (!mounted || !_listening) return;
    setState(() {
      _peers = List.unmodifiable(serviceLocator.pairedPeers.value);
    });
  }

  void _onOnline(List<OnlinePeer> online) {
    if (!mounted || !_listening) return;
    setState(() {
      _online = List.unmodifiable(online);
    });
  }

  @override
  Widget build(BuildContext context) {
    final peers = _peers;
    final online = _online;
    final onlineByFp = {for (final o in online) o.fingerprint: o};
    final onlineCount = peers
        .where((p) => onlineByFp.containsKey(p.fingerprint))
        .length;

    return Container(
      decoration: _surfaceCard,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
            child: Row(
              children: [
                Text(
                  '已连接设备',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const Spacer(),
                if (peers.isNotEmpty)
                  Text(
                    '在线 $onlineCount',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                          color: const Color(0xFF3D8A5A),
                          fontWeight: FontWeight.w600,
                        ),
                  ),
              ],
            ),
          ),
          if (peers.isEmpty)
            InkWell(
              onTap: () => context.go(RoutePaths.devices),
              child: const Padding(
                padding: EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Text(
                  '暂无',
                  style: TextStyle(fontSize: 13, color: Color(0xFF8B867C)),
                ),
              ),
            )
          else
            for (var i = 0; i < peers.length; i++) ...[
              if (i > 0)
                const Divider(
                  height: 1,
                  indent: 56,
                  color: Color(0xFFE7E3DA),
                ),
              _PeerListTile(
                peer: peers[i],
                online: onlineByFp[peers[i].fingerprint],
              ),
            ],
        ],
      ),
    );
  }
}

class _PeerListTile extends StatelessWidget {
  const _PeerListTile({required this.peer, this.online});

  final Peer peer;
  final OnlinePeer? online;

  @override
  Widget build(BuildContext context) {
    final isOnline = online != null;
    final address = online?.address ?? peer.lastSeenAddress ?? '地址未知';

    return InkWell(
      onTap: () {
        if (!isOnline) {
          unawaited(
            AppDialog.alert(
              context,
              title: '设备不在线',
              message: '对端设备当前不在线，无法进入。请确认对方 APP 在前台且已连上同一 Wi‑Fi。',
            ),
          );
          return;
        }
        unawaited(openPairedPeer(context, peer.fingerprint));
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOnline
                    ? const Color(0xFF3D8A5A)
                    : const Color(0xFFD0CDC6),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    peer.name,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isOnline
                          ? const Color(0xFF1A1918)
                          : const Color(0xFF9E9E9E),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (peer.model.isNotEmpty) peer.model,
                      address,
                      if (!isOnline) '离线',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isOnline
                          ? const Color(0xFF8B867C)
                          : const Color(0xFFB0ADA6),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: isOnline
                  ? const Color(0xFF8B867C)
                  : const Color(0xFFD0CDC6),
            ),
          ],
        ),
      ),
    );
  }
}
