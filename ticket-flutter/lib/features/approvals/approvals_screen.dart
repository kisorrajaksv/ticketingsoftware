import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_dropdown.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';

class ApprovalsScreen extends ConsumerStatefulWidget {
  const ApprovalsScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends ConsumerState<ApprovalsScreen> {
  static const _statusOptions = ['All', 'Pending', 'Approved', 'Rejected'];
  static const _priorityOptions = ['All', 'Critical', 'High', 'Medium', 'Low'];
  static const _modalPriorities = ['Critical', 'High', 'Medium', 'Low'];

  bool _loading = true;
  String? _error;
  String? _actionError;
  List<Map<String, dynamic>> _approvals = [];
  int? _updatingId;
  StreamSubscription<SocketEvent>? _socketSub;

  String _search = '';
  String _statusFilter = 'All';
  String _priorityFilter = 'All';
  bool _gridView = false;

  @override
  void initState() {
    super.initState();
    _fetchApprovals();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {
        'data_synced',
        'approvals_updated',
        'approval_created',
        'approval_updated',
      }.contains(event.name)) {
        _fetchApprovals(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    super.dispose();
  }

  bool _canReviewRequests(String? role) {
    final r = (role ?? '').trim().toLowerCase();
    return r == 'qa lead' ||
        r == 'manager' ||
        r == 'super admin' ||
        r == 'admin' ||
        r == 'administrator';
  }

  bool _canCreateRequest(String? role) {
    return (role ?? '').trim().toLowerCase() != 'qa lead';
  }

  Future<void> _fetchApprovals({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<List<dynamic>>('/admin/approvals');
      final list = (res.data ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      if (!mounted) return;
      setState(() {
        _approvals = list;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredApprovals {
    final q = _search.trim().toLowerCase();
    return _approvals.where((a) {
      final code = (a['req_code'] ?? '').toString().toLowerCase();
      final details = (a['details'] ?? '').toString().toLowerCase();
      final title = (a['title'] ?? '').toString().toLowerCase();
      final requestedBy = (a['requested_by'] ?? '').toString().toLowerCase();
      final category = (a['category'] ?? '').toString().toLowerCase();
      final projName = (a['project_name'] ?? '').toString().toLowerCase();
      final projCode = (a['project_code'] ?? '').toString().toLowerCase();

      if (q.isNotEmpty &&
          !code.contains(q) &&
          !details.contains(q) &&
          !title.contains(q) &&
          !requestedBy.contains(q) &&
          !category.contains(q) &&
          !projName.contains(q) &&
          !projCode.contains(q)) {
        return false;
      }

      final status = (a['status'] ?? 'Pending').toString();
      final priority = (a['priority'] ?? 'Medium').toString();
      if (_statusFilter != 'All' && status != _statusFilter) return false;
      if (_priorityFilter != 'All' && priority != _priorityFilter) return false;
      return true;
    }).toList();
  }

  bool get _hasActiveFilters =>
      _search.trim().isNotEmpty ||
      _statusFilter != 'All' ||
      _priorityFilter != 'All';

  void _resetFilters() {
    setState(() {
      _search = '';
      _statusFilter = 'All';
      _priorityFilter = 'All';
    });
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

  String _formatDate(dynamic raw) {
    final s = (raw ?? '').toString().trim();
    if (s.isEmpty) return 'Recent';
    final dt = DateTime.tryParse(s);
    if (dt == null) return s;
    final local = dt.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    return '${local.day.toString().padLeft(2, '0')} ${months[local.month - 1]} ${local.year}';
  }

  BadgeTone _statusTone(String status) {
    switch (status.trim().toLowerCase()) {
      case 'approved':
        return BadgeTone.success;
      case 'rejected':
        return BadgeTone.danger;
      case 'pending':
        return BadgeTone.warning;
      default:
        return BadgeTone.neutral;
    }
  }

  BadgeTone _priorityTone(String priority) {
    switch (priority.trim().toLowerCase()) {
      case 'critical':
      case 'high':
        return BadgeTone.danger;
      case 'medium':
        return BadgeTone.warning;
      default:
        return BadgeTone.primary;
    }
  }

  Future<void> _updateApprovalStatus(int approvalId, String nextStatus) async {
    setState(() {
      _updatingId = approvalId;
      _actionError = null;
    });
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.put<Map<String, dynamic>>(
        '/admin/approvals/$approvalId/status',
        data: {'status': nextStatus},
      );
      final updated = res.data?['approval'];
      if (!mounted) return;
      if (updated is Map) {
        final mapped = updated.cast<String, dynamic>();
        setState(() {
          _approvals = _approvals
              .map((item) => item['id'] == approvalId ? mapped : item)
              .toList();
        });
      } else {
        await _fetchApprovals(silent: true);
      }
      _showSnack('Request marked as $nextStatus.');
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = DioClient.parseError(err).message);
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  Future<void> _openCreateRequestModal() async {
    final session = ref.read(authProvider);
    if (!_canCreateRequest(session.role)) return;

    final maxId = _approvals.fold<int>(
      0,
      (prev, item) => (item['id'] is num && (item['id'] as num).toInt() > prev)
          ? (item['id'] as num).toInt()
          : prev,
    );
    var reqCode = 'REQ-TST-${(maxId + 1).toString().padLeft(3, '0')}';

    final userName = session.displayName;
    final userRole = (session.role ?? 'Administrator').trim();
    final requestedByLabel = '$userName ($userRole)';

    final reqCodeCtrl = TextEditingController(text: reqCode);
    final projectNameCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final requestedByCtrl = TextEditingController(text: requestedByLabel);

    String priority = 'Medium';
    bool submitting = false;
    String? formError;

    // Fetch next sequential code in background if available
    unawaited(() async {
      try {
        final dio = ref.read(dioClientProvider).dio;
        final res = await dio.get<Map<String, dynamic>>('/admin/approvals/next-code');
        final nextCode = (res.data?['req_code'] ?? '').toString().trim();
        if (nextCode.isNotEmpty) {
          reqCodeCtrl.text = nextCode;
        }
      } catch (_) {}
    }());

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
            final border = isDark ? AppColors.darkBorder : AppColors.border;

            Future<void> submit() async {
              final title = projectNameCtrl.text.trim();
              final notes = notesCtrl.text.trim();

              if (title.isEmpty) {
                setDialogState(() => formError = 'Project Name is required.');
                return;
              }
              if (title.length > 120) {
                setDialogState(
                  () => formError = 'Project Name must be 120 characters or fewer.',
                );
                return;
              }
              if (!RegExp(r'[a-zA-Z]').hasMatch(title)) {
                setDialogState(
                  () => formError = 'Project Name must contain meaningful text (letters).',
                );
                return;
              }
              if (notes.length > 1000) {
                setDialogState(
                  () => formError = 'Notes must be 1000 characters or fewer.',
                );
                return;
              }
              if (notes.isNotEmpty && !RegExp(r'[a-zA-Z]').hasMatch(notes)) {
                setDialogState(
                  () => formError = 'Notes must contain meaningful text (letters).',
                );
                return;
              }

              setDialogState(() {
                submitting = true;
                formError = null;
              });

              try {
                final dio = ref.read(dioClientProvider).dio;
                final res = await dio.post<Map<String, dynamic>>(
                  '/admin/approvals',
                  data: {
                    'title': title,
                    'project_name': title,
                    'priority': priority,
                    'details': notes,
                  },
                );
                final created = res.data?['approval'];
                if (mounted && created is Map) {
                  setState(() {
                    _approvals = [created.cast<String, dynamic>(), ..._approvals];
                  });
                }
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showSnack('Approval request submitted.');
              } catch (err) {
                setDialogState(() {
                  submitting = false;
                  formError = DioClient.parseError(err).message;
                });
              }
            }

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Create Approval Request',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: primaryInk,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  const Text(
                                    'Submit a project testing or deployment approval request for lead review.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.of(dialogCtx).pop(),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                        const Divider(height: 22),
                        if (formError != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.danger.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.danger.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline,
                                  size: 16,
                                  color: AppColors.danger,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    formError!,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.danger,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: reqCodeCtrl,
                                readOnly: true,
                                decoration: InputDecoration(
                                  labelText: 'Request Code',
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide(color: border),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: priority,
                                decoration: InputDecoration(
                                  labelText: 'Priority',
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide(color: border),
                                  ),
                                ),
                                items: _modalPriorities
                                    .map(
                                      (p) => DropdownMenuItem<String>(
                                        value: p,
                                        child: Text(p),
                                      ),
                                    )
                                    .toList(),
                                onChanged: submitting
                                    ? null
                                    : (val) {
                                        if (val != null) {
                                          setDialogState(() => priority = val);
                                        }
                                      },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: projectNameCtrl,
                          enabled: !submitting,
                          maxLength: 120,
                          decoration: InputDecoration(
                            labelText: 'Project Name *',
                            hintText: 'Enter project name',
                            counterText: '',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: border),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: notesCtrl,
                          enabled: !submitting,
                          maxLength: 1000,
                          maxLines: 3,
                          decoration: InputDecoration(
                            labelText: 'Notes (Optional)',
                            hintText: 'Enter testing notes or request details...',
                            counterText: '',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: border),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: requestedByCtrl,
                          readOnly: true,
                          decoration: InputDecoration(
                            labelText: 'Requested By',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10),
                              borderSide: BorderSide(color: border),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              onPressed: submitting
                                  ? null
                                  : () => Navigator.of(dialogCtx).pop(),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 10),
                            ElevatedButton(
                              onPressed: submitting ? null : submit,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                              ),
                              child: Text(submitting ? 'Submitting...' : 'Submit Request'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    reqCodeCtrl.dispose();
    projectNameCtrl.dispose();
    notesCtrl.dispose();
    requestedByCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final canReview = _canReviewRequests(session.role);
    final canCreate = _canCreateRequest(session.role);
    final filtered = _filteredApprovals;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final totalCount = _approvals.length;
    final pendingCount = _approvals
        .where((a) => (a['status'] ?? '').toString().toLowerCase() == 'pending')
        .length;
    final approvedCount = _approvals
        .where((a) => (a['status'] ?? '').toString().toLowerCase() == 'approved')
        .length;
    final rejectedCount = _approvals
        .where((a) => (a['status'] ?? '').toString().toLowerCase() == 'rejected')
        .length;

    return ResponsiveShell(
      pageTitle: 'Approvals & Requests',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchApprovals(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            // Header Card matching Tickets & Projects
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: border),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxWidth < 760;
                  final titleBlock = Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: softBlue,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.fact_check_outlined,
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
                              'Approvals & Requests',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Review, verify, and approve workspace deployment and project testing requests.',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.textSecondary,
                              ),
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
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _gridView = !_gridView),
                        icon: Icon(
                          _gridView ? Icons.table_rows_outlined : Icons.grid_view_outlined,
                          size: 16,
                        ),
                        label: Text(_gridView ? 'Table View' : 'Cards Grid'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _fetchApprovals(),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Refresh'),
                      ),
                      if (canCreate)
                        ElevatedButton.icon(
                          onPressed: _openCreateRequestModal,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Create Request'),
                        ),
                    ],
                  );

                  if (compact) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [titleBlock, const SizedBox(height: 14), actions],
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
            ),
            const SizedBox(height: 14),

            // 4 KPI Cards matching Tickets & Projects (Blue & Dark Navy theme)
            LayoutBuilder(
              builder: (context, constraints) {
                final kpis = [
                  ('Total Requests', '$totalCount', 'All Submissions', Icons.fact_check_outlined),
                  ('Pending Review', '$pendingCount', 'Requires Action', Icons.schedule_outlined),
                  ('Approved', '$approvedCount', 'Authorized', Icons.check_circle_outline),
                  ('Rejected', '$rejectedCount', 'Declined', Icons.cancel_outlined),
                ];

                Widget buildCard((String, String, String, IconData) item) {
                  return Container(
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: softBlue,
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      item.$4,
                                      color: AppColors.primary,
                                      size: 19,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.$1,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                        Text(
                                          item.$2,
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
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: softBlue,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      item.$3,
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
                  );
                }

                if (constraints.maxWidth >= 960) {
                  return Row(
                    children: [
                      for (var i = 0; i < kpis.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: buildCard(kpis[i])),
                      ],
                    ],
                  );
                }
                final cardWidth = constraints.maxWidth >= 560
                    ? (constraints.maxWidth - 12) / 2
                    : constraints.maxWidth;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: kpis
                      .map((k) => SizedBox(width: cardWidth, child: buildCard(k)))
                      .toList(),
                );
              },
            ),

            if (_actionError != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, size: 18, color: AppColors.danger),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _actionError!,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.danger,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 16, color: AppColors.danger),
                      onPressed: () => setState(() => _actionError = null),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            // Filter & Search Bar matching Tickets & Projects
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 780;
                  final searchBox = TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText: 'Search request code, project, note, requester...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      suffixIcon: _search.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () => setState(() => _search = ''),
                            )
                          : null,
                      isDense: true,
                    ),
                  );
                  final statusDrop = AppDropdown(
                    value: _statusFilter,
                    width: 160,
                    items: {
                      for (final s in _statusOptions)
                        s: s == 'All' ? 'All Statuses' : s,
                    },
                    onChanged: (v) => setState(() => _statusFilter = v),
                  );
                  final priorityDrop = AppDropdown(
                    value: _priorityFilter,
                    width: 160,
                    items: {
                      for (final p in _priorityOptions)
                        p: p == 'All' ? 'All Priorities' : p,
                    },
                    onChanged: (v) => setState(() => _priorityFilter = v),
                  );

                  if (wide) {
                    return Row(
                      children: [
                        Expanded(child: searchBox),
                        const SizedBox(width: 10),
                        statusDrop,
                        const SizedBox(width: 10),
                        priorityDrop,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchBox,
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [statusDrop, priorityDrop],
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 16),

            // Section Header with Pill Badge matching Tickets & Projects
            Row(
              children: [
                const Icon(Icons.fact_check_outlined, size: 18, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(
                  'Approval Requests',
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: primaryInk,
                  ),
                ),
                const SizedBox(width: 10),
                StatusBadge(
                  label:
                      '${filtered.length} ${filtered.length == 1 ? 'Request' : 'Requests'}',
                  tone: BadgeTone.primary,
                ),
              ],
            ),
            const SizedBox(height: 12),

            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 64),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: AppColors.danger),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_error!)),
                    ElevatedButton(
                      onPressed: () => _fetchApprovals(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else if (filtered.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 24),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: softBlue,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.fact_check_outlined,
                        size: 30,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'No Approval Requests Found',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: primaryInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _hasActiveFilters
                          ? 'No requests match your search keywords or filter criteria. Try resetting the filters.'
                          : 'No approval requests have been submitted in your workspace yet.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (_hasActiveFilters) ...[
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: _resetFilters,
                        icon: const Icon(Icons.close, size: 15),
                        label: const Text('Reset Filters'),
                      ),
                    ],
                  ],
                ),
              )
            else if (_gridView)
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 980
                      ? 3
                      : (constraints.maxWidth >= 620 ? 2 : 1);
                  final cardWidth =
                      (constraints.maxWidth - (14 * (cols - 1))) / cols;
                  return Wrap(
                    spacing: 14,
                    runSpacing: 14,
                    children: filtered.map((a) {
                      final id = (a['id'] as num?)?.toInt() ?? 0;
                      final code = (a['req_code'] ?? 'REQ').toString();
                      final projName =
                          (a['project_name'] ?? a['title'] ?? 'General Request').toString();
                      final note = (a['details'] ?? '').toString().trim();
                      final fallbackTitle = (a['title'] ?? '').toString().trim();
                      final category = (a['category'] ?? 'General').toString();
                      final requestedBy = (a['requested_by'] ?? '—').toString();
                      final reviewedBy = (a['reviewed_by'] ?? '').toString().trim();
                      final priority = (a['priority'] ?? 'Medium').toString();
                      final status = (a['status'] ?? 'Pending').toString();
                      final isPending = status.toLowerCase() == 'pending';
                      final isUpdating = _updatingId == id;

                      return SizedBox(
                        width: cardWidth,
                        child: Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  StatusBadge(label: code, tone: BadgeTone.primary),
                                  StatusBadge(
                                    label: status,
                                    tone: _statusTone(status),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Text(
                                projName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w800,
                                  color: primaryInk,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  StatusBadge(
                                    label: category,
                                    tone: BadgeTone.neutral,
                                  ),
                                  StatusBadge(
                                    label: priority,
                                    tone: _priorityTone(priority),
                                  ),
                                ],
                              ),
                              if (note.isNotEmpty || fallbackTitle.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Text(
                                  note.isNotEmpty ? note : fallbackTitle,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.textSecondary,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                              const Divider(height: 20),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Req by: $requestedBy',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _formatDate(a['created_at']),
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                              if (isPending && canReview) ...[
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: isUpdating
                                            ? null
                                            : () => _updateApprovalStatus(id, 'Approved'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.success,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                        ),
                                        icon: const Icon(Icons.check_circle_outline, size: 15),
                                        label: const Text('Approve'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: isUpdating
                                            ? null
                                            : () => _updateApprovalStatus(id, 'Rejected'),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: AppColors.danger,
                                          side: BorderSide(
                                            color: AppColors.danger.withValues(alpha: 0.5),
                                          ),
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                        ),
                                        icon: const Icon(Icons.cancel_outlined, size: 15),
                                        label: const Text('Reject'),
                                      ),
                                    ),
                                  ],
                                ),
                              ] else if (reviewedBy.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    'Reviewed by $reviewedBy',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              )
            else
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: constraints.maxWidth),
                        child: DataTable(
                          headingRowColor: WidgetStateProperty.all(
                            isDark
                                ? AppColors.darkSurface
                                : const Color(0xFFF8FAFC),
                          ),
                          columnSpacing: 22,
                          dataRowMinHeight: 54,
                          dataRowMaxHeight: 70,
                          columns: const [
                            DataColumn(label: Text('REQUEST CODE')),
                            DataColumn(label: Text('PROJECT NAME')),
                            DataColumn(label: Text('REQUEST NOTE')),
                            DataColumn(label: Text('CATEGORY')),
                            DataColumn(label: Text('REQUESTED BY')),
                            DataColumn(label: Text('PRIORITY')),
                            DataColumn(label: Text('STATUS')),
                            DataColumn(label: Text('SUBMITTED')),
                            DataColumn(label: Text('ACTIONS')),
                          ],
                          rows: filtered.map((a) {
                            final id = (a['id'] as num?)?.toInt() ?? 0;
                            final code = (a['req_code'] ?? 'REQ').toString();
                            final projName =
                                (a['project_name'] ?? a['title'] ?? '—').toString();
                            final note = (a['details'] ?? '').toString().trim();
                            final fallbackTitle = (a['title'] ?? '').toString().trim();
                            final displayNote = note.isNotEmpty
                                ? note
                                : (fallbackTitle.isNotEmpty ? fallbackTitle : '—');
                            final category = (a['category'] ?? 'General').toString();
                            final requestedBy = (a['requested_by'] ?? '—').toString();
                            final reviewedBy = (a['reviewed_by'] ?? '').toString().trim();
                            final priority = (a['priority'] ?? 'Medium').toString();
                            final status = (a['status'] ?? 'Pending').toString();
                            final isPending = status.toLowerCase() == 'pending';
                            final isUpdating = _updatingId == id;

                            return DataRow(
                              cells: [
                                DataCell(
                                  StatusBadge(label: code, tone: BadgeTone.primary),
                                ),
                                DataCell(
                                  Text(
                                    projName,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: primaryInk,
                                    ),
                                  ),
                                ),
                                DataCell(
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 240),
                                    child: Text(
                                      displayNote,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                                DataCell(
                                  StatusBadge(
                                    label: category,
                                    tone: BadgeTone.neutral,
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    requestedBy,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w500,
                                      color: primaryInk,
                                    ),
                                  ),
                                ),
                                DataCell(
                                  StatusBadge(
                                    label: priority,
                                    tone: _priorityTone(priority),
                                  ),
                                ),
                                DataCell(
                                  StatusBadge(
                                    label: status,
                                    tone: _statusTone(status),
                                  ),
                                ),
                                DataCell(
                                  Text(
                                    _formatDate(a['created_at']),
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                DataCell(
                                  isPending && canReview
                                      ? Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            ElevatedButton.icon(
                                              onPressed: isUpdating
                                                  ? null
                                                  : () => _updateApprovalStatus(
                                                        id,
                                                        'Approved',
                                                      ),
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: AppColors.success,
                                                foregroundColor: Colors.white,
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                ),
                                                minimumSize: Size.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              icon: const Icon(
                                                Icons.check_circle_outline,
                                                size: 14,
                                              ),
                                              label: const Text(
                                                'Approve',
                                                style: TextStyle(fontSize: 12),
                                              ),
                                            ),
                                            const SizedBox(width: 6),
                                            OutlinedButton.icon(
                                              onPressed: isUpdating
                                                  ? null
                                                  : () => _updateApprovalStatus(
                                                        id,
                                                        'Rejected',
                                                      ),
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: AppColors.danger,
                                                side: BorderSide(
                                                  color: AppColors.danger
                                                      .withValues(alpha: 0.5),
                                                ),
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 10,
                                                  vertical: 6,
                                                ),
                                                minimumSize: Size.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize.shrinkWrap,
                                              ),
                                              icon: const Icon(
                                                Icons.cancel_outlined,
                                                size: 14,
                                              ),
                                              label: const Text(
                                                'Reject',
                                                style: TextStyle(fontSize: 12),
                                              ),
                                            ),
                                          ],
                                        )
                                      : Text(
                                          reviewedBy.isNotEmpty
                                              ? 'By $reviewedBy'
                                              : '—',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                ),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
