import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/dio_client.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';

enum _AuthView { login, resetOtp, setPassword }

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _forgotEmailController = TextEditingController();
  final _otpController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  _AuthView _authView = _AuthView.login;
  bool _showPassword = false;
  bool _showNewPassword = false;
  bool _showConfirmPassword = false;
  bool _isLoading = false;
  bool _forgotLoading = false;
  bool _otpSent = false;
  int _resendSeconds = 0;
  Timer? _resendTimer;

  String? _emailError;
  String? _passwordError;
  String? _serverError;
  String? _loginNotice;
  String? _forgotError;

  static final _emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _forgotEmailController.dispose();
    _otpController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _startResendCountdown() {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = 59);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        timer.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds -= 1);
      }
    });
  }

  String? _validateStrongPassword(String value, String label) {
    if (value.isEmpty) return '$label is required.';
    if (value.length < 8) return '$label must be at least 8 characters.';
    if (!RegExp(r'[A-Za-z]').hasMatch(value) || !RegExp(r'\d').hasMatch(value)) {
      return '$label must include both letters and numbers.';
    }
    return null;
  }

  Future<void> _handleLogin() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    String? emailErr;
    String? passErr;
    if (email.isEmpty) {
      emailErr = 'Please enter your email address.';
    } else if (!_emailRegex.hasMatch(email)) {
      emailErr = 'Please enter a valid email format.';
    }
    if (password.isEmpty) {
      passErr = 'Please enter your password.';
    }

    setState(() {
      _emailError = emailErr;
      _passwordError = passErr;
      _serverError = null;
      _loginNotice = null;
    });

    if (emailErr != null || passErr != null) return;

    setState(() => _isLoading = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      final response = await dio.post<Map<String, dynamic>>(
        '/login',
        data: {'email': email, 'password': password},
      );

      final data = response.data ?? const <String, dynamic>{};
      final token = data['token']?.toString() ?? '';
      final user = (data['user'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};

      if (token.isEmpty) {
        setState(() => _serverError = 'Authentication token missing from server response.');
        return;
      }

      await ref.read(authProvider.notifier).setLoggedIn(token: token, user: user);

      if (!mounted) return;
      context.go(RoleRoutes.getRoleHomeRoute(user['role']?.toString()));
    } catch (err) {
      final apiErr = DioClient.parseError(err);
      setState(() => _serverError = apiErr.message);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _openForgotView() {
    _forgotEmailController.text = _emailController.text.trim();
    _otpController.clear();
    _newPasswordController.clear();
    _confirmPasswordController.clear();
    setState(() {
      _authView = _AuthView.resetOtp;
      _otpSent = false;
      _forgotError = null;
      _loginNotice = null;
      _showNewPassword = false;
      _showConfirmPassword = false;
    });
  }

  void _backToLogin() {
    if (_forgotLoading) return;
    setState(() {
      _forgotError = null;
      _authView = _AuthView.login;
    });
  }

  Future<void> _handleSendCode() async {
    final cleanEmail = _forgotEmailController.text.trim();
    if (cleanEmail.isEmpty) {
      setState(() => _forgotError = 'Please enter your registered email address.');
      return;
    }
    if (!_emailRegex.hasMatch(cleanEmail)) {
      setState(() => _forgotError = 'Please enter a valid email format.');
      return;
    }

    setState(() {
      _forgotError = null;
      _forgotLoading = true;
    });

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.post('/forgot-password/send-code', data: {'email': cleanEmail});
      _otpController.clear();
      setState(() => _otpSent = true);
      _startResendCountdown();
    } catch (err) {
      setState(() => _forgotError = DioClient.parseError(err).message);
    } finally {
      if (mounted) setState(() => _forgotLoading = false);
    }
  }

  Future<void> _handleVerifyOtp() async {
    final cleanEmail = _forgotEmailController.text.trim();
    final code = _otpController.text.trim();
    if (code.length != 6 || !RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _forgotError = 'Please enter the 6-digit verification code sent to your email.');
      return;
    }

    setState(() {
      _forgotError = null;
      _forgotLoading = true;
    });

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.post('/forgot-password/verify-code', data: {
        'email': cleanEmail,
        'code': code,
      });
      setState(() => _authView = _AuthView.setPassword);
    } catch (err) {
      setState(() => _forgotError = DioClient.parseError(err).message);
    } finally {
      if (mounted) setState(() => _forgotLoading = false);
    }
  }

  Future<void> _handleResetPassword() async {
    final cleanEmail = _forgotEmailController.text.trim();
    final code = _otpController.text.trim();
    final newPass = _newPasswordController.text;
    final confirmPass = _confirmPasswordController.text;

    final passErr = _validateStrongPassword(newPass, 'New password');
    if (passErr != null) {
      setState(() => _forgotError = passErr);
      return;
    }
    if (confirmPass.isEmpty) {
      setState(() => _forgotError = 'Please confirm your new password.');
      return;
    }
    if (newPass != confirmPass) {
      setState(() => _forgotError = 'New password and confirm password do not match.');
      return;
    }

    setState(() {
      _forgotError = null;
      _forgotLoading = true;
    });

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.post('/forgot-password/verify', data: {
        'email': cleanEmail,
        'code': code,
        'new_password': newPass,
        'confirm_password': confirmPass,
      });
      _emailController.text = cleanEmail;
      _passwordController.clear();
      setState(() {
        _serverError = null;
        _loginNotice = 'Password reset successful! Sign in with your new password.';
        _authView = _AuthView.login;
      });
    } catch (err) {
      setState(() => _forgotError = DioClient.parseError(err).message);
    } finally {
      if (mounted) setState(() => _forgotLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 900;

    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: isWide
          ? Row(
              children: [
                const Expanded(flex: 11, child: _KanavuHeroPane()),
                Expanded(
                  flex: 10,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(32),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 430),
                        child: _buildAuthCard(),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 430),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const _CompactBrandHeader(),
                      const SizedBox(height: 20),
                      _buildAuthCard(),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildAuthCard() {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border, width: 1),
        boxShadow: [
          BoxShadow(
            color: AppColors.sidebarBase.withValues(alpha: 0.06),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: switch (_authView) {
        _AuthView.login => _buildLoginForm(),
        _AuthView.resetOtp => _buildResetOtpForm(),
        _AuthView.setPassword => _buildSetPasswordForm(),
      },
    );
  }

  Widget _buildLoginForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'Welcome back',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Sign in to your Kanavu QA workspace account.',
          style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 22),
        if (_loginNotice != null) ...[
          _AlertBanner(message: _loginNotice!, isError: false),
          const SizedBox(height: 16),
        ],
        if (_serverError != null) ...[
          _AlertBanner(message: _serverError!, isError: true),
          const SizedBox(height: 16),
        ],
        const Text(
          'Work Email',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          onChanged: (_) {
            if (_emailError != null || _serverError != null) {
              setState(() {
                _emailError = null;
                _serverError = null;
              });
            }
          },
          decoration: InputDecoration(
            hintText: 'name@company.com',
            prefixIcon: const Icon(Icons.mail_outline, size: 19, color: AppColors.textSecondary),
            errorText: _emailError,
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Password',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            TextButton(
              onPressed: _isLoading ? null : _openForgotView,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text(
                'Forgot password?',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _passwordController,
          obscureText: !_showPassword,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _handleLogin(),
          onChanged: (_) {
            if (_passwordError != null || _serverError != null) {
              setState(() {
                _passwordError = null;
                _serverError = null;
              });
            }
          },
          decoration: InputDecoration(
            hintText: 'Enter your password',
            prefixIcon: const Icon(Icons.lock_outline, size: 19, color: AppColors.textSecondary),
            suffixIcon: IconButton(
              tooltip: _showPassword ? 'Hide password' : 'Show password',
              icon: Icon(
                _showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                size: 19,
                color: AppColors.textSecondary,
              ),
              onPressed: () => setState(() => _showPassword = !_showPassword),
            ),
            errorText: _passwordError,
          ),
        ),
        const SizedBox(height: 22),
        SizedBox(
          height: 46,
          child: ElevatedButton(
            onPressed: _isLoading ? null : _handleLogin,
            child: _isLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  )
                : const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('Sign In to Workspace'),
                        SizedBox(width: 8),
                        Icon(Icons.arrow_forward, size: 18),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildResetOtpForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _backToLogin,
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            icon: const Icon(Icons.arrow_back, size: 17),
            label: const Text('Back to Sign In'),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Reset Password',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _otpSent
              ? 'Enter the 6-digit verification code sent to your email.'
              : 'Enter your registered email address to receive a 6-digit code.',
          style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 18),
        if (_forgotError != null) ...[
          _AlertBanner(message: _forgotError!, isError: true),
          const SizedBox(height: 14),
        ],
        TextField(
          controller: _forgotEmailController,
          enabled: !_otpSent && !_forgotLoading,
          keyboardType: TextInputType.emailAddress,
          decoration: const InputDecoration(
            labelText: 'Registered Email',
            hintText: 'name@company.com',
            prefixIcon: Icon(Icons.mail_outline, size: 19, color: AppColors.textSecondary),
          ),
        ),
        if (_otpSent) ...[
          const SizedBox(height: 14),
          TextField(
            controller: _otpController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: '6-Digit Verification Code',
              hintText: '123456',
              counterText: '',
              prefixIcon: Icon(Icons.pin_outlined, size: 19, color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: (_resendSeconds > 0 || _forgotLoading) ? null : _handleSendCode,
              child: Text(
                _resendSeconds > 0 ? 'Resend code in ${_resendSeconds}s' : 'Resend verification code',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          height: 46,
          child: ElevatedButton(
            onPressed: _forgotLoading ? null : (_otpSent ? _handleVerifyOtp : _handleSendCode),
            child: _forgotLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  )
                : Text(_otpSent ? 'Verify Code' : 'Send Verification Code'),
          ),
        ),
      ],
    );
  }

  Widget _buildSetPasswordForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _backToLogin,
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            icon: const Icon(Icons.arrow_back, size: 17),
            label: const Text('Back to Sign In'),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Set New Password',
          style: TextStyle(
            fontSize: 21,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Use at least 8 characters with both letters and numbers.',
          style: TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 18),
        if (_forgotError != null) ...[
          _AlertBanner(message: _forgotError!, isError: true),
          const SizedBox(height: 14),
        ],
        TextField(
          controller: _newPasswordController,
          obscureText: !_showNewPassword,
          decoration: InputDecoration(
            labelText: 'New Password',
            prefixIcon: const Icon(Icons.lock_outline, size: 19, color: AppColors.textSecondary),
            suffixIcon: IconButton(
              icon: Icon(
                _showNewPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                size: 19,
                color: AppColors.textSecondary,
              ),
              onPressed: () => setState(() => _showNewPassword = !_showNewPassword),
            ),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _confirmPasswordController,
          obscureText: !_showConfirmPassword,
          decoration: InputDecoration(
            labelText: 'Confirm Password',
            prefixIcon: const Icon(Icons.lock_outline, size: 19, color: AppColors.textSecondary),
            suffixIcon: IconButton(
              icon: Icon(
                _showConfirmPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                size: 19,
                color: AppColors.textSecondary,
              ),
              onPressed: () => setState(() => _showConfirmPassword = !_showConfirmPassword),
            ),
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          height: 46,
          child: ElevatedButton(
            onPressed: _forgotLoading ? null : _handleResetPassword,
            child: _forgotLoading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  )
                : const Text('Update Password'),
          ),
        ),
      ],
    );
  }
}

