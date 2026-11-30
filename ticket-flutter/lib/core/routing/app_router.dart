import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/admin_settings_screen.dart';
import '../../features/admin/admin_users_screen.dart';
import '../../features/auth/login_screen.dart';
import '../../features/dashboards/developer_dashboard_screen.dart';
import '../../features/dashboards/manager_qa_dashboard_screen.dart';
import '../../features/dashboards/project_lead_dashboard_screen.dart';
import '../../features/dashboards/qa_member_dashboard_screen.dart';
import '../../features/projects/project_sheet_screen.dart';
import '../../features/projects/project_workspace_screen.dart';
import '../../features/projects/projects_screen.dart';
import '../../features/tickets/tickets_screen.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';
import '../storage/auth_storage.dart';
import '../theme/app_theme.dart';
import 'role_routes.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final auth = ref.watch(authProvider);

  return GoRouter(
    initialLocation: '/',
    redirect: (context, state) {
      if (!auth.initialized) return null;

      final location = state.matchedLocation;
      final isLoggingIn = location == '/';

      if (!auth.isAuthenticated) {
        return isLoggingIn ? null : '/';
      }

      if (isLoggingIn) {
        return RoleRoutes.getRoleHomeRoute(auth.role);
      }

      if (RoleRoutes.isAdminRole(auth.role) &&
          !location.endsWith('/users') &&
          !location.endsWith('/employees') &&
          !location.endsWith('/settings')) {
        return '/admin/users';
      }

      return null;
    },
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const LoginScreen(),
      ),
      for (final prefix in const [
        '/admin',
        '/manager',
        '/qa-lead',
        '/qa-member',
        '/project-lead',
        '/developer',
      ]) ...[
        GoRoute(
          path: prefix,
          builder: (context, state) {
            if (prefix == '/manager' || prefix == '/qa-lead' || prefix == '/admin') {
              return ManagerQaDashboardScreen(
                currentPath: state.matchedLocation,
              );
            }
            if (prefix == '/qa-member') {
              return QaMemberDashboardScreen(
                currentPath: state.matchedLocation,
              );
            }
            if (prefix == '/project-lead') {
              return ProjectLeadDashboardScreen(
                currentPath: state.matchedLocation,
              );
            }
            if (prefix == '/developer') {
              return DeveloperDashboardScreen(
                currentPath: state.matchedLocation,
              );
            }
            return _ModulePlaceholderScreen(
              title: 'Dashboard',
              owner: 'Crew Member 1',
              currentPath: state.matchedLocation,
              moduleFolder: 'lib/features/dashboards/',
            );
          },
        ),
        GoRoute(
          path: '$prefix/users',
          builder: (context, state) => AdminUsersScreen(
            currentPath: state.matchedLocation,
          ),
        ),
        GoRoute(
          path: '$prefix/employees',
          builder: (context, state) => AdminUsersScreen(
            currentPath: state.matchedLocation,
          ),
        ),
        GoRoute(
          path: '$prefix/projects',
          builder: (context, state) => ProjectsScreen(
            currentPath: state.matchedLocation,
          ),
        ),
        GoRoute(
          path: '$prefix/projects/:projectId',
          builder: (context, state) => ProjectWorkspaceScreen(
            projectId: state.pathParameters['projectId'] ?? '',
            section: 'details',
            currentPath: state.matchedLocation,
          ),
        ),
        GoRoute(
          path: '$prefix/projects/:projectId/:section',
          builder: (context, state) {
            final pid = state.pathParameters['projectId'] ?? '';
            final section = state.pathParameters['section'] ?? 'details';
            if (section == 'sheet') {
              return ProjectSheetScreen(
                projectId: pid,
                currentPath: state.matchedLocation,
              );
            }
            return ProjectWorkspaceScreen(
              projectId: pid,
              section: section,
              currentPath: state.matchedLocation,
            );
          },
        ),
        GoRoute(
          path: '$prefix/tickets',
          builder: (context, state) => TicketsScreen(
            currentPath: state.matchedLocation,
          ),
        ),
        GoRoute(
          path: '$prefix/reports',
          builder: (context, state) => _ModulePlaceholderScreen(
            title: 'Quality & Work Reports',
            owner: 'Crew Member 2',
            currentPath: state.matchedLocation,
            moduleFolder: 'lib/features/reports/',
          ),
        ),
        GoRoute(
          path: '$prefix/approvals',
          builder: (context, state) => _ModulePlaceholderScreen(
            title: 'Approvals & Requests',
            owner: 'Crew Member 2',
            currentPath: state.matchedLocation,
            moduleFolder: 'lib/features/approvals/',
          ),
        ),
        GoRoute(
          path: '$prefix/deployment-approval',
          builder: (context, state) => _ModulePlaceholderScreen(
            title: 'Deployment Approval',
            owner: 'Crew Member 2',
            currentPath: state.matchedLocation,
            moduleFolder: 'lib/features/deployments/',
          ),
        ),
        GoRoute(
          path: '$prefix/settings',
          builder: (context, state) => AdminSettingsScreen(
            currentPath: state.matchedLocation,
          ),
        ),
      ],
    ],
  );
});

class _ModulePlaceholderScreen extends StatelessWidget {
  const _ModulePlaceholderScreen({
    required this.title,
    required this.owner,
    required this.currentPath,
    required this.moduleFolder,
  });

  final String title;
  final String owner;
  final String currentPath;
  final String moduleFolder;

  @override
  Widget build(BuildContext context) {
    return ResponsiveShell(
      pageTitle: title,
      currentPath: currentPath,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StatusBadge(label: owner, tone: BadgeTone.navy),
                  const SizedBox(height: 12),
                  Text(
                    title,
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Module path: $moduleFolder',
                    style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
