import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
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

class ProjectWorkspaceScreen extends ConsumerStatefulWidget {
  const ProjectWorkspaceScreen({
    super.key,
    required this.projectId,
    required this.currentPath,
  });

  final String projectId;
  final String currentPath;

  @override
  ConsumerState<ProjectWorkspaceScreen> createState() =>
      _ProjectWorkspaceScreenState();
}

class _ProjectWorkspaceScreenState extends ConsumerState<ProjectWorkspaceScreen> {
  bool _loading = true;
  String? _error;
  int _selectedTab = 4; // Default to Details or Sheet; 0=Sheet,1=Tickets,2=Members,3=Docs,4=Details

  Map<String, dynamic>? _project;
  List<Map<String, dynamic>> _sheets = [];
  List<Map<String, dynamic>> _tickets = [];
  List<Map<String, dynamic>> _documents = [];
  List<Map<String, dynamic>> _developers = [];
  String _appUrl = '';
  String _githubUrl = '';
  bool _linksLocked = false;
  StreamSubscription<SocketEvent>? _socketSub;

  final _appUrlCtrl = TextEditingController();
  final _githubUrlCtrl = TextEditingController();
  bool _savingLinks = false;

  @override
  void initState() {
    super.initState();
    _fetchWorkspace();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'ticket_updated', 'sheet_cell_updated'}
          .contains(event.name)) {
        _fetchWorkspace(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    _appUrlCtrl.dispose();
    _githubUrlCtrl.dispose();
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
        dio.get<List<dynamic>>('/admin/projects/$actualId/sheets').catchError(
              (_) => Response(
                requestOptions: RequestOptions(path: ''),
                data: const <dynamic>[],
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
      ]);

      final sheets = ((results[0].data as List?) ?? const [])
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

      if (!mounted) return;
      setState(() {
        _project = matched;
        _sheets = sheets;
        _tickets = tickets;
        _documents = docs;
        _developers = devs;
        _appUrl = (linksData['application_url'] ?? matched?['application_url'] ?? '')
            .toString();
        _githubUrl = (linksData['application_github_link'] ??
                matched?['application_github_link'] ??
                '')
            .toString();
        _linksLocked = linksData['links_locked'] == true ||
            matched?['links_locked'] == true;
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

    const modules = [
      (0, 'Sheet', 'Project test sheets', Icons.description_outlined),
      (1, 'Tickets', 'Issues for this project', Icons.confirmation_number_outlined),
      (2, 'Project Members', 'Lead, Developers & QA', Icons.people_outline),
      (3, 'Documents', 'Project document record', Icons.article_outlined),
      (4, 'Details', 'Project information', Icons.folder_outlined),
    ];

    final sectionTitle = modules[_selectedTab].$2;

    return ResponsiveShell(
      pageTitle: projName,
      currentPath: RoleRoutes.getRolePath('/projects', role),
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
              // Top Project Header matching reference screenshot
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () =>
                          context.go(RoleRoutes.getRolePath('/projects', role)),
                      icon: const Icon(Icons.arrow_back, size: 15),
                      label: const Text('Back'),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: surface,
                        foregroundColor: primaryInk,
                        side: BorderSide(color: border, width: 1),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            projCode,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            projName.toUpperCase(),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: primaryInk,
                            ),
                          ),
                          Text(
                            '$projType • $projStatus',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh Workspace',
                      onPressed: () => _fetchWorkspace(),
                      icon: const Icon(Icons.refresh, color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Divider(height: 1, color: border),
              const SizedBox(height: 18),

              // 5 Horizontal Module Selector Cards
              LayoutBuilder(
                builder: (context, constraints) {
                  Widget moduleCard((int, String, String, IconData) m) {
                    final active = _selectedTab == m.$1;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setState(() => _selectedTab = m.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: active ? softBlue : surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: active ? AppColors.primary : border,
                            width: active ? 1.5 : 1,
                          ),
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
                                m.$4,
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
                                    m.$2,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: primaryInk,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    m.$3,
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
              const SizedBox(height: 18),

              // Project Contents Card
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
                            const Text(
                              'PROJECT CONTENTS',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              sectionTitle,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        if (_selectedTab == 0)
                          ElevatedButton.icon(
                            onPressed: _openCreateSheetDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('New Test Sheet'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Divider(height: 1, color: border),
                    const SizedBox(height: 18),
                    switch (_selectedTab) {
                      0 => _buildSheetsTab(primaryInk, softBlue),
                      1 => _buildTicketsTab(primaryInk),
                      2 => _buildMembersTab(primaryInk, softBlue),
                      3 => _buildDocumentsTab(primaryInk),
                      _ => _buildDetailsTab(p, primaryInk, border),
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
    final progress = ((p?['progress'] as num?)?.toInt() ?? 0).clamp(0, 100);
    final desc = (p?['description'] ?? 'No description provided.').toString();

    Widget metaCell(String label, Widget value) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 5),
          value,
        ],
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
                (constraints.maxWidth - (16 * (cols - 1))) / cols;
            final cells = [
              metaCell('Project code', Text(code, style: valStyle())),
              metaCell('Project lead', Text(lead, style: valStyle())),
              metaCell('Project Type', Text(type, style: valStyle())),
              metaCell('Status', Text(status, style: valStyle())),
              metaCell(
                'Start date',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 14,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(startDate, style: valStyle()),
                  ],
                ),
              ),
              metaCell(
                'Team members',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.people_outline,
                      size: 15,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(teamCount, style: valStyle()),
                  ],
                ),
              ),
              metaCell(
                'Target end date',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.event_outlined,
                      size: 14,
                      color: AppColors.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(endDate, style: valStyle()),
                  ],
                ),
              ),
              metaCell(
                'Process progress',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$progress% Complete', style: valStyle()),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: progress / 100,
                        minHeight: 6,
                        backgroundColor: border,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ];

            return Wrap(
              spacing: 16,
              runSpacing: 20,
              children: cells
                  .map((c) => SizedBox(width: cellWidth, child: c))
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 22),
        Divider(height: 1, color: border),
        const SizedBox(height: 16),
        const Text(
          'Description',
          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
        const SizedBox(height: 6),
        Text(
          desc.isEmpty ? 'No description provided.' : desc,
          style: TextStyle(fontSize: 14, color: primaryInk, height: 1.5),
        ),
      ],
    );
  }

  Widget _buildSheetsTab(Color primaryInk, Color softBlue) {
    if (_sheets.isEmpty) {
      return Column(
        children: [
          const Icon(Icons.description_outlined, size: 36, color: AppColors.textSecondary),
          const SizedBox(height: 10),
          Text(
            'No Test Sheets Yet',
            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: primaryInk),
          ),
          const SizedBox(height: 6),
          const Text(
            'Create a QA execution sheet to start logging test cases for this project.',
            style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: _openCreateSheetDialog,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Create Test Sheet'),
          ),
        ],
      );
    }

    return Column(
      children: [
        for (var i = 0; i < _sheets.length; i++) ...[
          if (i > 0) const Divider(height: 18),
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: softBlue,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(
                  Icons.table_chart_outlined,
                  color: AppColors.primary,
                  size: 18,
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
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildTicketsTab(Color primaryInk) {
    if (_tickets.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 20),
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
          Row(
            children: [
              StatusBadge(
                label: (_tickets[i]['ticket_code'] ?? '#${_tickets[i]['id']}').toString(),
                tone: BadgeTone.primary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  (_tickets[i]['title'] ?? 'Untitled').toString(),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: primaryInk,
                  ),
                ),
              ),
              StatusBadge(
                label: (_tickets[i]['status'] ?? 'Open').toString(),
                tone: BadgeTone.neutral,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildMembersTab(Color primaryInk, Color softBlue) {
    final lead = (_project?['lead_name'] ?? 'Unassigned').toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Project Lead',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: primaryInk),
        ),
        const SizedBox(height: 8),
        StatusBadge(label: lead, tone: BadgeTone.primary),
        const SizedBox(height: 18),
        Text(
          'Assigned Developers (${_developers.length})',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: primaryInk),
        ),
        const SizedBox(height: 8),
        if (_developers.isEmpty)
          const Text(
            'No developers assigned yet.',
            style: TextStyle(color: AppColors.textSecondary),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _developers
                .map(
                  (d) => StatusBadge(
                    label: (d['developer_name'] ??
                            d['full_name'] ??
                            d['developer_email'] ??
                            'Developer')
                        .toString(),
                    tone: BadgeTone.primary,
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  Widget _buildDocumentsTab(Color primaryInk) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Project Documents (${_documents.length})',
          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: primaryInk),
        ),
        const SizedBox(height: 10),
        if (_documents.isEmpty)
          const Text(
            'No documents uploaded yet.',
            style: TextStyle(color: AppColors.textSecondary),
          )
        else
          for (var i = 0; i < _documents.length; i++) ...[
            if (i > 0) const Divider(height: 14),
            Row(
              children: [
                const Icon(Icons.description_outlined, size: 18, color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    (_documents[i]['original_name'] ?? _documents[i]['file_name'] ?? 'Document')
                        .toString(),
                    style: TextStyle(fontWeight: FontWeight.w600, color: primaryInk),
                  ),
                ),
                if (_documents[i]['is_locked'] == true)
                  const StatusBadge(label: 'Locked', tone: BadgeTone.warning),
              ],
            ),
          ],
        const Divider(height: 28),
        Row(
          children: [
            Text(
              'Application & Repository Links',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: primaryInk),
            ),
            const Spacer(),
            if (_linksLocked)
              const StatusBadge(label: 'Locked', tone: BadgeTone.warning),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _appUrlCtrl,
          enabled: !_linksLocked,
          decoration: const InputDecoration(
            labelText: 'Application URL',
            hintText: 'https://app.example.com',
            prefixIcon: Icon(Icons.public, size: 18),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _githubUrlCtrl,
          enabled: !_linksLocked,
          decoration: const InputDecoration(
            labelText: 'GitHub Repository URL',
            hintText: 'https://github.com/org/repo',
            prefixIcon: Icon(Icons.code, size: 18),
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: ElevatedButton(
            onPressed: (_linksLocked || _savingLinks) ? null : _saveLinks,
            child: _savingLinks
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Text('Save Links'),
          ),
        ),
      ],
    );
  }
}
