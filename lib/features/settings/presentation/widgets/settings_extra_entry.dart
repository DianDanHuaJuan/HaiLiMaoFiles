import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/storage/media_scanner.dart';
import '../../../common/widgets/settings_entry_tile.dart';

/// 未上架阶段的「赞赏作者」入口（仅私有仓完整实现）。
///
/// 发公开仓前须按《公开仓发版操作指南》将本文件替换为空实现，并删除 `assets/tip/`。
/// 应用商店上架前可将 [kEnableSettingsExtraEntry] 改为 `false`。
const bool kEnableSettingsExtraEntry = true;

const _tipQrAsset = 'assets/tip/wechat_reward_qr.jpg';
const _tipQrFileName = 'hailimao_wechat_reward_qr.jpg';

class SettingsExtraEntry extends StatelessWidget {
  const SettingsExtraEntry({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kEnableSettingsExtraEntry) return const SizedBox.shrink();
    return SettingsEntryTile(
      icon: Icons.favorite_outline,
      title: '赞赏作者',
      onTap: () => _showTipAuthorDialog(context),
    );
  }
}

Future<void> _showTipAuthorDialog(BuildContext context) {
  final messenger = ScaffoldMessenger.of(context);
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) {
      return AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(24, 28, 24, 12),
        content: _TipQrDialogBody(messenger: messenger),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      );
    },
  );
}

class _TipQrDialogBody extends StatefulWidget {
  const _TipQrDialogBody({required this.messenger});

  final ScaffoldMessengerState messenger;

  @override
  State<_TipQrDialogBody> createState() => _TipQrDialogBodyState();
}

class _TipQrDialogBodyState extends State<_TipQrDialogBody> {
  bool _selected = false;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final baseSize = (width * 0.78).clamp(260.0, 360.0);
    final qrSize = _selected ? baseSize + 12 : baseSize;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '如果你觉得本软件做的不错，可以请作者喝罐可乐。',
            textAlign: TextAlign.left,
            style: TextStyle(fontSize: 15, height: 1.45),
          ),
          const SizedBox(height: 20),
          Center(
            child: GestureDetector(
              onLongPress: () {
                if (_selected) return;
                setState(() => _selected = true);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                padding: EdgeInsets.all(_selected ? 6 : 0),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: _selected
                      ? Border.all(
                          color: const Color(0xFF3D8A5A),
                          width: 3,
                        )
                      : null,
                  boxShadow: _selected
                      ? [
                          BoxShadow(
                            color: const Color(0xFF3D8A5A)
                                .withValues(alpha: 0.28),
                            blurRadius: 16,
                            spreadRadius: 1,
                          ),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    _tipQrAsset,
                    width: qrSize,
                    height: qrSize,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
              ),
            ),
          ),
          if (_selected) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saving ? null : () => unawaited(_saveTipQr()),
                icon: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_outlined, size: 20),
                label: Text(_saving ? '保存中…' : '保存赞赏码'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _saveTipQr() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final data = await rootBundle.load(_tipQrAsset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final ok = await MediaScanner().saveImageToPublicPictures(
        fileName: _tipQrFileName,
        bytes: Uint8List.fromList(bytes),
        mimeType: 'image/jpeg',
        subdir: '',
      );
      widget.messenger.showSnackBar(
        SnackBar(
          content: Text(ok ? '已保存到系统相册（Pictures）' : '保存失败，请检查存储权限后重试'),
        ),
      );
    } catch (_) {
      widget.messenger.showSnackBar(
        const SnackBar(content: Text('保存失败，请检查存储权限后重试')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}
