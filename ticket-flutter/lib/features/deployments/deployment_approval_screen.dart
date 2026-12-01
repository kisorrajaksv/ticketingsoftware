import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_dropdown.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';

class DeploymentApprovalScreen extends ConsumerStatefulWidget {
  const DeploymentApprovalScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<DeploymentApprovalScreen> createState() =>
      _DeploymentApprovalScreenState();
}

class _DeploymentApprovalScreenState
    extends ConsumerState<DeploymentApprovalScreen> {
  static const _statusOptions = ['All', 'Pending', 'Approved', 'Rejected'];

  bool _loading = true;
  String? _error;
  String? _actionError;
  List<Map<String, dynamic>> _requests = [];
  int? _updatingId;
  StreamSubscription<SocketEvent>? _socketSub;

  String _search = '';
  String _statusFilter = 'All';
  bool _gridView = false;

  @override
  void initState() {
    super.initState();
    _fetchDeploymentRequests();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {
        'data_synced',
        'approvals_updated',
        'approval_created',
        'approval_updated',
      }.contains(event.name)) {
        _fetchDeploymentRequests(silent: true);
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

  bool _isDeploymentApproval(Map<String, dynamic> item) {
    final category = (item['category'] ?? '').toString().trim().toLowerCase();
    final code = (item['req_code'] ?? '').toString().trim().toUpperCase();
    return category == 'ready for deployment' || code.startsWith('REQ-DEP');
  }

  Future<void> _fetchDeploymentRequests({bool silent = false}) async {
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
          .where(_isDeploymentApproval)
          .toList();
      if (!mounted) return;
      setState(() {
        _requests = list;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredRequests {
    final q = _search.trim().toLowerCase();
    return _requests.where((item) {
      final code = (item['req_code'] ?? '').toString().toLowerCase();
      final projName = (item['project_name'] ?? '').toString().toLowerCase();
      final projCode = (item['project_code'] ?? '').toString().toLowerCase();
      final title = (item['title'] ?? '').toString().toLowerCase();
      final details = (item['details'] ?? '').toString().toLowerCase();
      final requestedBy =
          (item['requested_by'] ?? '').toString().toLowerCase();

      if (q.isNotEmpty &&
          !code.contains(q) &&
          !projName.contains(q) &&
          !projCode.contains(q) &&
          !title.contains(q) &&
          !details.contains(q) &&
          !requestedBy.contains(q)) {
        return false;
      }

      final status = (item['status'] ?? 'Pending').toString();
      if (_statusFilter != 'All' && status != _statusFilter) return false;
      return true;
    }).toList();
  }

  String _formatDate(dynamic raw) {
    if (raw == null) return 'Recent';
    final str = raw.toString().trim();
    if (str.isEmpty) return 'Recent';
    final dt = DateTime.tryParse(str);
    if (dt == null) return 'Recent';
    return DateFormat('dd/MM/yyyy').format(dt.toLocal());
  }

  BadgeTone _statusTone(String status) {
    switch (status.trim().toLowerCase()) {
      case 'approved':
        return BadgeTone.success;
      case 'rejected':
        return BadgeTone.danger;
      default:
        return BadgeTone.warning;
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

  Future<void> _confirmAndRespond(
    Map<String, dynamic> reqItem,
    String initialAction,
  ) async {
    final id = (reqItem['id'] as num?)?.toInt();
    if (id == null) return;

    final notesCtrl = TextEditingController();
    final projName =
        (reqItem['project_name'] ?? reqItem['title'] ?? 'Project').toString();
    final requestedBy = (reqItem['requested_by'] ?? 'Project Lead').toString();

    final selectedStatus = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            initialAction == 'Rejected'
                ? 'Reject Deployment Request?'
                : 'Approve or Reject Deployment?',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${reqItem['req_code'] ?? ''} • $projName',
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Response will be sent directly to $requestedBy.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: 'Review Notes for Project Lead (Optional)',
                    hintText:
                        'e.g. All QA checks passed / Pending regression fixes...',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.of(ctx).pop('Rejected'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.danger,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.cancel_outlined, size: 16),
              label: const Text('Reject'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.of(ctx).pop('Approved'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.success,
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.check_circle_outline, size: 16),
              label: const Text('Approve'),
            ),
          ],
        );
      },
    );

    final reviewNotes = notesCtrl.text.trim();
    notesCtrl.dispose();
    if (selectedStatus == null) return;
    final nextStatus = selectedStatus;
    final isApprove = nextStatus == 'Approved';

    setState(() {
      _updatingId = id;
      _actionError = null;
    });
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.put<Map<String, dynamic>>(
        '/admin/approvals/$id/status',
        data: {
          'status': nextStatus,
          if (reviewNotes.isNotEmpty) 'review_notes': reviewNotes,
        },
      );
      final updated = res.data?['approval'];
      if (!mounted) return;
      if (updated is Map) {
        setState(() {
          _requests = _requests
              .map((item) => item['id'] == id
                  ? updated.cast<String, dynamic>()
                  : item)
              .toList();
        });
      } else {
        await _fetchDeploymentRequests(silent: true);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Deployment request ${nextStatus.toLowerCase()} and response sent to $requestedBy.',
          ),
          backgroundColor: isApprove ? AppColors.success : AppColors.danger,
        ),
      );
    } catch (err) {
      if (!mounted) return;
      setState(() => _actionError = DioClient.parseError(err).message);
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final role = ref.watch(authProvider).role;
    final canReview = _canReviewRequests(role);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final filtered = _filteredRequests;
    final totalCount = _requests.length;
    final pendingCount = _requests
        .where((a) => (a['status'] ?? '').toString().toLowerCase() == 'pending')
        .length;
    final approvedCount = _requests
        .where((a) => (a['status'] ?? '').toString().toLowerCase() == 'approved')
        .length;
    final rejectedCount = _requests
        .where((a) => (a['status'] ?? '').toString().toLowerCase() == 'rejected')
        .length;

    return ResponsiveShell(
      pageTitle: 'Deployment Approval',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchDeploymentRequests(),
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
                          Icons.rocket_launch_outlined,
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
                              'Deployment Approval',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Review incoming Project Lead deployment requests and approve or reject release readiness.',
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
                          _gridView
                              ? Icons.table_rows_outlined
                              : Icons.grid_view_outlined,
                          size: 16,
                        ),
                        label: Text(_gridView ? 'Table View' : 'Cards Grid'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _fetchDeploymentRequests(),
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Refresh'),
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

            // 4 KPI Cards
            LayoutBuilder(
              builder: (context, constraints) {
                final kpis = [
                  ('Deployment Requests', '$totalCount', 'Total Received', Icons.rocket_launch_outlined),
                  ('Pending Review', '$pendingCount', 'Awaiting QA Lead', Icons.schedule_outlined),
                  ('Approved', '$approvedCount', 'Ready to Deploy', Icons.check_circle_outline),
                  ('Rejected', '$rejectedCount', 'Returned to Lead', Icons.cancel_outlined),
                ];
                final cols = constraints.maxWidth >= 900
                    ? 4
                    : (constraints.maxWidth >= 520 ? 2 : 1);
                final tileWidth =
                    (constraints.maxWidth - (12 * (cols - 1))) / cols;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: kpis
                      .map(
                        (k) => SizedBox(
                          width: tileWidth,
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: surface,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: softBlue,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    k.$4,
                                    color: AppColors.primary,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        k.$1,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        k.$2,
                                        style: TextStyle(
                                          fontSize: 20,
                                          fontWeight: FontWeight.w800,
                                          color: primaryInk,
                                        ),
                                      ),
                                      Text(
                                        k.$3,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
            const SizedBox(height: 14),

            // Search + Status Filter
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 680;
                  final searchBox = TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText:
                          'Search by code, project name, Project Lead, or message...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      isDense: true,
                      filled: true,
                      fillColor:
                          isDark ? AppColors.darkSurfaceElevated : Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(color: border),
                      ),
                    ),
                  );

                  final statusDropdown = AppDropdown(
                    width: wide ? 200 : double.infinity,
                    value: _statusFilter,
                    items: {
                      for (final s in _statusOptions)
                        s: s == 'All' ? 'All Statuses' : s,
                    },
                    onChanged: (v) => setState(() => _statusFilter = v),
                  );

                  if (wide) {
                    return Row(
                      children: [
                        Expanded(child: searchBox),
                        const SizedBox(width: 12),
                        statusDropdown,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchBox,
                      const SizedBox(height: 10),
                      statusDropdown,
                    ],
                  );
                },
              ),
            ),

            if (_actionError != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerSoft,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline,
                        size: 18, color: AppColors.danger),
                    const SizedBox(width: 8),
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
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppColors.danger),
                ),
              )
            else if (filtered.isEmpty)
              Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.rocket_launch_outlined,
                        size: 38, color: AppColors.textMuted),
                    const SizedBox(height: 10),
                    Text(
                      'No Deployment Requests Found',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: primaryInk,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'When a Project Lead marks a project as ready for deployment, it will appear here for QA Lead approval.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              )
            else if (_gridView)
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 900
                      ? 2
                      : 1;
                  final cardWidth =
                      (constraints.maxWidth - (12 * (cols - 1))) / cols;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: filtered
                        .map(
                          (item) => SizedBox(
                            width: cardWidth,
                            child: _buildRequestCard(
                              item,
                              canReview,
                              surface,
                              border,
                              primaryInk,
                              softBlue,
                            ),
                          ),
                        )
                        .toList(),
                  );
                },
              )
            else
              Container(
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: border),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowColor: WidgetStateProperty.all(
                      isDark ? AppColors.darkSurfaceElevated : const Color(0xFFF8FAFC),
                    ),
                    columns: const [
                      DataColumn(label: Text('Request Code')),
                      DataColumn(label: Text('Project')),
                      DataColumn(label: Text('Message')),
                      DataColumn(label: Text('Requested By')),
                      DataColumn(label: Text('Priority')),
                      DataColumn(label: Text('Status')),
                      DataColumn(label: Text('Submitted')),
                      DataColumn(label: Text('Actions')),
                    ],
                    rows: filtered.map((item) {
                      final id = (item['id'] as num?)?.toInt();
                      final code = (item['req_code'] ?? 'REQ-DEP').toString();
                      final projName =
                          (item['project_name'] ?? item['title'] ?? '—')
                              .toString();
                      final projCode = (item['project_code'] ?? '').toString();
                      final details = (item['details'] ?? '—').toString();
                      final requestedBy =
                          (item['requested_by'] ?? '—').toString();
                      final priority = (item['priority'] ?? 'High').toString();
                      final status = (item['status'] ?? 'Pending').toString();
                      final reviewedBy =
                          (item['reviewed_by'] ?? '').toString().trim();
                      final isPending = status.toLowerCase() == 'pending';
                      final isUpdating = id != null && _updatingId == id;

                      return DataRow(
                        cells: [
                          DataCell(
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
                                code,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ),
                          DataCell(
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  projName,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: primaryInk,
                                  ),
                                ),
                                if (projCode.isNotEmpty)
                                  Text(
                                    projCode,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          DataCell(
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 260),
                              child: Text(
                                details,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          DataCell(Text(requestedBy)),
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
                          DataCell(Text(_formatDate(item['created_at']))),
                          DataCell(
                            isPending && canReview
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      ElevatedButton.icon(
                                        onPressed: isUpdating
                                            ? null
                                            : () => _confirmAndRespond(
                                                  item,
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
                                        ),
                                        icon: const Icon(
                                          Icons.check_circle_outline,
                                          size: 14,
                                        ),
                                        label: const Text('Approve'),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton.icon(
                                        onPressed: isUpdating
                                            ? null
                                            : () => _confirmAndRespond(
                                                  item,
                                                  'Rejected',
                                                ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: AppColors.danger,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          minimumSize: Size.zero,
                                        ),
                                        icon: const Icon(
                                          Icons.cancel_outlined,
                                          size: 14,
                                        ),
                                        label: const Text('Reject'),
                                      ),
                                    ],
                                  )
                                : Text(
                                    reviewedBy.isNotEmpty
                                        ? 'By $reviewedBy'
                                        : '—',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestCard(
    Map<String, dynamic> item,
    bool canReview,
    Color surface,
    Color border,
    Color primaryInk,
    Color softBlue,
  ) {
    final id = (item['id'] as num?)?.toInt();
    final code = (item['req_code'] ?? 'REQ-DEP').toString();
    final projName =
        (item['project_name'] ?? item['title'] ?? '—').toString();
    final projCode = (item['project_code'] ?? '').toString();
    final details = (item['details'] ?? '—').toString();
    final requestedBy = (item['requested_by'] ?? '—').toString();
    final priority = (item['priority'] ?? 'High').toString();
    final status = (item['status'] ?? 'Pending').toString();
    final reviewedBy = (item['reviewed_by'] ?? '').toString().trim();
    final reviewNotes = (item['review_notes'] ?? '').toString().trim();
    final isPending = status.toLowerCase() == 'pending';
    final isUpdating = id != null && _updatingId == id;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: softBlue,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  code,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(label: priority, tone: _priorityTone(priority)),
              const Spacer(),
              StatusBadge(label: status, tone: _statusTone(status)),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            projCode.isNotEmpty ? '$projName ($projCode)' : projName,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: primaryInk,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            details,
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.textSecondary,
            ),
          ),
          if (reviewNotes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'QA Review Note: $reviewNotes',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: primaryInk,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'By $requestedBy • ${_formatDate(item['created_at'])}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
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
                        : () => _confirmAndRespond(item, 'Approved'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.success,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.check_circle_outline, size: 16),
                    label: const Text('Approve'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: isUpdating
                        ? null
                        : () => _confirmAndRespond(item, 'Rejected'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.danger,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.cancel_outlined, size: 16),
                    label: const Text('Reject'),
                  ),
                ),
              ],
            ),
          ] else if (reviewedBy.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Reviewed by $reviewedBy',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
