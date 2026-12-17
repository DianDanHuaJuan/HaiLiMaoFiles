/// TV 壳侧栏焦点桥：内容区在独立 [Navigator]/[FocusScope] 内，
/// dpad 跨 scope 找不到侧栏，左键撞墙时由 [Dpad.onBlockedMove] 回调切回。
class TvShellNavBridge {
  TvShellNavBridge._();

  static void Function()? _focusSideNav;

  /// 由 [TvShellPage] 注册 / 注销。
  static set focusSideNav(void Function()? callback) {
    _focusSideNav = callback;
  }

  static void requestSideNavFocus() {
    _focusSideNav?.call();
  }
}
