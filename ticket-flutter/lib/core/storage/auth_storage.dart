import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuthSession {
  const AuthSession({
    this.token,
    this.userId,
    this.email,
    this.fullName,
    this.role,
    this.department,
    this.bio,
    this.avatar,
    this.themeMode = ThemeMode.system,
    this.initialized = false,
  });

  final String? token;
  final String? userId;
  final String? email;
  final String? fullName;
  final String? role;
  final String? department;
  final String? bio;
  final String? avatar;
  final ThemeMode themeMode;
  final bool initialized;

  bool get isAuthenticated => token != null && token!.trim().isNotEmpty;

  String get displayName {
    if (fullName != null && fullName!.trim().isNotEmpty) return fullName!.trim();
    if (email != null && email!.contains('@')) return email!.split('@').first;
    return role ?? 'Member';
  }

  AuthSession copyWith({
    String? token,
    String? userId,
    String? email,
    String? fullName,
    String? role,
    String? department,
    String? bio,
    String? avatar,
    ThemeMode? themeMode,
    bool? initialized,
    bool clearAuth = false,
  }) {
    if (clearAuth) {
      return AuthSession(
        themeMode: themeMode ?? this.themeMode,
        initialized: initialized ?? this.initialized,
      );
    }
    return AuthSession(
      token: token ?? this.token,
      userId: userId ?? this.userId,
      email: email ?? this.email,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      department: department ?? this.department,
      bio: bio ?? this.bio,
      avatar: avatar ?? this.avatar,
      themeMode: themeMode ?? this.themeMode,
      initialized: initialized ?? this.initialized,
    );
  }
}

class AuthStorage {
  AuthStorage._();

  static const _secureStorage = FlutterSecureStorage();
  static const _kToken = 'auth_token';
  static const _kUserId = 'user_id';
  static const _kUserEmail = 'user_email';
  static const _kUserName = 'user_name';
  static const _kUserRole = 'user_role';
  static const _kUserDept = 'user_department';
  static const _kUserBio = 'user_bio';
  static const _kUserAvatar = 'user_avatar';
  static const _kTheme = 'workspace_theme';

  static Future<AuthSession> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    String? token;
    try {
      token = await _secureStorage.read(key: _kToken);
    } catch (_) {
      token = prefs.getString(_kToken);
    }

    final savedTheme = prefs.getString(_kTheme);
    final themeMode = switch (savedTheme) {
      'dark' => ThemeMode.dark,
      'light' => ThemeMode.light,
      'system' => ThemeMode.system,
      _ => ThemeMode.system,
    };

    return AuthSession(
      token: token,
      userId: prefs.getString(_kUserId),
      email: prefs.getString(_kUserEmail),
      fullName: prefs.getString(_kUserName),
      role: prefs.getString(_kUserRole),
      department: prefs.getString(_kUserDept),
      bio: prefs.getString(_kUserBio),
      avatar: prefs.getString(_kUserAvatar),
      themeMode: themeMode,
      initialized: true,
    );
  }

  static Future<void> saveLogin({
    required String token,
    required Map<String, dynamic> user,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await _secureStorage.write(key: _kToken, value: token);
    } catch (_) {
      await prefs.setString(_kToken, token);
    }

    await prefs.setString(_kUserId, '${user['id'] ?? ''}');
    await prefs.setString(_kUserEmail, '${user['email'] ?? ''}');
    await prefs.setString(_kUserName, '${user['full_name'] ?? ''}');
    await prefs.setString(_kUserRole, '${user['role'] ?? 'QA Member'}');
    await prefs.setString(_kUserDept, '${user['department'] ?? ''}');
    await prefs.setString(_kUserBio, '${user['bio'] ?? ''}');

    final avatar = user['avatar']?.toString() ?? '';
    if (avatar.isNotEmpty) {
      await prefs.setString(_kUserAvatar, avatar);
    } else {
      await prefs.remove(_kUserAvatar);
    }

    if (user['theme'] == 'dark' || user['theme'] == 'light' || user['theme'] == 'system') {
      await prefs.setString(_kTheme, user['theme'].toString());
    }
  }

  static Future<void> saveTheme(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    final value = switch (mode) {
      ThemeMode.dark => 'dark',
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
    };
    await prefs.setString(_kTheme, value);
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      await _secureStorage.delete(key: _kToken);
    } catch (_) {}
    for (final key in [
      _kToken,
      _kUserId,
      _kUserEmail,
      _kUserName,
      _kUserRole,
      _kUserDept,
      _kUserBio,
      _kUserAvatar,
    ]) {
      await prefs.remove(key);
    }
  }
}

class AuthController extends Notifier<AuthSession> {
  @override
  AuthSession build() {
    _hydrate();
    return const AuthSession();
  }

  Future<void> _hydrate() async {
    final loaded = await AuthStorage.loadSession();
    state = loaded;
  }

  Future<void> setLoggedIn({
    required String token,
    required Map<String, dynamic> user,
  }) async {
    await AuthStorage.saveLogin(token: token, user: user);
    state = await AuthStorage.loadSession();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await AuthStorage.saveTheme(mode);
    state = state.copyWith(themeMode: mode);
  }

  Future<void> toggleTheme() async {
    final next = switch (state.themeMode) {
      ThemeMode.light => ThemeMode.dark,
      ThemeMode.dark => ThemeMode.system,
      ThemeMode.system => ThemeMode.light,
    };
    await setThemeMode(next);
  }

  Future<void> logout() async {
    await AuthStorage.clearSession();
    state = state.copyWith(clearAuth: true, initialized: true);
  }
}

final authProvider = NotifierProvider<AuthController, AuthSession>(AuthController.new);
