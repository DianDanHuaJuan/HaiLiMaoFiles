import 'dart:async';
import 'dart:io';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../../../app/di/service_locator.dart';
import '../../../../app/router/route_paths.dart';
import '../../../../app/ui/app_dialog.dart';
import '../../../../app/ui/app_sheet.dart';
import '../../../../core/common/app_exception.dart';
import '../../../../core/identity/device_emoji_presets.dart';
import '../../../../core/identity/device_identity_service.dart';
import '../../../../core/storage/storage_path_policy.dart';
import '../../../../core/storage/storage_root.dart';
import '../../../../core/storage/storage_root_store.dart';
import '../../../../core/tv/tv_column_region.dart';
import '../../../../core/tv/tv_shell_nav.dart';
import '../../../../core/tv/tv_ui.dart';
import '../../../common/widgets/section_header.dart';
import '../../../common/widgets/settings_entry_tile.dart';
import '../../../transfer/presentation/pages/transfers_page.dart';
import '../../../transfer/presentation/widgets/transfer_live_hint.dart';
import '../widgets/settings_extra_entry.dart';
import 'playback_settings_page.dart';

enum _SettingsSection {
  identity,
  storage,
  backup,
  transfers,
  playback,
  about,
}

/// 设置页（Tab2）：设备身份 / 存储位置 / 文件备份 / 传输列表 / 关于。
/// TV：对齐 Windows 左菜单 + 右详情分栏。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late Future<DeviceIdentity> _identity =
      serviceLocator.deviceIdentityService.identity;
  _SettingsSection _section = _SettingsSection.identity;
  String _storageLabel = '';

  static const _openSourceUrl =
      'https://github.com/DianDanHuaJuan/HaiLiMaoFiles';

  @override
  void initState() {
    super.initState();
    if (TvUi.isTv) {
      unawaited(_loadStorageLabel());
    }
  }

  Future<void> _loadStorageLabel() async {
    try {
      final root = await serviceLocator.storageRootStore().ensureCurrent();
      if (!mounted) return;
      setState(() {
        _storageLabel = root.displayName.trim().isNotEmpty
            ? root.displayName
            : root.uriOrPath;
      });
    } catch (_) {}
  }

  Future<void> _openIdentity(DeviceIdentity? seed) async {
    await context.push(
      RoutePaths.settingsIdentity,
      extra: seed ?? serviceLocator.deviceIdentityService.cachedIdentity,
    );
    if (!mounted) return;
    setState(() {
      _identity = serviceLocator.deviceIdentityService.identity;
    });
  }

  void _select(_SettingsSection section) {
    setState(() => _section = section);
  }

  @override
  Widget build(BuildContext context) {
    if (TvUi.isTv) return _buildTvLayout();
    return _buildPhoneLayout();
  }

  /// Windows 同款：左菜单 + 右详情；每列独立 DpadRegion。
  Widget _buildTvLayout() {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 280,
              child: TvColumnRegion(
                memoryKey: 'tv_settings_menu',
                leftEdge: DpadEdgeBehavior.stop,
                onEdge: (dir) {
                  if (dir == TraversalDirection.left) {
                    TvShellNavBridge.requestSideNavFocus();
                  }
                },
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 16, 8, 28),
                  children: [
                    const SectionHeader(title: '设置'),
                    const SizedBox(height: 18),
                    FutureBuilder<DeviceIdentity>(
                      future: _identity,
                      builder: (context, snapshot) {
                        final emoji = snapshot.data?.emoji.trim() ?? '';
                        final face = emoji.isEmpty ? '🙂' : emoji;
                        return SettingsGroup(
                          children: [
                            SettingsEntryTile(
                              leading: Container(
                                width: 34,
                                height: 34,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEAF3EC),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  face,
                                  style: const TextStyle(fontSize: 17),
                                ),
                              ),
                              title: '设备身份',
                              selected: _section == _SettingsSection.identity,
                              onTap: () => _select(_SettingsSection.identity),
                            ),
                            SettingsEntryTile(
                              icon: Icons.folder_outlined,
                              title: '存储位置',
                              selected: _section == _SettingsSection.storage,
                              onTap: () => _select(_SettingsSection.storage),
                            ),
                            SettingsEntryTile(
                              icon: Icons.backup_outlined,
                              title: '文件备份',
                              selected: _section == _SettingsSection.backup,
                              onTap: () => _select(_SettingsSection.backup),
                            ),
                            SettingsEntryTile(
                              icon: Icons.swap_vert_circle_outlined,
                              title: '传输列表',
                              trailing: const TransferLiveHint(),
                              selected: _section == _SettingsSection.transfers,
                              onTap: () => _select(_SettingsSection.transfers),
                            ),
                            SettingsEntryTile(
                              icon: Icons.play_circle_outline,
                              title: '播放设置',
                              selected: _section == _SettingsSection.playback,
                              onTap: () => _select(_SettingsSection.playback),
                            ),
                            SettingsEntryTile(
                              icon: Icons.info_outline,
                              title: '关于',
                              selected: _section == _SettingsSection.about,
                              onTap: () => _select(_SettingsSection.about),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1, color: Color(0xFFE7E3DA)),
            Expanded(
              child: TvColumnRegion(
                memoryKey: 'tv_settings_detail',
                child: _buildTvDetail(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTvDetail() {
    switch (_section) {
      case _SettingsSection.identity:
        return _TvIdentityEditor(
          onChanged: () {
            if (!mounted) return;
            setState(() {
              _identity = serviceLocator.deviceIdentityService.identity;
            });
          },
        );
      case _SettingsSection.storage:
        return _TvSettingsDetailScaffold(
          title: '存储位置',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TvDetailCard(
                child: Text(
                  _storageLabel.isEmpty ? '读取中…' : _storageLabel,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1A1918),
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '修改共享存储路径请在手机或电脑端操作。',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: Color(0xFF8B867C),
                ),
              ),
            ],
          ),
        );
      case _SettingsSection.backup:
        return const _TvSettingsDetailScaffold(
          title: '文件备份',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TvDetailCard(
                child: Text(
                  '备份文件夹',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1A1918),
                  ),
                ),
              ),
              SizedBox(height: 18),
              Text(
                '备份记录',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1A1918),
                ),
              ),
              SizedBox(height: 8),
              Text(
                '最近的立即备份结果，包含成功、跳过和失败数量。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: Color(0xFF8B867C),
                ),
              ),
              SizedBox(height: 20),
              Text(
                '还没有可展示的备份记录。\n备份计划请在手机或电脑端配置。',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: Color(0xFF8B867C),
                ),
              ),
            ],
          ),
        );
      case _SettingsSection.transfers:
        return const TransfersPage();
      case _SettingsSection.playback:
        return const PlaybackSettingsPage(embedded: true);
      case _SettingsSection.about:
        return _TvSettingsDetailScaffold(
          title: '关于',
          child: FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, snapshot) {
              final version = snapshot.data?.version ?? '…';
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '本软件(海狸猫文件)为免费，开源作品。',
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      color: Color(0xFF1A1918),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const SelectableText(
                    _openSourceUrl,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      color: Color(0xFF1A5FAD),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '当前版本：$version',
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.35,
                      color: Color(0xFF8B867C),
                    ),
                  ),
                ],
              );
            },
          ),
        );
    }
  }

  Widget _buildPhoneLayout() {
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 112),
          children: [
            const SectionHeader(title: '设置'),
            const SizedBox(height: 24),
            FutureBuilder<DeviceIdentity>(
              future: _identity,
              builder: (context, snapshot) {
                final emoji = snapshot.data?.emoji.trim() ?? '';
                final face = emoji.isEmpty ? '🙂' : emoji;
                return SettingsGroup(
                  children: [
                    SettingsEntryTile(
                      leading: Container(
                        width: 42,
                        height: 42,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF3EC),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Text(face, style: const TextStyle(fontSize: 22)),
                      ),
                      title: '设备身份',
                      onTap: () => unawaited(_openIdentity(snapshot.data)),
                    ),
                    SettingsEntryTile(
                      icon: Icons.folder_outlined,
                      title: '存储位置',
                      onTap: () => unawaited(_showShareLocationSheet(context)),
                    ),
                    SettingsEntryTile(
                      icon: Icons.backup_outlined,
                      title: '文件备份',
                      onTap: () => context.push(RoutePaths.backupPlans),
                    ),
                    SettingsEntryTile(
                      icon: Icons.swap_vert_circle_outlined,
                      title: '传输列表',
                      trailing: const TransferLiveHint(),
                      onTap: () => context.push(RoutePaths.transfers),
                    ),
                    SettingsEntryTile(
                      icon: Icons.play_circle_outline,
                      title: '播放设置',
                      onTap: () => context.push(RoutePaths.settingsPlayback),
                    ),
                    SettingsEntryTile(
                      icon: Icons.info_outline,
                      title: '关于',
                      onTap: () => unawaited(_showAboutDialog(context)),
                    ),
                    const SettingsExtraEntry(),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAboutDialog(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (dialogContext) {
        return AlertDialog(
          contentPadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
          content: FutureBuilder<PackageInfo>(
            future: PackageInfo.fromPlatform(),
            builder: (context, snapshot) {
              final info = snapshot.data;
              final versionLabel = info?.version ?? '读取中…';
              return SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      '本软件(海狸猫文件)为免费，开源作品，开源地址如下：',
                      style: TextStyle(fontSize: 15, height: 1.4),
                    ),
                    const SizedBox(height: 10),
                    const SelectableText(
                      _openSourceUrl,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.35,
                        color: Color(0xFF1A5FAD),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '当前版本：$versionLabel',
                      style: const TextStyle(fontSize: 14, height: 1.35),
                    ),
                  ],
                ),
              );
            },
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(
                  const ClipboardData(text: _openSourceUrl),
                );
                messenger.showSnackBar(
                  const SnackBar(content: Text('已复制开源地址')),
                );
              },
              child: const Text('复制链接'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showShareLocationSheet(BuildContext context) async {
    final action = await AppSheet.show<_ShareLocationAction>(
      context: context,
      heightFactor: 0.52,
      builder: (_) => const _ShareLocationSheet(),
    );
    if (action == _ShareLocationAction.openFolder && context.mounted) {
      // 应用内直达：本机文件 → 目录访问 → 当前共享根。
      context.go(RoutePaths.devicesSelfFilesDirectoryTree);
    }
  }
}

enum _ShareLocationAction { openFolder }

class _TvSettingsDetailScaffold extends StatelessWidget {
  const _TvSettingsDetailScaffold({
    required this.title,
    required this.child,
    this.anchorFocus = true,
  });

  final String title;
  final Widget child;
  final bool anchorFocus;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFFFCFBF9),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1A1918),
            ),
          ),
          const SizedBox(height: 22),
          if (anchorFocus)
            TvFocusAnchor(entry: true, child: child)
          else
            child,
        ],
      ),
    );
  }
}

