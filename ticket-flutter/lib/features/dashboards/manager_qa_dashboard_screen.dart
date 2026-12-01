import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_shell.dart';

class ManagerQaDashboardScreen extends ConsumerStatefulWidget {
  const ManagerQaDashboardScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<ManagerQaDashboardScreen> createState() =>
      _ManagerQaDashboardScreenState();
}

class _ManagerQaDashboardScreenState
    extends ConsumerState<ManagerQaDashboardScreen> {
  bool _loading = true;
  String? _error;
  int _totalProjects = 0;
  int _totalTickets = 0;
  int _totalUsers = 0;
  int _pendingApprovals = 0;
  StreamSubscription<SocketEvent>? _socketSub;

  @override
  void initState() {
    super.initState();
    _fetchStats();
    _listenRealtime();
  }

  void _listenRealtime() {
    final socket = ref.read(socketServiceProvider);
    final userId = ref.read(authProvider).userId;
    socket.connect(userId: userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'ticket_updated', 'ticket_lock_changed'}
          .contains(event.name)) {
        _fetchStats(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    super.dispose();
  }

  Future<void> _fetchStats({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<Map<String, dynamic>>('/admin/dashboard-stats');
      final data = res.data ?? const <String, dynamic>{};
      if (!mounted) return;
      setState(() {
        _totalProjects = (data['totalProjects'] as num?)?.toInt() ?? 0;
        _totalTickets = (data['totalTickets'] as num?)?.toInt() ?? 0;
        _totalUsers = (data['totalUsers'] as num?)?.toInt() ?? 0;
        _pendingApprovals = (data['pendingApprovals'] as num?)?.toInt() ?? 0;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final role = session.role ?? 'Manager';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;

    final kpis = [
      _DashKpi(
        label: 'Total Projects',
        value: '$_totalProjects',
        pill: 'Projects',
        icon: Icons.folder_copy_outlined,
        route: RoleRoutes.getRolePath('/projects', role),
      ),
      _DashKpi(
        label: 'Total Tickets',
        value: '$_totalTickets',
        pill: 'Tickets',
        icon: Icons.confirmation_number_outlined,
        route: RoleRoutes.getRolePath('/tickets', role),
      ),
      _DashKpi(
        label: 'Team Members',
        value: '$_totalUsers',
        pill: 'Users',
        icon: Icons.people_outline,
        route: RoleRoutes.getRolePath('/users', role),
      ),
      _DashKpi(
        label: 'Pending Approvals',
        value: '$_pendingApprovals',
        pill: 'Approvals',
        icon: Icons.pending_actions_outlined,
        route: RoleRoutes.getRolePath('/approvals', role),
      ),
    ];

    final shortcuts = [
      (
        'Projects Catalog',
        'Manage test sheets, docs & locks',
        Icons.folder_copy_outlined,
        RoleRoutes.getRolePath('/projects', role),
      ),
      (
        'Team & Employees',
        'View roles, status & departments',
        Icons.people_outline,
        RoleRoutes.getRolePath('/users', role),
      ),
      (
        'Defect Tickets',
        'Triage & track active bug queue',
        Icons.confirmation_number_outlined,
        RoleRoutes.getRolePath('/tickets', role),
      ),
      (
        'Quality Reports',
        'Review pass rates & team metrics',
        Icons.bar_chart_outlined,
        RoleRoutes.getRolePath('/reports', role),
      ),
      (
        'Approvals & Requests',
        'Sign off testing & change requests',
        Icons.check_box_outlined,
        RoleRoutes.getRolePath('/approvals', role),
      ),
      (
        'Deployment Approval',
        'Authorize staging & production releases',
        Icons.rocket_launch_outlined,
        RoleRoutes.getRolePath('/deployment-approval', role),
      ),
    ];

    return ResponsiveShell(
      pageTitle: '$role Dashboard',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchStats(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border, width: 1),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 640;
                  final info = Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isDark
                              ? AppColors.primary.withValues(alpha: 0.18)
                              : AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.dashboard_outlined,
                          color: AppColors.primary,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: _error != null
                                        ? AppColors.danger
                                        : AppColors.success,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _loading
                                      ? 'QA OPERATIONS • SYNCING'
                                      : _error != null
                                          ? 'QA OPERATIONS • CONNECTION ISSUE'
                                          : 'QA OPERATIONS • CONNECTED',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Good to see you, ${session.displayName}',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '$role workspace overview for Kanavu QA operations.',
                              style: const TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );

                  final refreshBtn = ElevatedButton.icon(
                    onPressed: _loading ? null : () => _fetchStats(),
                    icon: const Icon(Icons.refresh, size: 17),
                    label: Text(_loading ? 'Refreshing...' : 'Refresh Data'),
                  );

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        info,
                        const SizedBox(height: 14),
                        refreshBtn,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: info),
                      const SizedBox(width: 16),
                      refreshBtn,
                    ],
                  );
                },
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: AppColors.danger, size: 19),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.danger,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _fetchStats(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 920) {
                  return Row(
                    children: [
                      for (var i = 0; i < kpis.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(
                          child: _BlueKpiCard(
                            kpi: kpis[i],
                            isDark: isDark,
                            onTap: () => context.go(kpis[i].route),
                          ),
                        ),
                      ],
                    ],
                  );
                }
                final cardWidth = constraints.maxWidth >= 540
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: kpis
                      .map(
                        (k) => SizedBox(
                          width: cardWidth,
                          child: _BlueKpiCard(
                            kpi: k,
                            isDark: isDark,
                            onTap: () => context.go(k.route),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final chartCard = _WorkspaceChartCard(
                  isDark: isDark,
                  projects: _totalProjects,
                  tickets: _totalTickets,
                  users: _totalUsers,
                  approvals: _pendingApprovals,
                );

                final shortcutsCard = Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: border, width: 1),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Operations Shortcuts',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: primaryInk,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Jump directly to any Manager & QA Lead module.',
                        style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 14),
                      for (var i = 0; i < shortcuts.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => context.go(shortcuts[i].$4),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? AppColors.darkSurfaceElevated
                                  : AppColors.canvas,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? AppColors.primary.withValues(alpha: 0.2)
                                        : AppColors.primarySoft,
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Icon(
                                    shortcuts[i].$3,
                                    size: 18,
                                    color: AppColors.primary,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        shortcuts[i].$1,
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: primaryInk,
                                        ),
                                      ),
                                      Text(
                                        shortcuts[i].$2,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                  color: AppColors.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                );

                if (constraints.maxWidth >= 920) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: chartCard),
                      const SizedBox(width: 14),
                      Expanded(flex: 5, child: shortcutsCard),
                    ],
                  );
                }

                return Column(
                  children: [
                    chartCard,
                    const SizedBox(height: 14),
                    shortcutsCard,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DashKpi {
  const _DashKpi({
    required this.label,
    required this.value,
    required this.pill,
    required this.icon,
    required this.route,
  });

  final String label;
  final String value;
  final String pill;
  final IconData icon;
  final String route;
}

class _BlueKpiCard extends StatelessWidget {
  const _BlueKpiCard({
    required this.kpi,
    required this.isDark,
    required this.onTap,
  });

  final _DashKpi kpi;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: IntrinsicHeight(
          child: Row(
            children: [
              Container(width: 3.5, color: AppColors.primary),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: softBlue,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(kpi.icon, color: AppColors.primary, size: 19),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              kpi.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              kpi.value,
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: softBlue,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          kpi.pill,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceChartCard extends StatelessWidget {
  const _WorkspaceChartCard({
    required this.isDark,
    required this.projects,
    required this.tickets,
    required this.users,
    required this.approvals,
  });

  final bool isDark;
  final int projects;
  final int tickets;
  final int users;
  final int approvals;

  @override
  Widget build(BuildContext context) {
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final values = [projects, tickets, users, approvals];
    final maxVal = values.fold<int>(1, (m, v) => v > m ? v : m).toDouble();
    final labels = ['Projects', 'Tickets', 'Users', 'Approvals'];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Workspace Volume Overview',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: primaryInk,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Live counts across projects, tickets, members, and pending approvals.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 22),
          SizedBox(
            height: 250,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: (maxVal * 1.25).clamp(4, double.infinity),
                borderData: FlBorderData(show: false),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) => FlLine(
                    color: border,
                    strokeWidth: 1,
                  ),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      getTitlesWidget: (val, _) => Text(
                        val.toInt().toString(),
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      getTitlesWidget: (val, _) {
                        final idx = val.toInt();
                        if (idx < 0 || idx >= labels.length) {
                          return const SizedBox.shrink();
                        }
                        return Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            labels[idx],
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: [
                  for (var i = 0; i < values.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: [
                        BarChartRodData(
                          toY: values[i].toDouble(),
                          width: 30,
                          color: AppColors.primary,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(8),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
