import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';
import '../tickets/ticket_detail_dialog.dart';
import 'document_preview_dialog.dart';

class ProjectWorkspaceScreen extends ConsumerStatefulWidget {
  const ProjectWorkspaceScreen({
    super.key,
    required this.projectId,
    required this.currentPath,
    this.section = 'details',
  });

  final String projectId;
  final String currentPath;
  final String section;

  @override
  ConsumerState<ProjectWorkspaceScreen> createState() =>
      _ProjectWorkspaceScreenState();
}

class _ProjectWorkspaceScreenState extends ConsumerState<ProjectWorkspaceScreen> {
  static const _sections = [
    'sheet',
    'tickets',
    'members',
    'documents',
    'testing-request',
    'deployment-request',
    'details',
  ];

  bool _loading = true;
  String? _error;

  Map<String, dynamic>? _project;
  List<Map<String, dynamic>> _sheets = [];
  List<Map<String, dynamic>> _tickets = [];
  List<Map<String, dynamic>> _documents = [];
  List<Map<String, dynamic>> _developers = [];
  List<Map<String, dynamic>> _testingRequests = [];
  List<Map<String, dynamic>> _deploymentRequests = [];
  String _appUrl = '';
  String _githubUrl = '';
  bool _linksLocked = false;
  bool _documentsLocked = false;
  StreamSubscription<SocketEvent>? _socketSub;

  final _appUrlCtrl = TextEditingController();
  final _githubUrlCtrl = TextEditingController();
  bool _savingLinks = false;

  String _testingPriority = 'High';
  final _testingNotesCtrl = TextEditingController();
  bool _testingSubmitting = false;

  String _deploymentPriority = 'High';
  final _deploymentNotesCtrl = TextEditingController(
    text: 'The project is ready for Deployment.',
  );
  bool _deploymentSubmitting = false;

  bool get _canManageTestingRequest {
    final roleLower = (ref.read(authProvider).role ?? '').trim().toLowerCase();
    return const {'manager', 'project lead', 'admin', 'super admin'}
        .contains(roleLower);
  }

  int get _selectedTab {
    final idx = _sections.indexOf(widget.section.toLowerCase());
    if ((idx == 4 || idx == 5) && !_canManageTestingRequest) return 6;
    return idx >= 0 ? idx : 6;
  }

