import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../core/discovery/peer_registry.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/identity/peer.dart';
import '../../../../core/network/peer_address.dart';
import '../../../../core/tv/tv_column_region.dart';
import '../../../../core/tv/tv_shell_nav.dart';
import '../../../../core/tv/tv_ui.dart';
import '../../../common/widgets/section_header.dart';
import '../../../nas/presentation/cubits/nas_control_cubit.dart';
import '../peer_landing.dart';
import 'device_pair_page.dart';

/// 设备页：统一列表（本机置顶 + 已配对/新发现），底栏「搜索设备」。
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  Future<DeviceIdentity> _identity =
      serviceLocator.deviceIdentityService.identity;

  List<Peer> _paired = const [];
  List<OnlinePeer> _nearby = const [];
  List<OnlinePeer> _onlinePaired = const [];
  StreamSubscription<List<OnlinePeer>>? _nearbySub;
  StreamSubscription<List<OnlinePeer>>? _onlineSub;
  bool _listening = false;
  bool _searching = false;

  /// TV 分栏：选中本机或对端指纹；null 显示右栏空态。
  String? _tvSelectedId;
  static const _tvSelfId = '__self__';

  @override
  void initState() {
    super.initState();
    serviceLocator.devicesVisible.addListener(_onVisibility);
    _onVisibility();
  }

  @override
  void dispose() {
    serviceLocator.devicesVisible.removeListener(_onVisibility);
    _stopListening();
    super.dispose();
  }

  void _onVisibility() {
    if (serviceLocator.devicesVisible.value) {
      _startListening();
      // 从设置改名/换 emoji 返回时刷新本机卡。
      if (mounted) {
        setState(() {
          _identity = serviceLocator.deviceIdentityService.identity;
        });
      }
    } else {
      _stopListening();
      if (_searching && mounted) setState(() => _searching = false);
    }
  }

  void _startListening() {
    if (_listening) return;
    _listening = true;
    _paired = List.unmodifiable(serviceLocator.pairedPeers.value);
    _nearby = List.unmodifiable(serviceLocator.peerRegistry().nearby);
    _onlinePaired =
        List.unmodifiable(serviceLocator.peerRegistry().onlinePaired);
    serviceLocator.pairedPeers.addListener(_onPaired);
    _nearbySub =
        serviceLocator.peerRegistry().nearbyStream.listen(_onNearby);
    _onlineSub = serviceLocator
        .peerRegistry()
        .onlinePairedStream
        .listen(_onOnlinePaired);
    // 收包管道 + 过期报价清理；列表红点统一走 ChatUnreadStore。
    unawaited(_ensureOfferInbox());
    unawaited(
      serviceLocator.localBasics.refresh(stats: false, address: true),
    );
    // NAS FGS 占用发现时向后台要一帧在线快照。
    unawaited(serviceLocator.announceNowRouted());
    if (mounted) setState(() {});
  }

  Future<void> _ensureOfferInbox() async {
    try {
      await serviceLocator.ensureTransferStack();
      final offers = await serviceLocator.offerAcceptService();
      await offers.expireOffers();
    } catch (_) {}
  }

  void _stopListening() {
    if (!_listening) return;
    _listening = false;
    serviceLocator.pairedPeers.removeListener(_onPaired);
    unawaited(_nearbySub?.cancel() ?? Future.value());
    unawaited(_onlineSub?.cancel() ?? Future.value());
    _nearbySub = null;
    _onlineSub = null;
  }

  void _onPaired() {
    if (!mounted || !_listening) return;
    setState(() {
      _paired = List.unmodifiable(serviceLocator.pairedPeers.value);
    });
  }

  void _onNearby(List<OnlinePeer> list) {
    if (!mounted || !_listening) return;
    setState(() => _nearby = List.unmodifiable(list));
  }

  void _onOnlinePaired(List<OnlinePeer> list) {
    if (!mounted || !_listening) return;
    setState(() => _onlinePaired = List.unmodifiable(list));
  }

  Future<void> _refreshDevices() async {
    setState(() => _searching = true);
    try {
      await serviceLocator.forceDiscoveryColdStart(reason: 'devices_pull');
      await serviceLocator.probeOfflinePairedPeers();
      await serviceLocator.localBasics.refresh(stats: false, address: true);
      await Future<void>.delayed(const Duration(milliseconds: 800));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final onlineByFp = {
      for (final o in _onlinePaired) o.fingerprint: o,
    };
    // 设备列表只展示在线项（已配对且在线 + 新发现）；离线已配对不出现在此。
    final others = <_DeviceRowData>[
      for (final peer in _paired)
        if (onlineByFp[peer.fingerprint] != null)
          _DeviceRowData.paired(
            peer: peer,
            online: onlineByFp[peer.fingerprint]!,
          ),
      for (final n in _nearby) _DeviceRowData.discovered(n),
    ];

    final tv = TvUi.isTv;

    // 选中项已离线/消失时回到空态（对齐 Windows effectiveChatId 清理）。
    final selectedStillValid = _tvSelectedId == null ||
        _tvSelectedId == _tvSelfId ||
        others.any((r) => r.peer?.fingerprint == _tvSelectedId);
    final effectiveSelectedId = selectedStillValid ? _tvSelectedId : null;
    if (tv &&
        !selectedStillValid &&
        _tvSelectedId != null &&
        mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tvSelectedId != null) {
          setState(() => _tvSelectedId = null);
        }
      });
    }

    final listPane = RefreshIndicator(
      color: const Color(0xFF3D8A5A),
      onRefresh: _refreshDevices,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, tv ? 14 : 20, 16, tv ? 28 : 112),
        children: [
          SectionHeader(
            title: '设备',
            trailing: tv
                ? DpadFocusable(
                    onSelect: () => unawaited(_refreshDevices()),
                    child: IconButton(
                      tooltip: '刷新',
                      onPressed: () => unawaited(_refreshDevices()),
                      icon: const Icon(Icons.refresh, size: 22),
                    ),
                  )
                : const SizedBox(width: 36, height: 36),
          ),
          SizedBox(height: tv ? 18 : 18),
          BlocBuilder<NasControlCubit, NasControlState>(
            bloc: serviceLocator.nasControlCubit(),
            builder: (context, nasState) {
              return ValueListenableBuilder<String>(
                valueListenable: serviceLocator.hostAddressListenable,
                builder: (context, hostIp, _) {
                  return FutureBuilder<DeviceIdentity>(
                    future: _identity,
                    builder: (context, snapshot) {
                      final name = snapshot.data?.deviceName ?? '本机';
                      final ip = _displayIp(hostIp);
                      return _DeviceCard(
                        emoji: snapshot.data?.emoji ?? '',
                        title: name,
                        tags: const [
                          _DeviceTagLabel(
                            text: '本机',
                            color: _tagSelfBlue,
                          ),
                        ],
                        subtitle: _ipLine(
                          ip: ip,
                          nasOn: nasState.enabled,
                        ),
                        selected: tv && effectiveSelectedId == _tvSelfId,
                        onTap: () {
                          if (tv) {
                            setState(() => _tvSelectedId = _tvSelfId);
                            return;
                          }
                          context.go(RoutePaths.devicesSelfFiles);
                        },
                        trailing: const Icon(
                          Icons.chevron_right,
                          size: 22,
                          color: Color(0xFFB0ADA6),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
          for (final row in others) ...[
            SizedBox(height: tv ? 12 : 12),
            _RemoteDeviceCard(
              data: row,
              selected: tv &&
                  row.peer != null &&
                  effectiveSelectedId == row.peer!.fingerprint,
              onTvSelect: tv
                  ? () => setState(
                        () => _tvSelectedId = row.peer?.fingerprint,
                      )
                  : null,
            ),
          ],
        ],
      ),
    );

    if (!tv) {
      return Scaffold(
        body: SafeArea(child: listPane),
      );
    }

    // 对齐 Windows：左列表 flex5 + 右详情 flex7；每列独立 DpadRegion。
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 5,
              child: TvColumnRegion(
                memoryKey: 'tv_devices_list',
                // 第二栏左缘：Navigator scope 内找不到侧栏，显式切回。
                leftEdge: DpadEdgeBehavior.stop,
                onEdge: (dir) {
                  if (dir == TraversalDirection.left) {
                    TvShellNavBridge.requestSideNavFocus();
                  }
                },
                child: listPane,
              ),
            ),
            const VerticalDivider(width: 1, color: Color(0xFFE7E3DA)),
            Expanded(
              flex: 7,
              child: TvColumnRegion(
                memoryKey: 'tv_devices_detail',
                child: _TvDeviceDetailPane(
                  selectedId: effectiveSelectedId,
                  selfId: _tvSelfId,
                  others: others,
                  identityFuture: _identity,
                  onOpenSelfFiles: () =>
                      context.go(RoutePaths.devicesSelfFiles),
                  onOpenPeer: (fp) => unawaited(openPairedPeer(context, fp)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvDeviceDetailPane extends StatelessWidget {
  const _TvDeviceDetailPane({
    required this.selectedId,
    required this.selfId,
    required this.others,
    required this.identityFuture,
    required this.onOpenSelfFiles,
    required this.onOpenPeer,
  });

  final String? selectedId;
  final String selfId;
  final List<_DeviceRowData> others;
  final Future<DeviceIdentity> identityFuture;
  final VoidCallback onOpenSelfFiles;
  final ValueChanged<String> onOpenPeer;

  @override
  Widget build(BuildContext context) {
    if (selectedId == null) {
      return const ColoredBox(
        color: Color(0xFFF7F6F3),
        child: Center(
          child: TvFocusAnchor(
            entry: true,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Text(
                '选择左侧设备',
                style: TextStyle(fontSize: 13, color: Color(0xFF8B867C)),
              ),
            ),
          ),
        ),
      );
    }

    if (selectedId == selfId) {
      return FutureBuilder<DeviceIdentity>(
        future: identityFuture,
        builder: (context, snapshot) {
          final name = snapshot.data?.deviceName ?? '本机';
          final face = (snapshot.data?.emoji.trim().isNotEmpty ?? false)
              ? snapshot.data!.emoji.trim()
              : '🙂';
          return _TvDeviceDetailBody(
            title: name,
            emoji: face,
            subtitle: '本机文件',
            actionLabel: '浏览本机文件',
            onAction: onOpenSelfFiles,
          );
        },
      );
    }

    _DeviceRowData? row;
    for (final r in others) {
      if (r.peer?.fingerprint == selectedId) {
        row = r;
        break;
      }
    }
    if (row == null) {
      return const ColoredBox(
        color: Color(0xFFF7F6F3),
        child: Center(
          child: TvFocusAnchor(
            entry: true,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              child: Text(
                '选择左侧设备',
                style: TextStyle(fontSize: 13, color: Color(0xFF8B867C)),
              ),
            ),
          ),
        ),
      );
    }

    final canFiles = row.kind == _DeviceKind.paired && row.nasOn;
    return _TvDeviceDetailBody(
      title: row.title,
      emoji: row.emoji.isEmpty ? '🙂' : row.emoji,
      subtitle: row.subtitle,
      actionLabel: canFiles ? '打开共享文件' : '对端未开 NAS',
      onAction: canFiles
          ? () => onOpenPeer(row!.peer!.fingerprint)
          : null,
      hint: canFiles
          ? null
          : '电视端不支持聊天。请对端开启 NAS 文件服务后再打开。',
    );
  }
}

class _TvDeviceDetailBody extends StatelessWidget {
  const _TvDeviceDetailBody({
    required this.title,
    required this.emoji,
    required this.subtitle,
    required this.actionLabel,
    this.onAction,
    this.hint,
  });

  final String title;
  final String emoji;
  final String subtitle;
  final String actionLabel;
  final VoidCallback? onAction;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return ColoredBox(
      color: const Color(0xFFF7F6F3),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 32, 32, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1A1918),
              ),
            ),
            const SizedBox(height: 36),
            Center(
              child: Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF3EC),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(emoji, style: const TextStyle(fontSize: 30)),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: Color(0xFF5C5A55),
              ),
            ),
            const Spacer(),
            if (hint != null) ...[
              Text(
                hint!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: Color(0xFF8B867C),
                ),
              ),
              const SizedBox(height: 24),
            ],
            if (onAction != null)
              DpadFocusable(
                entry: true,
                onSelect: onAction,
                child: FilledButton(
                  onPressed: onAction,
                  style: FilledButton.styleFrom(
                    backgroundColor: primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(44),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    actionLabel,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              )
            else
              TvFocusAnchor(
                entry: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    actionLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF8B867C),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

const Color _cardBg = Color(0xFFF0F9F0);
const Color _cardBorder = Color(0xFFD0E8D4);
const Color _tagSelfBlue = Color(0xFF3B82F6);
const Color _tagTrustedGreen = Color(0xFF2F6B45);
const Color _tagDiscoveredGreen = Color(0xFF5FA87A);
const Color _subtitleGray = Color(0xFF5C5A55);
const Color _nasHintGreen = Color(0xFF7DB892);
const Color _unreadDotRed = Color(0xFFE53935);

String _displayIp(String? raw) {
  final s = raw?.trim() ?? '';
  if (s.isEmpty || s == '0.0.0.0' || s == '::') return '';
  final parsed = PeerAddress.tryParse(s);
  if (parsed != null) return parsed.host;
  // 已是裸 IP（无端口）
  if (!s.contains(':') || s.startsWith('[')) {
    return PeerAddress.preferIpv4(s) ?? s;
  }
  return parsed?.host ?? '';
}

/// 副标题：仅 IP（+ 可选 NAS 标注），不含品牌。
String _ipLine({required String ip, bool nasOn = false}) {
  final base = ip.isNotEmpty ? ip : '地址未知';
  if (!nasOn) return base;
  return '$base · NAS服务';
}

TextSpan _subtitleSpans(String subtitle, {bool compact = false}) {
  const nasSuffix = 'NAS服务';
  final size = compact ? 12.0 : 13.0;
  final baseStyle = TextStyle(
    fontSize: size,
    height: 1.25,
    color: _subtitleGray,
  );
  final nasStyle = TextStyle(
    fontSize: size,
    height: 1.25,
    fontWeight: FontWeight.w600,
    color: _nasHintGreen,
  );
  final idx = subtitle.lastIndexOf(nasSuffix);
  if (idx < 0) {
    return TextSpan(text: subtitle, style: baseStyle);
  }
  return TextSpan(
    children: [
      TextSpan(text: subtitle.substring(0, idx), style: baseStyle),
      TextSpan(text: nasSuffix, style: nasStyle),
    ],
  );
}

class _DeviceRowData {
  const _DeviceRowData._({
    required this.title,
    required this.ip,
    required this.kind,
    required this.nasOn,
    this.peer,
    this.discovered,
    this.online,
  });

  factory _DeviceRowData.paired({
    required Peer peer,
    required OnlinePeer online,
  }) {
    return _DeviceRowData._(
      title: peer.name,
      ip: _displayIp(online.address),
      kind: _DeviceKind.paired,
      nasOn: online.nasService,
      peer: peer,
      online: online,
    );
  }

  factory _DeviceRowData.discovered(OnlinePeer device) {
    return _DeviceRowData._(
      title: device.name,
      ip: _displayIp(device.address),
      kind: _DeviceKind.discovered,
      nasOn: device.nasService,
      discovered: device,
      online: device,
    );
  }

  final String title;
  final String ip;
  final _DeviceKind kind;
  final bool nasOn;
  final Peer? peer;
  final OnlinePeer? discovered;
  final OnlinePeer? online;

  String get subtitle => _ipLine(ip: ip, nasOn: nasOn);

  /// 优先 peers 表，其次 announce 在线视图。
  String get emoji {
    final stored = peer?.emoji.trim() ?? '';
    if (stored.isNotEmpty) return stored;
    return online?.emoji.trim() ?? '';
  }

  /// 已信任（已配对在线）/ 新发现（未配对在线）。
  List<_DeviceTagLabel> get tags {
    if (kind == _DeviceKind.paired) {
      return const [
        _DeviceTagLabel(text: '已信任', color: _tagTrustedGreen),
      ];
    }
    return const [
      _DeviceTagLabel(text: '新发现', color: _tagDiscoveredGreen),
    ];
  }
}

enum _DeviceKind { paired, discovered }

class _RemoteDeviceCard extends StatelessWidget {
  const _RemoteDeviceCard({
    required this.data,
    this.selected = false,
    this.onTvSelect,
  });

  final _DeviceRowData data;
  final bool selected;
  final VoidCallback? onTvSelect;

  @override
  Widget build(BuildContext context) {
    final fp = data.peer?.fingerprint;
    final unread = serviceLocator.chatUnreadStore();
    return ListenableBuilder(
      listenable: unread,
      builder: (context, _) {
        // 文字 / 图片等入站统一：仅 ChatUnreadStore 红点，不显示数目。
        final showTip = fp != null &&
            data.kind == _DeviceKind.paired &&
            unread.hasUnread(fp);
        return _DeviceCard(
          emoji: data.emoji,
          title: data.title,
          tags: data.tags,
          subtitle: data.subtitle,
          selected: selected,
          onTap: () => _onTap(context),
          onLongPress: data.kind == _DeviceKind.paired
              ? () => unawaited(_confirmRevoke(context))
              : null,
          trailing: data.kind == _DeviceKind.discovered
              ? const Icon(Icons.link, size: 20, color: Color(0xFF3D8A5A))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showTip)
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: SizedBox(
                          width: 12,
                          height: 12,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: _unreadDotRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    const Icon(
                      Icons.chevron_right,
                      size: 22,
                      color: Color(0xFFB0ADA6),
                    ),
                  ],
                ),
        );
      },
    );
  }

  void _onTap(BuildContext context) {
    if (data.kind == _DeviceKind.discovered) {
      if (TvUi.isTv) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('电视端暂不支持扫码/确认配对，请用手机 App 完成配对')),
        );
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DevicePairPage(device: data.discovered!),
        ),
      );
      return;
    }
    if (onTvSelect != null) {
      onTvSelect!();
      return;
    }
    unawaited(openPairedPeer(context, data.peer!.fingerprint));
  }

  Future<void> _confirmRevoke(BuildContext context) async {
    final peer = data.peer!;
    final ok = await AppDialog.confirm(
      context,
      title: '解除配对',
      message: '确定忘记「${peer.name}」？双方需各自解除后才能重新配对。',
      okLabel: '解除',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    await serviceLocator.revokePeer(peer.fingerprint);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已解除与「${peer.name}」的配对')),
    );
  }
}

