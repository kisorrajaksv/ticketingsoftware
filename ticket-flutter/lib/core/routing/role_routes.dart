import 'package:material_ui/material_ui.dart';

class NavItem {
  const NavItem({
    required this.label,
    required this.path,
    required this.icon,
  });

  final String label;
  final String path;
  final IconData icon;
}

class RoleRoutes {
  RoleRoutes._();

  static const Map<String, String> rolePrefixMap = {
    'Admin': '/admin',
    'Super Admin': '/admin',
    'System Admin': '/admin',
    'Administrator': '/admin',
    'Manager': '/manager',
    'QA Lead': '/qa-lead',
    'QA Member': '/qa-member',
    'Project Lead': '/project-lead',
    'Developer': '/developer',
  };

  static bool isAdminRole(String? role) {
    final normalized = (role ?? '').trim().toLowerCase();
    return normalized == 'admin' ||
        normalized == 'super admin' ||
        normalized == 'system admin' ||
        normalized == 'administrator';
  }

  static String getRolePrefix(String? role) {
    final clean = (role ?? '').trim();
    return rolePrefixMap[clean] ?? '/admin';
  }

  static String getRoleHomeRoute(String? role) {
    if (isAdminRole(role)) return '/admin/users';
    return getRolePrefix(role);
  }

  static String getRolePath(String subPath, String? role) {
    final prefix = getRolePrefix(role);
    final stripped = subPath.replaceFirst(
      RegExp(r'^/(admin|manager|qa-lead|qa-member|project-lead|developer)(?=/|$)'),
      '',
    );
    if (stripped.isEmpty || stripped == '/') return prefix;
    return '$prefix${stripped.startsWith('/') ? stripped : '/$stripped'}';
  }

  static List<NavItem> navForRole(String? role) {
    final clean = (role ?? '').trim().toLowerCase();
    final List<NavItem> raw;

    if (isAdminRole(role)) {
      raw = const [
        NavItem(label: 'Employees', path: '/admin/users', icon: Icons.people_outline),
      ];
    } else if (clean == 'project lead') {
      raw = const [
        NavItem(label: 'Dashboard', path: '/project-lead', icon: Icons.dashboard_outlined),
        NavItem(label: 'Projects', path: '/admin/projects', icon: Icons.folder_copy_outlined),
        NavItem(label: 'Bug Tickets', path: '/admin/tickets', icon: Icons.confirmation_number_outlined),
        NavItem(label: 'Reports', path: '/admin/reports', icon: Icons.bar_chart_outlined),
        NavItem(label: 'Application Settings', path: '/admin/settings', icon: Icons.settings_outlined),
      ];
    } else if (clean == 'developer') {
      raw = const [
        NavItem(label: 'Dashboard', path: '/developer', icon: Icons.dashboard_outlined),
        NavItem(label: 'Assigned Tickets', path: '/admin/tickets', icon: Icons.confirmation_number_outlined),
        NavItem(label: 'My Projects', path: '/admin/projects', icon: Icons.folder_copy_outlined),
        NavItem(label: 'Project Reports', path: '/admin/reports', icon: Icons.bar_chart_outlined),
        NavItem(label: 'Application Settings', path: '/admin/settings', icon: Icons.settings_outlined),
      ];
    } else if (clean == 'qa member') {
      raw = const [
        NavItem(label: 'Dashboard', path: '/qa-member', icon: Icons.dashboard_outlined),
        NavItem(label: 'Projects', path: '/admin/projects', icon: Icons.folder_copy_outlined),
        NavItem(label: 'Tickets', path: '/admin/tickets', icon: Icons.confirmation_number_outlined),
        NavItem(label: 'Reports', path: '/admin/reports', icon: Icons.bar_chart_outlined),
        NavItem(label: 'Application Settings', path: '/admin/settings', icon: Icons.settings_outlined),
      ];
    } else {
      // Manager & QA Lead
      raw = const [
        NavItem(label: 'Dashboard', path: '/admin', icon: Icons.dashboard_outlined),
        NavItem(label: 'Projects', path: '/admin/projects', icon: Icons.folder_copy_outlined),
        NavItem(label: 'Users', path: '/admin/users', icon: Icons.people_outline),
        NavItem(label: 'Tickets', path: '/admin/tickets', icon: Icons.confirmation_number_outlined),
        NavItem(label: 'Reports', path: '/admin/reports', icon: Icons.bar_chart_outlined),
        NavItem(label: 'Approvals & Requests', path: '/admin/approvals', icon: Icons.check_box_outlined),
        NavItem(label: 'Deployment Approval', path: '/admin/deployment-approval', icon: Icons.rocket_launch_outlined),
        NavItem(label: 'Application Settings', path: '/admin/settings', icon: Icons.settings_outlined),
      ];
    }

    return raw
        .map((item) => NavItem(
              label: item.label,
              path: getRolePath(item.path, role),
              icon: item.icon,
            ))
        .toList();
  }
}