/// TV 设备身份：改名 + 选头像（对齐 Windows / 手机能力）。
class _TvIdentityEditor extends StatefulWidget {
  const _TvIdentityEditor({required this.onChanged});

  final VoidCallback onChanged;

  @override
  State<_TvIdentityEditor> createState() => _TvIdentityEditorState();
}

class _TvIdentityEditorState extends State<_TvIdentityEditor> {
  static const _presets = DeviceEmojiPresets.list;
  static const _surface = Color(0xFFFCFBF9);
  static const _softGreen = Color(0xFFEAF3EC);
  static const _muted = Color(0xFF8B867C);
  static const _ink = Color(0xFF1A1918);
  static const _primary = Color(0xFF3D8A5A);

  late final TextEditingController _nameController;
  late final FocusNode _nameFocus;
  DeviceIdentity? _identity;
  String _savedName = '';
  var _nameDirty = false;
  var _savingName = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController()..addListener(_onNameEdited);
    _nameFocus = FocusNode();
    _apply(serviceLocator.deviceIdentityService.cachedIdentity);
    unawaited(_reload());
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameEdited);
    unawaited(_commitNameIfNeeded(showFeedback: false));
    _nameFocus.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _apply(DeviceIdentity? identity) {
    if (identity == null) return;
    _identity = identity;
    _savedName = identity.deviceName.trim();
    _nameController.text = _savedName;
    _nameDirty = false;
  }

  Future<void> _reload() async {
    final identity = await serviceLocator.deviceIdentityService.identity;
    if (!mounted) return;
    setState(() => _apply(identity));
  }

  void _onNameEdited() {
    final dirty = _nameController.text.trim() != _savedName &&
        _nameController.text.trim().isNotEmpty;
    if (dirty != _nameDirty && mounted) {
      setState(() => _nameDirty = dirty);
    }
  }

  Future<void> _commitNameIfNeeded({bool showFeedback = true}) async {
    if (_savingName) return;
    final next = _nameController.text.trim();
    if (next.isEmpty) {
      if (_savedName.isNotEmpty && mounted) {
        _nameController.text = _savedName;
        setState(() => _nameDirty = false);
      }
      return;
    }
    if (next == _savedName) {
      if (mounted) setState(() => _nameDirty = false);
      return;
    }
    _savingName = true;
    if (mounted) setState(() {});
    try {
      await serviceLocator.deviceIdentityService.rename(next);
      await serviceLocator.publishLocalIdentityDisplay();
      _savedName = next;
      if (mounted) {
        setState(() {
          _identity = serviceLocator.deviceIdentityService.cachedIdentity;
          _nameDirty = false;
        });
        widget.onChanged();
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('设备名已保存')),
          );
        }
      }
    } finally {
      _savingName = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _pickEmoji(String emoji) async {
    if (_identity?.emoji == emoji) return;
    await serviceLocator.deviceIdentityService.setEmoji(emoji);
    await serviceLocator.publishLocalIdentityDisplay();
    if (!mounted) return;
    setState(() {
      _identity = serviceLocator.deviceIdentityService.cachedIdentity;
    });
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final selectedEmoji = _identity?.emoji.trim() ?? '';
    final face = selectedEmoji.isEmpty ? '🙂' : selectedEmoji;

    return _TvSettingsDetailScaffold(
      title: '设备身份',
      anchorFocus: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '设备名',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _muted,
            ),
          ),
          const SizedBox(height: 8),
          DpadFocusable(
            entry: true,
            onSelect: () => _nameFocus.requestFocus(),
            child: Material(
              color: _surface,
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _softGreen,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(face, style: const TextStyle(fontSize: 20)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _nameController,
                        focusNode: _nameFocus,
                        textInputAction: TextInputAction.done,
                        maxLength: 32,
                        maxLengthEnforcement: MaxLengthEnforcement.enforced,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: _ink,
                          height: 1.25,
                        ),
                        cursorColor: _primary,
                        decoration: const InputDecoration(
                          isDense: true,
                          counterText: '',
                          hintText: '输入设备名',
                          hintStyle: TextStyle(
                            color: _muted,
                            fontWeight: FontWeight.w500,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.symmetric(vertical: 8),
                        ),
                        onSubmitted: (_) => unawaited(
                          _commitNameIfNeeded(showFeedback: true),
                        ),
                      ),
                    ),
                    if (_nameDirty || _savingName)
                      DpadFocusable(
                        onSelect: _savingName
                            ? null
                            : () => unawaited(
                                  _commitNameIfNeeded(showFeedback: true),
                                ),
                        child: TextButton(
                          onPressed: _savingName
                              ? null
                              : () => unawaited(
                                    _commitNameIfNeeded(showFeedback: true),
                                  ),
                          style: TextButton.styleFrom(
                            foregroundColor: _primary,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: _savingName
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: _primary,
                                  ),
                                )
                              : const Text(
                                  '保存',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            '设备头像',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _muted,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in _presets)
                DpadFocusable(
                  onSelect: () => unawaited(_pickEmoji(item)),
                  effects: const [
                    DpadScaleEffect(scale: 1.06),
                    DpadBorderEffect(
                      width: 2,
                      color: _primary,
                      borderRadius: BorderRadius.all(Radius.circular(10)),
                    ),
                  ],
                  child: Material(
                    color: item == selectedEmoji ? _softGreen : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => unawaited(_pickEmoji(item)),
                      child: SizedBox(
                        width: 42,
                        height: 42,
                        child: Center(
                          child: Text(
                            item,
                            style: const TextStyle(fontSize: 22),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TvDetailCard extends StatelessWidget {
  const _TvDetailCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE7E3DA)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: child,
      ),
    );
  }
}

class _ShareLocationSheet extends StatefulWidget {
  const _ShareLocationSheet();

  @override
  State<_ShareLocationSheet> createState() => _ShareLocationSheetState();
}

class _ShareLocationSheetState extends State<_ShareLocationSheet> {
  static const _surface = Color(0xFFFCFBF9);
  static const _muted = Color(0xFF8B867C);
  static const _ink = Color(0xFF1A1918);
  static const _primary = Color(0xFF3D8A5A);

  bool _loading = true;
  bool _busy = false;
  bool _pathDirty = false;
  String? _error;
  String _committedPath = '';
  String? _defaultPath;

  /// `/Download` 之前的部分，输入框里不显示。
  String _downloadPrefix = '/storage/emulated/0/';

  late final TextEditingController _pathController;
  late final FocusNode _pathFocus;

  @override
  void initState() {
    super.initState();
    _pathController = TextEditingController();
    _pathFocus = FocusNode();
    _pathController.addListener(_onPathEdited);
    unawaited(_reload());
  }

  @override
  void dispose() {
    _pathController.removeListener(_onPathEdited);
    _pathController.dispose();
    _pathFocus.dispose();
    super.dispose();
  }

  void _onPathEdited() {
    final dirty =
        _absoluteFromField(_pathController.text) != _normPath(_committedPath);
    setState(() => _pathDirty = dirty);
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final store = serviceLocator.storageRootStore();
      final current = await store.ensureCurrent();
      if (!mounted) return;
      _rememberDownloadPrefix(current.uriOrPath);
      String? defaultPath;
      try {
        final fallback = await resolveDefaultShareDirectory();
        defaultPath = fallback.path;
        _rememberDownloadPrefix(fallback.path);
      } catch (_) {
        // 默认公共根暂不可用（权限等）时仍展示用户当前根，不跳盘。
      }
      _setPath(current.uriOrPath, committed: true);
      setState(() {
        _defaultPath = defaultPath;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is AppException ? e.message : '$e';
      });
    }
  }

  void _setPath(String path, {required bool committed}) {
    final full = _normPath(path);
    _pathController.removeListener(_onPathEdited);
    if (committed) _committedPath = full;
    final display = _shortStoragePath(full);
    _pathController.text = display;
    _pathDirty = _absoluteFromField(display) != _normPath(_committedPath);
    _pathController.addListener(_onPathEdited);
  }

  void _rememberDownloadPrefix(String path) {
    final prefix = _prefixBeforeDownload(path);
    if (prefix.isNotEmpty) _downloadPrefix = prefix;
  }

  String _absoluteFromField(String field) {
    final text = _normPath(field);
    if (text.isEmpty || _isAbsolutePath(text)) return text;
    // Android：输入框常省略 `/storage/.../`，用 Download 前缀补全。
    if (Platform.isWindows || _downloadPrefix.isEmpty) return text;
    final prefix = _downloadPrefix.endsWith('/')
        ? _downloadPrefix
        : '$_downloadPrefix/';
    return _normPath('$prefix$text');
  }

  Future<bool> _ensureManageStorage() async {
    if (Platform.isWindows) return true;
    final result = await serviceLocator
        .permissionService()
        .requestAllStorageForNas();
    if (result.filesAccessOk) return true;
    if (!mounted) return false;
    final needMes = result.sdkInt >= 30;
    final open = await AppDialog.confirm(
      context,
      title: needMes ? '需要全部文件访问权限' : '需要存储权限',
      message: needMes
          ? '切换到外置 U 盘 / 公共目录需要「所有文件访问」权限。请在系统设置中开启后重试。'
          : '访问共享目录需要读写手机存储权限。请在系统设置中开启后重试。',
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
      final root = await action();
      if (!mounted) return;
      // 切换成功后立刻刷新「当前位置」，不再关掉面板（避免必须切页才看到新路径）。
      _rememberDownloadPrefix(root.uriOrPath);
      _setPath(root.uriOrPath, committed: true);
      setState(() {
        _busy = false;
        _error = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('存储位置已更新')),
      );
    } on AppException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
      if (e.code == 'storage_volume_root') {
        await AppDialog.alert(
          context,
          title: '无法使用该目录',
          message: e.message,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _openCurrentFolder() async {
    if (_busy) return;
    final path = _committedPath.trim();
    if (path.isEmpty) {
      setState(() => _error = '当前没有可用的存储位置');
      return;
    }
    final type = await FileSystemEntity.type(path);
    if (!mounted) return;
    if (type != FileSystemEntityType.directory) {
      setState(() => _error = '目录不存在或不可用');
      return;
    }
    Navigator.of(context).pop(_ShareLocationAction.openFolder);
  }

  void _restoreDefault() {
    final path = _defaultPath;
    if (path == null || _busy) return;
    final display = _shortStoragePath(path);
    _pathController.value = TextEditingValue(
      text: display,
      selection: TextSelection.collapsed(offset: display.length),
    );
    setState(() => _error = null);
  }

  Future<void> _pickFolder() async {
    if (!await _ensureManageStorage()) return;
    final path = await serviceLocator.deviceFileService().pickDirectory();
    if (path == null || path.isEmpty || !mounted) return;
    await _runSwitch(() => serviceLocator.switchShareRoot().toDirectory(path));
  }

  Future<void> _applyTypedPath() async {
    final path = _absoluteFromField(_pathController.text);
    final problem = await _pathProblem(path);
    if (!mounted) return;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (!await _ensureManageStorage()) return;
    await _runSwitch(() => serviceLocator.switchShareRoot().toDirectory(path));
  }

  /// 应用前只接受已存在、可识别的绝对目录，不替用户新建路径。
  Future<String?> _pathProblem(String path) async {
    if (path.isEmpty) return '请输入目录路径';
    if (!_isAbsolutePath(path)) return '路径无法对应到真实目录';
    if (isAppPrivateStoragePath(path)) return '禁止使用应用私有目录';
    if (await isStorageVolumeRoot(path)) {
      return '不能将存储介质的根目录设为存储位置，请选择根目录下的子文件夹。';
    }
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.notFound) return '目录不存在';
    if (type != FileSystemEntityType.directory) return '这不是文件夹';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '存储位置',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 22),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '当前位置',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _muted,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Material(
                        color: _surface,
                        elevation: 1.5,
                        shadowColor: Colors.black.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _pathController,
                                  focusNode: _pathFocus,
                                  enabled: !_busy,
                                  textInputAction: TextInputAction.done,
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: _ink,
                                    height: 1.3,
                                  ),
                                  cursorColor: _primary,
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    hintText: '输入存储目录',
                                    hintStyle: TextStyle(
                                      color: _muted,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    filled: false,
                                    contentPadding: EdgeInsets.symmetric(
                                      vertical: 18,
                                    ),
                                  ),
                                  onSubmitted: (_) {
                                    if (_pathDirty) {
                                      unawaited(_applyTypedPath());
                                    }
                                  },
                                ),
                              ),
                              if (_pathDirty || _busy)
                                TextButton(
                                  onPressed: _busy || !_pathDirty
                                      ? null
                                      : () => unawaited(_applyTypedPath()),
                                  style: TextButton.styleFrom(
                                    foregroundColor: _primary,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                  ),
                                  child: _busy
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: _primary,
                                          ),
                                        )
                                      : const Text(
                                          '应用',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                )
                              else
                                IconButton(
                                  tooltip: '打开当前文件夹',
                                  onPressed: _busy || _committedPath.isEmpty
                                      ? null
                                      : () => unawaited(_openCurrentFolder()),
                                  icon: const Icon(
                                    Icons.folder_open_rounded,
                                    color: _primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: const Color(0xFFB3261E),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _FloatPathButton(
                      label: '恢复默认',
                      onPressed: _busy || _defaultPath == null
                          ? null
                          : _restoreDefault,
                    ),
                    const SizedBox(width: 28),
                    _FloatPathButton(
                      label: '选择新路径',
                      onPressed: _busy ? null : () => unawaited(_pickFolder()),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _FloatPathButton extends StatelessWidget {
  const _FloatPathButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Material(
        elevation: enabled ? 3 : 0,
        shadowColor: Colors.black.withValues(alpha: 0.18),
        color: const Color(0xFFEAF3EC),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _normPath(String path) {
  var value = path.trim().replaceAll('\\', '/');
  // Windows 盘符根如 `D:/` 需保留末尾形态由上层处理；普通路径去尾斜杠。
  while (value.length > 1 &&
      value.endsWith('/') &&
      !(value.length == 3 && value[1] == ':')) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

bool _isAbsolutePath(String path) {
  final full = _normPath(path);
  if (full.startsWith('/')) return true;
  return RegExp(r'^[a-zA-Z]:/').hasMatch(full);
}

/// 从 `Download` 起显示，去掉它前面的存储根（Android）；Windows 显示完整路径。
String _shortStoragePath(String path) {
  final full = _normPath(path);
  if (Platform.isWindows) return full;
  final at = full.indexOf('/Download');
  if (at < 0) return full;
  return full.substring(at + 1);
}

String _prefixBeforeDownload(String path) {
  final full = _normPath(path);
  if (Platform.isWindows) return '';
  final at = full.indexOf('/Download');
  if (at < 0) return '';
  return full.substring(0, at + 1);
}
