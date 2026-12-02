import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_dropdown.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';

enum _ProjectViewMode { board, cards, table }

class ProjectsScreen extends ConsumerStatefulWidget {
  const ProjectsScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<ProjectsScreen> createState() => _ProjectsScreenState();
}

class _ProjectsScreenState extends ConsumerState<ProjectsScreen> {
  static const _projectTypes = [
    'Website',
    'Mobile App',
    'Web and Mobile',
    'Desktop App',
  ];
  static const _statusOptions = [
    'In Progress',
    'Review',
    'Revision',
    'Done',
    'Active',
    'Completed',
    'On Hold',
  ];
  static const _defaultBoardColumns = [
    'In Progress',
    'Review',
    'Revision',
    'Done',
  ];
  static const _boardColsPrefKey = 'projects_board_columns';
  static const _boardCollapsedPrefKey = 'projects_board_collapsed';
  static const _viewModePrefKey = 'projects_view_mode';
  static const _priorities = ['Critical', 'High', 'Medium', 'Low'];

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _projects = [];
  List<Map<String, dynamic>> _leads = [];
  StreamSubscription<SocketEvent>? _socketSub;

  String _search = '';
  String _typeFilter = 'All';
  String _statusFilter = 'All';
  String _sortBy = 'Last Updated';
  _ProjectViewMode _viewMode = _ProjectViewMode.board;
  List<String> _boardColumns = List<String>.from(_defaultBoardColumns);
  Set<String> _collapsedColumns = {};

  @override
  void initState() {
    super.initState();
    _loadBoardPrefs();
    _fetchAll();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (event.name == 'data_synced') {
        _fetchAll(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    super.dispose();
  }

  Future<void> _loadBoardPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cols = prefs.getStringList(_boardColsPrefKey);
      final collapsed = prefs.getStringList(_boardCollapsedPrefKey);
      final savedView = prefs.getString(_viewModePrefKey);
      if (!mounted) return;
      setState(() {
        if (cols != null && cols.isNotEmpty) {
          _boardColumns = cols;
        }
        if (collapsed != null) {
          _collapsedColumns = collapsed.toSet();
        }
        if (savedView != null) {
          _viewMode = _ProjectViewMode.values.firstWhere(
            (m) => m.name == savedView,
            orElse: () => _ProjectViewMode.board,
          );
        }
      });
    } catch (_) {}
  }

