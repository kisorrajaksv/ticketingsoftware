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

class QaMemberDashboardScreen extends ConsumerStatefulWidget {
  const QaMemberDashboardScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<QaMemberDashboardScreen> createState() =>
      _QaMemberDashboardScreenState();
}

class _QaMemberDashboardScreenState
    extends ConsumerState<QaMemberDashboardScreen> {
  bool _loading = true;
  String? _error;
  int _totalProjects = 0;
  int _totalTickets = 0;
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
        dio.get<Map<String, dynamic>>('/admin/dashboard-stats'),
        dio.get<List<dynamic>>('/admin/tickets'),
      ]);

      final stats =
          (results[0].data as Map?)?.cast<String, dynamic>() ?? const {};
      final rawTickets = (results[1].data as List?) ?? const [];
      final ticketList = rawTickets
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      if (!mounted) return;
      setState(() {
        _totalProjects = (stats['totalProjects'] as num?)?.toInt() ?? 0;
        _totalTickets = (stats['totalTickets'] as num?)?.toInt() ?? ticketList.length;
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
    if (s == 'closed' || s == 'verified' || s == 'resolved') return BadgeTone.success;
    if (s == 'open' || s == 'reopened') return BadgeTone.danger;
    if (s == 'in progress') return BadgeTone.warning;
    return BadgeTone.primary;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final role = session.role ?? 'QA Member';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final openCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'open' || s == 'in progress' || s == 'reopened';
    }).length;
    final verifiedCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'resolved' || s == 'closed' || s == 'verified';
    }).length;

    final kpis = [
      ('Active Projects', '$_totalProjects', 'Projects', Icons.folder_copy_outlined, '/projects'),
      ('Total Tickets', '$_totalTickets', 'Tickets', Icons.confirmation_number_outlined, '/tickets'),
      ('Open / Active', '$openCount', 'Active', Icons.bug_report_outlined, '/tickets'),
      ('Resolved / Closed', '$verifiedCount', 'Verified', Icons.verified_outlined, '/tickets'),
    ];

    final recent = _tickets.take(6).toList();

    return ResponsiveShell(
      pageTitle: 'QA Member Dashboard',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchData(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _RoleWelcomeBanner(
              eyebrow: 'QA MEMBER WORKSPACE',
              name: session.displayName,
              subtitle: 'Execute test sheets, verify fixes, and track defect tickets.',
              loading: _loading,
              hasError: _error != null,
              onRefresh: () => _fetchData(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _ErrorStrip(message: _error!, onRetry: () => _fetchData()),
            ],
            const SizedBox(height: 14),
            _KpiStrip(
              items: kpis
                  .map(
                    (k) => _RoleKpiItem(
                      label: k.$1,
                      value: k.$2,
                      pill: k.$3,
                      icon: k.$4,
                      onTap: () => context.go(RoleRoutes.getRolePath(k.$5, role)),
                    ),
                  )
                  .toList(),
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
                        'Recent Defect Tickets',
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
                        child: const Text('View All'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (recent.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20),
                      child: Center(
                        child: Text(
                          'No defect tickets recorded yet.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      ),
                    )
                  else
                    for (var i = 0; i < recent.length; i++) ...[
                      if (i > 0) const Divider(height: 16),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: softBlue,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              (recent[i]['ticket_code'] ?? '#${recent[i]['id']}')
                                  .toString(),
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  (recent[i]['title'] ?? 'Untitled Ticket').toString(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: primaryInk,
                                  ),
                                ),
                                Text(
                                  (recent[i]['project_name'] ??
                                          recent[i]['module'] ??
                                          'General')
                                      .toString(),
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          StatusBadge(
                            label: (recent[i]['status'] ?? 'Open').toString(),
                            tone: _statusTone(
                              (recent[i]['status'] ?? 'Open').toString(),
                            ),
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

class _RoleWelcomeBanner extends StatelessWidget {
  const _RoleWelcomeBanner({
    required this.eyebrow,
    required this.name,
    required this.subtitle,
    required this.loading,
    required this.hasError,
    required this.onRefresh,
  });

  final String eyebrow;
  final String name;
  final String subtitle;
  final bool loading;
  final bool hasError;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: border),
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
                            color: hasError ? AppColors.danger : AppColors.success,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          loading ? '$eyebrow • SYNCING' : eyebrow,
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
                      'Good to see you, $name',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: primaryInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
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

          final btn = ElevatedButton.icon(
            onPressed: loading ? null : onRefresh,
            icon: const Icon(Icons.refresh, size: 17),
            label: Text(loading ? 'Refreshing...' : 'Refresh Data'),
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [info, const SizedBox(height: 14), btn],
            );
          }
          return Row(
            children: [
              Expanded(child: info),
              const SizedBox(width: 16),
              btn,
            ],
          );
        },
      ),
    );
  }
}

class _RoleKpiItem {
  const _RoleKpiItem({
    required this.label,
    required this.value,
    required this.pill,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String value;
  final String pill;
  final IconData icon;
  final VoidCallback onTap;
}

class _KpiStrip extends StatelessWidget {
  const _KpiStrip({required this.items});

  final List<_RoleKpiItem> items;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    Widget buildCard(_RoleKpiItem item) {
      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: item.onTap,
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
                          child: Icon(item.icon, color: AppColors.primary, size: 19),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                item.label,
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
                                item.value,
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
                            item.pill,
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

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 920) {
          return Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: buildCard(items[i])),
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
          children: items.map((k) => SizedBox(width: cardWidth, child: buildCard(k))).toList(),
        );
      },
    );
  }
}

class _ErrorStrip extends StatelessWidget {
  const _ErrorStrip({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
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
              message,
              style: const TextStyle(
                color: AppColors.danger,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}
