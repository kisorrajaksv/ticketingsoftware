import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import 'confirm_dialog.dart';

class ResponsiveShell extends ConsumerStatefulWidget {
  const ResponsiveShell({
    super.key,
    required this.pageTitle,
    required this.currentPath,
    required this.child,
  });

  final String pageTitle;
  final String currentPath;
  final Widget child;

  @override
  ConsumerState<ResponsiveShell> createState() => _ResponsiveShellState();
}

class _ResponsiveShellState extends ConsumerState<ResponsiveShell> {
  bool _collapsed = false;

  Future<void> _handleSignOut() async {
    final confirmed = await showConfirmDialog(
      context,
      title: 'Confirm Sign Out',
      message: 'End your active workspace session and return to sign in?',
      confirmLabel: 'Sign Out',
      cancelLabel: 'Stay Signed In',
      destructive: true,
      icon: Icons.logout,
    );
    if (!confirmed) return;
    await ref.read(authProvider.notifier).logout();
    if (mounted) {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final navItems = RoleRoutes.navForRole(session.role);
    final width = MediaQuery.sizeOf(context).width;
    final isMobile = width < 720;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (isMobile) {
      return Scaffold(
        backgroundColor: isDark ? AppColors.darkCanvas : AppColors.canvas,
        appBar: AppBar(
          title: Text(
            widget.pageTitle,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          actions: [
            _ThemeModeMenuButton(
              themeMode: session.themeMode,
              isDark: isDark,
              compact: true,
              onSelect: (mode) => ref.read(authProvider.notifier).setThemeMode(mode),
            ),
            IconButton(
              tooltip: 'Sign Out',
              icon: const Icon(Icons.logout),
              onPressed: _handleSignOut,
            ),
          ],
        ),
        drawer: Drawer(
          backgroundColor: AppColors.sidebarBase,
          child: _SidebarContent(
            session: session,
            navItems: navItems,
            currentPath: widget.currentPath,
            collapsed: false,
            onNavigate: (path) {
              Navigator.of(context).pop();
              context.go(path);
            },
            onSignOut: _handleSignOut,
          ),
        ),
        body: widget.child,
      );
    }

    final sidebarWidth = _collapsed ? 78.0 : 244.0;

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkCanvas : AppColors.canvas,
      body: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 130),
              curve: Curves.easeOutCubic,
              width: sidebarWidth,
              clipBehavior: Clip.hardEdge,
              decoration: BoxDecoration(
                color: AppColors.sidebarBase,
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.sidebarBase.withValues(alpha: 0.14),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: RepaintBoundary(
                child: _SidebarContent(
                  session: session,
                  navItems: navItems,
                  currentPath: widget.currentPath,
                  collapsed: _collapsed,
                  onToggleCollapse: () => setState(() => _collapsed = !_collapsed),
                  onNavigate: (path) => context.go(path),
                  onSignOut: _handleSignOut,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                children: [
                  _DesktopTopNavbar(
                    session: session,
                    isDark: isDark,
                    onSelectThemeMode: (mode) => ref.read(authProvider.notifier).setThemeMode(mode),
                    onSignOut: _handleSignOut,
                    onOpenSettings: () => context.go(
                      RoleRoutes.getRolePath('/settings', session.role),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(child: RepaintBoundary(child: widget.child)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeModeMenuButton extends StatelessWidget {
  const _ThemeModeMenuButton({
    required this.themeMode,
    required this.isDark,
    required this.compact,
    required this.onSelect,
  });

  final ThemeMode themeMode;
  final bool isDark;
  final bool compact;
  final ValueChanged<ThemeMode> onSelect;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String label, Color iconColor) = switch (themeMode) {
      ThemeMode.light => (Icons.wb_sunny_outlined, 'Light', AppColors.warning),
      ThemeMode.dark => (Icons.dark_mode_outlined, 'Dark', Colors.amber),
      ThemeMode.system => (Icons.brightness_auto_outlined, 'System', AppColors.primary),
    };

    return PopupMenuButton<ThemeMode>(
      tooltip: 'Theme: $label',
      initialValue: themeMode,
      offset: const Offset(0, 44),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onSelected: onSelect,
      itemBuilder: (_) => [
        _buildMenuItem(ThemeMode.light, Icons.wb_sunny_outlined, 'Light', AppColors.warning),
        _buildMenuItem(ThemeMode.dark, Icons.dark_mode_outlined, 'Dark', Colors.amber),
        _buildMenuItem(
          ThemeMode.system,
          Icons.brightness_auto_outlined,
          'System (${isDark ? 'Dark' : 'Light'})',
          AppColors.primary,
        ),
      ],
      child: compact
          ? Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(icon, size: 20, color: iconColor),
            )
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: iconColor),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.keyboard_arrow_down,
                    size: 15,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
    );
  }

  PopupMenuItem<ThemeMode> _buildMenuItem(
    ThemeMode mode,
    IconData icon,
    String text,
    Color iconColor,
  ) {
    final selected = themeMode == mode;
    return PopupMenuItem<ThemeMode>(
      value: mode,
      child: Row(
        children: [
          Icon(icon, size: 17, color: iconColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          if (selected) const Icon(Icons.check, size: 16, color: AppColors.primary),
        ],
      ),
    );
  }
}

class _DesktopTopNavbar extends StatefulWidget {
  const _DesktopTopNavbar({
    required this.session,
    required this.isDark,
    required this.onSelectThemeMode,
    required this.onSignOut,
    required this.onOpenSettings,
  });

  final AuthSession session;
  final bool isDark;
  final ValueChanged<ThemeMode> onSelectThemeMode;
  final VoidCallback onSignOut;
  final VoidCallback onOpenSettings;

  @override
  State<_DesktopTopNavbar> createState() => _DesktopTopNavbarState();
}

class _DesktopTopNavbarState extends State<_DesktopTopNavbar> {
  late DateTime _now;
  Timer? _clockTimer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'U';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final dateStr = DateFormat('EEE, MMM d, yyyy').format(_now);
    final timeStr = DateFormat('h:mm a').format(_now);

    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: widget.isDark ? AppColors.darkSurface : AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: widget.isDark ? AppColors.darkBorder : AppColors.border,
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: widget.isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: widget.isDark ? AppColors.darkBorder : AppColors.border,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.calendar_today_outlined, size: 13.5, color: AppColors.textSecondary),
                const SizedBox(width: 6),
                Text(
                  dateStr,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: widget.isDark ? Colors.white70 : AppColors.textPrimary,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 7),
                  child: Text('•', style: TextStyle(color: AppColors.textSecondary)),
                ),
                const Icon(Icons.schedule, size: 13.5, color: AppColors.primary),
                const SizedBox(width: 5),
                Text(
                  timeStr,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(width: 7),
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(
                    color: AppColors.success,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          ),
          const Spacer(),
          _ThemeModeMenuButton(
            themeMode: widget.session.themeMode,
            isDark: widget.isDark,
            compact: false,
            onSelect: widget.onSelectThemeMode,
          ),
          const SizedBox(width: 10),
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: widget.isDark ? AppColors.darkSurfaceElevated : AppColors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: widget.isDark ? AppColors.darkBorder : AppColors.border,
              ),
            ),
            child: IconButton(
              padding: EdgeInsets.zero,
              tooltip: 'Notifications',
              icon: const Icon(Icons.notifications_none_outlined, size: 18),
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('No new notifications.'),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
              },
            ),
          ),
          const SizedBox(width: 10),
          PopupMenuButton<String>(
            tooltip: 'Account Menu',
            offset: const Offset(0, 50),
            color: widget.isDark ? AppColors.darkSurface : AppColors.surface,
            elevation: 8,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(
                color: widget.isDark ? AppColors.darkBorder : AppColors.border,
              ),
            ),
            onSelected: (value) {
              if (value == 'settings') widget.onOpenSettings();
              if (value == 'logout') widget.onSignOut();
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                enabled: false,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _initials(widget.session.displayName),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.session.displayName,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: widget.isDark ? Colors.white : AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.session.email ?? '',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: widget.isDark
                                ? AppColors.primary.withValues(alpha: 0.2)
                                : AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: widget.isDark
                                  ? AppColors.primary.withValues(alpha: 0.5)
                                  : AppColors.primaryBorder,
                            ),
                          ),
                          child: Text(
                            widget.session.role ?? 'Member',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const PopupMenuDivider(height: 1),
              if (!RoleRoutes.isAdminRole(widget.session.role))
                const PopupMenuItem(
                  value: 'settings',
                  child: Row(
                    children: [
                      Icon(Icons.settings_outlined, size: 18),
                      SizedBox(width: 10),
                      Text('Application Settings', style: TextStyle(fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
              const PopupMenuItem(
                value: 'logout',
                child: Row(
                  children: [
                    Icon(Icons.logout, size: 18, color: AppColors.danger),
                    SizedBox(width: 10),
                    Text(
                      'Sign out',
                      style: TextStyle(
                        color: AppColors.danger,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: widget.isDark ? AppColors.darkSurfaceElevated : AppColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.isDark ? AppColors.darkBorder : AppColors.border,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _initials(widget.session.displayName),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.session.displayName,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                      Text(
                        widget.session.role ?? 'Member',
                        style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(width: 6),
                  const Icon(Icons.keyboard_arrow_down, size: 16, color: AppColors.textSecondary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarContent extends StatelessWidget {
  const _SidebarContent({
    required this.session,
    required this.navItems,
    required this.currentPath,
    required this.collapsed,
    required this.onNavigate,
    required this.onSignOut,
    this.onToggleCollapse,
  });

  final AuthSession session;
  final List<NavItem> navItems;
  final String currentPath;
  final bool collapsed;
  final ValueChanged<String> onNavigate;
  final VoidCallback onSignOut;
  final VoidCallback? onToggleCollapse;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(collapsed ? 12 : 16, 18, 12, 16),
            child: Row(
              mainAxisAlignment:
                  collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                ClipOval(
                  child: Image.asset(
                    'assets/images/kanavu_logo.png',
                    width: 34,
                    height: 34,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        color: AppColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.layers, color: Colors.white, size: 18),
                    ),
                  ),
                ),
                if (!collapsed) ...[
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Kanavu QA',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              itemCount: navItems.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final item = navItems[index];
                final active = currentPath == item.path;
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => onNavigate(item.path),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: collapsed ? 0 : 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: active ? AppColors.activeNavPill : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment:
                          collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
                      children: [
                        Icon(
                          item.icon,
                          size: 19,
                          color: active ? AppColors.primary : AppColors.textSecondary,
                        ),
                        if (!collapsed) ...[
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? Colors.white : const Color(0xFFCBD5E1),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: onToggleCollapse != null
                ? InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onToggleCollapse,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: collapsed ? 0 : 12,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.activeNavPill.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            collapsed
                                ? Icons.keyboard_double_arrow_right
                                : Icons.keyboard_double_arrow_left,
                            size: 17,
                            color: AppColors.primary,
                          ),
                          if (!collapsed) ...[
                            const SizedBox(width: 8),
                            const Flexible(
                              child: Text(
                                'Collapse Sidebar',
                                maxLines: 1,
                                overflow: TextOverflow.clip,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                : InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onSignOut,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                      child: const Row(
                        children: [
                          Icon(Icons.logout, size: 19, color: AppColors.danger),
                          SizedBox(width: 10),
                          Text(
                            'Sign Out',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
