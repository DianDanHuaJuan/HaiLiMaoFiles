/// Build metadata injected via --dart-define (doc/02 §3.2 core/common).
abstract final class RuntimeBuildInfo {
  static const String appVersion = String.fromEnvironment(
    'WENJIAN_APP_VERSION',
    defaultValue: '1.0.0+1',
  );
  static const String buildSha = String.fromEnvironment(
    'WENJIAN_BUILD_SHA',
    defaultValue: 'dev',
  );
  static const String buildTime = String.fromEnvironment(
    'WENJIAN_BUILD_TIME',
    defaultValue: 'unknown',
  );

  static Map<String, String> toJson() {
    return {
      'appVersion': appVersion,
      'buildSha': buildSha,
      'buildTime': buildTime,
    };
  }
}
