import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_shell.dart';

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  bool _loading = true;
  String? _error;

  late String _activeReport; // 'projects' | 'qa'
  String _selectedPeriod = 'all'; // 'all', 'today', 'yesterday', '7days', '30days', 'custom'
  String _customDate = '';
  String _projectSearch = '';
  String _qaSearch = '';

  List<Map<String, dynamic>> _projectReports = [];
  Map<String, dynamic>? _projectOverall;
  List<Map<String, dynamic>> _qaMembersReport = [];
  Map<String, dynamic>? _qaOverall;

  final _projSearchCtrl = TextEditingController();
  final _qaSearchCtrl = TextEditingController();
  StreamSubscription<SocketEvent>? _socketSub;

  String get _userRole => (ref.read(authProvider).role ?? 'QA Member').trim();
  String get _roleLower => _userRole.toLowerCase();

  bool get _canViewQAReport => const {
        'manager',
        'qa lead',
        'qa member',
        'super admin',
        'admin',
        'administrator',
      }.contains(_roleLower);

  @override
  void initState() {
    super.initState();
    _activeReport = _roleLower == 'qa member' ? 'qa' : 'projects';
    _fetchReports();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'ticket_updated', 'sheet_cell_updated'}
          .contains(event.name)) {
        _fetchReports(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    _projSearchCtrl.dispose();
    _qaSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchReports({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final projFuture = dio.get<Map<String, dynamic>>('/admin/reports/project-overview');

      final qaQuery = <String, dynamic>{'period': _selectedPeriod};
      if (_selectedPeriod == 'custom' && _customDate.isNotEmpty) {
        qaQuery['date'] = _customDate;
      }

      final qaFuture = _canViewQAReport
          ? dio
              .get<Map<String, dynamic>>(
                '/admin/reports/qa-execution',
                queryParameters: qaQuery,
              )
              .catchError(
                (_) => Response<Map<String, dynamic>>(
                  requestOptions: RequestOptions(path: ''),
                  data: const <String, dynamic>{},
                ),
              )
          : Future.value(
              Response<Map<String, dynamic>>(
                requestOptions: RequestOptions(path: ''),
                data: const <String, dynamic>{},
              ),
            );

      final results = await Future.wait([projFuture, qaFuture]);
      final projData = results[0].data ?? const <String, dynamic>{};
      final qaData = results[1].data ?? const <String, dynamic>{};

      final rawProjects = (projData['projects'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final overallProj =
          (projData['overall'] as Map?)?.cast<String, dynamic>();

      var rawQa = (qaData['qaMembers'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .where((m) => (m['role'] ?? '').toString().trim().toLowerCase() == 'qa member')
          .toList();

      if (_roleLower == 'qa member') {
        final session = ref.read(authProvider);
        final uid = session.userId == null ? '' : '${session.userId}';
        final email = (session.email ?? '').trim().toLowerCase();
        rawQa = rawQa.where((m) {
          final mid = '${m['id'] ?? ''}';
          final memail = (m['email'] ?? '').toString().trim().toLowerCase();
          return (uid.isNotEmpty && mid == uid) || (email.isNotEmpty && memail == email);
        }).toList();
      }

      final qaOver = (qaData['overall'] as Map?)?.cast<String, dynamic>();

      if (!mounted) return;
      setState(() {
        _projectReports = rawProjects;
        _projectOverall = overallProj;
        _qaMembersReport = rawQa;
        _qaOverall = qaOver;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredProjects {
    final q = _projectSearch.trim().toLowerCase();
    if (q.isEmpty) return _projectReports;
    return _projectReports.where((p) {
      final name = (p['project_name'] ?? p['name'] ?? '').toString().toLowerCase();
      final code = (p['project_code'] ?? '').toString().toLowerCase();
      final lead = (p['lead_name'] ?? '').toString().toLowerCase();
      return name.contains(q) || code.contains(q) || lead.contains(q);
    }).toList();
  }

  List<Map<String, dynamic>> get _filteredQAMembers {
    final q = _qaSearch.trim().toLowerCase();
    if (q.isEmpty) return _qaMembersReport;
    return _qaMembersReport.where((m) {
      final name = (m['full_name'] ?? '').toString().toLowerCase();
      final email = (m['email'] ?? '').toString().toLowerCase();
      return name.contains(q) || email.contains(q);
    }).toList();
  }

  int _toInt(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? AppColors.darkSurface : AppColors.surface;
    final borderCol = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final secondaryInk = isDark ? const Color(0xFF94A3B8) : AppColors.textSecondary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    return ResponsiveShell(
      currentPath: widget.currentPath,
      pageTitle: 'Reports',
      child: RefreshIndicator(
        onRefresh: () => _fetchReports(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // 1. Header Card
            _buildHeaderCard(cardBg, borderCol, primaryInk, secondaryInk, softBlue),
            const SizedBox(height: 14),

            if (_error != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.danger,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],

            // 2. Three KPI Summary Cards
            _buildKpiRow(cardBg, borderCol, primaryInk, isDark),
            const SizedBox(height: 14),

            // 3. View Switcher Bar
            if (_canViewQAReport) ...[
              _buildViewSwitcher(cardBg, borderCol, isDark),
              const SizedBox(height: 14),
            ],

            // 4. Active Report Section
            if (_activeReport == 'projects')
              _buildProjectsOverviewCard(
                cardBg,
                borderCol,
                primaryInk,
                secondaryInk,
                softBlue,
                isDark,
              )
            else if (_canViewQAReport)
              _buildQAMembersCard(
                cardBg,
                borderCol,
                primaryInk,
                secondaryInk,
                softBlue,
                isDark,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderCard(
    Color cardBg,
    Color borderCol,
    Color primaryInk,
    Color secondaryInk,
    Color softBlue,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 720;
          final titleBlock = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: softBlue,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.bar_chart_rounded, color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Quality Assurance & Defect Resolution Reports',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: primaryInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Executive QA metrics, test case execution progress, daily member productivity, and developer defect resolution analytics.',
                      style: TextStyle(fontSize: 13, color: secondaryInk),
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: softBlue,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 8, color: AppColors.primary),
                    SizedBox(width: 6),
                    Text(
                      'Live Data Synced',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: _loading ? null : () => _fetchReports(),
                icon: const Icon(Icons.refresh, size: 16),
                label: const Text('Refresh Data'),
              ),
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                const SizedBox(height: 14),
                actions,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 16),
              actions,
            ],
          );
        },
      ),
    );
  }

  Widget _buildKpiRow(Color cardBg, Color borderCol, Color primaryInk, bool isDark) {
    final monitored = _toInt(_projectOverall?['total_projects'] ?? _projectReports.length);
    final totalCases = _toInt(_projectOverall?['total_test_cases']);
    final totalPassed = _toInt(_projectOverall?['total_passed']);
    final passRate = _toInt(_projectOverall?['global_pass_rate']);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 760;
        final softBlue =
            isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;
        final cards = [
          _kpiCard(
            cardBg: cardBg,
            borderCol: borderCol,
            primaryInk: primaryInk,
            accent: AppColors.primary,
            iconBg: softBlue,
            icon: Icons.folder_copy_outlined,
            label: 'Monitored Projects',
            value: '$monitored',
            badgeText: 'Active Tracks',
            badgeBg: softBlue,
            badgeTextCol: AppColors.primary,
          ),
          _kpiCard(
            cardBg: cardBg,
            borderCol: borderCol,
            primaryInk: primaryInk,
            accent: AppColors.primary,
            iconBg: softBlue,
            icon: Icons.done_all_rounded,
            label: 'Total Test Cases',
            value: '$totalCases',
            badgeText: '$totalPassed Passed',
            badgeBg: softBlue,
            badgeTextCol: AppColors.primary,
          ),
          _kpiCard(
            cardBg: cardBg,
            borderCol: borderCol,
            primaryInk: primaryInk,
            accent: AppColors.primary,
            iconBg: softBlue,
            icon: Icons.trending_up_rounded,
            label: 'Global Pass Rate',
            value: '$passRate%',
            badgeText: 'Pass Ratio',
            badgeBg: softBlue,
            badgeTextCol: AppColors.primary,
          ),
        ];

        if (isNarrow) {
          return Column(
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                cards[i],
              ],
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 14),
              Expanded(child: cards[i]),
            ],
          ],
        );
      },
    );
  }

  Widget _kpiCard({
    required Color cardBg,
    required Color borderCol,
    required Color primaryInk,
    required Color accent,
    required Color iconBg,
    required IconData icon,
    required String label,
    required String value,
    Color? valueColor,
    required String badgeText,
    required Color badgeBg,
    required Color badgeTextCol,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderCol),
      ),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          children: [
            Container(width: 3.5, color: accent),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: iconBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, color: accent, size: 19),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            label,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            value,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: valueColor ?? primaryInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: badgeTextCol,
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
    );
  }

  Widget _buildViewSwitcher(Color cardBg, Color borderCol, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderCol),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          _tabChip(
            active: _activeReport == 'projects',
            icon: Icons.folder_copy_outlined,
            label: 'Projects Quality Overview',
            isDark: isDark,
            onTap: () => setState(() => _activeReport = 'projects'),
          ),
          _tabChip(
            active: _activeReport == 'qa',
            icon: Icons.groups_outlined,
            label: 'QA Members Performance',
            isDark: isDark,
            onTap: () => setState(() => _activeReport = 'qa'),
          ),
        ],
      ),
    );
  }

  Widget _tabChip({
    required bool active,
    required IconData icon,
    required String label,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    final bg = active
        ? AppColors.primary
        : (isDark ? AppColors.darkCanvas : const Color(0xFFF8FAFC));
    final fg = active
        ? Colors.white
        : (isDark ? const Color(0xFFF8FAFC) : AppColors.textPrimary);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? AppColors.primary : (isDark ? AppColors.darkBorder : AppColors.border),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: fg),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProjectsOverviewCard(
    Color cardBg,
    Color borderCol,
    Color primaryInk,
    Color secondaryInk,
    Color softBlue,
    bool isDark,
  ) {
    final list = _filteredProjects;
    final totalCases = _toInt(_projectOverall?['total_test_cases']);
    final passRate = _toInt(_projectOverall?['global_pass_rate']);

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: AppColors.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.folder_outlined, color: AppColors.primary, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Project-Wise Quality & Defect Overview',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: primaryInk,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${list.length} Projects',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Aggregated test cases, execution progress bar, defect tickets, and developer resolutions.',
                      style: TextStyle(fontSize: 12, color: secondaryInk),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkCanvas : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderCol),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.check, size: 13, color: AppColors.success),
                    const SizedBox(width: 5),
                    Text(
                      '$totalCases Cases • $passRate% Pass Rate',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: primaryInk,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Search bar
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: TextField(
              controller: _projSearchCtrl,
              maxLength: 100,
              onChanged: (v) => setState(() => _projectSearch = v),
              decoration: InputDecoration(
                hintText: 'Search project code, name, lead...',
                counterText: '',
                prefixIcon: const Icon(Icons.search, size: 18),
                suffixIcon: _projectSearch.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close, size: 16),
                        onPressed: () {
                          _projSearchCtrl.clear();
                          setState(() => _projectSearch = '');
                        },
                      )
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (_loading && _projectReports.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (list.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol),
              ),
              child: Column(
                children: [
                  const Icon(Icons.folder_off_outlined, size: 36, color: AppColors.textMuted),
                  const SizedBox(height: 8),
                  Text(
                    'No Projects Found',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: primaryInk),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _projectSearch.isNotEmpty
                        ? 'No projects match your search keywords.'
                        : 'No projects have been assigned or configured in your workspace.',
                    style: TextStyle(fontSize: 12.5, color: secondaryInk),
                  ),
                ],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 980),
                child: DataTable(
                  headingRowColor: WidgetStatePropertyAll(
                    isDark ? AppColors.darkCanvas : const Color(0xFFF8FAFC),
                  ),
                  dataRowMinHeight: 68,
                  dataRowMaxHeight: 84,
                  columns: const [
                    DataColumn(label: Text('PROJECT', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('TOTAL CASES', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('EXECUTION PROGRESS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('PASS RATE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('DEFECT TICKETS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('RESOLVED BY (DEVELOPERS)', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('QA SIGN-OFF', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                  ],
                  rows: list.map((proj) {
                    final tc = (proj['test_cases'] as Map?)?.cast<String, dynamic>() ?? const {};
                    final tk = (proj['tickets'] as Map?)?.cast<String, dynamic>() ?? const {};
                    final code = (proj['project_code'] ?? '').toString();
                    final name = (proj['project_name'] ?? proj['name'] ?? '').toString();
                    final lead = (proj['lead_name'] ?? 'Unassigned').toString();
                    final total = _toInt(tc['total']);
                    final sheetCount = _toInt(tc['sheet_count']);
                    final pass = _toInt(tc['pass']);
                    final fail = _toInt(tc['fail']);
                    final rec = _toInt(tc['recommendation']);
                    final passRateVal = _toInt(tc['pass_rate']);
                    final totalTk = _toInt(tk['total']);
                    final openTk = _toInt(tk['open']);
                    final fixedTk = _toInt(tk['resolved']) + _toInt(tk['closed']);
                    final closedTk = _toInt(tk['closed']);
                    final resolvedBy = (tk['resolved_by_breakdown'] as List? ?? const [])
                        .whereType<Map>()
                        .map((e) => e.cast<String, dynamic>())
                        .toList();

                    final passFraction = total > 0 ? (pass / total).clamp(0.0, 1.0) : 0.0;
                    final rateColor = passRateVal >= 80
                        ? AppColors.success
                        : passRateVal >= 50
                            ? AppColors.warning
                            : AppColors.danger;
                    final rateBg = passRateVal >= 80
                        ? AppColors.successSoft
                        : passRateVal >= 50
                            ? AppColors.warningSoft
                            : AppColors.dangerSoft;

                    return DataRow(
                      cells: [
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.primarySoft,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  code,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(name, style: TextStyle(fontWeight: FontWeight.w700, color: primaryInk)),
                              Text('Lead: $lead', style: TextStyle(fontSize: 11.5, color: secondaryInk)),
                            ],
                          ),
                        ),
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('$total', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: primaryInk)),
                              Text('$sheetCount ${sheetCount == 1 ? 'sheet' : 'sheets'}',
                                  style: TextStyle(fontSize: 11.5, color: secondaryInk)),
                            ],
                          ),
                        ),
                        DataCell(
                          SizedBox(
                            width: 170,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: LinearProgressIndicator(
                                    value: passFraction,
                                    minHeight: 7,
                                    backgroundColor: isDark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
                                    valueColor: const AlwaysStoppedAnimation<Color>(AppColors.success),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  '$pass Pass${fail > 0 ? ' • $fail Fail' : ''}${rec > 0 ? ' • $rec Rec' : ''}',
                                  style: TextStyle(fontSize: 11.5, color: secondaryInk),
                                ),
                              ],
                            ),
                          ),
                        ),
                        DataCell(
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: rateBg,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '$passRateVal%',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: rateColor),
                            ),
                          ),
                        ),
                        DataCell(
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.bug_report_outlined, size: 14, color: AppColors.danger),
                                  const SizedBox(width: 4),
                                  Text('$totalTk Raised',
                                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: primaryInk)),
                                ],
                              ),
                              Text(
                                '$openTk Open • $fixedTk Fixed',
                                style: TextStyle(fontSize: 11.5, color: secondaryInk),
                              ),
                            ],
                          ),
                        ),
                        DataCell(
                          resolvedBy.isEmpty
                              ? Text('—', style: TextStyle(color: secondaryInk))
                              : Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: resolvedBy.map((dev) {
                                    final dName = (dev['developer_name'] ?? 'Dev').toString();
                                    final dCnt = _toInt(dev['count']);
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: AppColors.primarySoft,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Text(
                                        '$dName ($dCnt)',
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                        ),
                        DataCell(
                          closedTk > 0
                              ? Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: AppColors.successSoft,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    '$closedTk Verified',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.success,
                                    ),
                                  ),
                                )
                              : Text('Pending', style: TextStyle(fontSize: 12.5, color: secondaryInk)),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQAMembersCard(
    Color cardBg,
    Color borderCol,
    Color primaryInk,
    Color secondaryInk,
    Color softBlue,
    bool isDark,
  ) {
    final list = _filteredQAMembers;
    final todayTested = _roleLower == 'qa member'
        ? (list.isNotEmpty ? _toInt(list.first['today_tested']) : 0)
        : _toInt(_qaOverall?['today_tests_executed']);

    const periods = [
      ('all', 'All Time'),
      ('today', "Today's Work"),
      ('yesterday', 'Yesterday'),
      ('7days', 'Last 7 Days'),
      ('30days', 'Last 30 Days'),
    ];

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: softBlue,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.groups_outlined, color: AppColors.primary, size: 19),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'QA Member Test Execution & Daily Work Report',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: primaryInk),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: softBlue,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${list.length} QA ${list.length == 1 ? 'Member' : 'Members'}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Track how much each QA member tested today and across daily reporting periods.',
                      style: TextStyle(fontSize: 12, color: secondaryInk),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.darkCanvas : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: borderCol),
                ),
                child: Text(
                  '$todayTested Tested Today',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: primaryInk),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Reporting Period Filter Chips + Search
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Reporting Period:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: secondaryInk)),
              for (final (id, label) in periods)
                ChoiceChip(
                  label: Text(label),
                  selected: _selectedPeriod == id,
                  onSelected: (_) {
                    setState(() {
                      _selectedPeriod = id;
                      _customDate = '';
                    });
                    _fetchReports();
                  },
                ),
              if (_roleLower != 'qa member')
                SizedBox(
                  width: 260,
                  child: TextField(
                    controller: _qaSearchCtrl,
                    maxLength: 100,
                    onChanged: (v) => setState(() => _qaSearch = v),
                    decoration: const InputDecoration(
                      hintText: 'Search QA member...',
                      counterText: '',
                      prefixIcon: Icon(Icons.search, size: 17),
                      isDense: true,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),

          // Today's Work Output Banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkCanvas : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderCol),
            ),
            child: Row(
              children: [
                const Icon(Icons.access_time_rounded, size: 18, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${_roleLower == 'qa member' ? "Today's My QA Work Output:" : "Today's QA Team Work Output:"} Live execution metrics for ${DateFormat('dd/MM/yyyy').format(DateTime.now())}',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: primaryInk),
                  ),
                ),
                if (_roleLower != 'qa member') ...[
                  Text(
                    '${_toInt(_qaOverall?['today_tests_executed'])} Executed • ${_toInt(_qaOverall?['today_passed'])} Passed • ${_toInt(_qaOverall?['today_bugs_raised'])} Bugs',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: secondaryInk),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          if (_loading && _qaMembersReport.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (list.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: borderCol),
              ),
              child: Column(
                children: [
                  const Icon(Icons.people_outline, size: 36, color: AppColors.textMuted),
                  const SizedBox(height: 8),
                  Text('No QA Members Found',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: primaryInk)),
                ],
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 780),
                child: DataTable(
                  headingRowColor: WidgetStatePropertyAll(
                    isDark ? AppColors.darkCanvas : const Color(0xFFF8FAFC),
                  ),
                  dataRowMinHeight: 62,
                  dataRowMaxHeight: 74,
                  columns: const [
                    DataColumn(label: Text('QA MEMBER NAME', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('TOTAL TEST CASE', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('PASS', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('FAIL', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('BLOCK', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('RECOMMENDATION', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                    DataColumn(label: Text('NOT TESTED', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800))),
                  ],
                  rows: list.map((qa) {
                    final fullName = (qa['full_name'] ?? 'QA Member').toString();
                    final email = (qa['email'] ?? '').toString();
                    final tested = _toInt(qa['period_tested'] ?? qa['total_tested']);
                    final pass = _toInt(qa['period_pass'] ?? qa['period_passed'] ?? qa['pass_count'] ?? qa['passed']);
                    final fail = _toInt(qa['period_fail'] ?? qa['period_failed'] ?? qa['fail_count'] ?? qa['failed']);
                    final block = _toInt(qa['period_blocked'] ?? qa['blocked_count'] ?? qa['blocked']);
                    final rec = _toInt(qa['period_rec'] ?? qa['period_recommendations'] ?? qa['recommendation_count'] ?? qa['recommendations']);
                    final notTested = _toInt(qa['period_untested'] ?? qa['untested_count'] ?? qa['not_tested']);
                    return DataRow(
                      cells: [
                        DataCell(
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 16,
                                backgroundColor: AppColors.primarySoft,
                                child: Text(
                                  fullName.isNotEmpty ? fullName[0].toUpperCase() : 'Q',
                                  style: const TextStyle(
                                    color: AppColors.primary,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(fullName, style: TextStyle(fontWeight: FontWeight.w700, color: primaryInk)),
                                  Text(email, style: TextStyle(fontSize: 11.5, color: secondaryInk)),
                                ],
                              ),
                            ],
                          ),
                        ),
                        DataCell(Text('$tested Cases Tested', style: TextStyle(fontWeight: FontWeight.w700, color: primaryInk))),
                        DataCell(Text('$pass', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.success))),
                        DataCell(Text('$fail', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.danger))),
                        DataCell(Text('$block', style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF9333EA)))),
                        DataCell(Text('$rec', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.warning))),
                        DataCell(Text('$notTested', style: TextStyle(fontWeight: FontWeight.w800, color: secondaryInk))),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
