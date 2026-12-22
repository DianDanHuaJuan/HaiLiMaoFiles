import 'dart:async';

import 'package:dpad/dpad.dart';
import 'package:flutter/material.dart';

import '../../../../core/tv/tv_ui.dart';
import '../../../common/widgets/section_header.dart';
import '../../../preview/application/playback_settings.dart';

/// 播放设置：默认硬件解码；硬解失败时自动切软件解码。
class PlaybackSettingsPage extends StatefulWidget {
  const PlaybackSettingsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  State<PlaybackSettingsPage> createState() => _PlaybackSettingsPageState();
}

class _PlaybackSettingsPageState extends State<PlaybackSettingsPage> {
  PlaybackPrefs _prefs = const PlaybackPrefs();
  PlaybackDiagnostics? _diagnostics;
  var _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_reload());
  }

  Future<void> _reload() async {
    final prefs = await PlaybackSettings.load();
    final diagnostics = await PlaybackSettings.loadDiagnostics();
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _diagnostics = diagnostics;
      _loading = false;
    });
  }

  Future<void> _save(PlaybackPrefs next) async {
    setState(() => _prefs = next);
    await PlaybackSettings.save(next);
  }

  @override
  Widget build(BuildContext context) {
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: EdgeInsets.fromLTRB(
              widget.embedded ? 28 : 20,
              widget.embedded ? 24 : 16,
              widget.embedded ? 28 : 20,
              32,
            ),
            children: [
              if (widget.embedded) ...[
                const SectionHeader(title: '播放设置'),
                const SizedBox(height: 18),
              ],
              const Text(
                '默认使用硬件解码。硬件解码失败时会自动改用软件解码，下一次播放仍先尝试硬件解码。',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.45,
                  color: Color(0xFF8B867C),
                ),
              ),
              const SizedBox(height: 18),
              _OptionGroup(
                title: '解码方式',
                children: [
                  _choice(
                    title: '硬件解码',
                    subtitle: '默认方式，尽量使用本机解码芯片，高清更流畅',
                    selected: _prefs.decode == PlaybackDecodeMode.hardware,
                    onTap: () => unawaited(
                      _save(
                        _prefs.copyWith(decode: PlaybackDecodeMode.hardware),
                      ),
                    ),
                  ),
                  _choice(
                    title: '软件解码',
                    subtitle: '更稳，但高清片源更容易卡顿',
                    selected: _prefs.decode == PlaybackDecodeMode.software,
                    onTap: () => unawaited(
                      _save(
                        _prefs.copyWith(decode: PlaybackDecodeMode.software),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _OptionGroup(
                title: '播放诊断',
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: _diagnostics == null
                        ? const Text(
                            '还没有播放记录。先播一条视频，再回到这里查看实际解码结果。',
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.45,
                              color: Color(0xFF8B867C),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _DiagLine(
                                label: '解码',
                                value: _diagnostics!.decodeLabel,
                              ),
                              const SizedBox(height: 8),
                              _DiagLine(
                                label: '分辨率',
                                value: _diagnostics!.resolutionLabel,
                              ),
                            ],
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerLeft,
                child: _FocusWrap(
                  onSelect: () => unawaited(_restoreDefaults()),
                  child: OutlinedButton(
                    onPressed: () => unawaited(_restoreDefaults()),
                    child: const Text('恢复默认'),
                  ),
                ),
              ),
            ],
          );

    if (widget.embedded) {
      return ColoredBox(color: const Color(0xFFFCFBF9), child: body);
    }
    return Scaffold(
      backgroundColor: const Color(0xFFF5F4F1),
      appBar: AppBar(
        title: const Text('播放设置'),
        backgroundColor: const Color(0xFFF5F4F1),
      ),
      body: body,
    );
  }

  Widget _choice({
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return _FocusWrap(
      onSelect: onTap,
      child: ListTile(
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: selected
            ? const Icon(Icons.check, color: Color(0xFF3D8A5A))
            : null,
        onTap: onTap,
      ),
    );
  }

  Future<void> _restoreDefaults() async {
    await PlaybackSettings.reset();
    await _reload();
  }
}

class _OptionGroup extends StatelessWidget {
  const _OptionGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: Color(0xFF1A1918),
          ),
        ),
        const SizedBox(height: 8),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: Column(children: children),
        ),
      ],
    );
  }
}

class _DiagLine extends StatelessWidget {
  const _DiagLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 64,
          child: Text(
            label,
            style: const TextStyle(fontSize: 14, color: Color(0xFF8B867C)),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Color(0xFF1A1918),
            ),
          ),
        ),
      ],
    );
  }
}

class _FocusWrap extends StatelessWidget {
  const _FocusWrap({required this.child, required this.onSelect});

  final Widget child;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    if (!TvUi.isTv) return child;
    return DpadFocusable(
      onSelect: onSelect,
      child: child,
    );
  }
}