  Future<void> _saveBoardPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_boardColsPrefKey, _boardColumns);
      await prefs.setStringList(_boardCollapsedPrefKey, _collapsedColumns.toList());
      await prefs.setString(_viewModePrefKey, _viewMode.name);
    } catch (_) {}
  }

  Future<void> _moveProjectStatus(
    Map<String, dynamic> project,
    String targetStatus,
  ) async {
    final id = project['id'];
    if (id == null) return;
    final prevStatus = (project['status'] ?? 'In Progress').toString();
    setState(() {
      _projects = _projects
          .map((p) => p['id'] == id ? {...p, 'status': targetStatus} : p)
          .toList();
    });
    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.put('/admin/projects/$id', data: {'status': targetStatus});
      _showSnack('Moved "${project['name'] ?? 'Project'}" to $targetStatus.');
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _projects = _projects
            .map((p) => p['id'] == id ? {...p, 'status': prevStatus} : p)
            .toList();
      });
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  void _moveBoardColumn(int fromIdx, int delta) {
    final toIdx = fromIdx + delta;
    if (toIdx < 0 || toIdx >= _boardColumns.length) return;
    setState(() {
      final col = _boardColumns.removeAt(fromIdx);
      _boardColumns.insert(toIdx, col);
    });
    _saveBoardPrefs();
  }

  void _toggleCollapseColumn(String colName) {
    setState(() {
      if (_collapsedColumns.contains(colName)) {
        _collapsedColumns.remove(colName);
      } else {
        _collapsedColumns.add(colName);
      }
    });
    _saveBoardPrefs();
  }

  void _removeCustomColumn(String colName) {
    if (_boardColumns.length <= 1) return;
    setState(() {
      _boardColumns.remove(colName);
      _collapsedColumns.remove(colName);
    });
    _saveBoardPrefs();
  }

  Future<void> _openAddStatusDialog() async {
    final ctrl = TextEditingController();
    String? errText;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Status Column'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Status Name',
              hintText: 'e.g. QA Hold, Deployment',
              errorText: errText,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final val = ctrl.text.trim();
                if (val.isEmpty) {
                  setDialogState(() => errText = 'Enter a status name.');
                  return;
                }
                if (_boardColumns
                    .any((c) => c.toLowerCase() == val.toLowerCase())) {
                  setDialogState(() => errText = 'Status column already exists.');
                  return;
                }
                setState(() => _boardColumns.add(val));
                _saveBoardPrefs();
                Navigator.of(ctx).pop();
              },
              child: const Text('Add Status'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
  }

  bool _canManageProjects(String? role) {
    final r = (role ?? '').trim().toLowerCase();
    return r == 'manager' ||
        r == 'qa lead' ||
        r == 'admin' ||
        r == 'super admin' ||
        r == 'administrator';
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
      final projectsRes = await dio.get<List<dynamic>>('/admin/projects');
      final projList = (projectsRes.data ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      List<Map<String, dynamic>> leadList = _leads;
      try {
        final leadsRes = await dio.get<List<dynamic>>('/admin/project-leads');
        leadList = (leadsRes.data ?? const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _projects = projList;
        _leads = leadList;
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
    final q = _search.trim().toLowerCase();
    final list = _projects.where((p) {
      final name = (p['name'] ?? '').toString().toLowerCase();
      final code = (p['project_code'] ?? '').toString().toLowerCase();
      final type = (p['department'] ?? '').toString();
      final status = (p['status'] ?? 'Active').toString();

      if (q.isNotEmpty &&
          !name.contains(q) &&
          !code.contains(q) &&
          !type.toLowerCase().contains(q)) {
        return false;
      }
      if (_typeFilter != 'All' && type != _typeFilter) return false;
      if (_viewMode != _ProjectViewMode.board &&
          _statusFilter != 'All' &&
          status != _statusFilter) {
        return false;
      }
      return true;
    }).toList();

    if (_sortBy == 'Name') {
      list.sort((a, b) =>
          (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
    } else if (_sortBy == 'Date') {
      list.sort((a, b) => (b['created_at'] ?? '')
          .toString()
          .compareTo((a['created_at'] ?? '').toString()));
    } else {
      list.sort((a, b) =>
          ((b['id'] as num?)?.toInt() ?? 0).compareTo((a['id'] as num?)?.toInt() ?? 0));
    }
    return list;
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

  String _nextProjectCode() {
    var maxNum = 0;
    final regex = RegExp(r'^PRJ-KSV-(\d+)$', caseSensitive: false);
    for (final p in _projects) {
      final m = regex.firstMatch((p['project_code'] ?? '').toString().trim());
      if (m != null) {
        final numVal = int.tryParse(m.group(1) ?? '') ?? 0;
        if (numVal > maxNum) maxNum = numVal;
      }
    }
    return 'PRJ-KSV-${(maxNum + 1).toString().padLeft(3, '0')}';
  }

  Future<void> _openProjectDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final codeCtrl = TextEditingController(
      text: (existing?['project_code'] ?? _nextProjectCode()).toString(),
    );
    final nameCtrl = TextEditingController(
      text: (existing?['name'] ?? '').toString(),
    );
    final descCtrl = TextEditingController(
      text: (existing?['description'] ?? '').toString(),
    );
    final clientCtrl = TextEditingController(
      text: (existing?['client_name'] ?? '').toString(),
    );

    String projectType = _projectTypes.contains(existing?['department'])
        ? existing!['department'].toString()
        : _projectTypes.first;
    String status = _statusOptions.contains(existing?['status'])
        ? existing!['status'].toString()
        : 'In Progress';
    String priority = _priorities.contains(existing?['priority'])
        ? existing!['priority'].toString()
        : 'Medium';
    String leadName = (existing?['lead_name'] ?? '').toString();
    int? leadId = (existing?['project_lead_id'] as num?)?.toInt();
    DateTime? startDate = DateTime.tryParse((existing?['start_date'] ?? '').toString()) ??
        (isEdit ? null : DateTime.now());
    DateTime? endDate = DateTime.tryParse((existing?['end_date'] ?? '').toString());

    String fmtIso(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    String fmtDisplay(DateTime? d) => d == null
        ? 'Select date'
        : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

    String? formError;
    bool saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                setDialogState(() => formError = 'Project Name is required.');
                return;
              }
              setDialogState(() {
                saving = true;
                formError = null;
              });

              try {
                final dio = ref.read(dioClientProvider).dio;
                final payload = <String, dynamic>{
                  'project_code': codeCtrl.text.trim(),
                  'name': name,
                  'description': descCtrl.text.trim(),
                  'client_name': clientCtrl.text.trim(),
                  'department': projectType,
                  'status': status,
                  'priority': priority,
                  'lead_name': leadName.isEmpty ? null : leadName,
                  'project_lead_id': leadId,
                  'start_date': startDate == null ? null : fmtIso(startDate!),
                  'end_date': endDate == null ? null : fmtIso(endDate!),
                };

                if (isEdit) {
                  await dio.put('/admin/projects/${existing['id']}', data: payload);
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                  _showSnack('Updated project "$name".');
                } else {
                  await dio.post('/admin/projects', data: payload);
                  if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                  _showSnack('Created project "$name".');
                }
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
                            Expanded(
                              child: Text(
                                isEdit ? 'Edit Project' : 'Create New Project',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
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
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: codeCtrl,
                                enabled: !isEdit,
                                decoration: const InputDecoration(
                                  labelText: 'Project Code',
                                  hintText: 'PRJ-KSV-001',
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: nameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Project Name *',
                                  hintText: 'e.g. Kanavu Portal QA',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: descCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Description',
                            hintText: 'Scope, release target, or QA notes...',
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: projectType,
                                decoration: const InputDecoration(labelText: 'Project Type'),
                                items: _projectTypes
                                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => projectType = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: status,
                                decoration: const InputDecoration(labelText: 'Status'),
                                items: _statusOptions
                                    .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => status = v);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: priority,
                                decoration: const InputDecoration(labelText: 'Priority'),
                                items: _priorities
                                    .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => priority = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                controller: clientCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Client / Product',
                                  hintText: 'Optional',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: ctx,
                                    initialDate: startDate ?? DateTime.now(),
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (picked != null) {
                                    setDialogState(() => startDate = picked);
                                  }
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Start Date',
                                    prefixIcon: Icon(Icons.calendar_today_outlined, size: 17),
                                  ),
                                  child: Text(fmtDisplay(startDate)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: ctx,
                                    initialDate: endDate ?? startDate ?? DateTime.now(),
                                    firstDate: DateTime(2020),
                                    lastDate: DateTime(2035),
                                  );
                                  if (picked != null) {
                                    setDialogState(() => endDate = picked);
                                  }
                                },
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                    labelText: 'Target End Date',
                                    prefixIcon: Icon(Icons.event_outlined, size: 17),
                                  ),
                                  child: Text(fmtDisplay(endDate)),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_leads.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          DropdownButtonFormField<int?>(
                            initialValue: _leads.any((l) => (l['id'] as num?)?.toInt() == leadId)
                                ? leadId
                                : null,
                            decoration: const InputDecoration(labelText: 'Project Lead'),
                            items: [
                              const DropdownMenuItem<int?>(
                                value: null,
                                child: Text('Unassigned'),
                              ),
                              for (final l in _leads)
                                DropdownMenuItem<int?>(
                                  value: (l['id'] as num?)?.toInt(),
                                  child: Text(
                                    (l['full_name'] ?? l['email'] ?? 'Lead').toString(),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (val) {
                              setDialogState(() {
                                leadId = val;
                                final match = _leads.where(
                                  (l) => (l['id'] as num?)?.toInt() == val,
                                );
                                leadName = match.isNotEmpty
                                    ? (match.first['full_name'] ?? '').toString()
                                    : '';
                              });
                            },
                          ),
                        ],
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
                                  : Text(isEdit ? 'Save Project' : 'Create Project'),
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

  Future<void> _deleteProject(Map<String, dynamic> project) async {
    final name = (project['name'] ?? project['project_code'] ?? 'this project').toString();
    final confirmed = await showConfirmDialog(
      context,
      title: 'Delete Project',
      message: 'Delete "$name" and its workspace records? This cannot be undone.',
      confirmLabel: 'Delete',
      destructive: true,
      icon: Icons.delete_outline,
    );
    if (!confirmed) return;

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.delete('/admin/projects/${project['id']}');
      _showSnack('Deleted "$name".');
      await _fetchAll();
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  BadgeTone _statusTone(String status) {
    final s = status.toLowerCase();
    if (s == 'completed') return BadgeTone.success;
    if (s == 'in progress' || s == 'active') return BadgeTone.primary;
    if (s == 'on hold') return BadgeTone.danger;
    return BadgeTone.neutral;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final canCreate = _canManageProjects(session.role);
    final filtered = _filteredProjects;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final totalCount = _projects.length;
    final inProgressCount = _projects.where((p) {
      final s = (p['status'] ?? '').toString().toLowerCase();
      return s == 'in progress' || s == 'active';
    }).length;
    final notStartedCount = _projects.where((p) {
      final s = (p['status'] ?? '').toString().toLowerCase();
      return s == 'not started' || s == 'planning';
    }).length;
    final completedCount = _projects
        .where((p) => (p['status'] ?? '').toString().toLowerCase() == 'completed')
        .length;

    return ResponsiveShell(
      pageTitle: 'Projects Workspace',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchAll(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _ProjectsHeaderBanner(
              viewMode: _viewMode,
              canCreate: canCreate,
              onChangeView: (mode) {
                setState(() => _viewMode = mode);
                _saveBoardPrefs();
              },
              onCreate: () => _openProjectDialog(),
            ),
            const SizedBox(height: 14),
            if (_viewMode != _ProjectViewMode.board) ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final kpis = [
                    ('Total Projects', '$totalCount', 'Workspaces', Icons.folder_outlined),
                    ('In Progress', '$inProgressCount', 'Active QA', Icons.play_circle_outline),
                    ('Not Started', '$notStartedCount', 'Pipeline', Icons.schedule),
                    ('Completed', '$completedCount', 'Delivered', Icons.check_circle_outline),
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
            ],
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
                      hintText: 'Search by project name, code, project type...',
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
                      _FilterPill(
                        value: _typeFilter,
                        width: 158,
                        items: {
                          'All': 'All Project Types',
                          for (final t in _projectTypes) t: t,
                        },
                        onChanged: (v) => setState(() => _typeFilter = v),
                      ),
                      if (_viewMode != _ProjectViewMode.board)
                        _FilterPill(
                          value: _statusFilter,
                          width: 136,
                          items: {
                            'All': 'All Statuses',
                            for (final s in _statusOptions) s: s,
                          },
                          onChanged: (v) => setState(() => _statusFilter = v),
                        ),
                      _FilterPill(
                        value: _sortBy,
                        width: 175,
                        items: const {
                          'Last Updated': 'Sort by: Last Updated',
                          'Name': 'Sort by: Name',
                          'Date': 'Sort by: Date',
                        },
                        onChanged: (v) => setState(() => _sortBy = v),
                      ),
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: border),
                        ),
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          tooltip: 'Refresh',
                          onPressed: () => _fetchAll(),
                          icon: const Icon(
                            Icons.refresh,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                        ),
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
                const Icon(Icons.folder_outlined, size: 19, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(
                  'Total Projects',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: primaryInk,
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                  decoration: BoxDecoration(
                    color: softBlue,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isDark
                          ? AppColors.primary.withValues(alpha: 0.4)
                          : AppColors.primaryBorder,
                    ),
                  ),
                  child: Text(
                    '${filtered.length} ${filtered.length == 1 ? 'Project' : 'Projects'}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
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
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: softBlue,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.create_new_folder_outlined,
                        color: AppColors.primary,
                        size: 28,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _projects.isEmpty
                          ? 'No Projects Created Yet'
                          : 'No Matching Projects Found',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: primaryInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: const Text(
                        'Your workspace is clean and ready. Kickstart test operations by creating your first QA project.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                      ),
                    ),
                    if (canCreate && _projects.isEmpty) ...[
                      const SizedBox(height: 18),
                      ElevatedButton.icon(
                        onPressed: () => _openProjectDialog(),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Create Project'),
                      ),
                    ],
                  ],
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  if (_viewMode == _ProjectViewMode.board) {
                    return _KanbanBoardView(
                      projects: filtered,
                      columns: _boardColumns,
                      defaultColumns: _defaultBoardColumns,
                      collapsedColumns: _collapsedColumns,
                      canManage: canCreate,
                      onOpen: (p) => context.go(
                        '${RoleRoutes.getRolePath('/projects', session.role)}/${p['id']}',
                      ),
                      onMoveProject: _moveProjectStatus,
                      onEdit: (p) => _openProjectDialog(existing: p),
                      onDelete: _deleteProject,
                      onMoveColumn: _moveBoardColumn,
                      onToggleCollapse: _toggleCollapseColumn,
                      onAddStatus: _openAddStatusDialog,
                      onRemoveColumn: _removeCustomColumn,
                    );
                  }

                  if (_viewMode == _ProjectViewMode.cards) {
                    final maxW = constraints.maxWidth;
                    final cols = maxW >= 1020 ? 3 : (maxW >= 620 ? 2 : 1);
                    const gap = 14.0;
                    final cardW = (maxW - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final p in filtered)
                          SizedBox(
                            width: cardW,
                            child: _ProjectGridCard(
                              project: p,
                              canManage: canCreate,
                              statusTone: _statusTone(
                                (p['status'] ?? 'Active').toString(),
                              ),
                              onOpen: () => context.go(
                                '${RoleRoutes.getRolePath('/projects', session.role)}/${p['id']}',
                              ),
                              onEdit: () => _openProjectDialog(existing: p),
                              onDelete: () => _deleteProject(p),
                            ),
                          ),
                      ],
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
                              Expanded(flex: 3, child: _TblHead('PROJECT')),
                              Expanded(flex: 2, child: _TblHead('CODE')),
                              Expanded(flex: 2, child: _TblHead('TYPE')),
                              Expanded(flex: 2, child: _TblHead('LEAD')),
                              Expanded(flex: 2, child: _TblHead('STATUS')),
                              SizedBox(width: 96, child: _TblHead('ACTIONS')),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        for (var i = 0; i < filtered.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _ProjectTableRow(
                            project: filtered[i],
                            canManage: canCreate,
                            statusTone:
                                _statusTone((filtered[i]['status'] ?? 'Active').toString()),
                            onOpen: () => context.go(
                              '${RoleRoutes.getRolePath('/projects', session.role)}/${filtered[i]['id']}',
                            ),
                            onEdit: () => _openProjectDialog(existing: filtered[i]),
                            onDelete: () => _deleteProject(filtered[i]),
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

class _KanbanBoardView extends StatelessWidget {
  const _KanbanBoardView({
    required this.projects,
    required this.columns,
    required this.defaultColumns,
    required this.collapsedColumns,
    required this.canManage,
    required this.onOpen,
    required this.onMoveProject,
    required this.onEdit,
    required this.onDelete,
    required this.onMoveColumn,
    required this.onToggleCollapse,
    required this.onAddStatus,
    required this.onRemoveColumn,
  });

  final List<Map<String, dynamic>> projects;
  final List<String> columns;
  final List<String> defaultColumns;
  final Set<String> collapsedColumns;
  final bool canManage;
  final void Function(Map<String, dynamic> project) onOpen;
  final void Function(Map<String, dynamic> project, String targetStatus)
      onMoveProject;
  final void Function(Map<String, dynamic> project) onEdit;
  final void Function(Map<String, dynamic> project) onDelete;
  final void Function(int fromIdx, int delta) onMoveColumn;
  final void Function(String colName) onToggleCollapse;
  final VoidCallback onAddStatus;
  final void Function(String colName) onRemoveColumn;

  String _resolveColumnForStatus(String rawStatus) {
    final s = rawStatus.trim().toLowerCase();
    for (final col in columns) {
      if (col.toLowerCase() == s) return col;
    }
    if (s == 'active' || s == 'in progress') {
      return columns.firstWhere(
        (c) => c.toLowerCase() == 'in progress',
        orElse: () => columns.first,
      );
    }
    if (s == 'in review' || s == 'review' || s == 'qa review' || s == 'testing') {
      return columns.firstWhere(
        (c) => c.toLowerCase() == 'review',
        orElse: () => columns.first,
      );
    }
    if (s == 'revision') {
      return columns.firstWhere(
        (c) => c.toLowerCase() == 'revision',
        orElse: () => columns.first,
      );
    }
    if (s == 'completed' || s == 'done' || s == 'closed') {
      return columns.firstWhere(
        (c) => c.toLowerCase() == 'done',
        orElse: () => columns.last,
      );
    }
    return columns.first;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colBg =
        isDark ? AppColors.darkSurfaceElevated : const Color(0xFFF4F5F7);
    final cardBg = isDark ? AppColors.darkSurface : Colors.white;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;

    final grouped = <String, List<Map<String, dynamic>>>{
      for (final col in columns) col: <Map<String, dynamic>>[],
    };
    for (final p in projects) {
      final col = _resolveColumnForStatus((p['status'] ?? 'In Progress').toString());
      grouped[col]?.add(p);
    }

    Widget buildColumn(int colIdx) {
      final colName = columns[colIdx];
      final items = grouped[colName] ?? const <Map<String, dynamic>>[];
      final isCollapsed = collapsedColumns.contains(colName);
      final isDone = colName.toLowerCase() == 'done';

      return DragTarget<Map<String, dynamic>>(
        onWillAcceptWithDetails: (details) =>
            canManage &&
            _resolveColumnForStatus((details.data['status'] ?? '').toString()) !=
                colName,
        onAcceptWithDetails: (details) => onMoveProject(details.data, colName),
        builder: (context, candidateData, rejectedData) {
          final isHovering = candidateData.isNotEmpty;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: isHovering
                  ? AppColors.primary.withValues(alpha: 0.08)
                  : colBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isHovering
                    ? AppColors.primary
                    : border.withValues(alpha: 0.6),
                width: isHovering ? 1.5 : 1,
              ),
            ),
            child: isCollapsed
                ? InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => onToggleCollapse(colName),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 10,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.unfold_more,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          const SizedBox(height: 8),
                          RotatedBox(
                            quarterTurns: 3,
                            child: Text(
                              '${colName.toUpperCase()} (${items.length})',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      colName.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  if (isDone) ...[
                                    const SizedBox(width: 4),
                                    const Icon(
                                      Icons.check,
                                      size: 14,
                                      color: AppColors.success,
                                    ),
                                  ],
                                  const SizedBox(width: 6),
                                  Text(
                                    '${items.length}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Collapse Column',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 24,
                                minHeight: 24,
                              ),
                              icon: const Icon(
                                Icons.unfold_less,
                                size: 15,
                                color: AppColors.textSecondary,
                              ),
                              onPressed: () => onToggleCollapse(colName),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Status Options',
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 24,
                                minHeight: 24,
                              ),
                              icon: const Icon(
                                Icons.more_vert,
                                size: 16,
                                color: AppColors.textSecondary,
                              ),
                              onSelected: (value) {
                                if (value == 'left') {
                                  onMoveColumn(colIdx, -1);
                                } else if (value == 'right') {
                                  onMoveColumn(colIdx, 1);
                                } else if (value == 'delete') {
                                  onRemoveColumn(colName);
                                }
                              },
                              itemBuilder: (context) => [
                                if (colIdx > 0)
                                  const PopupMenuItem<String>(
                                    value: 'left',
                                    child: Row(
                                      children: [
                                        Icon(Icons.chevron_left, size: 16),
                                        SizedBox(width: 8),
                                        Text('Move Left'),
                                      ],
                                    ),
                                  ),
                                if (colIdx < columns.length - 1)
                                  const PopupMenuItem<String>(
                                    value: 'right',
                                    child: Row(
                                      children: [
                                        Icon(Icons.chevron_right, size: 16),
                                        SizedBox(width: 8),
                                        Text('Move Right'),
                                      ],
                                    ),
                                  ),
                                if (columns.length > 1)
                                  const PopupMenuItem<String>(
                                    value: 'delete',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.delete_outline,
                                          size: 16,
                                          color: AppColors.danger,
                                        ),
                                        SizedBox(width: 8),
                                        Text(
                                          'Delete Status',
                                          style: TextStyle(
                                            color: AppColors.danger,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 22),
                          child: Center(
                            child: Text(
                              'No projects',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textMuted.withValues(alpha: 0.8),
                              ),
                            ),
                          ),
                        )
                      else
                        for (var i = 0; i < items.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _buildCardWidget(
                            items[i],
                            colIdx,
                            cardBg,
                            border,
                            primaryInk,
                          ),
                        ],
                    ],
                  ),
          );
        },
      );
    }

    final addStatusBtn = InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onAddStatus,
      child: Container(
        width: 140,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        decoration: BoxDecoration(
          color: colBg.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.add, size: 20, color: AppColors.primary),
            SizedBox(height: 4),
            Text(
              'Add Status',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final expandedCount =
            columns.where((c) => !collapsedColumns.contains(c)).length;
        if (constraints.maxWidth >= 980 && columns.length <= 4 && expandedCount > 0) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < columns.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                collapsedColumns.contains(columns[i])
                    ? SizedBox(width: 52, child: buildColumn(i))
                    : Expanded(child: buildColumn(i)),
              ],
              const SizedBox(width: 12),
              addStatusBtn,
            ],
          );
        }
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < columns.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                SizedBox(
                  width: collapsedColumns.contains(columns[i]) ? 52 : 275,
                  child: buildColumn(i),
                ),
              ],
              const SizedBox(width: 12),
              addStatusBtn,
            ],
          ),
        );
      },
    );
  }

  Widget _buildCardWidget(
    Map<String, dynamic> project,
    int colIdx,
    Color cardBg,
    Color border,
    Color primaryInk,
  ) {
    final prevCol = colIdx > 0 ? columns[colIdx - 1] : null;
    final nextCol = colIdx < columns.length - 1 ? columns[colIdx + 1] : null;

    final card = _KanbanProjectCard(
      project: project,
      cardBg: cardBg,
      border: border,
      primaryInk: primaryInk,
      canManage: canManage,
      prevStatusLabel: prevCol,
      nextStatusLabel: nextCol,
      onOpen: () => onOpen(project),
      onMoveLeft:
          prevCol != null ? () => onMoveProject(project, prevCol) : null,
      onMoveRight:
          nextCol != null ? () => onMoveProject(project, nextCol) : null,
      onEdit: () => onEdit(project),
      onDelete: () => onDelete(project),
    );

    if (!canManage) return card;
    return Draggable<Map<String, dynamic>>(
      data: project,
      feedback: Material(
        color: Colors.transparent,
        child: SizedBox(width: 260, child: Opacity(opacity: 0.9, child: card)),
      ),
      childWhenDragging: Opacity(opacity: 0.4, child: card),
      child: card,
    );
  }
}

class _KanbanProjectCard extends StatelessWidget {
  const _KanbanProjectCard({
    required this.project,
    required this.cardBg,
    required this.border,
    required this.primaryInk,
    required this.canManage,
    required this.prevStatusLabel,
    required this.nextStatusLabel,
    required this.onOpen,
    required this.onMoveLeft,
    required this.onMoveRight,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> project;
  final Color cardBg;
  final Color border;
  final Color primaryInk;
  final bool canManage;
  final String? prevStatusLabel;
  final String? nextStatusLabel;
  final VoidCallback onOpen;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final name = (project['name'] ?? 'Untitled Project').toString();
    final code = (project['project_code'] ?? 'PRJ').toString();
    final dept = (project['department'] ?? 'Website').toString().toUpperCase();
    final lead = (project['lead_name'] ?? 'Unassigned').toString().trim();
    final priority = (project['priority'] ?? 'Medium').toString().toLowerCase();
    final tcCount = (project['test_cases'] as num?)?.toInt() ?? 0;
    final tkCount = (project['tickets_count'] as num?)?.toInt() ?? 0;

    final deptColor = switch (dept) {
      'MOBILE APP' => const Color(0xFF7C3AED),
      'WEB AND MOBILE' => const Color(0xFF0284C7),
      'DESKTOP APP' => const Color(0xFFD97706),
      _ => AppColors.success,
    };

    final (IconData prioIcon, Color prioColor) = switch (priority) {
      'critical' || 'high' => (Icons.keyboard_double_arrow_up, AppColors.danger),
      'low' => (Icons.keyboard_arrow_down, AppColors.primary),
      _ => (Icons.drag_handle, AppColors.warning),
    };

    final initials = lead.isNotEmpty
        ? lead
            .split(RegExp(r'\s+'))
            .where((s) => s.isNotEmpty)
            .take(2)
            .map((s) => s[0].toUpperCase())
            .join()
        : 'U';

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onOpen,
      child: Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.03),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: primaryInk,
                      height: 1.3,
                    ),
                  ),
                ),
                if (canManage)
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    iconSize: 17,
                    icon: const Icon(
                      Icons.more_horiz,
                      size: 17,
                      color: AppColors.textSecondary,
                    ),
                    onSelected: (v) {
                      if (v == 'left') onMoveLeft?.call();
                      if (v == 'right') onMoveRight?.call();
                      if (v == 'edit') onEdit();
                      if (v == 'delete') onDelete();
                    },
                    itemBuilder: (_) => [
                      if (onMoveLeft != null)
                        PopupMenuItem(
                          value: 'left',
                          child: Row(
                            children: [
                              const Icon(Icons.arrow_back, size: 16),
                              const SizedBox(width: 8),
                              Text('Move to $prevStatusLabel'),
                            ],
                          ),
                        ),
                      if (onMoveRight != null)
                        PopupMenuItem(
                          value: 'right',
                          child: Row(
                            children: [
                              const Icon(Icons.arrow_forward, size: 16),
                              const SizedBox(width: 8),
                              Text('Move to $nextStatusLabel'),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit_outlined, size: 16),
                            SizedBox(width: 8),
                            Text('Edit Project'),
                          ],
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline, size: 16, color: AppColors.danger),
                            SizedBox(width: 8),
                            Text('Delete', style: TextStyle(color: AppColors.danger)),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: deptColor,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                dept,
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 16,
                  height: 16,
                  decoration: BoxDecoration(
                    color: AppColors.success,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const Icon(
                    Icons.bookmark,
                    size: 11,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    code,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
                Text(
                  '$tcCount',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 3),
                const Icon(
                  Icons.description_outlined,
                  size: 13,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 7),
                Text(
                  '$tkCount',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 2),
                const Icon(
                  Icons.bug_report_outlined,
                  size: 13,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 6),
                Icon(prioIcon, size: 15, color: prioColor),
                const SizedBox(width: 6),
                Tooltip(
                  message: lead,
                  child: CircleAvatar(
                    radius: 11,
                    backgroundColor: AppColors.primarySoft,
                    child: Text(
                      initials,
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectsHeaderBanner extends StatelessWidget {
  const _ProjectsHeaderBanner({
    required this.viewMode,
    required this.canCreate,
    required this.onChangeView,
    required this.onCreate,
  });

  final _ProjectViewMode viewMode;
  final bool canCreate;
  final ValueChanged<_ProjectViewMode> onChangeView;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    return Container(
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
                child: const Icon(Icons.folder_outlined, color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Projects Workspace',
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: primaryInk,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Track projects, monitor test execution progress, and manage QA workspace folders.',
                      style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          );

          final viewToggle = Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ViewSegBtn(
                  active: viewMode == _ProjectViewMode.board,
                  icon: Icons.view_kanban_outlined,
                  label: 'Board',
                  onTap: () => onChangeView(_ProjectViewMode.board),
                ),
                _ViewSegBtn(
                  active: viewMode == _ProjectViewMode.cards,
                  icon: Icons.grid_view_outlined,
                  label: 'Cards',
                  onTap: () => onChangeView(_ProjectViewMode.cards),
                ),
                _ViewSegBtn(
                  active: viewMode == _ProjectViewMode.table,
                  icon: Icons.table_rows_outlined,
                  label: 'Table List',
                  onTap: () => onChangeView(_ProjectViewMode.table),
                ),
              ],
            ),
          );

          final actions = Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              viewToggle,
              if (canCreate)
                ElevatedButton.icon(
                  onPressed: onCreate,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Create Project'),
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
    );
  }
}

class _ViewSegBtn extends StatelessWidget {
  const _ViewSegBtn({
    required this.active,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final bool active;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Container(
          width: 34,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active
                ? (isDark ? AppColors.primary.withValues(alpha: 0.25) : AppColors.primarySoft)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 17,
            color: active ? AppColors.primary : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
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
    return AppDropdown(
      value: value,
      width: width,
      items: items,
      onChanged: onChanged,
    );
  }
}


class _TblHead extends StatelessWidget {
  const _TblHead(this.text);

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

class _ProjectTableRow extends StatelessWidget {
  const _ProjectTableRow({
    required this.project,
    required this.canManage,
    required this.statusTone,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> project;
  final bool canManage;
  final BadgeTone statusTone;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final code = (project['project_code'] ?? 'PRJ').toString();
    final name = (project['name'] ?? 'Untitled').toString();
    final type = (project['department'] ?? 'Website').toString();
    final lead = (project['lead_name'] ?? 'Unassigned').toString();
    final status = (project['status'] ?? 'Active').toString();

    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: [
            Expanded(
              flex: 3,
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: softBlue,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.folder_outlined,
                      color: AppColors.primary,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: primaryInk,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusBadge(label: code, tone: BadgeTone.primary),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                type,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                lead,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
            ),
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerLeft,
                child: StatusBadge(label: status, tone: statusTone),
              ),
            ),
            SizedBox(
              width: 96,
              child: canManage
                  ? Row(
                      children: [
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: border),
                          ),
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            tooltip: 'Edit',
                            icon: const Icon(
                              Icons.edit_outlined,
                              size: 16,
                              color: AppColors.textSecondary,
                            ),
                            onPressed: onEdit,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: border),
                          ),
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            tooltip: 'Delete',
                            icon: const Icon(
                              Icons.delete_outline,
                              size: 16,
                              color: AppColors.danger,
                            ),
                            onPressed: onDelete,
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProjectGridCard extends StatelessWidget {
  const _ProjectGridCard({
    required this.project,
    required this.canManage,
    required this.statusTone,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  final Map<String, dynamic> project;
  final bool canManage;
  final BadgeTone statusTone;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final code = (project['project_code'] ?? 'PRJ').toString();
    final name = (project['name'] ?? 'Untitled').toString();
    final type = (project['department'] ?? 'Website').toString();
    final lead = (project['lead_name'] ?? 'Unassigned').toString();
    final status = (project['status'] ?? 'Active').toString();

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: softBlue,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.folder_outlined,
                      color: AppColors.primary,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  StatusBadge(label: code, tone: BadgeTone.primary),
                  const Spacer(),
                  StatusBadge(label: status, tone: statusTone),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: primaryInk,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '$type · $lead',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textSecondary,
                ),
              ),
              const Divider(height: 24),
              Row(
                children: [
                  const Text(
                    'Open Workspace →',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                  const Spacer(),
                  if (canManage) ...[
                    InkWell(
                      onTap: onEdit,
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          Icons.edit_outlined,
                          size: 16,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: onDelete,
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(
                          Icons.delete_outline,
                          size: 16,
                          color: AppColors.danger,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