class _KanavuHeroPane extends StatelessWidget {
  const _KanavuHeroPane();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.sidebarBase,
      padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.activeNavPill,
                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.25),
                      blurRadius: 32,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: ClipOval(
                  child: Image.asset(
                    'assets/images/kanavu_logo.png',
                    width: 96,
                    height: 96,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox(
                      width: 96,
                      height: 96,
                      child: Icon(Icons.layers, color: Colors.white, size: 42),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 28),
              const Text(
                'Kanavu QA',
                style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Quality management, live test execution sheets, defect ticketing, and release approvals in one unified workspace.',
                style: TextStyle(
                  fontSize: 15,
                  height: 1.55,
                  color: Color(0xFFCBD5E1),
                ),
              ),
              const SizedBox(height: 30),
              const _FeatureBullet(
                icon: Icons.people_outline,
                text: 'Role-based Admin, QA Lead, Developer & Project Lead consoles',
              ),
              const SizedBox(height: 12),
              const _FeatureBullet(
                icon: Icons.grid_on_outlined,
                text: 'Live collaborative QA test sheets with instant ticket raising',
              ),
              const SizedBox(height: 12),
              const _FeatureBullet(
                icon: Icons.verified_user_outlined,
                text: 'End-to-end defect triage, verification & deployment sign-off',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureBullet extends StatelessWidget {
  const _FeatureBullet({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: AppColors.activeNavPill,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 17, color: AppColors.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 13.5, color: Color(0xFFE2E8F0)),
          ),
        ),
      ],
    );
  }
}

class _CompactBrandHeader extends StatelessWidget {
  const _CompactBrandHeader();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ClipOval(
          child: Image.asset(
            'assets/images/kanavu_logo.png',
            width: 72,
            height: 72,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox(
              width: 72,
              height: 72,
              child: Icon(Icons.layers, color: AppColors.primary, size: 36),
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Kanavu QA',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }
}

class _AlertBanner extends StatelessWidget {
  const _AlertBanner({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final bg = isError ? AppColors.dangerSoft : AppColors.successSoft;
    final fg = isError ? AppColors.danger : AppColors.success;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(isError ? Icons.error_outline : Icons.check_circle_outline, size: 18, color: fg),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg),
            ),
          ),
        ],
      ),
    );
  }
}
