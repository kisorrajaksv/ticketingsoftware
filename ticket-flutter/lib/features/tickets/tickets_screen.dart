import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/app_dropdown.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/responsive_shell.dart';
import '../../shared/widgets/status_badge.dart';
import 'ticket_detail_dialog.dart';

class TicketsScreen extends ConsumerStatefulWidget {
  const TicketsScreen({super.key, required this.currentPath});

  final String currentPath;

  @override
  ConsumerState<TicketsScreen> createState() => _TicketsScreenState();
}

class _TicketsScreenState extends ConsumerState<TicketsScreen> {
  static const _statuses = ['Open', 'In Progress', 'Resolved', 'Closed', 'Reopened'];
  static const _severities = ['Critical', 'Block', 'High', 'Medium', 'Low'];
  static const _types = ['Bug', 'Incident', 'Feature', 'Task'];

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _tickets = [];
  List<Map<String, dynamic>> _projects = [];
  List<Map<String, dynamic>> _users = [];
  Map<String, String> _sheetModuleMap = {};
  Map<String, List<Map<String, dynamic>>> _projectSheetsByFolder = {};
  Map<String, String> _sheetKeyByTicket = {};
  StreamSubscription<SocketEvent>? _socketSub;

  String _search = '';
  String _statusFilter = 'All';
  String _severityFilter = 'All';
  String _typeFilter = 'All';
  String _viewMode = 'folders'; // 'folders' | 'table'
  String? _selectedFolderKey;
  String? _selectedSheetKey;

  static const _viewModePrefKey = 'tickets_view_mode';

