import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../app/router/route_paths.dart';

/// files 子页（/devices/self/files 与 /devices/:peerId/files，doc/04 §4.5）。
///
/// 成品壳：页头「我的空间 / 共享区」+ 来源筛选芯片空态；正文建设中。
class DeviceFilesPage extends StatefulWidget {
  const DeviceFilesPage({super.key, required this.isSelf});

  /// true=本机源（self 保留字路由）；false=远程 peer 源。
  final bool isSelf;

  @override
  State<DeviceFilesPage> createState() => _DeviceFilesPageState();
}

class _DeviceFilesPageState extends State<DeviceFilesPage> {
  int _sourceIndex = 0;

  @override
  Widget build(BuildContext context) {
    final title = widget.isSelf ? '我的文件' : '对方文件';
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () => context.go(RoutePaths.devices),
        ),
        title: Text(title),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
        children: [
          Text(
            widget.isSelf ? '我的空间' : '共享区',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontSize: 26,
                ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.isSelf
                ? '浏览本机 Download/diubangfiles'
                : '浏览对方共享目录（只读预览 + 下载）',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            children: [
              _FilterChip(
                label: '全部',
                selected: _sourceIndex == 0,
                onTap: () => setState(() => _sourceIndex = 0),
              ),
              _FilterChip(
                label: widget.isSelf ? '本机' : '对方',
                selected: _sourceIndex == 1,
                onTap: () => setState(() => _sourceIndex = 1),
              ),
            ],
          ),
          const SizedBox(height: 28),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: Ink(
              padding: const EdgeInsets.fromLTRB(20, 36, 20, 36),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0xFFE6E2DC)),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.folder_open_outlined,
                    size: 40,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '文件浏览建设中',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.isSelf
                        ? '阶段 4 接入四分类与缩略图'
                        : '阶段 4 接入远程目录与下载',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: selected ? const Color(0xFFEAF3EC) : Colors.white,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? primary.withValues(alpha: 0.45) : const Color(0xFFE6E2DC),
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: selected ? primary : const Color(0xFF6D6C6A),
                  fontWeight: FontWeight.w600,
                ),
          ),
        ),
      ),
    );
  }
}
