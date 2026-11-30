import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';

class TicketsScreen extends ConsumerStatefulWidget {
  const TicketsScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<TicketsScreen> createState() => _TicketsScreenState();
}

class _TicketsScreenState extends ConsumerState<TicketsScreen> {
  static const _statuses = ['Open', 'In Progress', 'Resolved', 'Closed', 'Reopened'];
  static const _severities = ['Critical', 'High', 'Medium', 'Low'];
  static const _types = ['Bug', 'Functional', 'UI/UX', 'Performance', 'Security'];

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _tickets = [];
  List<Map<String, dynamic>> _projects = [];
  StreamSubscription<SocketEvent>? _socketSub;

  String _search = '';
  String _statusFilter = 'All';
  String _severityFilter = 'All';
  String _projectFilter = 'All';
  bool _gridView = false;

  @override
  void initState() {
    super.initState();
    _fetchAll();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'ticket_updated', 'ticket_lock_changed'}
          .contains(event.name)) {
        _fetchAll(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    super.dispose();
  }

  Future<void> _fetchAll({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final ticketsRes = await dio.get<List<dynamic>>('/admin/tickets');
      final ticketList = (ticketsRes.data ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      List<Map<String, dynamic>> projectList = _projects;
      try {
        final projRes = await dio.get<List<dynamic>>('/admin/projects');
        projectList = (projRes.data ?? const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _tickets = ticketList;
        _projects = projectList;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> get _filteredTickets {
    final q = _search.trim().toLowerCase();
    return _tickets.where((t) {
      final code = (t['ticket_code'] ?? '').toString().toLowerCase();
      final title = (t['title'] ?? '').toString().toLowerCase();
      final proj = (t['project_name'] ?? t['project_code'] ?? '').toString().toLowerCase();
      final assignee = (t['assigned_to'] ?? '').toString().toLowerCase();
      final status = (t['status'] ?? 'Open').toString();
      final severity = (t['severity'] ?? t['priority'] ?? 'Medium').toString();
      final projId = (t['project_id'] ?? '').toString();

      if (q.isNotEmpty &&
          !code.contains(q) &&
          !title.contains(q) &&
          !proj.contains(q) &&
          !assignee.contains(q)) {
        return false;
      }
      if (_statusFilter != 'All' && status != _statusFilter) return false;
      if (_severityFilter != 'All' && severity != _severityFilter) return false;
      if (_projectFilter != 'All' && projId != _projectFilter) return false;
      return true;
    }).toList();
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

  BadgeTone _statusTone(String status) {
    final s = status.toLowerCase();
    if (s == 'resolved' || s == 'closed' || s == 'verified') return BadgeTone.success;
    if (s == 'in progress') return BadgeTone.warning;
    if (s == 'open' || s == 'reopened') return BadgeTone.danger;
    return BadgeTone.primary;
  }

  BadgeTone _severityTone(String severity) {
    final s = severity.toLowerCase();
    if (s == 'critical' || s == 'high') return BadgeTone.danger;
    if (s == 'medium') return BadgeTone.warning;
    return BadgeTone.neutral;
  }

  Future<void> _openCreateTicketDialog() async {
    final titleCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final assigneeCtrl = TextEditingController();

    int? selectedProjectId = _projects.isNotEmpty
        ? (_projects.first['id'] as num?)?.toInt()
        : null;
    String severity = 'Medium';
    String type = 'Bug';
    String? formError;
    bool saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) {
                setDialogState(() => formError = 'Ticket title is required.');
                return;
              }
              setDialogState(() {
                saving = true;
                formError = null;
              });

              try {
                final dio = ref.read(dioClientProvider).dio;
                await dio.post('/admin/tickets', data: {
                  'title': title,
                  'description': descCtrl.text.trim(),
                  'project_id': selectedProjectId,
                  'severity': severity,
                  'priority': severity,
                  'type': type,
                  'assigned_to': assigneeCtrl.text.trim().isEmpty
                      ? 'Unassigned'
                      : assigneeCtrl.text.trim(),
                });
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showSnack('Raised ticket "$title".');
                await _fetchAll();
              } catch (err) {
                setDialogState(() {
                  saving = false;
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
                            const Expanded(
                              child: Text(
                                'Raise Defect Ticket',
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                              ),
                            ),
                            IconButton(
                              onPressed: saving ? null : () => Navigator.of(dialogCtx).pop(),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                        const Divider(height: 20),
                        if (formError != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.dangerSoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              formError!,
                              style: const TextStyle(
                                color: AppColors.danger,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextField(
                          controller: titleCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Ticket Title *',
                            hintText: 'e.g. Login OTP button unresponsive on Safari',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: descCtrl,
                          maxLines: 3,
                          decoration: const InputDecoration(
                            labelText: 'Steps & Description',
                            hintText: 'Describe steps to reproduce, expected vs actual...',
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (_projects.isNotEmpty) ...[
                          DropdownButtonFormField<int?>(
                            initialValue: selectedProjectId,
                            decoration: const InputDecoration(labelText: 'Project'),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('General'),
                              ),
                              for (final p in _projects)
                                DropdownMenuItem<int?>(
                                  value: (p['id'] as num?)?.toInt(),
                                  child: Text(
                                    '${p['project_code'] ?? 'PRJ'} — ${p['name'] ?? ''}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) => setDialogState(() => selectedProjectId = v),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: severity,
                                decoration: const InputDecoration(labelText: 'Severity'),
                                items: _severities
                                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => severity = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: type,
                                decoration: const InputDecoration(labelText: 'Type'),
                                items: _types
                                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => type = v);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: assigneeCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Assign To (Optional)',
                            hintText: 'Developer name or email',
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              onPressed: saving ? null : () => Navigator.of(dialogCtx).pop(),
                              child: const Text('Cancel'),
                            ),
                            const SizedBox(width: 10),
                            ElevatedButton(
                              onPressed: saving ? null : submit,
                              child: saving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text('Raise Ticket'),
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
  }

  Future<void> _openTicketDetail(Map<String, dynamic> ticket) async {
    final code = (ticket['ticket_code'] ?? '#${ticket['id']}').toString();
    final title = (ticket['title'] ?? 'Untitled Ticket').toString();
    final desc = (ticket['description'] ?? 'No description provided.').toString();
    final project = (ticket['project_name'] ?? ticket['project_code'] ?? 'General').toString();
    final reporter = (ticket['reporter'] ?? ticket['raised_by'] ?? '—').toString();
    final assignee = (ticket['assigned_to'] ?? 'Unassigned').toString();
    final severity = (ticket['severity'] ?? ticket['priority'] ?? 'Medium').toString();
    String currentStatus = (ticket['status'] ?? 'Open').toString();
    bool updating = false;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> changeStatus(String nextStatus) async {
              setDialogState(() => updating = true);
              try {
                final dio = ref.read(dioClientProvider).dio;
                await dio.put('/admin/tickets/${ticket['id']}/status', data: {
                  'status': nextStatus,
                });
                setDialogState(() {
                  currentStatus = nextStatus;
                  updating = false;
                });
                _showSnack('Updated $code to $nextStatus.');
                await _fetchAll(silent: true);
              } catch (err) {
                setDialogState(() => updating = false);
                _showSnack(DioClient.parseError(err).message, isError: true);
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
                            StatusBadge(label: code, tone: BadgeTone.primary),
                            const SizedBox(width: 8),
                            StatusBadge(label: currentStatus, tone: _statusTone(currentStatus)),
                            const Spacer(),
                            IconButton(
                              onPressed: () => Navigator.of(dialogCtx).pop(),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Text(
                          title,
                          style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800),
                        ),
                        const Divider(height: 20),
                        Text(
                          desc.isEmpty ? 'No description provided.' : desc,
                          style: const TextStyle(fontSize: 13.5, height: 1.5),
                        ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            StatusBadge(label: 'Project: $project', tone: BadgeTone.neutral),
                            StatusBadge(label: 'Severity: $severity', tone: _severityTone(severity)),
                            StatusBadge(label: 'Assignee: $assignee', tone: BadgeTone.neutral),
                            StatusBadge(label: 'Reporter: $reporter', tone: BadgeTone.neutral),
                          ],
                        ),
                        const Divider(height: 24),
                        const Text(
                          'Update Status',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final st in const ['Open', 'In Progress', 'Closed'])
                              OutlinedButton(
                                onPressed: (updating || currentStatus == st)
                                    ? null
                                    : () => changeStatus(st),
                                child: Text(st),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Align(
                          alignment: Alignment.centerRight,
                          child: ElevatedButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(),
                            child: const Text('Close'),
                          ),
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
  }

  Future<void> _deleteTicket(Map<String, dynamic> ticket) async {
    final code = (ticket['ticket_code'] ?? '#${ticket['id']}').toString();
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete Ticket',
      message: 'Delete defect ticket $code? This action cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_outline,
    );
    if (!confirmed) return;

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.delete('/admin/tickets/${ticket['id']}');
      _showSnack('Deleted ticket $code.');
      await _fetchAll();
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final isQaMember = (session.role ?? '').trim().toLowerCase() == 'qa member';
    final filtered = _filteredTickets;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final totalCount = _tickets.length;
    final openCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'open' || s == 'reopened';
    }).length;
    final inProgressCount = _tickets
        .where((t) => (t['status'] ?? '').toString().toLowerCase() == 'in progress')
        .length;
    final closedCount = _tickets.where((t) {
      final s = (t['status'] ?? '').toString().toLowerCase();
      return s == 'resolved' || s == 'closed' || s == 'verified';
    }).length;

    return ResponsiveShell(
      pageTitle: 'Defect Tickets',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchAll(),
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
                  final compact = constraints.maxWidth < 720;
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
                          Icons.confirmation_number_outlined,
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
                              'Defect Tickets',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            const Text(
                              'Track, triage, and manage QA defect tickets across projects.',
                              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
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
                        label: Text(_gridView ? 'Table List' : 'Cards Grid'),
                      ),
                      ElevatedButton.icon(
                        onPressed: _openCreateTicketDialog,
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Raise Ticket'),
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
            LayoutBuilder(
              builder: (context, constraints) {
                final kpis = [
                  ('Total Tickets', '$totalCount', 'All Bugs', Icons.confirmation_number_outlined),
                  ('Open / Reopened', '$openCount', 'Needs Action', Icons.error_outline),
                  ('In Progress', '$inProgressCount', 'Active Fix', Icons.build_circle_outlined),
                  ('Resolved / Closed', '$closedCount', 'Completed', Icons.check_circle_outline),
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

                if (constraints.maxWidth >= 920) {
                  return Row(
                    children: [
                      for (var i = 0; i < kpis.length; i++) ...[
                        if (i > 0) const SizedBox(width: 12),
                        Expanded(child: buildCard(kpis[i])),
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
                  children: kpis.map((k) => SizedBox(width: w, child: buildCard(k))).toList(),
                );
              },
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 920;
                  final searchField = TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText: 'Search by ticket code, title, project, assignee...',
                      prefixIcon: const Icon(
                        Icons.search,
                        size: 18,
                        color: AppColors.textSecondary,
                      ),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(color: border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: BorderSide(color: border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(999),
                        borderSide: const BorderSide(
                          color: AppColors.primary,
                          width: 1.5,
                        ),
                      ),
                    ),
                  );

                  final filters = Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _TicketFilterDropdown(
                        value: _statusFilter,
                        width: 140,
                        items: {
                          'All': 'All Statuses',
                          for (final s in _statuses) s: s,
                        },
                        onChanged: (v) => setState(() => _statusFilter = v),
                      ),
                      _TicketFilterDropdown(
                        value: _severityFilter,
                        width: 138,
                        items: {
                          'All': 'All Severities',
                          for (final s in _severities) s: s,
                        },
                        onChanged: (v) => setState(() => _severityFilter = v),
                      ),
                      if (_projects.isNotEmpty)
                        _TicketFilterDropdown(
                          value: _projectFilter,
                          width: 165,
                          items: {
                            'All': 'All Projects',
                            for (final p in _projects)
                              '${p['id']}': '${p['name'] ?? p['project_code']}',
                          },
                          onChanged: (v) => setState(() => _projectFilter = v),
                        ),
                      IconButton(
                        tooltip: 'Refresh',
                        onPressed: () => _fetchAll(),
                        icon: const Icon(Icons.refresh, size: 19),
                      ),
                    ],
                  );

                  if (wide) {
                    return Row(
                      children: [
                        Expanded(child: searchField),
                        const SizedBox(width: 12),
                        filters,
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      searchField,
                      const SizedBox(height: 10),
                      filters,
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                const Icon(
                  Icons.confirmation_number_outlined,
                  size: 19,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  'Ticket Records',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: primaryInk,
                  ),
                ),
                const SizedBox(width: 10),
                StatusBadge(
                  label: '${filtered.length} ${filtered.length == 1 ? 'Ticket' : 'Tickets'}',
                  tone: BadgeTone.primary,
                ),
              ],
            ),
            const SizedBox(height: 12),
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
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.danger.withValues(alpha: 0.4)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: AppColors.danger),
                    const SizedBox(width: 12),
                    Expanded(child: Text(_error!)),
                    OutlinedButton(onPressed: () => _fetchAll(), child: const Text('Retry')),
                  ],
                ),
              )
            else if (filtered.isEmpty)
              Container(
                padding: const EdgeInsets.all(36),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  children: [
                    const Icon(
                      Icons.confirmation_number_outlined,
                      size: 38,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _tickets.isEmpty
                          ? 'No Defect Tickets Yet'
                          : 'No Matching Tickets Found',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: primaryInk,
                      ),
                    ),
                  ],
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final showCards = _gridView || constraints.maxWidth < 900;
                  if (showCards) {
                    final w = constraints.maxWidth >= 680
                        ? (constraints.maxWidth - 12) / 2
                        : constraints.maxWidth;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: filtered.map((t) {
                        final status = (t['status'] ?? 'Open').toString();
                        final severity = (t['severity'] ?? t['priority'] ?? 'Medium').toString();
                        return SizedBox(
                          width: w,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _openTicketDetail(t),
                            child: Container(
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
                                      StatusBadge(
                                        label: (t['ticket_code'] ?? '#${t['id']}').toString(),
                                        tone: BadgeTone.primary,
                                      ),
                                      const Spacer(),
                                      StatusBadge(label: status, tone: _statusTone(status)),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    (t['title'] ?? 'Untitled Ticket').toString(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: primaryInk,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      StatusBadge(
                                        label: (t['project_name'] ?? t['project_code'] ?? 'General').toString(),
                                        tone: BadgeTone.neutral,
                                      ),
                                      StatusBadge(
                                        label: severity,
                                        tone: _severityTone(severity),
                                      ),
                                      StatusBadge(
                                        label: (t['assigned_to'] ?? 'Unassigned').toString(),
                                        tone: BadgeTone.neutral,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  }

                  return Container(
                    decoration: BoxDecoration(
                      color: surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: border),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(15),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Expanded(flex: 2, child: _TicketHead('TICKET CODE')),
                              Expanded(flex: 4, child: _TicketHead('TITLE')),
                              Expanded(flex: 2, child: _TicketHead('PROJECT')),
                              Expanded(flex: 2, child: _TicketHead('ASSIGNEE')),
                              Expanded(flex: 2, child: _TicketHead('SEVERITY')),
                              Expanded(flex: 2, child: _TicketHead('STATUS')),
                              SizedBox(width: 90, child: _TicketHead('ACTIONS')),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        for (var i = 0; i < filtered.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: StatusBadge(
                                      label: (filtered[i]['ticket_code'] ??
                                              '#${filtered[i]['id']}')
                                          .toString(),
                                      tone: BadgeTone.primary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 4,
                                  child: Text(
                                    (filtered[i]['title'] ?? 'Untitled').toString(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: primaryInk,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    (filtered[i]['project_name'] ??
                                            filtered[i]['project_code'] ??
                                            'General')
                                        .toString(),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    (filtered[i]['assigned_to'] ?? 'Unassigned')
                                        .toString(),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: StatusBadge(
                                      label: (filtered[i]['severity'] ??
                                              filtered[i]['priority'] ??
                                              'Medium')
                                          .toString(),
                                      tone: _severityTone((filtered[i]['severity'] ??
                                              filtered[i]['priority'] ??
                                              'Medium')
                                          .toString()),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: StatusBadge(
                                      label: (filtered[i]['status'] ?? 'Open').toString(),
                                      tone: _statusTone(
                                          (filtered[i]['status'] ?? 'Open').toString()),
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 90,
                                  child: Row(
                                    children: [
                                      IconButton(
                                        tooltip: 'View & Update Status',
                                        icon: const Icon(Icons.visibility_outlined, size: 18),
                                        onPressed: () => _openTicketDetail(filtered[i]),
                                      ),
                                      if (isQaMember)
                                        IconButton(
                                          tooltip: 'Delete Ticket',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                            color: AppColors.danger,
                                          ),
                                          onPressed: () => _deleteTicket(filtered[i]),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _TicketFilterDropdown extends StatelessWidget {
  const _TicketFilterDropdown({
    required this.value,
    required this.width,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final double width;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    return SizedBox(
      width: width,
      child: DropdownButtonFormField<String>(
        initialValue: items.containsKey(value) ? value : 'All',
        isDense: true,
        isExpanded: true,
        style: TextStyle(
          fontSize: 12.5,
          color: isDark ? Colors.white : AppColors.textPrimary,
        ),
        decoration: InputDecoration(
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: border),
          ),
        ),
        items: items.entries
            .map(
              (e) => DropdownMenuItem(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
            )
            .toList(),
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }
}

class _TicketHead extends StatelessWidget {
  const _TicketHead(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        color: AppColors.textSecondary,
      ),
    );
  }
}