  @override
  void initState() {
    super.initState();
    _loadSavedViewMode();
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

  Future<void> _loadSavedViewMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_viewModePrefKey);
      if (!mounted) return;
      if (saved == 'folders' || saved == 'table') {
        setState(() => _viewMode = saved!);
      }
    } catch (_) {}
  }

  Future<void> _saveViewMode(String mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_viewModePrefKey, mode);
    } catch (_) {}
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

      List<Map<String, dynamic>> userList = _users;
      try {
        final usersRes = await dio.get<List<dynamic>>('/admin/users');
        userList = (usersRes.data ?? const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      } catch (_) {}

      final moduleMap = <String, String>{};
      final sheetsByFolder = <String, List<Map<String, dynamic>>>{};
      final sheetKeyByTicket = <String, String>{};
      if (projectList.isNotEmpty) {
        await Future.wait(
          projectList.map((proj) async {
            final pid = proj['id'];
            if (pid == null) return;
            final pCode = (proj['project_code'] ?? 'PRJ').toString();
            final fKey = 'id_$pid';
            final altFKey = 'code_${pCode.toLowerCase()}';
            try {
              final sRes = await dio.get<Map<String, dynamic>>(
                '/admin/projects/$pid/sheets',
              );
              final sheets = ((sRes.data?['sheets'] as List?) ?? const [])
                  .whereType<Map>()
                  .map((e) => e.cast<String, dynamic>())
                  .toList();
              sheetsByFolder[fKey] = sheets;
              sheetsByFolder[altFKey] = sheets;
              for (final s in sheets) {
                final sid = s['id'];
                final sName = (s['sheet_name'] ?? 'Sheet').toString();
                final sKey = sid != null
                    ? 'sheet_$sid'
                    : 'sheet_name_${sName.toLowerCase()}';
                final rows = (s['rows'] as List?) ?? const [];
                for (final r in rows.whereType<Map>()) {
                  final tCode =
                      (r['defect_id'] ?? r['ticket_code'] ?? '').toString().trim();
                  final mod =
                      (r['module'] ?? r['col_module'] ?? '').toString().trim();
                  final tcId =
                      (r['test_case_id'] ?? r['id'] ?? '').toString().trim();
                  if (tCode.isNotEmpty) {
                    sheetKeyByTicket[tCode] = sKey;
                    if (mod.isNotEmpty) moduleMap[tCode] = mod;
                  }
                  if (mod.isNotEmpty && tcId.isNotEmpty) {
                    moduleMap['$pid:$tcId'] = mod;
                  }
                }
              }
            } catch (_) {}
          }),
        );
      }

      if (!mounted) return;
      setState(() {
        _tickets = ticketList;
        _projects = projectList;
        _users = userList;
        _sheetModuleMap = moduleMap;
        _projectSheetsByFolder = sheetsByFolder;
        _sheetKeyByTicket = sheetKeyByTicket;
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
      final mod = _resolveTicketModule(t).toLowerCase();
      final status = (t['status'] ?? 'Open').toString();
      final severity = (t['severity'] ?? t['priority'] ?? 'Medium').toString();
      final type = (t['type'] ?? 'Bug').toString();

      if (q.isNotEmpty &&
          !code.contains(q) &&
          !title.contains(q) &&
          !proj.contains(q) &&
          !assignee.contains(q) &&
          !mod.contains(q)) {
        return false;
      }
      if (_statusFilter != 'All' &&
          status.trim().toLowerCase() != _statusFilter.trim().toLowerCase()) {
        return false;
      }
      if (_severityFilter != 'All' &&
          severity.trim().toLowerCase() != _severityFilter.trim().toLowerCase()) {
        return false;
      }
      if (_typeFilter != 'All' &&
          type.trim().toLowerCase() != _typeFilter.trim().toLowerCase()) {
        return false;
      }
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

    int? selectedProjectId;
    if (_selectedFolderKey != null && _selectedFolderKey!.startsWith('id_')) {
      selectedProjectId = int.tryParse(_selectedFolderKey!.substring(3));
    }
    selectedProjectId ??= _projects.isNotEmpty
        ? (_projects.first['id'] as num?)?.toInt()
        : null;
    String severity = 'Medium';
    String type = 'Bug';
    String assignedTo = 'Unassigned';
    final attachments = <Map<String, dynamic>>[];
    bool uploadingAttachments = false;
    String? formError;
    bool saving = false;

    final assigneeOptions = <String>{
      'Unassigned',
      ..._users
          .map((u) => (u['full_name'] ?? u['email'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty),
    }.toList();

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final border = isDark ? AppColors.darkBorder : AppColors.border;
            final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
            final softBlue = isDark
                ? AppColors.primary.withValues(alpha: 0.18)
                : AppColors.primarySoft;

            Future<void> pickAttachments() async {
              try {
                final picked = await FilePicker.pickFiles(
                  type: FileType.custom,
                  allowedExtensions: const [
                    'png',
                    'jpg',
                    'jpeg',
                    'webp',
                    'gif',
                    'mp4',
                    'webm',
                    'mov',
                  ],
                );
                if (picked.isEmpty) return;

                setDialogState(() {
                  uploadingAttachments = true;
                  formError = null;
                });

                final dio = ref.read(dioClientProvider).dio;
                for (final f in picked) {
                  final bytes = await f.readAsBytes();
                  if (bytes.isEmpty) continue;
                  if (bytes.length > 25 * 1024 * 1024) {
                    setDialogState(
                      () => formError = '${f.name} exceeds 25 MB limit.',
                    );
                    continue;
                  }
                  final ext = f.name.split('.').last.toLowerCase();
                  final isVideo = const {'mp4', 'webm', 'mov'}.contains(ext);
                  final mime = isVideo
                      ? 'video/${ext == 'mov' ? 'quicktime' : ext}'
                      : 'image/${ext == 'jpg' ? 'jpeg' : ext}';
                  final dataUrl = 'data:$mime;base64,${base64Encode(bytes)}';

                  try {
                    final res = await dio.post<Map<String, dynamic>>(
                      '/admin/tickets/upload-image',
                      data: {
                        'imageBase64': dataUrl,
                        'filename': f.name,
                        'fileType': mime,
                      },
                    );
                    attachments.add({
                      'name': f.name,
                      'type': mime,
                      'size': bytes.length,
                      'url': (res.data?['url'] ?? dataUrl).toString(),
                      'mediaType': (res.data?['mediaType'] ??
                              (isVideo ? 'video' : 'image'))
                          .toString(),
                    });
                  } catch (_) {
                    attachments.add({
                      'name': f.name,
                      'type': mime,
                      'size': bytes.length,
                      'url': dataUrl,
                      'mediaType': isVideo ? 'video' : 'image',
                    });
                  }
                }
              } catch (err) {
                setDialogState(
                  () => formError = 'Failed to pick attachments: $err',
                );
              } finally {
                if (ctx.mounted) {
                  setDialogState(() => uploadingAttachments = false);
                }
              }
            }

            Future<void> submit() async {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) {
                setDialogState(() => formError = 'Title is required.');
                return;
              }
              setDialogState(() {
                saving = true;
                formError = null;
              });

              try {
                final dio = ref.read(dioClientProvider).dio;
                final matchedProj = _projects.cast<Map<String, dynamic>?>().firstWhere(
                      (p) => (p?['id'] as num?)?.toInt() == selectedProjectId,
                      orElse: () => null,
                    );
                await dio.post('/admin/tickets', data: {
                  'title': title,
                  'description': descCtrl.text.trim(),
                  'project_id': ?selectedProjectId,
                  if (matchedProj != null &&
                      (matchedProj['project_code'] ?? '').toString().isNotEmpty)
                    'project_code': matchedProj['project_code'].toString(),
                  'severity': severity,
                  'priority': severity,
                  'type': type,
                  'assigned_to': assignedTo,
                  'attachments': attachments,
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
                constraints: const BoxConstraints(maxWidth: 620),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: softBlue,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.confirmation_number_outlined,
                                color: AppColors.primary,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Raise a ticket',
                                    style: TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                      color: primaryInk,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  const Text(
                                    'Share the issue details and we’ll add it to your queue.',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: saving ? null : () => Navigator.of(dialogCtx).pop(),
                              icon: const Icon(Icons.close, size: 20),
                            ),
                          ],
                        ),
                        const Divider(height: 22),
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
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: softBlue.withValues(alpha: 0.6),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: border),
                          ),
                          child: Row(
                            children: [
                              const StatusBadge(
                                label: 'Auto-generated ticket ID',
                                tone: BadgeTone.primary,
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Text(
                                  'The system will generate the Ticket ID automatically when saved.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: type,
                                decoration: const InputDecoration(labelText: 'Issue Type'),
                                items: _types
                                    .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => type = v);
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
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
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: titleCtrl,
                          maxLength: 140,
                          decoration: const InputDecoration(
                            labelText: 'Title *',
                            hintText: 'Short summary of the issue or requirement',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: descCtrl,
                          maxLines: 4,
                          maxLength: 1000,
                          decoration: const InputDecoration(
                            labelText: 'Description',
                            hintText: 'Steps to reproduce, expected vs actual behavior...',
                            counterText: '',
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<int?>(
                                initialValue: selectedProjectId,
                                decoration: const InputDecoration(labelText: 'Related Project'),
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
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: assignedTo,
                                decoration: const InputDecoration(labelText: 'Assign To'),
                                items: assigneeOptions
                                    .map(
                                      (name) => DropdownMenuItem<String>(
                                        value: name,
                                        child: Text(name, overflow: TextOverflow.ellipsis),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (v) {
                                  if (v != null) setDialogState(() => assignedTo = v);
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Attachments (Image or Video)',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: primaryInk,
                          ),
                        ),
                        const SizedBox(height: 6),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: uploadingAttachments ? null : pickAttachments,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                            decoration: BoxDecoration(
                              color: softBlue.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.upload_file_outlined,
                                  size: 18,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    uploadingAttachments
                                        ? 'Uploading media...'
                                        : 'Upload image or video (PNG, JPG, WEBP, MP4, WEBM, MOV)',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (attachments.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (var i = 0; i < attachments.length; i++)
                                Chip(
                                  avatar: Icon(
                                    attachments[i]['mediaType'] == 'video'
                                        ? Icons.videocam_outlined
                                        : Icons.image_outlined,
                                    size: 16,
                                    color: AppColors.primary,
                                  ),
                                  label: Text(
                                    (attachments[i]['name'] ?? 'Proof ${i + 1}').toString(),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onDeleted: saving
                                      ? null
                                      : () => setDialogState(() => attachments.removeAt(i)),
                                ),
                            ],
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
                              onPressed: (saving || uploadingAttachments) ? null : submit,
                              child: saving
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Text('Create Ticket'),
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

    titleCtrl.dispose();
    descCtrl.dispose();
  }

  Future<void> _openTicketDetail(Map<String, dynamic> ticket) {
    return showTicketDetailDialog(
      context: context,
      dio: ref.read(dioClientProvider).dio,
      ticket: ticket,
      onSnack: _showSnack,
      onUpdated: () => _fetchAll(silent: true),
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
    final allFolders = _buildFolders(_tickets);
    final activeDefectFolders = allFolders
        .where((f) => f.tickets.any((t) => !_isCompletedTicket(t)))
        .length;
    final resolvedFolders = allFolders
        .where(
          (f) =>
              f.tickets.isNotEmpty &&
              f.tickets.every(_isCompletedTicket),
        )
        .length;

    final qLower = _search.trim().toLowerCase();
    final folders = qLower.isEmpty
        ? _buildFolders(filtered)
        : allFolders.where((f) {
            final matchesFolder = f.projectName.toLowerCase().contains(qLower) ||
                f.projectCode.toLowerCase().contains(qLower) ||
                f.leadName.toLowerCase().contains(qLower) ||
                f.department.toLowerCase().contains(qLower);
            if (matchesFolder) return true;
            return f.tickets.any((t) {
              final code = (t['ticket_code'] ?? '').toString().toLowerCase();
              final title = (t['title'] ?? '').toString().toLowerCase();
              final assignee = (t['assigned_to'] ?? '').toString().toLowerCase();
              final mod = _resolveTicketModule(t).toLowerCase();
              return code.contains(qLower) ||
                  title.contains(qLower) ||
                  assignee.contains(qLower) ||
                  mod.contains(qLower);
            });
          }).toList();

    final activeFolder = _selectedFolderKey == null
        ? null
        : allFolders.cast<_TicketFolder?>().firstWhere(
              (f) => f?.key == _selectedFolderKey,
              orElse: () => null,
            );
    final showingFolderOverview = activeFolder == null;

    return ResponsiveShell(
      pageTitle: activeFolder != null
          ? '${activeFolder.projectCode} — ${activeFolder.projectName}'
          : 'Defect Tickets',
      currentPath: widget.currentPath,
      child: RefreshIndicator(
        onRefresh: () => _fetchAll(),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (showingFolderOverview) ...[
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
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment<String>(
                            value: 'folders',
                            icon: Icon(Icons.folder_outlined, size: 15),
                            label: Text('Folders'),
                          ),
                          ButtonSegment<String>(
                            value: 'table',
                            icon: Icon(Icons.table_rows_outlined, size: 15),
                            label: Text('Table'),
                          ),
                        ],
                        selected: {_viewMode},
                        onSelectionChanged: (sel) {
                          final next = sel.first;
                          setState(() {
                            _viewMode = next;
                            _selectedFolderKey = null;
                            _selectedSheetKey = null;
                          });
                          _saveViewMode(next);
                        },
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
                  ('Total Folders', '${allFolders.length}', 'Workspaces', Icons.folder_outlined),
                  ('Active Defect Folders', '$activeDefectFolders', 'Investigating', Icons.schedule_outlined),
                  ('Resolved Folders', '$resolvedFolders', 'QA Cleared', Icons.check_circle_outline),
                  ('Total Bug Tickets', '$totalCount', 'All Defects', Icons.confirmation_number_outlined),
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
                  final wide = constraints.maxWidth >= 760;
                  final searchField = TextField(
                    onChanged: (v) => setState(() => _search = v),
                    decoration: InputDecoration(
                      hintText: 'Search project folder, lead, department, or ticket...',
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
            ],
            Builder(
              builder: (_) {
                final projectFilteredTickets = activeFolder != null
                    ? filtered
                        .where((t) => _folderKeyForTicket(t) == activeFolder.key)
                        .toList()
                    : filtered;

                final sheetFolders = activeFolder != null
                    ? _buildSheetFoldersForProject(
                        activeFolder,
                        projectFilteredTickets,
                      )
                    : <_SheetFolder>[];
                final activeSheetFolder =
                    (activeFolder != null && _selectedSheetKey != null)
                        ? sheetFolders.cast<_SheetFolder?>().firstWhere(
                              (sf) => sf?.key == _selectedSheetKey,
                              orElse: () => null,
                            )
                        : null;
                final showingSheetFolders =
                    activeFolder != null && activeSheetFolder == null;

                final rawTickets = activeSheetFolder != null
                    ? activeSheetFolder.tickets
                    : projectFilteredTickets;
                final displayedTickets = List<Map<String, dynamic>>.from(rawTickets)
                  ..sort((a, b) {
                    final aDone = _isCompletedTicket(a) ? 1 : 0;
                    final bDone = _isCompletedTicket(b) ? 1 : 0;
                    if (aDone != bDone) return aDone.compareTo(bDone);
                    final aId = (a['id'] as num?)?.toInt() ?? 0;
                    final bId = (b['id'] as num?)?.toInt() ?? 0;
                    return bId.compareTo(aId);
                  });

                int activeCrit = 0,
                    activeBlock = 0,
                    activeHigh = 0,
                    activeMed = 0,
                    activeLow = 0;
                final bugCountSource = activeSheetFolder != null
                    ? activeSheetFolder.tickets
                    : (activeFolder?.tickets ?? displayedTickets);
                for (final t in bugCountSource) {
                  if (_isCompletedTicket(t)) continue;
                  final sev = (t['severity'] ?? t['priority'] ?? 'Medium')
                      .toString()
                      .trim()
                      .toLowerCase();
                  if (sev == 'critical') {
                    activeCrit++;
                  } else if (sev == 'block') {
                    activeBlock++;
                  } else if (sev == 'high') {
                    activeHigh++;
                  } else if (sev == 'low') {
                    activeLow++;
                  } else {
                    activeMed++;
                  }
                }

                Widget inlineBugPill(String label, int count, Color color) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '$label: $count',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: primaryInk,
                        ),
                      ),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (activeFolder != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 16,
                        ),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final compact = constraints.maxWidth < 680;
                                final left = Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: () => setState(() {
                                        if (activeSheetFolder != null) {
                                          _selectedSheetKey = null;
                                        } else {
                                          _selectedFolderKey = null;
                                          _selectedSheetKey = null;
                                        }
                                      }),
                                      icon: const Icon(Icons.arrow_back, size: 15),
                                      label: Text(
                                        activeSheetFolder != null
                                            ? 'Back to Sheets'
                                            : 'All Folders',
                                      ),
                                    ),
                                    if (activeSheetFolder != null) ...[
                                      const SizedBox(width: 8),
                                      TextButton(
                                        onPressed: () => setState(() {
                                          _selectedFolderKey = null;
                                          _selectedSheetKey = null;
                                        }),
                                        child: const Text('All Folders'),
                                      ),
                                    ],
                                    const SizedBox(width: 10),
                                    StatusBadge(
                                      label: activeFolder.projectCode,
                                      tone: BadgeTone.primary,
                                    ),
                                    const SizedBox(width: 10),
                                    Flexible(
                                      child: Text(
                                        activeSheetFolder != null
                                            ? '${activeFolder.projectName} / ${activeSheetFolder.sheetName}'
                                            : activeFolder.projectName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 17,
                                          fontWeight: FontWeight.w800,
                                          color: primaryInk,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                                final right = Wrap(
                                  spacing: 10,
                                  runSpacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    StatusBadge(
                                      label:
                                          '${displayedTickets.length} ${displayedTickets.length == 1 ? 'Ticket' : 'Tickets'}',
                                      tone: BadgeTone.primary,
                                    ),
                                    ElevatedButton.icon(
                                      onPressed: _openCreateTicketDialog,
                                      icon: const Icon(Icons.add, size: 16),
                                      label: const Text('Raise Ticket'),
                                    ),
                                  ],
                                );

                                if (compact) {
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      left,
                                      const SizedBox(height: 10),
                                      right,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(child: left),
                                    const SizedBox(width: 12),
                                    right,
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Center(
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 20,
                          runSpacing: 8,
                          children: [
                            inlineBugPill(
                              'Critical',
                              activeCrit,
                              AppColors.danger,
                            ),
                            inlineBugPill(
                              'Block',
                              activeBlock,
                              const Color(0xFF9333EA),
                            ),
                            inlineBugPill(
                              'High',
                              activeHigh,
                              const Color(0xFFEA580C),
                            ),
                            inlineBugPill(
                              'Medium',
                              activeMed,
                              AppColors.warning,
                            ),
                            inlineBugPill('Low', activeLow, AppColors.primary),
                          ],
                        ),
                      ),
                    ] else
                      Row(
                        children: [
                          const Icon(
                            Icons.folder_outlined,
                            size: 19,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Project Folders',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: primaryInk,
                            ),
                          ),
                          const SizedBox(width: 10),
                          StatusBadge(
                            label:
                                '${folders.length} ${folders.length == 1 ? 'Folder' : 'Folders'}',
                            tone: BadgeTone.primary,
                          ),
                        ],
                      ),
                    if (activeFolder != null) ...[
                      const SizedBox(height: 14),
                      // Folder KPI Dashboard Cards
                      Builder(
                        builder: (_) {
                          final kpiSource = activeSheetFolder != null
                              ? activeSheetFolder.tickets
                              : activeFolder.tickets;
                          final fInProg = kpiSource
                              .where(
                                (t) =>
                                    (t['status'] ?? '').toString().toLowerCase() ==
                                    'in progress',
                              )
                              .length;
                          final fClosed = kpiSource
                              .where(_isCompletedTicket)
                              .length;

                          final folderKpis = [
                            (
                              'No. of Tickets',
                              '${kpiSource.length}',
                              activeSheetFolder != null
                                  ? activeSheetFolder.sheetName
                                  : activeFolder.projectCode,
                              Icons.confirmation_number_outlined,
                            ),
                            (
                              'In Progress',
                              '$fInProg',
                              'Under Fix',
                              Icons.schedule_outlined,
                            ),
                            (
                              'Resolved & Closed',
                              '$fClosed',
                              'QA Verified',
                              Icons.check_circle_outline,
                            ),
                          ];

                          Widget buildFolderKpi(
                            (String, String, String, IconData) item,
                          ) {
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
                                                borderRadius:
                                                    BorderRadius.circular(10),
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
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    item.$1,
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 11.5,
                                                      color:
                                                          AppColors.textSecondary,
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
                                                borderRadius:
                                                    BorderRadius.circular(999),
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

                          return LayoutBuilder(
                            builder: (context, constraints) {
                              if (constraints.maxWidth >= 920) {
                                return Row(
                                  children: [
                                    for (var i = 0; i < folderKpis.length; i++) ...[
                                      if (i > 0) const SizedBox(width: 12),
                                      Expanded(
                                        child: buildFolderKpi(folderKpis[i]),
                                      ),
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
                                children: folderKpis
                                    .map(
                                      (k) => SizedBox(
                                        width: w,
                                        child: buildFolderKpi(k),
                                      ),
                                    )
                                    .toList(),
                              );
                            },
                          );
                        },
                      ),
                      const SizedBox(height: 14),
                      // Folder Search & Filters Bar
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: border),
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final wide = constraints.maxWidth >= 860;
                            final searchField = TextField(
                              onChanged: (v) => setState(() => _search = v),
                              decoration: InputDecoration(
                                hintText:
                                    'Search ticket code, title, assignee, module...',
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
                                  onChanged: (v) =>
                                      setState(() => _statusFilter = v),
                                ),
                                _TicketFilterDropdown(
                                  value: _severityFilter,
                                  width: 138,
                                  items: {
                                    'All': 'All Severities',
                                    for (final s in _severities) s: s,
                                  },
                                  onChanged: (v) =>
                                      setState(() => _severityFilter = v),
                                ),
                                _TicketFilterDropdown(
                                  value: _typeFilter,
                                  width: 130,
                                  items: {
                                    'All': 'All Types',
                                    for (final t in _types) t: t,
                                  },
                                  onChanged: (v) =>
                                      setState(() => _typeFilter = v),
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
                    ],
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
                          border: Border.all(
                            color: AppColors.danger.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline, color: AppColors.danger),
                            const SizedBox(width: 12),
                            Expanded(child: Text(_error!)),
                            OutlinedButton(
                              onPressed: () => _fetchAll(),
                              child: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    else if (showingFolderOverview)
                      folders.isEmpty
                          ? Container(
                              padding: const EdgeInsets.all(36),
                              decoration: BoxDecoration(
                                color: surface,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: border),
                              ),
                              child: Column(
                                children: [
                                  const Icon(
                                    Icons.folder_off_outlined,
                                    size: 38,
                                    color: AppColors.textSecondary,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No Project Folders Found',
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: primaryInk,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : _viewMode == 'folders'
                              ? LayoutBuilder(
                                  builder: (context, constraints) {
                                    final cols = constraints.maxWidth >= 980
                                        ? 3
                                        : (constraints.maxWidth >= 600 ? 2 : 1);
                                    final w =
                                        (constraints.maxWidth - (14 * (cols - 1))) /
                                            cols;

                                    Widget sevPill(
                                      String label,
                                      int count,
                                      Color color,
                                    ) {
                                      return Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            width: 6,
                                            height: 6,
                                            decoration: BoxDecoration(
                                              color: color,
                                              shape: BoxShape.circle,
                                            ),
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            '$label $count',
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: primaryInk,
                                            ),
                                          ),
                                        ],
                                      );
                                    }

                                    return Wrap(
                                      spacing: 14,
                                      runSpacing: 14,
                                      children: folders.map((folder) {
                                        int crit = 0,
                                            block = 0,
                                            high = 0,
                                            med = 0,
                                            low = 0;
                                        for (final t in folder.tickets) {
                                          if (_isCompletedTicket(t)) continue;
                                          final sev = (t['severity'] ??
                                                  t['priority'] ??
                                                  'Medium')
                                              .toString()
                                              .trim()
                                              .toLowerCase();
                                          if (sev == 'critical') {
                                            crit++;
                                          } else if (sev == 'block') {
                                            block++;
                                          } else if (sev == 'high') {
                                            high++;
                                          } else if (sev == 'low') {
                                            low++;
                                          } else {
                                            med++;
                                          }
                                        }

                                        final cleanName = folder.projectName.trim();
                                        final initials = cleanName.length >= 2
                                            ? cleanName.substring(0, 2).toUpperCase()
                                            : (cleanName.isNotEmpty
                                                ? cleanName.toUpperCase()
                                                : 'PR');

                                        return SizedBox(
                                          width: w,
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(16),
                                            onTap: () => setState(
                                              () => _selectedFolderKey = folder.key,
                                            ),
                                            child: Container(
                                              padding: const EdgeInsets.all(18),
                                              decoration: BoxDecoration(
                                                color: surface,
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                                border: Border.all(color: border),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Container(
                                                        width: 44,
                                                        height: 44,
                                                        decoration: BoxDecoration(
                                                          color: softBlue,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                  12),
                                                        ),
                                                        alignment: Alignment.center,
                                                        child: Text(
                                                          initials,
                                                          style: const TextStyle(
                                                            fontSize: 15,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            color:
                                                                AppColors.primary,
                                                          ),
                                                        ),
                                                      ),
                                                      const Spacer(),
                                                      Container(
                                                        padding: const EdgeInsets
                                                            .symmetric(
                                                          horizontal: 11,
                                                          vertical: 6,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: softBlue,
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                  999),
                                                          border: Border.all(
                                                            color: AppColors.primary
                                                                .withValues(
                                                                    alpha: 0.25),
                                                          ),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            const Icon(
                                                              Icons
                                                                  .confirmation_number_outlined,
                                                              size: 14,
                                                              color: AppColors
                                                                  .primary,
                                                            ),
                                                            const SizedBox(
                                                                width: 6),
                                                            Text(
                                                              '${folder.tickets.length} ${folder.tickets.length == 1 ? 'Ticket' : 'Tickets'}',
                                                              style: const TextStyle(
                                                                fontSize: 12,
                                                                fontWeight:
                                                                    FontWeight.w700,
                                                                color: AppColors
                                                                    .primary,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  const SizedBox(height: 14),
                                                  Text(
                                                    folder.projectName,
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
                                                    '${folder.department} • Lead: ${folder.leadName}',
                                                    maxLines: 1,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 12.5,
                                                      color:
                                                          AppColors.textSecondary,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 14),
                                                  Wrap(
                                                    spacing: 8,
                                                    runSpacing: 8,
                                                    children: [
                                                      sevPill(
                                                        'Critical',
                                                        crit,
                                                        AppColors.danger,
                                                      ),
                                                      sevPill(
                                                        'Block',
                                                        block,
                                                        const Color(0xFF9333EA),
                                                      ),
                                                      sevPill(
                                                        'High',
                                                        high,
                                                        const Color(0xFFEA580C),
                                                      ),
                                                      sevPill(
                                                        'Medium',
                                                        med,
                                                        AppColors.primary,
                                                      ),
                                                      sevPill(
                                                        'Low',
                                                        low,
                                                        AppColors.textSecondary,
                                                      ),
                                                    ],
                                                  ),
                                                  const Divider(height: 22),
                                                  const Row(
                                                    children: [
                                                      Text(
                                                        'Open Folder',
                                                        style: TextStyle(
                                                          fontSize: 13,
                                                          fontWeight: FontWeight.w700,
                                                          color: AppColors.primary,
                                                        ),
                                                      ),
                                                      SizedBox(width: 4),
                                                      Icon(
                                                        Icons.chevron_right,
                                                        size: 16,
                                                        color: AppColors.primary,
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
                                  },
                                )
                              : LayoutBuilder(
                              builder: (context, constraints) {
                                final isWide = constraints.maxWidth >= 820;

                                Widget bugCell(
                                  String label,
                                  int count,
                                  Color toneColor,
                                ) {
                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: toneColor,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        '$label: $count',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: primaryInk,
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
                                      if (isWide) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 18,
                                            vertical: 12,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? AppColors.darkSurfaceElevated
                                                : AppColors.canvas,
                                            borderRadius:
                                                const BorderRadius.vertical(
                                              top: Radius.circular(15),
                                            ),
                                          ),
                                          child: const Row(
                                            children: [
                                              Expanded(
                                                flex: 2,
                                                child: _TicketHead('PROJECT ID'),
                                              ),
                                              Expanded(
                                                flex: 3,
                                                child: _TicketHead('PROJECT NAME'),
                                              ),
                                              Expanded(
                                                flex: 2,
                                                child: _TicketHead('PROJECT LEAD'),
                                              ),
                                              Expanded(
                                                flex: 5,
                                                child: _TicketHead(
                                                  'STATUS OF BUGS',
                                                ),
                                              ),
                                              Expanded(
                                                flex: 2,
                                                child: _TicketHead('NO. OF TICKETS'),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Divider(height: 1),
                                      ],
                                      for (var i = 0; i < folders.length; i++) ...[
                                        if (i > 0) const Divider(height: 1),
                                        Builder(
                                          builder: (_) {
                                            final folder = folders[i];
                                            int crit = 0,
                                                block = 0,
                                                high = 0,
                                                med = 0,
                                                low = 0;
                                            for (final t in folder.tickets) {
                                              if (_isCompletedTicket(t)) continue;
                                              final sev = (t['severity'] ??
                                                      t['priority'] ??
                                                      'Medium')
                                                  .toString()
                                                  .trim()
                                                  .toLowerCase();
                                              if (sev == 'critical') {
                                                crit++;
                                              } else if (sev == 'block') {
                                                block++;
                                              } else if (sev == 'high') {
                                                high++;
                                              } else if (sev == 'low') {
                                                low++;
                                              } else {
                                                med++;
                                              }
                                            }
                                            final openCount = folder.tickets.where((t) {
                                              final s = (t['status'] ?? '')
                                                  .toString()
                                                  .toLowerCase();
                                              return s == 'open' || s == 'reopened';
                                            }).length;

                                            final bugGrid = Wrap(
                                              spacing: 14,
                                              runSpacing: 6,
                                              children: [
                                                bugCell(
                                                  'Critical',
                                                  crit,
                                                  AppColors.danger,
                                                ),
                                                bugCell(
                                                  'Block',
                                                  block,
                                                  const Color(0xFF9333EA),
                                                ),
                                                bugCell(
                                                  'High',
                                                  high,
                                                  const Color(0xFFEA580C),
                                                ),
                                                bugCell(
                                                  'Medium',
                                                  med,
                                                  AppColors.warning,
                                                ),
                                                bugCell(
                                                  'Low',
                                                  low,
                                                  AppColors.primary,
                                                ),
                                              ],
                                            );

                                            return InkWell(
                                              onTap: () => setState(
                                                () => _selectedFolderKey = folder.key,
                                              ),
                                              child: Padding(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 18,
                                                  vertical: 14,
                                                ),
                                                child: isWide
                                                    ? Row(
                                                        children: [
                                                          Expanded(
                                                            flex: 2,
                                                            child: Align(
                                                              alignment: Alignment
                                                                  .centerLeft,
                                                              child: StatusBadge(
                                                                label: folder
                                                                    .projectCode,
                                                                tone: BadgeTone
                                                                    .primary,
                                                              ),
                                                            ),
                                                          ),
                                                          Expanded(
                                                            flex: 3,
                                                            child: Text(
                                                              folder.projectName,
                                                              maxLines: 1,
                                                              overflow: TextOverflow
                                                                  .ellipsis,
                                                              style: TextStyle(
                                                                fontSize: 14,
                                                                fontWeight:
                                                                    FontWeight.w700,
                                                                color: primaryInk,
                                                              ),
                                                            ),
                                                          ),
                                                          Expanded(
                                                            flex: 2,
                                                            child: Text(
                                                              folder.leadName,
                                                              maxLines: 1,
                                                              overflow: TextOverflow
                                                                  .ellipsis,
                                                              style: const TextStyle(
                                                                fontSize: 13,
                                                                color: AppColors
                                                                    .textSecondary,
                                                              ),
                                                            ),
                                                          ),
                                                          Expanded(
                                                            flex: 5,
                                                            child: Align(
                                                              alignment: Alignment
                                                                  .centerLeft,
                                                              child: bugGrid,
                                                            ),
                                                          ),
                                                          Expanded(
                                                            flex: 2,
                                                            child: Row(
                                                              children: [
                                                                Column(
                                                                  crossAxisAlignment:
                                                                      CrossAxisAlignment
                                                                          .start,
                                                                  children: [
                                                                    StatusBadge(
                                                                      label:
                                                                          '${folder.tickets.length} ${folder.tickets.length == 1 ? 'Ticket' : 'Tickets'}',
                                                                      tone: folder
                                                                              .tickets
                                                                              .isEmpty
                                                                          ? BadgeTone
                                                                              .neutral
                                                                          : BadgeTone
                                                                              .primary,
                                                                    ),
                                                                    const SizedBox(
                                                                        height: 4),
                                                                    Text(
                                                                      '$openCount Open',
                                                                      style: const TextStyle(
                                                                        fontSize: 11,
                                                                        color: AppColors
                                                                            .textSecondary,
                                                                      ),
                                                                    ),
                                                                  ],
                                                                ),
                                                                const Spacer(),
                                                                const Icon(
                                                                  Icons.chevron_right,
                                                                  size: 18,
                                                                  color: AppColors
                                                                      .textSecondary,
                                                                ),
                                                              ],
                                                            ),
                                                          ),
                                                        ],
                                                      )
                                                    : Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment.start,
                                                        children: [
                                                          Row(
                                                            children: [
                                                              StatusBadge(
                                                                label: folder
                                                                    .projectCode,
                                                                tone:
                                                                    BadgeTone.primary,
                                                              ),
                                                              const SizedBox(
                                                                  width: 10),
                                                              Expanded(
                                                                child: Text(
                                                                  folder.projectName,
                                                                  maxLines: 1,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style: TextStyle(
                                                                    fontSize: 14.5,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w800,
                                                                    color: primaryInk,
                                                                  ),
                                                                ),
                                                              ),
                                                              StatusBadge(
                                                                label:
                                                                    '${folder.tickets.length} Tickets',
                                                                tone: BadgeTone
                                                                    .primary,
                                                              ),
                                                            ],
                                                          ),
                                                          const SizedBox(height: 6),
                                                          Text(
                                                            'Lead: ${folder.leadName}',
                                                            style: const TextStyle(
                                                              fontSize: 12,
                                                              color: AppColors
                                                                  .textSecondary,
                                                            ),
                                                          ),
                                                          const SizedBox(height: 10),
                                                          bugGrid,
                                                        ],
                                                      ),
                                              ),
                                            );
                                          },
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            )
                    else if (showingSheetFolders)
                      sheetFolders.isEmpty
                          ? Container(
                              padding: const EdgeInsets.all(36),
                              decoration: BoxDecoration(
                                color: surface,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: border),
                              ),
                              child: Column(
                                children: [
                                  const Icon(
                                    Icons.description_outlined,
                                    size: 38,
                                    color: AppColors.textSecondary,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No Sheet Folders Found',
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: primaryInk,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                final cols = constraints.maxWidth >= 980
                                    ? 3
                                    : (constraints.maxWidth >= 600 ? 2 : 1);
                                final w =
                                    (constraints.maxWidth - (14 * (cols - 1))) /
                                        cols;

                                Widget sheetBugStat(
                                  String label,
                                  int count,
                                  Color color,
                                ) {
                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: color,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        '$label $count',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: primaryInk,
                                        ),
                                      ),
                                    ],
                                  );
                                }

                                return Wrap(
                                  spacing: 14,
                                  runSpacing: 14,
                                  children: sheetFolders.map((sf) {
                                    int sCrit = 0,
                                        sBlock = 0,
                                        sHigh = 0,
                                        sMed = 0,
                                        sLow = 0;
                                    for (final t in sf.tickets) {
                                      if (_isCompletedTicket(t)) continue;
                                      final sev = (t['severity'] ??
                                              t['priority'] ??
                                              'Medium')
                                          .toString()
                                          .trim()
                                          .toLowerCase();
                                      if (sev == 'critical') {
                                        sCrit++;
                                      } else if (sev == 'block') {
                                        sBlock++;
                                      } else if (sev == 'high') {
                                        sHigh++;
                                      } else if (sev == 'low') {
                                        sLow++;
                                      } else {
                                        sMed++;
                                      }
                                    }

                                    return SizedBox(
                                      width: w,
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(16),
                                        onTap: () => setState(
                                          () => _selectedSheetKey = sf.key,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.all(18),
                                          decoration: BoxDecoration(
                                            color: surface,
                                            borderRadius:
                                                BorderRadius.circular(16),
                                            border: Border.all(color: border),
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Container(
                                                    width: 42,
                                                    height: 42,
                                                    decoration: BoxDecoration(
                                                      color: softBlue,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                    ),
                                                    child: const Icon(
                                                      Icons.folder_outlined,
                                                      color: AppColors.primary,
                                                      size: 22,
                                                    ),
                                                  ),
                                                  const Spacer(),
                                                  StatusBadge(
                                                    label:
                                                        '${sf.tickets.length} ${sf.tickets.length == 1 ? 'Ticket' : 'Tickets'}',
                                                    tone: sf.tickets.isEmpty
                                                        ? BadgeTone.neutral
                                                        : BadgeTone.primary,
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 12),
                                              Text(
                                                sf.sheetName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 15.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: primaryInk,
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              Text(
                                                '${sf.rowCount} test ${sf.rowCount == 1 ? 'case' : 'cases'} in sheet',
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: AppColors.textSecondary,
                                                ),
                                              ),
                                              const SizedBox(height: 12),
                                              Wrap(
                                                spacing: 12,
                                                runSpacing: 6,
                                                children: [
                                                  sheetBugStat(
                                                    'Critical',
                                                    sCrit,
                                                    AppColors.danger,
                                                  ),
                                                  sheetBugStat(
                                                    'Block',
                                                    sBlock,
                                                    const Color(0xFF9333EA),
                                                  ),
                                                  sheetBugStat(
                                                    'High',
                                                    sHigh,
                                                    const Color(0xFFEA580C),
                                                  ),
                                                  sheetBugStat(
                                                    'Medium',
                                                    sMed,
                                                    AppColors.warning,
                                                  ),
                                                  sheetBugStat(
                                                    'Low',
                                                    sLow,
                                                    AppColors.primary,
                                                  ),
                                                ],
                                              ),
                                              const Divider(height: 20),
                                              const Row(
                                                children: [
                                                  Text(
                                                    'Open Sheet Folder',
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight: FontWeight.w700,
                                                      color: AppColors.primary,
                                                    ),
                                                  ),
                                                  SizedBox(width: 4),
                                                  Icon(
                                                    Icons.chevron_right,
                                                    size: 16,
                                                    color: AppColors.primary,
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
                              },
                            )
                    else if (displayedTickets.isEmpty)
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
                          final showCards = constraints.maxWidth < 680;
                          if (showCards) {
                            final w = constraints.maxWidth >= 680
                                ? (constraints.maxWidth - 12) / 2
                                : constraints.maxWidth;
                            return Wrap(
                              spacing: 12,
                              runSpacing: 12,
                              children: displayedTickets.map((t) {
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
                              Expanded(flex: 3, child: _TicketHead('TITLE')),
                              Expanded(flex: 2, child: _TicketHead('MODULE')),
                              Expanded(flex: 2, child: _TicketHead('PROJECT')),
                              Expanded(flex: 2, child: _TicketHead('ASSIGNEE')),
                              Expanded(flex: 2, child: _TicketHead('SEVERITY')),
                              Expanded(flex: 2, child: _TicketHead('STATUS')),
                              SizedBox(width: 90, child: _TicketHead('ACTIONS')),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        for (var i = 0; i < displayedTickets.length; i++) ...[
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
                                      label: (displayedTickets[i]['ticket_code'] ??
                                              '#${displayedTickets[i]['id']}')
                                          .toString(),
                                      tone: BadgeTone.primary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 3,
                                  child: Text(
                                    (displayedTickets[i]['title'] ?? 'Untitled').toString(),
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
                                    _resolveTicketModule(displayedTickets[i]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: 2,
                                  child: Text(
                                    (displayedTickets[i]['project_name'] ??
                                            displayedTickets[i]['project_code'] ??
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
                                    (displayedTickets[i]['assigned_to'] ?? 'Unassigned')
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
                                      label: (displayedTickets[i]['severity'] ??
                                              displayedTickets[i]['priority'] ??
                                              'Medium')
                                          .toString(),
                                      tone: _severityTone((displayedTickets[i]['severity'] ??
                                              displayedTickets[i]['priority'] ??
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
                                      label: (displayedTickets[i]['status'] ?? 'Open').toString(),
                                      tone: _statusTone(
                                          (displayedTickets[i]['status'] ?? 'Open').toString()),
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
                                        onPressed: () => _openTicketDetail(displayedTickets[i]),
                                      ),
                                      if (isQaMember)
                                        IconButton(
                                          tooltip: 'Delete Ticket',
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 18,
                                            color: AppColors.danger,
                                          ),
                                          onPressed: () => _deleteTicket(displayedTickets[i]),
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
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  String _resolveTicketModule(Map<String, dynamic> t) {
    final direct = (t['module'] ?? '').toString().trim();
    if (direct.isNotEmpty) return direct;
    final tCode = (t['ticket_code'] ?? '').toString().trim();
    if (tCode.isNotEmpty && _sheetModuleMap.containsKey(tCode)) {
      return _sheetModuleMap[tCode]!;
    }
    final pid = (t['project_id'] ?? '').toString().trim();
    final tcId = (t['test_case_id'] ?? '').toString().trim();
    if (pid.isNotEmpty && tcId.isNotEmpty) {
      final mapped = _sheetModuleMap['$pid:$tcId'];
      if (mapped != null && mapped.isNotEmpty) return mapped;
    }
    return '—';
  }

  String _folderKeyForTicket(Map<String, dynamic> t) {
    final pid = (t['project_id'] as num?)?.toInt();
    final pCode = (t['project_code'] ?? 'General').toString();
    return pid != null ? 'id_$pid' : 'code_${pCode.toLowerCase()}';
  }

  bool _isCompletedTicket(Map<String, dynamic> t) {
    final s = (t['status'] ?? '').toString().trim().toLowerCase();
    return s == 'closed' || s == 'resolved' || s == 'verified';
  }

  List<_SheetFolder> _buildSheetFoldersForProject(
    _TicketFolder projectFolder,
    List<Map<String, dynamic>> projectTickets,
  ) {
    final sheets = _projectSheetsByFolder[projectFolder.key] ?? const [];
    final map = <String, _SheetFolder>{};

    for (final s in sheets) {
      final sid = s['id'];
      final sName = (s['sheet_name'] ?? 'Test Execution Sheet').toString();
      final sKey = sid != null
          ? 'sheet_$sid'
          : 'sheet_name_${sName.toLowerCase()}';
      final rows = (s['rows'] as List?) ?? const [];
      map[sKey] = _SheetFolder(
        key: sKey,
        sheetName: sName,
        rowCount: rows.length,
        tickets: [],
      );
    }

    for (final t in projectTickets) {
      final tCode = (t['ticket_code'] ?? '').toString().trim();
      final matchedSheetKey = _sheetKeyByTicket[tCode];
      if (matchedSheetKey != null && map.containsKey(matchedSheetKey)) {
        map[matchedSheetKey]!.tickets.add(t);
      } else {
        final sid = t['sheet_id'];
        final sName = (t['sheet_name'] ?? '').toString().trim().toLowerCase();
        if (sid != null && map.containsKey('sheet_$sid')) {
          map['sheet_$sid']!.tickets.add(t);
        } else if (sName.isNotEmpty) {
          for (final entry in map.entries) {
            if (entry.value.sheetName.trim().toLowerCase() == sName) {
              entry.value.tickets.add(t);
              break;
            }
          }
        }
      }
    }

    final list = map.values.toList();
    list.sort((a, b) => b.tickets.length.compareTo(a.tickets.length));
    return list;
  }

  List<_TicketFolder> _buildFolders(List<Map<String, dynamic>> tickets) {
    final map = <String, _TicketFolder>{};
    for (final p in _projects) {
      final pid = (p['id'] as num?)?.toInt();
      final pCode = (p['project_code'] ?? 'PRJ').toString();
      final key = pid != null ? 'id_$pid' : 'code_${pCode.toLowerCase()}';
      map[key] = _TicketFolder(
        key: key,
        projectId: pid,
        projectCode: pCode,
        projectName: (p['name'] ?? pCode).toString(),
        department: (p['department'] ?? 'Website').toString(),
        leadName: (p['lead_name'] ?? 'Unassigned').toString(),
        tickets: [],
      );
    }

    for (final t in tickets) {
      final pid = (t['project_id'] as num?)?.toInt();
      final pCode = (t['project_code'] ?? 'General').toString();
      final pName = (t['project_name'] ?? pCode).toString();
      final key = pid != null ? 'id_$pid' : 'code_${pCode.toLowerCase()}';
      final folder = map.putIfAbsent(
        key,
        () => _TicketFolder(
          key: key,
          projectId: pid,
          projectCode: pCode,
          projectName: pName,
          department: (t['project_department'] ?? 'Website').toString(),
          leadName: (t['project_lead_name'] ?? 'Unassigned').toString(),
          tickets: [],
        ),
      );
      folder.tickets.add(t);
    }

    final list = map.values.toList();
    list.sort((a, b) => b.tickets.length.compareTo(a.tickets.length));
    return list;
  }
}

class _SheetFolder {
  _SheetFolder({
    required this.key,
    required this.sheetName,
    required this.rowCount,
    required this.tickets,
  });

  final String key;
  final String sheetName;
  final int rowCount;
  final List<Map<String, dynamic>> tickets;
}

class _TicketFolder {
  _TicketFolder({
    required this.key,
    required this.projectId,
    required this.projectCode,
    required this.projectName,
    required this.department,
    required this.leadName,
    required this.tickets,
  });

  final String key;
  final int? projectId;
  final String projectCode;
  final String projectName;
  final String department;
  final String leadName;
  final List<Map<String, dynamic>> tickets;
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
    return AppDropdown(
      value: value,
      width: width,
      items: items,
      onChanged: onChanged,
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
