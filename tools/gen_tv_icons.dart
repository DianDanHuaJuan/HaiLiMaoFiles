// 已改用 PowerShell（支持中文）：
//   powershell -ExecutionPolicy Bypass -File tools/gen_tv_launcher_assets.ps1
//
// 生成内容（不修改手机 launcher）：
// - drawable*/tv_banner.png          TV 16:9 banner（品牌底 + 猫 +「海狸猫文件」）
// - mipmap-television-*/ic_launcher  TV 1:1 方图标
// - drawable*/ic_launcher_foreground_tv.png
//
// 手机仍使用 mipmap-anydpi-v26 + drawable*/ic_launcher_foreground。

void main() {
  throw UnsupportedError(
    'Use: powershell -ExecutionPolicy Bypass -File tools/gen_tv_launcher_assets.ps1',
  );
}
