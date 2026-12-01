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

class DeveloperDashboardScreen extends ConsumerStatefulWidget {
  const DeveloperDashboardScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<DeveloperDashboardScreen> createState() =>
      _DeveloperDashboardScreenState();
}

class _DeveloperDashboardScreenState
    extends ConsumerState<DeveloperDashboardScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _stats = const {};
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
        dio.get<Map<String, dynamic>>('/developer/dashboard-stats'),
        dio.get<List<dynamic>>('/admin/tickets'),
      ]);

      final statsData =
          (results[0].data as Map?)?.cast<String, dynamic>() ?? const {};
      final ticketList = ((results[1].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      if (!mounted) return;
      setState(() {
        _stats = statsData;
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

  BadgeTone _statusTone(String status) {
    final s = status.toLowerCase();
    if (s == 'resolved' || s == 'closed' || s == 'verified') return BadgeTone.success;
    if (s == 'in progress') return BadgeTone.warning;
    if (s == 'open' || s == 'reopened') return BadgeTone.danger;
    return BadgeTone.primary;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final role = session.role ?? 'Developer';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final summary = (_stats['summary'] as Map?)?.cast<String, dynamic>() ?? const {};
    final projects = ((_stats['projects'] as List?) ?? const []).length;
    final openOrInProgress = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'open' || s == 'in progress' || s == 'reopened';
    }).length;
    final resolvedCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'resolved' || s == 'closed' || s == 'verified';
    }).length;

    final kpis = [
      ('Assigned Tickets', '${(summary['totalTickets'] as num?)?.toInt() ?? _tickets.length}', 'Queue', Icons.confirmation_number_outlined, '/tickets'),
      ('In Progress / Open', '$openOrInProgress', 'Active', Icons.build_circle_outlined, '/tickets'),
      ('Resolved Fixes', '$resolvedCount', 'Resolved', Icons.check_circle_outline, '/tickets'),
      ('My Projects', '${(summary['totalProjects'] as num?)?.toInt() ?? projects}', 'Projects', Icons.folder_copy_outlined, '/projects'),
    ];

    final queue = _tickets.take(8).toList();

    return ResponsiveShell(
      pageTitle: 'Developer Dashboard',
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
                      Icons.code,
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
                          _loading ? 'DEVELOPER • SYNCING' : 'DEVELOPER WORKSPACE',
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
                          'Pick up assigned defects, submit fixes, and track QA verification.',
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
                        'Assigned Ticket Queue',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: primaryInk,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () =>
                            context.go(RoleRoutes.getRolePath('/tickets', role)),
                        child: const Text('Open Ticket Queue'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (queue.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(
                        child: Text(
                          'No tickets assigned right now.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < queue.length; i++) ...[
                      if (i > 0) const Divider(height: 16),
                      Row(
                        children: [
                          StatusBadge(
                            label: (queue[i]['ticket_code'] ?? '#${queue[i]['id']}')
                                .toString(),
                            tone: BadgeTone.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (queue[i]['title'] ?? 'Untitled Ticket').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: primaryInk,
                                  ),
                                ),
                                Text(
                                  '${queue[i]['project_name'] ?? 'General'} • Severity: ${queue[i]['severity'] ?? 'Medium'}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          StatusBadge(
                            label: (queue[i]['status'] ?? 'Open').toString(),
                            tone: _statusTone((queue[i]['status'] ?? 'Open').toString()),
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