  @override
  void initState() {
    super.initState();
    _fetchWorkspace();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {
        'data_synced',
        'ticket_updated',
        'sheet_cell_updated',
        'approval_created',
        'approval_updated',
      }.contains(event.name)) {
        _fetchWorkspace(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    _appUrlCtrl.dispose();
    _githubUrlCtrl.dispose();
    _testingNotesCtrl.dispose();
    _deploymentNotesCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchWorkspace({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final pid = widget.projectId;

      final projectsRes = await dio.get<List<dynamic>>('/admin/projects');
      final projList = (projectsRes.data ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      Map<String, dynamic>? matched;
      for (final p in projList) {
        if ('${p['id']}' == pid || '${p['project_code']}' == pid) {
          matched = p;
          break;
        }
      }

      if (matched == null) {
        if (!mounted) return;
        setState(() {
          _project = null;
          _error = 'Project not found or you do not have access.';
        });
        return;
      }

      final actualId = '${matched['id']}';
      final results = await Future.wait([
        dio.get<Map<String, dynamic>>('/admin/projects/$actualId/sheets').catchError(
              (_) => Response(
                requestOptions: RequestOptions(path: ''),
                data: const <String, dynamic>{},
              ),
            ),
        dio.get<List<dynamic>>('/admin/tickets', queryParameters: {
          'project_id': actualId,
        }).catchError(
          (_) => Response(
            requestOptions: RequestOptions(path: ''),
            data: const <dynamic>[],
          ),
        ),
        dio.get<List<dynamic>>('/admin/projects/$actualId/documents').catchError(
              (_) => Response(
                requestOptions: RequestOptions(path: ''),
                data: const <dynamic>[],
              ),
            ),
        dio.get<List<dynamic>>('/admin/projects/$actualId/developers').catchError(
              (_) => Response(
                requestOptions: RequestOptions(path: ''),
                data: const <dynamic>[],
              ),
            ),
        dio.get<Map<String, dynamic>>('/admin/projects/$actualId/links').catchError(
              (_) => Response(
                requestOptions: RequestOptions(path: ''),
                data: const <String, dynamic>{},
              ),
            ),
        if (_canManageTestingRequest)
          dio
              .get<List<dynamic>>('/admin/projects/$actualId/testing-requests')
              .catchError(
                (_) => Response(
                  requestOptions: RequestOptions(path: ''),
                  data: const <dynamic>[],
                ),
              )
        else
          Future.value(
            Response<dynamic>(
              requestOptions: RequestOptions(path: ''),
              data: const <dynamic>[],
            ),
          ),
        if (_canManageTestingRequest)
          dio
              .get<List<dynamic>>(
                  '/admin/projects/$actualId/deployment-requests')
              .catchError(
                (_) => Response(
                  requestOptions: RequestOptions(path: ''),
                  data: const <dynamic>[],
                ),
              )
        else
          Future.value(
            Response<dynamic>(
              requestOptions: RequestOptions(path: ''),
              data: const <dynamic>[],
            ),
          ),
      ]);

      final sheetsPayload =
          (results[0].data as Map?)?.cast<String, dynamic>() ?? const {};
      final sheets = ((sheetsPayload['sheets'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final tickets = ((results[1].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final docs = ((results[2].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final devs = ((results[3].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final linksData =
          (results[4].data as Map?)?.cast<String, dynamic>() ?? const {};
      final testingReqs = ((results[5].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final deploymentReqs = ((results[6].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      if (!mounted) return;
      setState(() {
        _project = matched;
        _sheets = sheets;
        _tickets = tickets;
        _documents = docs;
        _developers = devs;
        _testingRequests = testingReqs;
        _deploymentRequests = deploymentReqs;
        _appUrl = (linksData['application_url'] ?? matched?['application_url'] ?? '')
            .toString();
        _githubUrl = (linksData['application_github_link'] ??
                matched?['application_github_link'] ??
                '')
            .toString();
        _linksLocked = linksData['links_locked'] == true ||
            matched?['links_locked'] == true;
        _documentsLocked = linksData['documents_locked'] == true ||
            matched?['documents_locked'] == true;
        _appUrlCtrl.text = _appUrl;
        _githubUrlCtrl.text = _githubUrl;
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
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

  String _formatDate(dynamic raw, {dynamic fallback}) {
    final text = (raw ?? fallback ?? '').toString().trim();
    if (text.isEmpty) return '—';
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return text;
    return DateFormat('dd/MM/yyyy').format(parsed.toLocal());
  }

  Future<void> _openCreateSheetDialog() async {
    final nameCtrl = TextEditingController();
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
                setDialogState(() => formError = 'Sheet name is required.');
                return;
              }
              setDialogState(() {
                saving = true;
                formError = null;
              });
              try {
                final dio = ref.read(dioClientProvider).dio;
                await dio.post(
                  '/admin/projects/${_project?['id'] ?? widget.projectId}/sheets',
                  data: {'name': name},
                );
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showSnack('Created test sheet "$name".');
                await _fetchWorkspace();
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
                constraints: const BoxConstraints(maxWidth: 460),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'Create QA Test Sheet',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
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
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Test Sheet Name *',
                          hintText: 'e.g. Regression Suite v1.2',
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
                                : const Text('Create Sheet'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openSheetPreview(Map<String, dynamic> sheet) {
    final name = (sheet['name'] ?? 'Test Execution Sheet').toString();
    final rows = (sheet['rows'] as List?) ?? const [];
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680, maxHeight: 540),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.table_chart_outlined, color: AppColors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                    StatusBadge(label: '${rows.length} Rows', tone: BadgeTone.primary),
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Expanded(
                  child: rows.isEmpty
                      ? const Center(
                          child: Text(
                            'No test cases logged in this sheet yet.',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        )
                      : ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, _) => const Divider(height: 12),
                          itemBuilder: (_, i) {
                            final row = (rows[i] as Map?)?.cast<String, dynamic>() ?? const {};
                            final title = (row['title'] ??
                                    row['testCase'] ??
                                    row['test_case'] ??
                                    'Row ${i + 1}')
                                .toString();
                            final status = (row['status'] ?? '—').toString();
                            return Row(
                              children: [
                                SizedBox(
                                  width: 34,
                                  child: Text(
                                    '#${i + 1}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    title,
                                    style: const TextStyle(fontWeight: FontWeight.w600),
                                  ),
                                ),
                                StatusBadge(label: status, tone: BadgeTone.neutral),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _saveLinks() async {
    setState(() => _savingLinks = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.put(
        '/admin/projects/${_project?['id'] ?? widget.projectId}/links',
        data: {
          'application_url': _appUrlCtrl.text.trim(),
          'application_github_link': _githubUrlCtrl.text.trim(),
        },
      );
      _showSnack('Project links updated.');
      await _fetchWorkspace(silent: true);
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    } finally {
      if (mounted) setState(() => _savingLinks = false);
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
    final softBlue =
        isDark ? AppColors.primary.withValues(alpha: 0.18) : AppColors.primarySoft;

    final p = _project;
    final projName = (p?['name'] ?? 'Project Workspace').toString();
    final projCode = (p?['project_code'] ?? 'PRJ').toString();
    final projStatus = (p?['status'] ?? 'Active').toString();
    final projType = (p?['department'] ?? 'Website').toString();

    final modules = <(int, String, String, String, IconData)>[
      (0, 'sheet', 'Sheet', 'Project test sheets', Icons.description_outlined),
      (1, 'tickets', 'Tickets', 'Issues for this project', Icons.confirmation_number_outlined),
      (2, 'members', 'Project Members', 'Lead, Developers & QA', Icons.people_outline),
      (3, 'documents', 'Documents', 'Project document record', Icons.article_outlined),
      if (_canManageTestingRequest) ...[
        (4, 'testing-request', 'Testing Request', 'Start testing approval', Icons.send_outlined),
        (5, 'deployment-request', 'Deployment Request', 'Ready for deployment', Icons.rocket_launch_outlined),
      ],
      (6, 'details', 'Details', 'Project information', Icons.folder_outlined),
    ];

    final activeIdx = _selectedTab;
    final sectionTitle = modules
        .firstWhere(
          (m) => m.$1 == activeIdx,
          orElse: () => modules.last,
        )
        .$3;
    final projectsBase = RoleRoutes.getRolePath('/projects', role);

    return ResponsiveShell(
      pageTitle: projName,
      currentPath: projectsBase,
      child: RefreshIndicator(
        onRefresh: () => _fetchWorkspace(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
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
                      onPressed: () => _fetchWorkspace(),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              )
            else ...[
              // Clean Elevated Project Header Card
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Row(
                  children: [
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
                        tooltip: 'Back to Projects',
                        onPressed: () => context.go(projectsBase),
                        icon: Icon(
                          Icons.arrow_back,
                          size: 18,
                          color: primaryInk,
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 10,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                projName.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: primaryInk,
                                ),
                              ),
                              StatusBadge(label: projCode, tone: BadgeTone.primary),
                              StatusBadge(label: projStatus, tone: BadgeTone.success),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            projType,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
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
                        tooltip: 'Refresh Workspace',
                        onPressed: () => _fetchWorkspace(),
                        icon: const Icon(
                          Icons.refresh,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // 5 Horizontal Module Page Cards
              LayoutBuilder(
                builder: (context, constraints) {
                  Widget moduleCard((int, String, String, String, IconData) m) {
                    final active = activeIdx == m.$1;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => context.go('$projectsBase/${widget.projectId}/${m.$2}'),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 15,
                        ),
                        decoration: BoxDecoration(
                          color: active ? softBlue : surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: active ? AppColors.primary : border,
                            width: active ? 1.5 : 1,
                          ),
                          boxShadow: active
                              ? [
                                  BoxShadow(
                                    color: AppColors.primary.withValues(alpha: 0.08),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4),
                                  ),
                                ]
                              : null,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: active ? AppColors.primary : softBlue,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                m.$5,
                                size: 20,
                                color: active ? Colors.white : AppColors.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    m.$3,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w800,
                                      color: primaryInk,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    m.$4,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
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
                        for (var i = 0; i < modules.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: moduleCard(modules[i])),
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
                    children: modules
                        .map((m) => SizedBox(width: cardWidth, child: moduleCard(m)))
                        .toList(),
                  );
                },
              ),
              const SizedBox(height: 16),

              // Dedicated Module Page Content Card
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              activeIdx == 4
                                  ? 'QA TESTING WORKFLOW'
                                  : activeIdx == 5
                                      ? 'DEPLOYMENT WORKFLOW'
                                      : 'PROJECT CONTENTS',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              activeIdx == 4
                                  ? 'Request to Start Testing'
                                  : activeIdx == 5
                                      ? 'Request Ready for Deployment'
                                      : sectionTitle,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        if (activeIdx == 4 && _testingRequests.isNotEmpty)
                          StatusBadge(
                            label:
                                'Latest: ${_testingRequests.first['status'] ?? 'Pending'} (${_testingRequests.first['req_code'] ?? ''})',
                            tone: _testingStatusTone(
                              (_testingRequests.first['status'] ?? 'Pending').toString(),
                            ),
                          ),
                        if (activeIdx == 5 && _deploymentRequests.isNotEmpty)
                          StatusBadge(
                            label:
                                'Latest: ${_deploymentRequests.first['status'] ?? 'Pending'} (${_deploymentRequests.first['req_code'] ?? ''})',
                            tone: _testingStatusTone(
                              (_deploymentRequests.first['status'] ?? 'Pending').toString(),
                            ),
                          ),
                        if (activeIdx == 0)
                          ElevatedButton.icon(
                            onPressed: _openCreateSheetDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('New Test Sheet'),
                          ),
                        if (activeIdx == 1)
                          ElevatedButton.icon(
                            onPressed: () =>
                                context.go(RoleRoutes.getRolePath('/tickets', role)),
                            icon: const Icon(Icons.open_in_new, size: 16),
                            label: const Text('Open Tickets'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Divider(height: 1, color: border),
                    const SizedBox(height: 20),
                    switch (activeIdx) {
                      0 => _buildSheetsTab(primaryInk, softBlue, border),
                      1 => _buildTicketsTab(primaryInk),
                      2 => _buildMembersTab(primaryInk, softBlue, border),
                      3 => _buildDocumentsTab(primaryInk),
                      4 => _buildTestingRequestTab(p, primaryInk, softBlue, border, isDark),
                      5 => _buildDeploymentRequestTab(p, primaryInk, softBlue, border, isDark),
                      _ => _buildDetailsTab(p, primaryInk, border, isDark),
                    },
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDetailsTab(
    Map<String, dynamic>? p,
    Color primaryInk,
    Color border,
    bool isDark,
  ) {
    final code = (p?['project_code'] ?? '—').toString();
    final lead = (p?['lead_name'] ?? 'Unassigned').toString();
    final type = (p?['department'] ?? 'Website').toString();
    final status = (p?['status'] ?? 'Active').toString();
    final startDate = _formatDate(p?['start_date'], fallback: p?['created_at']);
    final endDate = _formatDate(p?['end_date']);
    final teamCount =
        ((p?['team_members'] as num?)?.toInt() ?? 0) > 0
            ? '${p?['team_members']}'
            : '${_developers.length}';
    final desc = (p?['description'] ?? 'No description provided.').toString();

    Widget metaTile(String label, Widget value) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 6),
            value,
          ],
        ),
      );
    }

    TextStyle valStyle() => TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: primaryInk,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 700 ? 3 : 2;
            final cellWidth =
                (constraints.maxWidth - (12 * (cols - 1))) / cols;
            final cells = [
              metaTile('Project code', Text(code, style: valStyle())),
              metaTile('Project lead', Text(lead, style: valStyle())),
              metaTile('Project Type', Text(type, style: valStyle())),
              metaTile('Status', Text(status, style: valStyle())),
              metaTile(
                'Start date',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(startDate, style: valStyle()),
                  ],
                ),
              ),
              metaTile(
                'Team members',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.people_outline,
                      size: 15,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(teamCount, style: valStyle()),
                  ],
                ),
              ),
              metaTile(
                'Target end date',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.event_outlined,
                      size: 14,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 6),
                    Text(endDate, style: valStyle()),
                  ],
                ),
              ),
            ];

            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: cells
                  .map((c) => SizedBox(width: cellWidth, child: c))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Description',
                style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 6),
              Text(
                desc.isEmpty ? 'No description provided.' : desc,
                style: TextStyle(fontSize: 14, color: primaryInk, height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _buildModuleIndexCard(primaryInk, border, isDark),
      ],
    );
  }

  Widget _buildModuleIndexCard(Color primaryInk, Color border, bool isDark) {
    final moduleMap = <String, ({int total, int pass, int fail, Set<String> subs})>{};
    for (final sheet in _sheets) {
      final rows = (sheet['rows'] as List?) ?? const [];
      for (final raw in rows) {
        if (raw is! Map) continue;
        final mod = (raw['module'] ?? raw['col_module'] ?? '').toString().trim();
        if (mod.isEmpty) continue;
        final sub = (raw['sub_module'] ?? '').toString().trim();
        final status = (raw['status'] ?? '').toString().trim().toLowerCase();
        final prev = moduleMap[mod] ?? (total: 0, pass: 0, fail: 0, subs: <String>{});
        if (sub.isNotEmpty) prev.subs.add(sub);
        moduleMap[mod] = (
          total: prev.total + 1,
          pass: prev.pass + (status == 'pass' ? 1 : 0),
          fail: prev.fail + (status == 'fail' ? 1 : 0),
          subs: prev.subs,
        );
      }
    }

    final role = ref.read(authProvider).role ?? 'Manager';
    final projectsBase = RoleRoutes.getRolePath('/projects', role);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceElevated : AppColors.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.list_alt_outlined, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                'Module Index',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: primaryInk,
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(
                label: '${moduleMap.length} ${moduleMap.length == 1 ? 'Module' : 'Modules'}',
                tone: BadgeTone.primary,
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () =>
                    context.go('$projectsBase/${widget.projectId}/sheet'),
                icon: const Icon(Icons.grid_on_outlined, size: 15),
                label: const Text('Open Sheet'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (moduleMap.isEmpty)
            const Text(
              'No modules logged in test sheets yet. Open the Sheet module to add test cases.',
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            )
          else
            for (var i = 0; i < moduleMap.length; i++) ...[
              if (i > 0) Divider(height: 14, color: border),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          moduleMap.entries.elementAt(i).key,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: primaryInk,
                          ),
                        ),
                        if (moduleMap.entries.elementAt(i).value.subs.isNotEmpty)
                          Text(
                            'Screens: ${moduleMap.entries.elementAt(i).value.subs.join(', ')}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  StatusBadge(
                    label: '${moduleMap.entries.elementAt(i).value.total} TCs',
                    tone: BadgeTone.primary,
                  ),
                  const SizedBox(width: 6),
                  StatusBadge(
                    label: '${moduleMap.entries.elementAt(i).value.pass} Pass',
                    tone: BadgeTone.success,
                  ),
                  if (moduleMap.entries.elementAt(i).value.fail > 0) ...[
                    const SizedBox(width: 6),
                    StatusBadge(
                      label: '${moduleMap.entries.elementAt(i).value.fail} Fail',
                      tone: BadgeTone.danger,
                    ),
                  ],
                ],
              ),
            ],
        ],
      ),
    );
  }

  Widget _buildSheetsTab(Color primaryInk, Color softBlue, Color border) {
    if (_sheets.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: softBlue,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(
                Icons.description_outlined,
                size: 26,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'No Test Sheets Yet',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: primaryInk,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Use "+ New Test Sheet" above to start logging QA test cases for this project.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < _sheets.length; i++) ...[
          if (i > 0) const Divider(height: 18),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openSheetPreview(_sheets[i]),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: softBlue,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.table_chart_outlined,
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
                          (_sheets[i]['name'] ?? 'Test Execution Sheet').toString(),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: primaryInk,
                          ),
                        ),
                        Text(
                          'Updated: ${_formatDate(_sheets[i]['updated_at'], fallback: _sheets[i]['created_at'])}',
                          style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  StatusBadge(
                    label: '${(_sheets[i]['rows'] as List?)?.length ?? 0} Rows',
                    tone: BadgeTone.primary,
                  ),
                  const SizedBox(width: 8),
                  const Icon(Icons.chevron_right, size: 18, color: AppColors.textSecondary),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTicketsTab(Color primaryInk) {
    if (_tickets.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text(
            'No defect tickets linked to this project yet.',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < _tickets.length; i++) ...[
          if (i > 0) const Divider(height: 16),
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => showTicketDetailDialog(
              context: context,
              dio: ref.read(dioClientProvider).dio,
              ticket: _tickets[i],
              onSnack: _showSnack,
              onUpdated: () => _fetchWorkspace(silent: true),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              child: Row(
                children: [
                  StatusBadge(
                    label: (_tickets[i]['ticket_code'] ?? '#${_tickets[i]['id']}').toString(),
                    tone: BadgeTone.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (_tickets[i]['title'] ?? 'Untitled').toString(),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: primaryInk,
                          ),
                        ),
                        Text(
                          'Assignee: ${_tickets[i]['assigned_to'] ?? 'Unassigned'} • Severity: ${_tickets[i]['severity'] ?? 'Medium'}',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  StatusBadge(
                    label: (_tickets[i]['status'] ?? 'Open').toString(),
                    tone: BadgeTone.neutral,
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'View Ticket',
                    icon: const Icon(
                      Icons.visibility_outlined,
                      size: 18,
                      color: AppColors.primary,
                    ),
                    onPressed: () => showTicketDetailDialog(
                      context: context,
                      dio: ref.read(dioClientProvider).dio,
                      ticket: _tickets[i],
                      onSnack: _showSnack,
                      onUpdated: () => _fetchWorkspace(silent: true),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMembersTab(Color primaryInk, Color softBlue, Color border) {
    final lead = (_project?['lead_name'] ?? '').toString().trim();
    final hasLead = lead.isNotEmpty && lead.toLowerCase() != 'unassigned';
    final displayLead = hasLead ? lead : 'Unassigned';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Project Lead',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: primaryInk),
              ),
            ),
            if (_canAssignProjectLead)
              OutlinedButton.icon(
                onPressed: _openAssignLeadDialog,
                icon: Icon(hasLead ? Icons.swap_horiz : Icons.person_add_alt_1, size: 16),
                label: Text(hasLead ? 'Change Lead' : 'Add Project Lead'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: hasLead ? AppColors.primary : AppColors.textMuted,
                child: Text(
                  displayLead.isNotEmpty ? displayLead[0].toUpperCase() : 'L',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(displayLead, style: TextStyle(fontWeight: FontWeight.w700, color: primaryInk)),
              const SizedBox(width: 10),
              const StatusBadge(label: 'Project Lead', tone: BadgeTone.primary),
              if (hasLead && _canAssignProjectLead) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Remove Project Lead',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 16, color: AppColors.danger),
                  onPressed: _removeProjectLead,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Text(
                'Assigned Developers (${_developers.length})',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: primaryInk),
              ),
            ),
            if (_canAssignDevelopers)
              ElevatedButton.icon(
                onPressed: _openAssignDevelopersDialog,
                icon: const Icon(Icons.group_add_outlined, size: 16),
                label: const Text('Add Developers'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (_developers.isEmpty)
          const Text(
            'No developers assigned yet.',
            style: TextStyle(color: AppColors.textSecondary),
          )
        else
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _developers.map((d) {
              final devName = (d['developer_name'] ??
                      d['full_name'] ??
                      d['developer_email'] ??
                      'Developer')
                  .toString();
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: softBlue,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.person_outline, size: 16, color: AppColors.primary),
                    const SizedBox(width: 6),
                    Text(
                      devName,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    if (_canAssignDevelopers) ...[
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () => _removeDeveloper(d),
                        borderRadius: BorderRadius.circular(12),
                        child: const Padding(
                          padding: EdgeInsets.all(2),
                          child: Icon(Icons.close, size: 14, color: AppColors.danger),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            }).toList(),
          ),
      ],
    );
  }

  bool get _canEditDocsAndLinks {
    final roleLower = (ref.read(authProvider).role ?? '').trim().toLowerCase();
    return roleLower != 'qa member';
  }

  bool get _canAssignProjectLead {
    final roleLower = (ref.read(authProvider).role ?? '').trim().toLowerCase();
    return const {'manager', 'qa lead', 'admin', 'super admin'}.contains(roleLower);
  }

  bool get _canAssignDevelopers {
    final roleLower = (ref.read(authProvider).role ?? '').trim().toLowerCase();
    return const {'manager', 'qa lead', 'project lead', 'admin', 'super admin'}
        .contains(roleLower);
  }

  Future<void> _openAssignLeadDialog() async {
    if (!_canAssignProjectLead) {
      _showSnack('Only Managers and QA Leads can assign a Project Lead.', isError: true);
      return;
    }

    List<Map<String, dynamic>> leads = [];
    String? loadError;
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<List<dynamic>>('/admin/project-leads');
      leads = (res.data ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .where((u) => (u['role'] ?? '').toString().trim().toLowerCase() == 'project lead')
          .toList();
    } catch (err) {
      loadError = DioClient.parseError(err).message;
    }

    if (!mounted) return;
    dynamic selectedLeadId = _project?['project_lead_id'];
    String? formError = loadError;
    bool saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              if (selectedLeadId == null) {
                setDialogState(() => formError = 'Please select a Project Lead.');
                return;
              }
              setDialogState(() {
                saving = true;
                formError = null;
              });
              try {
                final dio = ref.read(dioClientProvider).dio;
                final actualId = '${_project?['id'] ?? widget.projectId}';
                await dio.post<dynamic>(
                  '/admin/projects/$actualId/lead',
                  data: {'project_lead_id': selectedLeadId},
                );
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showSnack('Project Lead updated successfully.');
                await _fetchWorkspace(silent: true);
              } catch (err) {
                setDialogState(() {
                  saving = false;
                  formError = DioClient.parseError(err).message;
                });
              }
            }

            return AlertDialog(
              title: const Text('Assign Project Lead'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (formError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          formError!,
                          style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (leads.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'No Project Lead role members found.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: leads.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final u = leads[idx];
                            final isSelected = '${u['id']}' == '$selectedLeadId';
                            return InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: saving
                                  ? null
                                  : () => setDialogState(() => selectedLeadId = u['id']),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isSelected ? AppColors.primary : AppColors.border,
                                    width: isSelected ? 1.5 : 1,
                                  ),
                                  color: isSelected ? AppColors.primarySoft : null,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isSelected
                                          ? Icons.radio_button_checked
                                          : Icons.radio_button_off,
                                      size: 18,
                                      color: isSelected ? AppColors.primary : AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            (u['full_name'] ?? u['email'] ?? 'Project Lead').toString(),
                                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                                          ),
                                          if ((u['email'] ?? '').toString().isNotEmpty)
                                            Text(
                                              u['email'].toString(),
                                              style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const StatusBadge(label: 'Project Lead', tone: BadgeTone.primary),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: (saving || leads.isEmpty || selectedLeadId == null) ? null : submit,
                  child: Text(saving ? 'Saving...' : 'Assign Lead'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _removeProjectLead() async {
    if (!_canAssignProjectLead) return;
    try {
      final dio = ref.read(dioClientProvider).dio;
      final actualId = '${_project?['id'] ?? widget.projectId}';
      await dio.post<dynamic>(
        '/admin/projects/$actualId/lead',
        data: {'project_lead_id': null},
      );
      _showSnack('Project Lead removed.');
      await _fetchWorkspace(silent: true);
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  Future<void> _openAssignDevelopersDialog() async {
    if (!_canAssignDevelopers) {
      _showSnack('You do not have permission to assign developers.', isError: true);
      return;
    }

    List<Map<String, dynamic>> devs = [];
    String? loadError;
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<List<dynamic>>('/admin/developers');
      devs = (res.data ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .where((u) => (u['role'] ?? '').toString().trim().toLowerCase() == 'developer')
          .toList();
    } catch (err) {
      loadError = DioClient.parseError(err).message;
    }

    if (!mounted) return;
    final alreadyIds = _developers.map((d) => '${d['developer_id'] ?? d['id']}').toSet();
    final selectedIds = <dynamic>[];
    String? formError = loadError;
    bool saving = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> submit() async {
              if (selectedIds.isEmpty) {
                setDialogState(() => formError = 'Please select at least one developer.');
                return;
              }
              setDialogState(() {
                saving = true;
                formError = null;
              });
              try {
                final dio = ref.read(dioClientProvider).dio;
                final actualId = '${_project?['id'] ?? widget.projectId}';
                await dio.post<dynamic>(
                  '/admin/projects/$actualId/developers',
                  data: {'developer_ids': selectedIds},
                );
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showSnack('Assigned ${selectedIds.length} developer(s) to project.');
                await _fetchWorkspace(silent: true);
              } catch (err) {
                setDialogState(() {
                  saving = false;
                  formError = DioClient.parseError(err).message;
                });
              }
            }

            return AlertDialog(
              title: const Text('Add Project Developers'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (formError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          formError!,
                          style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (devs.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'No Developer role members found.',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: devs.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 6),
                          itemBuilder: (_, idx) {
                            final u = devs[idx];
                            final uid = '${u['id']}';
                            final isAlready = alreadyIds.contains(uid);
                            final isSelected = selectedIds.any((id) => '$id' == uid);
                            return InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: (saving || isAlready)
                                  ? null
                                  : () {
                                      setDialogState(() {
                                        if (isSelected) {
                                          selectedIds.removeWhere((id) => '$id' == uid);
                                        } else {
                                          selectedIds.add(u['id']);
                                        }
                                      });
                                    },
                              child: Opacity(
                                opacity: isAlready ? 0.55 : 1,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isSelected ? AppColors.primary : AppColors.border,
                                      width: isSelected ? 1.5 : 1,
                                    ),
                                    color: isSelected ? AppColors.primarySoft : null,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        isAlready || isSelected
                                            ? Icons.check_box
                                            : Icons.check_box_outline_blank,
                                        size: 18,
                                        color: (isAlready || isSelected)
                                            ? AppColors.primary
                                            : AppColors.textMuted,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              (u['full_name'] ?? u['email'] ?? 'Developer').toString(),
                                              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                                            ),
                                            if ((u['email'] ?? '').toString().isNotEmpty)
                                              Text(
                                                isAlready ? '${u['email']} • Already assigned' : u['email'].toString(),
                                                style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                                              ),
                                          ],
                                        ),
                                      ),
                                      const StatusBadge(label: 'Developer', tone: BadgeTone.primary),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: (saving || selectedIds.isEmpty) ? null : submit,
                  child: Text(saving ? 'Adding...' : 'Add Developers (${selectedIds.length})'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _removeDeveloper(Map<String, dynamic> dev) async {
    if (!_canAssignDevelopers) return;
    final devId = dev['developer_id'] ?? dev['id'];
    if (devId == null) return;
    try {
      final dio = ref.read(dioClientProvider).dio;
      final actualId = '${_project?['id'] ?? widget.projectId}';
      await dio.delete<dynamic>('/admin/projects/$actualId/developers/$devId');
      _showSnack('Removed "${dev['developer_name'] ?? dev['full_name'] ?? 'developer'}".');
      await _fetchWorkspace(silent: true);
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  int _getDocumentMaxBytes(String ext) {
    const largeExts = {
      'mp4', 'webm', 'mov', 'm4v', 'ogg', 'ogv', 'mkv', 'avi', '3gp', 'mpeg',
      'zip', 'apk',
    };
    return largeExts.contains(ext.toLowerCase())
        ? 100 * 1024 * 1024
        : 25 * 1024 * 1024;
  }

  String _formatFileSize(int bytes) {
    if (bytes > 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).round().clamp(1, 1024)} KB';
    }
    return '$bytes B';
  }

  Future<void> _openUploadDocumentDialog() async {
    if (!_canEditDocsAndLinks) {
      _showSnack('QA Members have read-only access to project documents.', isError: true);
      return;
    }
    if (_documentsLocked) {
      _showSnack('Documents are locked (read-only).', isError: true);
      return;
    }

    final titleCtrl = TextEditingController();
    PlatformFile? pickedFile;
    int pickedFileSize = 0;
    String? formError;
    bool uploading = false;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> pickFile() async {
              try {
                final files = await FilePicker.pickFiles(
                  type: FileType.any,
                );
                if (files.isEmpty) return;
                final f = files.first;
                final fSize = f.lengthSync() ?? await f.length() ?? 0;
                if (fSize == 0) {
                  setDialogState(() {
                    formError = 'Cannot upload an empty (0 B) file.';
                  });
                  return;
                }
                final ext = f.name.contains('.') ? f.name.split('.').last.toLowerCase() : '';
                final maxBytes = _getDocumentMaxBytes(ext);
                if (fSize > maxBytes) {
                  final maxMb = (maxBytes / (1024 * 1024)).round();
                  setDialogState(() {
                    formError = 'File is too large. Maximum allowed size is $maxMb MB.';
                  });
                  return;
                }
                setDialogState(() {
                  pickedFile = f;
                  pickedFileSize = fSize;
                  formError = null;
                  if (titleCtrl.text.trim().isEmpty) {
                    final base = f.name.contains('.')
                        ? f.name.substring(0, f.name.lastIndexOf('.'))
                        : f.name;
                    titleCtrl.text = base;
                  }
                });
              } catch (err) {
                setDialogState(() {
                  formError = 'Failed to pick file: $err';
                });
              }
            }

            Future<void> submit() async {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) {
                setDialogState(() => formError = 'Document Title is required.');
                return;
              }
              if (title.length > 120) {
                setDialogState(() => formError = 'Document Title must not exceed 120 characters.');
                return;
              }
              if (!RegExp(r'[a-zA-Z]').hasMatch(title)) {
                setDialogState(() => formError = 'Document Title must include at least one letter.');
                return;
              }
              if (pickedFile == null) {
                setDialogState(() => formError = 'Please select a file to upload.');
                return;
              }

              setDialogState(() {
                uploading = true;
                formError = null;
              });

              try {
                final Uint8List bytes = await pickedFile!.readAsBytes();
                if (bytes.isEmpty) {
                  setDialogState(() {
                    uploading = false;
                    formError = 'Unable to read selected file bytes.';
                  });
                  return;
                }
                final dio = ref.read(dioClientProvider).dio;
                final actualId = '${_project?['id'] ?? widget.projectId}';
                final fileName = pickedFile!.name;
                final fileExt = fileName.contains('.')
                    ? fileName.split('.').last.toLowerCase()
                    : 'file';
                final sizeStr = _formatFileSize(bytes.length);

                await dio.post<dynamic>(
                  '/admin/projects/$actualId/documents/upload',
                  data: Stream.fromIterable([bytes]),
                  options: Options(
                    headers: {
                      'Content-Type': 'application/octet-stream',
                      'Content-Length': bytes.length,
                      'X-Document-Title': Uri.encodeComponent(title),
                      'X-File-Name': Uri.encodeComponent(fileName),
                      'X-File-Size': sizeStr,
                      'X-File-Type': fileExt.toUpperCase(),
                    },
                  ),
                );
                if (dialogCtx.mounted) Navigator.of(dialogCtx).pop();
                _showSnack('Document "$title" uploaded successfully!');
                await _fetchWorkspace(silent: true);
              } catch (err) {
                setDialogState(() {
                  uploading = false;
                  formError = DioClient.parseError(err).message;
                });
              }
            }

            return AlertDialog(
              title: const Text('Upload Project Document'),
              content: SizedBox(
                width: 420,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (formError != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEE2E2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFFCA5A5)),
                        ),
                        child: Text(
                          formError!,
                          style: const TextStyle(color: Color(0xFF991B1B), fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextField(
                      controller: titleCtrl,
                      maxLength: 120,
                      enabled: !uploading,
                      decoration: const InputDecoration(
                        labelText: 'Document Title *',
                        hintText: 'e.g. Test Plan v1.2, API Spec',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: uploading ? null : pickFile,
                      icon: const Icon(Icons.attach_file, size: 18),
                      label: Text(
                        pickedFile == null
                            ? 'Choose File (All types supported)'
                            : '${pickedFile!.name} (${_formatFileSize(pickedFileSize)})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: uploading ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  onPressed: uploading ? null : submit,
                  icon: uploading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.upload_file, size: 16),
                  label: Text(uploading ? 'Uploading...' : 'Upload'),
                ),
              ],
            );
          },
        );
      },
    );
    titleCtrl.dispose();
  }

  Future<void> _deleteDocument(Map<String, dynamic> doc) async {
    if (!_canEditDocsAndLinks || _documentsLocked || doc['is_locked'] == true) {
      _showSnack('Cannot delete locked or read-only document.', isError: true);
      return;
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final actualId = '${_project?['id'] ?? widget.projectId}';
      await dio.delete<dynamic>('/admin/projects/$actualId/documents/${doc['id']}');
      _showSnack('Deleted "${doc['name'] ?? doc['original_name'] ?? 'document'}".');
      await _fetchWorkspace(silent: true);
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  Future<void> _downloadDocument(Map<String, dynamic> doc) async {
    final actualId = '${_project?['id'] ?? widget.projectId}';
    final docId = doc['id'];
    final fileName = (doc['original_name'] ??
            doc['file_name'] ??
            doc['name'] ??
            'document')
        .toString();
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<List<int>>(
        '/admin/projects/$actualId/documents/$docId/download',
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = Uint8List.fromList(res.data ?? const []);
      if (bytes.isEmpty) {
        _showSnack('Document file is empty or unavailable.', isError: true);
        return;
      }
      final saved = await FilePicker.saveFile(
        dialogTitle: 'Download Document',
        fileName: fileName,
        bytes: bytes,
      );
      if (saved != null && saved.toString().isNotEmpty) {
        _showSnack('Downloaded "$fileName".');
      } else {
        _showSnack('Saved "$fileName".');
      }
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    }
  }

  Future<void> _previewDocument(Map<String, dynamic> doc) async {
    final actualId = '${_project?['id'] ?? widget.projectId}';
    final docId = doc['id'];
    final fileName = (doc['original_name'] ??
            doc['file_name'] ??
            doc['name'] ??
            'document')
        .toString();
    final fileType = (doc['file_type'] ?? '').toString();

    Uint8List? bytes;
    String? loadErr;
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.get<List<int>>(
        '/admin/projects/$actualId/documents/$docId/download',
        options: Options(responseType: ResponseType.bytes),
      );
      bytes = Uint8List.fromList(res.data ?? const []);
    } catch (err) {
      loadErr = DioClient.parseError(err).message;
    }

    if (!mounted) return;
    await showDocumentPreviewDialog(
      context: context,
      fileName: fileName,
      fileType: fileType,
      bytes: bytes,
      loadError: loadErr,
      onDownload: () => _downloadDocument(doc),
    );
  }

  Widget _buildDocumentsTab(Color primaryInk) {
    final canEdit = _canEditDocsAndLinks;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final subSurface =
        isDark ? AppColors.darkSurface : const Color(0xFFF8FAFC);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Redesigned Side-by-Side Application & Repository URLs Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: subSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(Icons.link, size: 18, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Application & Repository Links',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: primaryInk,
                    ),
                  ),
                  const Spacer(),
                  if (_linksLocked)
                    const StatusBadge(label: 'Locked', tone: BadgeTone.warning),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final appField = TextField(
                    controller: _appUrlCtrl,
                    enabled: !_linksLocked,
                    decoration: InputDecoration(
                      labelText: 'Application URL',
                      hintText: 'https://app.example.com',
                      prefixIcon: const Icon(Icons.public, size: 18),
                      filled: true,
                      fillColor: isDark ? AppColors.darkSurface : Colors.white,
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
                  final repoField = TextField(
                    controller: _githubUrlCtrl,
                    enabled: !_linksLocked,
                    decoration: InputDecoration(
                      labelText: 'GitHub Repository URL',
                      hintText: 'https://github.com/org/repo',
                      prefixIcon: const Icon(Icons.code, size: 18),
                      filled: true,
                      fillColor: isDark ? AppColors.darkSurface : Colors.white,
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

                  if (constraints.maxWidth >= 640) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: appField),
                        const SizedBox(width: 14),
                        Expanded(child: repoField),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      appField,
                      const SizedBox(height: 12),
                      repoField,
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton.icon(
                  onPressed: (_linksLocked || _savingLinks) ? null : _saveLinks,
                  icon: _savingLinks
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined, size: 16),
                  label: Text(_savingLinks ? 'Saving...' : 'Save Links'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: Text(
                'Uploaded Documents (${_documents.length})',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: primaryInk,
                ),
              ),
            ),
            if (_documentsLocked) ...[
              const StatusBadge(label: 'Locked', tone: BadgeTone.warning),
              const SizedBox(width: 8),
            ],
            if (canEdit && !_documentsLocked)
              ElevatedButton.icon(
                onPressed: _openUploadDocumentDialog,
                icon: const Icon(Icons.upload_file, size: 16),
                label: const Text('Upload Document'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_documents.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                const Icon(
                  Icons.description_outlined,
                  size: 34,
                  color: AppColors.textMuted,
                ),
                const SizedBox(height: 8),
                Text(
                  'No Documents Uploaded Yet',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: primaryInk,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  canEdit && !_documentsLocked
                      ? 'Upload specifications, test plans, builds, or any project file.'
                      : 'No documents have been uploaded for this project yet.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < _documents.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: subSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: border),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.description_outlined,
                    size: 20,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (_documents[i]['name'] ??
                                  _documents[i]['original_name'] ??
                                  _documents[i]['file_name'] ??
                                  'Document')
                              .toString(),
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: primaryInk,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          [
                            if ((_documents[i]['file_type'] ?? '')
                                .toString()
                                .isNotEmpty)
                              _documents[i]['file_type'].toString(),
                            if ((_documents[i]['file_size'] ?? '')
                                .toString()
                                .isNotEmpty)
                              _documents[i]['file_size'].toString(),
                            if ((_documents[i]['uploaded_by'] ?? '')
                                .toString()
                                .isNotEmpty)
                              'By ${_documents[i]['uploaded_by']}',
                          ].join(' • '),
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_documents[i]['is_locked'] == true) ...[
                    const StatusBadge(label: 'Locked', tone: BadgeTone.warning),
                    const SizedBox(width: 8),
                  ],
                  TextButton.icon(
                    onPressed: () => _previewDocument(_documents[i]),
                    icon: const Icon(Icons.visibility_outlined, size: 16),
                    label: const Text('Preview'),
                  ),
                  const SizedBox(width: 4),
                  OutlinedButton.icon(
                    onPressed: () => _downloadDocument(_documents[i]),
                    icon: const Icon(Icons.download_outlined, size: 16),
                    label: const Text('Download'),
                  ),
                  if (canEdit &&
                      !_documentsLocked &&
                      _documents[i]['is_locked'] != true) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Delete Document',
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: AppColors.danger,
                      ),
                      onPressed: () => _deleteDocument(_documents[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
      ],
    );
  }

  BadgeTone _testingStatusTone(String status) {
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

  Future<void> _submitTestingRequest() async {
    if (!_canManageTestingRequest) {
      _showSnack(
        'Access Denied: Only Project Lead and Manager can raise a request for testing.',
        isError: true,
      );
      return;
    }
    if (_testingRequests.isNotEmpty &&
        (_testingRequests.first['status'] ?? '').toString().trim().toLowerCase() ==
            'pending') {
      _showSnack('A testing request is already pending QA Lead approval.', isError: true);
      return;
    }

    final notes = _testingNotesCtrl.text.trim();
    if (notes.length > 1000) {
      _showSnack('Testing Notes must be 1000 characters or fewer.', isError: true);
      return;
    }
    if (notes.isNotEmpty && !RegExp(r'[a-zA-Z]').hasMatch(notes)) {
      _showSnack('Testing Notes must include meaningful text (letters).', isError: true);
      return;
    }

    final actualId = '${_project?['id'] ?? widget.projectId}';
    setState(() => _testingSubmitting = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.post<Map<String, dynamic>>(
        '/admin/projects/$actualId/testing-request',
        data: {
          'priority': _testingPriority,
          'details': notes,
        },
      );
      final approval = res.data?['approval'];
      if (!mounted) return;
      setState(() {
        if (approval is Map) {
          _testingRequests = [
            approval.cast<String, dynamic>(),
            ..._testingRequests,
          ];
        }
        _testingNotesCtrl.clear();
      });
      final reqCode = approval is Map ? (approval['req_code'] ?? 'Submitted') : 'Submitted';
      _showSnack(
        'Testing request ($reqCode) sent to QA Lead\'s Approvals & Requests module.',
      );
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    } finally {
      if (mounted) setState(() => _testingSubmitting = false);
    }
  }

  Future<void> _submitDeploymentRequest() async {
    if (!_canManageTestingRequest) {
      _showSnack(
        'Access Denied: Only Project Lead and Manager can raise a deployment request.',
        isError: true,
      );
      return;
    }
    final notes = _deploymentNotesCtrl.text.trim();
    if (notes.length > 1000) {
      _showSnack('Deployment Notes must be 1000 characters or fewer.', isError: true);
      return;
    }
    if (notes.isNotEmpty && !RegExp(r'[a-zA-Z]').hasMatch(notes)) {
      _showSnack('Deployment Notes must include meaningful text (letters).', isError: true);
      return;
    }

    final actualId = '${_project?['id'] ?? widget.projectId}';
    setState(() => _deploymentSubmitting = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.post<Map<String, dynamic>>(
        '/admin/projects/$actualId/deployment-request',
        data: {
          'priority': _deploymentPriority,
          'details': notes.isNotEmpty ? notes : 'The project is ready for Deployment.',
        },
      );
      final approval = res.data?['approval'];
      if (!mounted) return;
      setState(() {
        if (approval is Map) {
          _deploymentRequests = [
            approval.cast<String, dynamic>(),
            ..._deploymentRequests,
          ];
        }
        _deploymentNotesCtrl.text = 'The project is ready for Deployment.';
      });
      final reqCode = approval is Map ? (approval['req_code'] ?? 'Submitted') : 'Submitted';
      _showSnack(
        'Deployment request ($reqCode) sent to QA Lead\'s Approvals & Requests module.',
      );
    } catch (err) {
      _showSnack(DioClient.parseError(err).message, isError: true);
    } finally {
      if (mounted) setState(() => _deploymentSubmitting = false);
    }
  }

  Widget _buildTestingRequestTab(
    Map<String, dynamic>? project,
    Color primaryInk,
    Color softBlue,
    Color border,
    bool isDark,
  ) {
    return _buildWorkflowRequestTab(
      project: project,
      primaryInk: primaryInk,
      softBlue: softBlue,
      border: border,
      isDark: isDark,
      requests: _testingRequests,
      selectedPriority: _testingPriority,
      onPriorityChanged: (val) => setState(() => _testingPriority = val),
      notesController: _testingNotesCtrl,
      notesLabel: 'Testing Notes / Build Details for QA Lead',
      notesHint: 'e.g. Build v1.0 deployed on staging, credentials & test scope in Documents...',
      helperHint:
          'Submitting sends this project testing request directly to the QA Lead\'s Approvals & Requests module.',
      submitLabel: 'Raise Request for Testing',
      submitting: _testingSubmitting,
      onSubmit: _submitTestingRequest,
      historyTitle: 'Testing Request History',
      emptyMessage: 'No request to start testing has been raised for this project yet.',
      actionIcon: Icons.send_outlined,
    );
  }

  Widget _buildDeploymentRequestTab(
    Map<String, dynamic>? project,
    Color primaryInk,
    Color softBlue,
    Color border,
    bool isDark,
  ) {
    return _buildWorkflowRequestTab(
      project: project,
      primaryInk: primaryInk,
      softBlue: softBlue,
      border: border,
      isDark: isDark,
      requests: _deploymentRequests,
      selectedPriority: _deploymentPriority,
      onPriorityChanged: (val) => setState(() => _deploymentPriority = val),
      notesController: _deploymentNotesCtrl,
      notesLabel: 'Deployment Message for QA Lead',
      notesHint: 'The project is ready for Deployment.',
      helperHint:
          'Submitting notifies the QA Lead in Approvals & Requests so they can Approve or Reject deployment readiness.',
      submitLabel: 'Send Ready for Deployment Request',
      submitting: _deploymentSubmitting,
      onSubmit: _submitDeploymentRequest,
      historyTitle: 'Deployment Request History',
      emptyMessage: 'No deployment readiness request has been raised for this project yet.',
      actionIcon: Icons.rocket_launch_outlined,
    );
  }

  Widget _buildWorkflowRequestTab({
    required Map<String, dynamic>? project,
    required Color primaryInk,
    required Color softBlue,
    required Color border,
    required bool isDark,
    required List<Map<String, dynamic>> requests,
    required String selectedPriority,
    required ValueChanged<String> onPriorityChanged,
    required TextEditingController notesController,
    required String notesLabel,
    required String notesHint,
    required String helperHint,
    required String submitLabel,
    required bool submitting,
    required VoidCallback onSubmit,
    required String historyTitle,
    required String emptyMessage,
    required IconData actionIcon,
  }) {
    final projName = (project?['name'] ?? 'Project').toString();
    final projCode = (project?['project_code'] ?? 'PRJ').toString();
    final latestPending = requests.isNotEmpty &&
        (requests.first['status'] ?? '').toString().trim().toLowerCase() ==
            'pending';
    final subSurface =
        isDark ? AppColors.darkSurface : const Color(0xFFF8FAFC);

    Widget summaryTile(String label, String value) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: subSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label.toUpperCase(),
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: primaryInk,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Project Readiness Summary + Request Form Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: subSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = constraints.maxWidth >= 780
                      ? 4
                      : (constraints.maxWidth >= 460 ? 2 : 1);
                  final tileWidth =
                      (constraints.maxWidth - (12 * (cols - 1))) / cols;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: tileWidth,
                        child: summaryTile('Project', '$projName ($projCode)'),
                      ),
                      SizedBox(
                        width: tileWidth,
                        child: summaryTile(
                          'Application URL',
                          _appUrl.trim().isNotEmpty ? _appUrl.trim() : 'Not set yet',
                        ),
                      ),
                      SizedBox(
                        width: tileWidth,
                        child: summaryTile(
                          'GitHub Repository',
                          _githubUrl.trim().isNotEmpty
                              ? _githubUrl.trim()
                              : 'Not set yet',
                        ),
                      ),
                      SizedBox(
                        width: tileWidth,
                        child: summaryTile(
                          'Uploaded Documents',
                          '${_documents.length} file${_documents.length == 1 ? '' : 's'}',
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 18),
              LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 640;
                  final priorityField = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Request Priority',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: primaryInk,
                        ),
                      ),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        initialValue: selectedPriority,
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: isDark ? AppColors.darkSurface : Colors.white,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: border),
                          ),
                        ),
                        items: const ['Critical', 'High', 'Medium', 'Low']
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
                                  onPriorityChanged(val);
                                }
                              },
                      ),
                    ],
                  );

                  final notesField = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        notesLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: primaryInk,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: notesController,
                        enabled: !submitting,
                        maxLength: 1000,
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: notesHint,
                          filled: true,
                          fillColor: isDark ? AppColors.darkSurface : Colors.white,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: border),
                          ),
                        ),
                      ),
                    ],
                  );

                  if (isWide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 190, child: priorityField),
                        const SizedBox(width: 14),
                        Expanded(child: notesField),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      priorityField,
                      const SizedBox(height: 12),
                      notesField,
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    helperHint,
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                  ),
                  ElevatedButton.icon(
                    onPressed: (submitting || latestPending) ? null : onSubmit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: submitting
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(actionIcon, size: 16),
                    label: Text(
                      submitting
                          ? 'Sending Request...'
                          : latestPending
                              ? 'Request Pending QA Lead Approval'
                              : submitLabel,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),

        // Request History
        Text(
          '$historyTitle (${requests.length})',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
            color: primaryInk,
          ),
        ),
        const SizedBox(height: 12),
        if (requests.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: border),
            ),
            child: Column(
              children: [
                Icon(actionIcon, size: 32, color: AppColors.textMuted),
                const SizedBox(height: 8),
                Text(
                  emptyMessage,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: primaryInk,
                  ),
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < requests.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            Builder(
              builder: (_) {
                final req = requests[i];
                final status = (req['status'] ?? 'Pending').toString();
                final priority = (req['priority'] ?? 'Medium').toString();
                final reqCode = (req['req_code'] ?? 'REQ').toString();
                final requestedBy = (req['requested_by'] ?? '—').toString();
                final reviewedBy = (req['reviewed_by'] ?? '').toString().trim();
                final details = (req['details'] ?? '').toString().trim();
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: subSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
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
                              reqCode,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          StatusBadge(
                            label: priority,
                            tone: priority.toLowerCase() == 'critical' ||
                                    priority.toLowerCase() == 'high'
                                ? BadgeTone.danger
                                : BadgeTone.primary,
                          ),
                          const Spacer(),
                          StatusBadge(
                            label: status,
                            tone: _testingStatusTone(status),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        details.isNotEmpty ? details : '—',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: primaryInk,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Requested by: $requestedBy',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          Text(
                            'Reviewed by: ${reviewedBy.isNotEmpty ? reviewedBy : 'Awaiting QA Lead'}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          Text(
                            'Submitted: ${_formatDate(req['created_at'])}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
      ],
    );
  }
}
