/// Central environment & endpoint configuration for all target platforms.
///
/// Override at build/run time using:
/// `flutter run --dart-define=API_BASE=https://your-backend.onrender.com --dart-define=SOCKET_URL=https://your-backend.onrender.com`
class AppConfig {
  AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'http://localhost:5000',
  );

  static const String socketUrl = String.fromEnvironment(
    'SOCKET_URL',
    defaultValue: 'http://localhost:5000',
  );

  static const Duration connectTimeout = Duration(seconds: 20);
  static const Duration receiveTimeout = Duration(seconds: 30);

  /// Normalized REST API base URL (always ends with `/api`).
  static String get restBaseUrl {
    final trimmed = apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    return trimmed.endsWith('/api') ? trimmed : '$trimmed/api';
  }

  /// Root server origin without trailing `/api` for media/uploads.
  static String get originUrl {
    final trimmed = apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    return trimmed.endsWith('/api')
        ? trimmed.substring(0, trimmed.length - 4)
        : trimmed;
  }

  /// Resolves relative `/uploads/...` or bare filenames into full URLs.
  static String resolveMediaUrl(String? raw) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return '';
    if (value.startsWith('http://') ||
        value.startsWith('https://') ||
        value.startsWith('data:') ||
        value.startsWith('blob:')) {
      return value;
    }
    if (value.startsWith('/')) {
      return '$originUrl$value';
    }
    return '$originUrl/uploads/tickets/$value';
  }
}
