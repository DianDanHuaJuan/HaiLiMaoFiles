enum NasTopRoot {
  /// 共享区（Download/diubangfiles 等）
  fs,
  /// MediaStore 原机图库（扁平）
  library,
}

extension NasTopRootX on NasTopRoot {
  String get id => switch (this) {
        NasTopRoot.fs => 'fs',
        NasTopRoot.library => 'library',
      };

  String get label => switch (this) {
        NasTopRoot.fs => '/fs 共享目录',
        NasTopRoot.library => '/library 原机目录',
      };
}