class _DeviceTagLabel {
  const _DeviceTagLabel({required this.text, required this.color});

  final String text;
  final Color color;
}

/// 单台设备卡片：淡绿底 + 淡绿描边，略放大字号与内边距。
class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.title,
    required this.tags,
    required this.subtitle,
    required this.onTap,
    this.emoji = '',
    this.onLongPress,
    this.trailing,
    this.selected = false,
  });

  final String emoji;
  final String title;
  final List<_DeviceTagLabel> tags;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tv = TvUi.isTv;
    final face = emoji.trim().isEmpty ? '🙂' : emoji.trim();
    final borderColor = selected ? const Color(0xFF3D8A5A) : _cardBorder;
    final borderWidth = selected ? 2.0 : 1.25;
    // TV：对齐 Windows 字号，略增行距留白，避免 1080p 上偏大。
    final card = Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: tv ? null : onLongPress,
        borderRadius: BorderRadius.circular(18),
        child: Ink(
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: borderColor, width: borderWidth),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF3D8A5A).withValues(alpha: 0.07),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              tv ? 14 : 14,
              tv ? 14 : 16,
              tv ? 14 : 14,
              tv ? 14 : 16,
            ),
            child: Row(
              children: [
                Container(
                  width: tv ? 40 : 44,
                  height: tv ? 40 : 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAF3EC),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    face,
                    style: TextStyle(fontSize: tv ? 20 : 24),
                  ),
                ),
                SizedBox(width: tv ? 12 : 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tv ? 14 : 15,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                          color: const Color(0xFF1A1918),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text.rich(
                        _subtitleSpans(subtitle, compact: tv),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                for (final tag in tags)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, right: 8),
                    child: Text(
                      tag.text,
                      style: TextStyle(
                        fontSize: tv ? 11 : 12,
                        fontWeight: FontWeight.w600,
                        color: tag.color,
                        height: 1.2,
                      ),
                    ),
                  ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
    if (!tv) return card;
    return DpadFocusable(
      onSelect: onTap,
      onLongSelect: onLongPress,
      child: card,
    );
  }
}
