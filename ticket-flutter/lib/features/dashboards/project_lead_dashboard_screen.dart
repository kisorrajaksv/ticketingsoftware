import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';

class ProjectLeadDashboardScreen extends ConsumerStatefulWidget {
  const ProjectLeadDashboardScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<ProjectLeadDashboardScreen> createState() =>
      _ProjectLeadDashboardScreenState();
}

class _ProjectLeadDashboardScreenState
    extends ConsumerState<ProjectLeadDashboardScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _summary = const {};
  List<Map<String, dynamic>> _projects = [];
  List<Map<String, dynamic>> _tickets = [];
  StreamSubscription<SocketEvent>? _socketSub;

  @override
  void initState() {
    super.initState();
    _fetchData();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'ticket_updated', 'ticket_lock_changed'}
          .contains(event.name)) {
        _fetchData(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    super.dispose();
  }

  Future<void> _fetchData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final results = await Future.wait([
        dio.get<Map<String, dynamic>>('/project-lead/dashboard-stats'),
        dio.get<List<dynamic>>('/admin/tickets'),
      ]);

      final data =
          (results[0].data as Map?)?.cast<String, dynamic>() ?? const {};
      final summary =
          (data['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
      final projList = ((data['projects'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final ticketList = ((results[1].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      if (!mounted) return;
      setState(() {
        _summary = summary;
        _projects = projList;
        _tickets = ticketList;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  int _intVal(String key, [int fallback = 0]) =>
      (_summary[key] as num?)?.toInt() ?? fallback;

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final role = session.role ?? 'Project Lead';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final kpis = [
      ('Assigned Projects', '${_intVal('totalAssignedProjects', _projects.length)}', 'Projects', Icons.folder_copy_outlined, '/projects'),
      ('Test Cases', '${_intVal('totalTestCases')}', 'QA Cases', Icons.fact_check_outlined, '/projects'),
      ('Bug Tickets', '${_intVal('totalBugTickets', _tickets.length)}', 'Tickets', Icons.confirmation_number_outlined, '/tickets'),
      ('Open Bugs', '${_intVal('openTickets')}', 'Open', Icons.error_outline, '/tickets'),
    ];

    return ResponsiveShell(
      pageTitle: 'Project Lead Dashboard',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchData(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: softBlue,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.assignment_ind_outlined,
                      color: AppColors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _loading ? 'PROJECT LEAD • SYNCING' : 'PROJECT LEAD WORKSPACE',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: AppColors.primary,
                          ),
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
                        const Text(
                          'Monitor assigned projects, test execution health, and defect resolution.',
                          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _loading ? null : () => _fetchData(),
                    icon: const Icon(Icons.refresh, size: 17),
                    label: Text(_loading ? 'Refreshing...' : 'Refresh Data'),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                Widget card(({String l, String v, String p, IconData i, String r}) k) {
                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => context.go(RoleRoutes.getRolePath(k.r, role)),
                    child: Container(
                      decoration: BoxDecoration(
                        color: surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: border),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            Container(width: 3.5, color: AppColors.primary),
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: softBlue,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(k.i, color: AppColors.primary, size: 19),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            k.l,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                          Text(
                                            k.v,
                                            style: TextStyle(
                                              fontSize: 20,
                                              fontWeight: FontWeight.w800,
                                              color: primaryInk,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    StatusBadge(label: k.p, tone: BadgeTone.primary),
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

                final mapped = kpis
                    .map((e) => (l: e.$1, v: e.$2, p: e.$3, i: e.$4, r: e.$5))
                    .toList();
                if (constraints.maxWidth >= 920) {
                  return Row(
                    children: [
                      for (var i = 0; i < mapped.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: card(mapped[i])),
                      ],
                    ],
                  );
                }
                final w = constraints.maxWidth >= 540
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: mapped.map((m) => SizedBox(width: w, child: card(m))).toList(),
                );
              },
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Assigned Projects',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: primaryInk,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () =>
                            context.go(RoleRoutes.getRolePath('/projects', role)),
                        child: const Text('Open Projects'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_projects.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 18),
                      child: Center(
                        child: Text(
                          'No projects assigned yet.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < _projects.length; i++) ...[
                      if (i > 0) const Divider(height: 16),
                      Row(
                        children: [
                          StatusBadge(
                            label: (_projects[i]['project_code'] ?? 'PRJ').toString(),
                            tone: BadgeTone.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              (_projects[i]['name'] ?? 'Untitled Project').toString(),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: primaryInk,
                              ),
                            ),
                          ),
                          StatusBadge(
                            label: (_projects[i]['status'] ?? 'Active').toString(),
                            tone: BadgeTone.success,
                          ),
                        ],
                      ),
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
