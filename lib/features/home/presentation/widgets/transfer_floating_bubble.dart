import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../core/transfer/nas_transfer_service.dart';

/// 壳层传输入口：有 live 上下传任务时显示，可拖动；默认屏幕左侧腰部。
class TransferFloatingBubble extends StatefulWidget {
  const TransferFloatingBubble({super.key});

  @override
  State<TransferFloatingBubble> createState() => _TransferFloatingBubbleState();
}

class _TransferFloatingBubbleState extends State<TransferFloatingBubble> {
  static const double _size = 44;
  static const double _margin = 16;
  /// 超过该位移才算拖动，避免轻触微抖吞掉点击。
  static const double _dragSlop = 8;

  Offset? _offset;
  var _liveCount = 0;
  var _dragging = false;
  Offset? _pointerDown;
  NasTransferService? _xfer;

  @override
  void initState() {
    super.initState();
    _xfer = serviceLocator.nasTransferService()..addListener(_onXferChanged);
    unawaited(_refresh());
  }

  void _onXferChanged() => unawaited(_refresh());

  Future<void> _refresh() async {
    final xfer = _xfer;
    if (xfer == null) return;
    await xfer.ensureColdStartCleanup();
    final n = xfer.liveTaskIds.length;
    if (!mounted || n == _liveCount) return;
    setState(() => _liveCount = n);
  }

  @override
  void dispose() {
    _xfer?.removeListener(_onXferChanged);
    super.dispose();
  }

  void _openTransfers() {
    // 每次用当前 context 取 router，避免 push/pop 后手势状态残留。
    GoRouter.of(context).push(RoutePaths.transfers);
  }

  @override
  Widget build(BuildContext context) {
    if (_liveCount <= 0) return const SizedBox.shrink();

    final media = MediaQuery.of(context);
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final obstruction = _bottomObstruction(media);
          final offset = _resolveOffset(
            constraints: constraints,
            obstruction: obstruction,
            padding: media.padding,
          );
          _offset ??= offset;

          return Stack(
            children: [
              Positioned(
                left: offset.dx,
                top: offset.dy,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    _pointerDown = event.localPosition;
                    _dragging = false;
                  },
                  onPointerMove: (event) {
                    final origin = _pointerDown;
                    if (origin == null) return;
                    final moved =
                        (event.localPosition - origin).distance > _dragSlop;
                    if (!moved && !_dragging) return;
                    _dragging = true;
                    setState(() {
                      _offset = _clampOffset(
                        offset: Offset(
                          (_offset ?? offset).dx + event.delta.dx,
                          (_offset ?? offset).dy + event.delta.dy,
                        ),
                        constraints: constraints,
                        obstruction: obstruction,
                        padding: media.padding,
                      );
                    });
                  },
                  onPointerUp: (_) {
                    final wasDrag = _dragging;
                    _pointerDown = null;
                    _dragging = false;
                    if (!wasDrag) _openTransfers();
                  },
                  onPointerCancel: (_) {
                    _pointerDown = null;
                    _dragging = false;
                  },
                  child: _Bubble(count: _liveCount),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Offset _resolveOffset({
    required BoxConstraints constraints,
    required double obstruction,
    required EdgeInsets padding,
  }) {
    final current = _offset ?? _defaultOffset(constraints, padding);
    return _clampOffset(
      offset: current,
      constraints: constraints,
      obstruction: obstruction,
      padding: padding,
    );
  }

  Offset _defaultOffset(BoxConstraints constraints, EdgeInsets padding) {
    final minTop = padding.top + _margin;
    final midTop = (constraints.maxHeight - _size) / 2;
    return Offset(_margin, midTop < minTop ? minTop : midTop);
  }

  Offset _clampOffset({
    required Offset offset,
    required BoxConstraints constraints,
    required double obstruction,
    required EdgeInsets padding,
  }) {
    final maxLeft = _maxLeft(constraints);
    final minTop = padding.top + _margin;
    final maxTop = _maxTop(constraints, obstruction);
    return Offset(
      offset.dx.clamp(_margin, maxLeft).toDouble(),
      offset.dy.clamp(minTop, maxTop < minTop ? minTop : maxTop).toDouble(),
    );
  }

  double _maxLeft(BoxConstraints constraints) {
    final value = constraints.maxWidth - _size - _margin;
    return value < _margin ? _margin : value;
  }

  double _maxTop(BoxConstraints constraints, double obstruction) {
    final value = constraints.maxHeight - obstruction - _size - _margin;
    return value < _margin ? _margin : value;
  }

  double _bottomObstruction(MediaQueryData mediaQuery) {
    final nav = 72 + mediaQuery.viewPadding.bottom;
    final padding = mediaQuery.padding.bottom;
    return padding > nav ? padding : nav;
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.22),
      shape: const CircleBorder(),
      color: primary,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            const Center(
              child: Icon(
                Icons.swap_vert,
                color: Colors.white,
                size: 26,
              ),
            ),
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                padding: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: primary, width: 1),
                ),
                alignment: Alignment.center,
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: TextStyle(
                    color: primary,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    height: 1,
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
