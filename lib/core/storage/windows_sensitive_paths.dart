/// Windows 系统保护目录：列表可显示，进入前由目录树拦截并弹窗。
///
/// 安卓端浏览 Windows 对端盘符时同样适用（按路径形态判断，不依赖本机平台）。
bool isWindowsSensitiveDirectory({
  required String name,
  String? absolutePath,
}) {
  final trimmed = name.trim();
  if (_classicSensitiveNames.contains(trimmed)) {
    if (absolutePath == null || absolutePath.trim().isEmpty) {
      return true;
    }
    return _isDirectlyUnderDriveRoot(absolutePath);
  }
  return _isUnderUsersAppData(absolutePath);
}

const _classicSensitiveNames = <String>{
  'Windows',
  'Program Files',
  'Program Files (x86)',
  'ProgramData',
  r'$Recycle.Bin',
  'System Volume Information',
};

String _portable(String path) {
  var s = path.trim().replaceAll('\\', '/');
  if (s.length >= 2 && s[1] == ':') {
    s = '${s[0].toUpperCase()}${s.substring(1)}';
  }
  while (s.length > 3 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s;
}

bool _isDirectlyUnderDriveRoot(String absolutePath) {
  final portable = _portable(absolutePath);
  if (portable.length < 3) return false;
  final drive = portable.substring(0, 2);
  if (!RegExp(r'^[A-Za-z]:$').hasMatch(drive)) return false;
  final rest = portable.length > 2 && portable[2] == '/'
      ? portable.substring(3)
      : portable.substring(2);
  if (rest.isEmpty) return false;
  final slash = rest.indexOf('/');
  final segment = slash < 0 ? rest : rest.substring(0, slash);
  return _classicSensitiveNames.contains(segment);
}

bool _isUnderUsersAppData(String? absolutePath) {
  if (absolutePath == null || absolutePath.trim().isEmpty) return false;
  final portable = _portable(absolutePath);
  return RegExp(
    r'^[A-Za-z]:/Users/[^/]+/AppData(?:/|$)',
    caseSensitive: false,
  ).hasMatch(portable);
}
