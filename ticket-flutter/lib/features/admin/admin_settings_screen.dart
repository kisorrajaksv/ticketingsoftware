import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/network/dio_client.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_shell.dart';

class AdminSettingsScreen extends ConsumerStatefulWidget {
  const AdminSettingsScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends ConsumerState<AdminSettingsScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _bioCtrl = TextEditingController();

  final _currentPassCtrl = TextEditingController();
  final _newPassCtrl = TextEditingController();
  final _confirmPassCtrl = TextEditingController();

  bool _savingProfile = false;
  bool _savingPassword = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(authProvider);
    _nameCtrl.text = session.fullName ?? '';
    _bioCtrl.text = session.bio ?? '';
    _loadProfile();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _bioCtrl.dispose();
    _currentPassCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<Map<String, dynamic>>('/auth/me');
      final user = res.data;
      if (user == null || !mounted) return;
      _nameCtrl.text = (user['full_name'] ?? _nameCtrl.text).toString();
      _phoneCtrl.text = (user['phone'] ?? '').toString();
      _bioCtrl.text = (user['bio'] ?? '').toString();
    } catch (_) {}
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.danger : AppColors.sidebarBase,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _saveProfile() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _showSnack('Full name cannot be empty.', isError: true);
      return;
    }

    setState(() => _savingProfile = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.put<Map<String, dynamic>>(
        '/auth/profile',
        data: {
          'full_name': name,
          'phone': _phoneCtrl.text.trim(),
          'bio': _bioCtrl.text.trim(),
        },
      );
      final updatedUser = (res.data?['user'] as Map?)?.cast<String, dynamic>();
      final token = ref.read(authProvider).token;
      if (updatedUser != null && token != null) {
        await ref.read(authProvider.notifier).setLoggedIn(token: token, user: updatedUser);
      }
      _showSnack('Profile updated successfully.');
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  Future<void> _changePassword() async {
    final currentPassword = _currentPassCtrl.text;
    final newPassword = _newPassCtrl.text;
    final confirmPassword = _confirmPassCtrl.text;

    if (currentPassword.isEmpty || newPassword.isEmpty || confirmPassword.isEmpty) {
      _showSnack('All password fields are required.', isError: true);
      return;
    }
    if (newPassword.length < 8) {
      _showSnack('New password must be at least 8 characters.', isError: true);
      return;
    }
    if (newPassword != confirmPassword) {
      _showSnack('New password and confirm password do not match.', isError: true);
      return;
    }

    setState(() => _savingPassword = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.put('/auth/change-password', data: {
        'current_password': currentPassword,
        'new_password': newPassword,
        'confirm_password': confirmPassword,
      });
      _currentPassCtrl.clear();
      _newPassCtrl.clear();
      _confirmPassCtrl.clear();
      _showSnack('Password updated successfully.');
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    } finally {
      if (mounted) setState(() => _savingPassword = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);

    return ResponsiveShell(
      pageTitle: 'Application Settings',
      currentPath: widget.currentPath,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SectionCard(
                  title: 'Profile Information',
                  subtitle: '${session.email ?? ''} • ${session.role ?? 'Admin'}',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(labelText: 'Full Name'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _phoneCtrl,
                        decoration: const InputDecoration(labelText: 'Phone Number'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _bioCtrl,
                        maxLines: 3,
                        decoration: const InputDecoration(labelText: 'Bio / Role Notes'),
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ElevatedButton(
                          onPressed: _savingProfile ? null : _saveProfile,
                          child: _savingProfile
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Save Profile'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  title: 'Workspace Appearance',
                  subtitle: 'Choose Light, Dark, or follow your System theme automatically.',
                  child: SegmentedButton<ThemeMode>(
                    segments: const [
                      ButtonSegment(
                        value: ThemeMode.light,
                        icon: Icon(Icons.wb_sunny_outlined, size: 17),
                        label: Text('Light'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.dark,
                        icon: Icon(Icons.dark_mode_outlined, size: 17),
                        label: Text('Dark'),
                      ),
                      ButtonSegment(
                        value: ThemeMode.system,
                        icon: Icon(Icons.brightness_auto_outlined, size: 17),
                        label: Text('System'),
                      ),
                    ],
                    selected: {session.themeMode},
                    onSelectionChanged: (selection) async {
                      final mode = selection.first;
                      await ref.read(authProvider.notifier).setThemeMode(mode);
                      final themeStr = switch (mode) {
                        ThemeMode.dark => 'dark',
                        ThemeMode.light => 'light',
                        ThemeMode.system => 'system',
                      };
                      try {
                        await ref.read(dioClientProvider).dio.put(
                          '/auth/theme',
                          data: {'theme': themeStr},
                        );
                      } catch (_) {}
                    },
                  ),
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  title: 'Change Password',
                  subtitle: 'Update your account password.',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _currentPassCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'Current Password'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _newPassCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'New Password'),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _confirmPassCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(labelText: 'Confirm New Password'),
                      ),
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: ElevatedButton(
                          onPressed: _savingPassword ? null : _changePassword,
                          child: _savingPassword
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text('Update Password'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _SectionCard(
                  title: 'Backend Connection',
                  subtitle: 'Configured at build/run time via --dart-define=API_BASE=...',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('REST API: ${AppConfig.restBaseUrl}',
                          style: const TextStyle(fontSize: 13)),
                      const SizedBox(height: 4),
                      Text('Socket.IO: ${AppConfig.socketUrl}',
                          style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
          const Divider(height: 22),
          child,
        ],
      ),
    );
  }
}
