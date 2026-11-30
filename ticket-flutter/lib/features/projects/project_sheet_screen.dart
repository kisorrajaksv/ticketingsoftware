import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/status_badge.dart';

class ProjectSheetScreen extends ConsumerStatefulWidget {
  const ProjectSheetScreen({
    super.key,
    required this.projectId,
    required this.currentPath,
  });

  final String projectId;
  final String currentPath;

  @override
  ConsumerState<ProjectSheetScreen> createState() => _ProjectSheetScreenState();
}

class _ProjectSheetScreenState extends ConsumerState<ProjectSheetScreen> {
  static const _editRoles = {'qa lead', 'qa member', 'manager', 'admin', 'super admin'};
  static const _priorities = ['Critical', 'High', 'Medium', 'Low'];
  static const _severities = ['Critical', 'High', 'Medium', 'Low'];
  static const _testTypes = [
    'Functional',
    'UI/UX',
    'Integration',
    'Regression',
    'Smoke',
    'Security',
    'Performance',
  ];
  static const _statuses = ['—', 'Pass', 'Fail', 'Blocked', 'In Progress'];

  static const _textPalette = [
    Color(0xFF0F172A),
    Color(0xFF2563EB),
    Color(0xFF16A34A),
    Color(0xFFDC2626),
    Color(0xFFD97706),
    Color(0xFF7C3AED),
    Color(0xFF64748B),
  ];

  static const _fillPalette = [
    Colors.transparent,
    Color(0xFFEFF6FF),
    Color(0xFFDCFCE7),
    Color(0xFFFEE2E2),
    Color(0xFFFEF3C7),
    Color(0xFFF3E8FF),
    Color(0xFFF1F5F9),
  ];

  static List<Map<String, dynamic>> get standardTestCaseColumns => [
        {'id': 'tc_id', 'label': 'TC ID', 'width': 110, 'type': 'text'},
        {'id': 'module', 'label': 'Module', 'width': 150, 'type': 'text'},
        {'id': 'sub_module', 'label': 'Sub Module / Screen', 'width': 170, 'type': 'text'},
        {'id': 'test_type', 'label': 'Test Type', 'width': 130, 'type': 'test_type'},
        {'id': 'test_scenario', 'label': 'Test Scenario', 'width': 220, 'type': 'text'},
        {'id': 'test_steps', 'label': 'Test Steps', 'width': 240, 'type': 'text'},
        {'id': 'test_data', 'label': 'Test Data', 'width': 160, 'type': 'text'},
        {'id': 'expected_result', 'label': 'Expected Result', 'width': 220, 'type': 'text'},
        {'id': 'actual_result', 'label': 'Actual Result', 'width': 220, 'type': 'text'},
        {'id': 'status', 'label': 'Status', 'width': 130, 'type': 'status'},
        {'id': 'test_evidence', 'label': 'Test Evidence', 'width': 160, 'type': 'text'},
        {'id': 'defect_id', 'label': 'Defect ID', 'width': 120, 'type': 'text'},
        {'id': 'severity', 'label': 'Severity', 'width': 120, 'type': 'severity'},
        {'id': 'comments', 'label': 'Comments', 'width': 190, 'type': 'text'},
        {'id': 'tested_by', 'label': 'Tested By', 'width': 140, 'type': 'text'},
        {'id': 'tested_date', 'label': 'Tested Date', 'width': 130, 'type': 'text'},
        {'id': 'revision_check', 'label': '1 st Revision check', 'width': 150, 'type': 'status'},
        {'id': 'rev_test_evidence', 'label': 'Test Evidence', 'width': 160, 'type': 'text'},
        {'id': 'rev_comments', 'label': 'Comments', 'width': 190, 'type': 'text'},
        {'id': 'rev_tested_by', 'label': 'Tested By', 'width': 140, 'type': 'text'},
        {'id': 'rev_tested_date', 'label': 'Tested Date', 'width': 130, 'type': 'text'},
      ];

  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _fullScreen = false;
  double _zoom = 1.0;
  int _addRowCount = 10;
  bool _showFindBar = false;
  String _findQuery = '';

  Map<String, dynamic> _project = const {};
  List<Map<String, dynamic>> _sheets = [];
  List<Map<String, dynamic>> _projectTickets = [];
  int _activeSheetIdx = 0;

  int _selectedRow = 0;
  int _selectedCol = 0;
  int? _editingRow;
  int? _editingCol;

  final List<Map<String, dynamic>> _undoStack = [];
  final List<Map<String, dynamic>> _redoStack = [];

  final _formulaCtrl = TextEditingController();
  final _inlineCtrl = TextEditingController();
  final _findCtrl = TextEditingController();
  final _hScroll = ScrollController();
  final _vScroll = ScrollController();
  Timer? _saveDebounce;
  StreamSubscription<SocketEvent>? _socketSub;

  @override
  void initState() {
    super.initState();
    _fetchAll();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'sheet_cell_updated', 'ticket_updated'}
          .contains(event.name)) {
        _fetchAll(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _saveDebounce?.cancel();
    _socketSub?.cancel();
    _formulaCtrl.dispose();
    _inlineCtrl.dispose();
    _findCtrl.dispose();
    _hScroll.dispose();
    _vScroll.dispose();
    super.dispose();
  }

  bool _canEdit(String? role) =>
      _editRoles.contains((role ?? '').trim().toLowerCase());

  Map<String, dynamic>? get _activeSheet =>
      _sheets.isEmpty ? null : _sheets[_activeSheetIdx.clamp(0, _sheets.length - 1)];

  List<Map<String, dynamic>> get _columns {
    final raw = _activeSheet?['columns'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return const [];
  }

  List<Map<String, dynamic>> get _rows {
    final raw = _activeSheet?['rows'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return [];
  }

  Map<String, dynamic> get _formatting {
    final raw = _activeSheet?['formatting'];
    if (raw is Map) {
      return raw.cast<String, dynamic>();
    }
    return const {};
  }

  String _cellKey(int rowIdx, String colId) {
    final rows = _rows;
    final rowId = rowIdx < rows.length
        ? (rows[rowIdx]['id'] ?? 'r$rowIdx').toString()
        : 'r$rowIdx';
    return '${rowId}__$colId';
  }

  Map<String, dynamic> _cellFormat(int rowIdx, String colId) {
    final raw = _formatting[_cellKey(rowIdx, colId)];
    if (raw is Map) return raw.cast<String, dynamic>();
    return const {};
  }

  String _colLetter(int idx) {
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ';
    if (idx < letters.length) return letters[idx];
    return 'C${idx + 1}';
  }

  String get _selectedCellRef => '${_colLetter(_selectedCol)}${_selectedRow + 1}';

  Future<void> _fetchAll({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final dio = ref.read(dioClientProvider).dio;
      final results = await Future.wait([
        dio.get<Map<String, dynamic>>('/admin/projects/${widget.projectId}/sheets'),
        dio.get<List<dynamic>>('/admin/tickets', queryParameters: {
          'project_id': widget.projectId,
        }).catchError(
          (_) => throw Exception('skip'),
        ),
      ].map((f) => f.catchError((e) => throw e)));

      final data = (results[0].data as Map?)?.cast<String, dynamic>() ?? const {};
      final proj = (data['project'] as Map?)?.cast<String, dynamic>() ?? const {};
      final sheetList = ((data['sheets'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final ticketList = ((results[1].data as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      if (!mounted) return;
      setState(() {
        _project = proj;
        _sheets = sheetList;
        _projectTickets = ticketList;
        if (_activeSheetIdx >= _sheets.length) _activeSheetIdx = 0;
        _syncFormulaBar();
        _error = null;
      });
    } catch (err) {
      // Fallback if only tickets failed
      try {
        final dio = ref.read(dioClientProvider).dio;
        final res = await dio.get<Map<String, dynamic>>(
          '/admin/projects/${widget.projectId}/sheets',
        );
        final data = res.data ?? const {};
        if (!mounted) return;
        setState(() {
          _project = (data['project'] as Map?)?.cast<String, dynamic>() ?? const {};
          _sheets = ((data['sheets'] as List?) ?? const [])
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList();
          if (_activeSheetIdx >= _sheets.length) _activeSheetIdx = 0;
          _syncFormulaBar();
          _error = null;
        });
      } catch (e2) {
        if (!mounted) return;
        setState(() => _error = DioClient.parseError(e2).message);
      }
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  void _pushUndoSnapshot() {
    final sheet = _activeSheet;
    if (sheet == null) return;
    _undoStack.add({
      'rows': _rows.map((r) => Map<String, dynamic>.from(r)).toList(),
      'columns': _columns.map((c) => Map<String, dynamic>.from(c)).toList(),
      'formatting': Map<String, dynamic>.from(_formatting),
    });
    if (_undoStack.length > 30) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty || _activeSheet == null) return;
    final sheet = _activeSheet!;
    _redoStack.add({
      'rows': _rows.map((r) => Map<String, dynamic>.from(r)).toList(),
      'columns': _columns.map((c) => Map<String, dynamic>.from(c)).toList(),
      'formatting': Map<String, dynamic>.from(_formatting),
    });
    final prev = _undoStack.removeLast();
    setState(() {
      _sheets[_activeSheetIdx] = {
        ...sheet,
        'rows': prev['rows'],
        'columns': prev['columns'],
        'formatting': prev['formatting'],
      };
      _syncFormulaBar();
    });
    _saveActiveSheet();
  }

  void _redo() {
    if (_redoStack.isEmpty || _activeSheet == null) return;
    final sheet = _activeSheet!;
    _undoStack.add({
      'rows': _rows.map((r) => Map<String, dynamic>.from(r)).toList(),
      'columns': _columns.map((c) => Map<String, dynamic>.from(c)).toList(),
      'formatting': Map<String, dynamic>.from(_formatting),
    });
    final next = _redoStack.removeLast();
    setState(() {
      _sheets[_activeSheetIdx] = {
        ...sheet,
        'rows': next['rows'],
        'columns': next['columns'],
        'formatting': next['formatting'],
      };
      _syncFormulaBar();
    });
    _saveActiveSheet();
  }

  void _syncFormulaBar() {
    final cols = _columns;
    final rows = _rows;
    if (_selectedRow >= rows.length || _selectedCol >= cols.length) {
      _formulaCtrl.text = '';
      return;
    }
    final colId = (cols[_selectedCol]['id'] ?? '').toString();
    _formulaCtrl.text = (rows[_selectedRow][colId] ?? '').toString();
  }

  void _selectCell(int row, int col, {bool startEditing = false}) {
    setState(() {
      _selectedRow = row;
      _selectedCol = col;
      _syncFormulaBar();
      if (startEditing) {
        _editingRow = row;
        _editingCol = col;
        _inlineCtrl.text = _formulaCtrl.text;
      } else {
        _editingRow = null;
        _editingCol = null;
      }
    });
  }

  void _updateCellValue(
    int rowIdx,
    String colId,
    String value, {
    bool recordUndo = true,
  }) {
    final sheet = _activeSheet;
    if (sheet == null) return;
    if (recordUndo) _pushUndoSnapshot();
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();
    if (rowIdx < 0 || rowIdx >= rows.length) return;
    rows[rowIdx][colId] = value;

    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'rows': rows};
    });
    _scheduleSave();
  }

  void _updateSelectedFormatting(Map<String, dynamic> patch) {
    final sheet = _activeSheet;
    final cols = _columns;
    final rows = _rows;
    if (sheet == null || _selectedRow >= rows.length || _selectedCol >= cols.length) {
      return;
    }
    _pushUndoSnapshot();
    final colId = (cols[_selectedCol]['id'] ?? '').toString();
    final key = _cellKey(_selectedRow, colId);
    final nextFmt = Map<String, dynamic>.from(_formatting);
    final existing = (nextFmt[key] as Map?)?.cast<String, dynamic>() ?? {};
    nextFmt[key] = {...existing, ...patch};

    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'formatting': nextFmt};
    });
    _scheduleSave();
  }

  void _toggleFormatFlag(String flag) {
    final cols = _columns;
    if (_selectedCol >= cols.length) return;
    final colId = (cols[_selectedCol]['id'] ?? '').toString();
    final current = _cellFormat(_selectedRow, colId)[flag] == true;
    _updateSelectedFormatting({flag: !current});
  }

  void _clearSelectedFormatting() {
    final sheet = _activeSheet;
    final cols = _columns;
    if (sheet == null || _selectedCol >= cols.length) return;
    _pushUndoSnapshot();
    final colId = (cols[_selectedCol]['id'] ?? '').toString();
    final key = _cellKey(_selectedRow, colId);
    final nextFmt = Map<String, dynamic>.from(_formatting)..remove(key);
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'formatting': nextFmt};
    });
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 550), _saveActiveSheet);
  }

  Future<void> _saveActiveSheet() async {
    final sheet = _activeSheet;
    if (sheet == null) return;
    setState(() => _saving = true);
    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.put(
        '/admin/projects/${widget.projectId}/sheets/${sheet['id']}',
        data: {
          'sheet_name': sheet['sheet_name'],
          'columns': sheet['columns'],
          'rows': sheet['rows'],
          'formatting': sheet['formatting'] ?? const {},
        },
      );
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(DioClient.parseError(err).message),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addRows(int count) {
    final sheet = _activeSheet;
    if (sheet == null) return;
    _pushUndoSnapshot();
    final cols = _columns;
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();
    final baseTs = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < count; i++) {
      final newRow = <String, dynamic>{'id': 'row_${baseTs}_$i'};
      for (final col in cols) {
        final cid = (col['id'] ?? '').toString();
        final type = (col['type'] ?? '').toString();
        newRow[cid] = (type == 'priority' || type == 'severity')
            ? 'Medium'
            : type == 'status'
                ? '—'
                : '';
      }
      rows.add(newRow);
    }
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'rows': rows};
    });
    _saveActiveSheet();
  }

  void _deleteSelectedRow() {
    final sheet = _activeSheet;
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();
    if (sheet == null || _selectedRow < 0 || _selectedRow >= rows.length) return;
    _pushUndoSnapshot();
    rows.removeAt(_selectedRow);
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'rows': rows};
      if (_selectedRow >= rows.length && rows.isNotEmpty) {
        _selectedRow = rows.length - 1;
      }
      _syncFormulaBar();
    });
    _saveActiveSheet();
  }

  Future<void> _addColumnDialog() async {
    final nameCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Add Column',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Column Header',
                    hintText: 'e.g. Browser / Build',
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () {
                        final label = nameCtrl.text.trim();
                        if (label.isEmpty) return;
                        final sheet = _activeSheet;
                        if (sheet == null) return;
                        _pushUndoSnapshot();
                        final cols = _columns
                            .map((c) => Map<String, dynamic>.from(c))
                            .toList();
                        cols.add({
                          'id': 'col_${DateTime.now().millisecondsSinceEpoch}',
                          'label': label,
                          'width': 160,
                          'type': 'text',
                        });
                        setState(() {
                          _sheets[_activeSheetIdx] = {...sheet, 'columns': cols};
                        });
                        Navigator.of(ctx).pop();
                        _saveActiveSheet();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _createSheetTabDialog() async {
    final nameCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'New Sheet Tab',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Sheet Name',
                    hintText: 'e.g. Regression Suite',
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        final name = nameCtrl.text.trim();
                        if (name.isEmpty) return;
                        Navigator.of(ctx).pop();
                        try {
                          final dio = ref.read(dioClientProvider).dio;
                          await dio.post(
                            '/admin/projects/${widget.projectId}/sheets',
                            data: {
                              'sheet_name': name,
                              'columns': standardTestCaseColumns,
                            },
                          );
                          await _fetchAll();
                          if (mounted && _sheets.isNotEmpty) {
                            setState(() {
                              _activeSheetIdx = _sheets.length - 1;
                              _syncFormulaBar();
                            });
                          }
                        } catch (err) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(DioClient.parseError(err).message),
                                backgroundColor: AppColors.danger,
                              ),
                            );
                          }
                        }
                      },
                      child: const Text('Create'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _applyStandardFormat() {
    final sheet = _activeSheet;
    if (sheet == null) return;
    _pushUndoSnapshot();
    setState(() {
      _sheets[_activeSheetIdx] = {
        ...sheet,
        'columns': standardTestCaseColumns,
      };
      _selectedCol = 0;
      _syncFormulaBar();
    });
    _saveActiveSheet();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Applied 21-column TEST CASES format and saved.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _raiseTicketForFailedRow(int rowIdx) async {
    final rows = _rows;
    if (rowIdx < 0 || rowIdx >= rows.length) return;
    final row = rows[rowIdx];
    final title = (row['test_scenario'] ??
            row['title'] ??
            row['test_case'] ??
            'Failed QA Test Case #${rowIdx + 1}')
        .toString()
        .trim();
    final severity = (row['severity'] ?? row['priority'] ?? 'High').toString();

    try {
      final dio = ref.read(dioClientProvider).dio;
      final res = await dio.post<Map<String, dynamic>>('/admin/tickets', data: {
        'title': title.isEmpty ? 'Failed Test Case #${rowIdx + 1}' : title,
        'description':
            'Expected: ${row['expected_result'] ?? '—'}\nActual: ${row['actual_result'] ?? '—'}\nSteps: ${row['test_steps'] ?? '—'}',
        'project_id': int.tryParse(widget.projectId),
        'severity': severity,
        'priority': severity,
        'type': 'Bug',
      });
      final ticketCode =
          (res.data?['ticket']?['ticket_code'] ?? 'TCK-NEW').toString();
      _updateCellValue(rowIdx, 'defect_id', ticketCode);
      await _fetchAll(silent: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Raised ticket $ticketCode for row ${rowIdx + 1}.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(DioClient.parseError(err).message),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  void _exportCsvDialog() {
    final cols = _columns;
    final rows = _rows;
    final buffer = StringBuffer();
    buffer.writeln(cols.map((c) => '"${(c['label'] ?? '').toString().replaceAll('"', '""')}"').join(','));
    for (final r in rows) {
      buffer.writeln(
        cols
            .map((c) => '"${(r[c['id']] ?? '').toString().replaceAll('"', '""')}"')
            .join(','),
      );
    }
    final csv = buffer.toString();
    Clipboard.setData(ClipboardData(text: csv));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Exported ${rows.length} rows as CSV to clipboard.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _openModuleIndexDialog() {
    final rows = _rows;
    final moduleMap = <String, ({int total, int pass, int fail, Set<String> subs})>{};
    for (final r in rows) {
      final mod = (r['module'] ?? r['col_module'] ?? '').toString().trim();
      if (mod.isEmpty) continue;
      final sub = (r['sub_module'] ?? '').toString().trim();
      final status = (r['status'] ?? '').toString().trim().toLowerCase();
      final prev = moduleMap[mod] ?? (total: 0, pass: 0, fail: 0, subs: <String>{});
      if (sub.isNotEmpty) prev.subs.add(sub);
      moduleMap[mod] = (
        total: prev.total + 1,
        pass: prev.pass + (status == 'pass' ? 1 : 0),
        fail: prev.fail + (status == 'fail' ? 1 : 0),
        subs: prev.subs,
      );
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.list_alt_outlined, color: AppColors.primary),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Module Index',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                    ),
                    StatusBadge(
                      label: '${moduleMap.length} Modules',
                      tone: BadgeTone.primary,
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Expanded(
                  child: moduleMap.isEmpty
                      ? const Center(
                          child: Text(
                            'No modules logged in the Module column yet.',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        )
                      : ListView.separated(
                          itemCount: moduleMap.length,
                          separatorBuilder: (_, _) => const Divider(height: 14),
                          itemBuilder: (_, i) {
                            final entry = moduleMap.entries.elementAt(i);
                            final subs = entry.value.subs.join(', ');
                            return Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        entry.key,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      if (subs.isNotEmpty)
                                        Text(
                                          'Screens: $subs',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                StatusBadge(
                                  label: '${entry.value.total} TCs',
                                  tone: BadgeTone.primary,
                                ),
                                const SizedBox(width: 6),
                                StatusBadge(
                                  label: '${entry.value.pass} Pass',
                                  tone: BadgeTone.success,
                                ),
                                if (entry.value.fail > 0) ...[
                                  const SizedBox(width: 6),
                                  StatusBadge(
                                    label: '${entry.value.fail} Fail',
                                    tone: BadgeTone.danger,
                                  ),
                                ],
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

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(authProvider);
    final role = session.role ?? 'Manager';
    final canEdit = _canEdit(role);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surface = isDark ? AppColors.darkSurface : AppColors.surface;
    final canvas = isDark ? AppColors.darkCanvas : AppColors.canvas;
    final border = isDark ? AppColors.darkBorder : AppColors.border;
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;

    final projectsBase = RoleRoutes.getRolePath('/projects', role);
    final projName = (_project['name'] ?? 'TESTING').toString();
    final projCode = (_project['project_code'] ?? 'PRJ').toString();
    final cols = _columns;
    final rows = _rows;

    // Pass rate & issues calculation
    var passed = 0;
    var failed = 0;
    var totalExecuted = 0;
    int? firstFailedWithoutTicket;
    final statusCol = cols.where((c) => c['type'] == 'status').firstOrNull;
    final statusColId = (statusCol?['id'] ?? 'status').toString();
    for (var i = 0; i < rows.length; i++) {
      final v = (rows[i][statusColId] ?? '').toString().toLowerCase();
      if (v == 'pass') {
        passed++;
        totalExecuted++;
      } else if (v == 'fail') {
        failed++;
        totalExecuted++;
        final defId = (rows[i]['defect_id'] ?? '').toString().trim();
        if (defId.isEmpty && firstFailedWithoutTicket == null) {
          firstFailedWithoutTicket = i;
        }
      } else if (v == 'blocked' || v == 'in progress') {
        totalExecuted++;
      }
    }
    final passPct = totalExecuted > 0 ? ((passed * 100) / totalExecuted).round() : 0;
    final issuesCount = _projectTickets.isNotEmpty ? _projectTickets.length : failed;

    final activeColId = _selectedCol < cols.length
        ? (cols[_selectedCol]['id'] ?? '').toString()
        : '';
    final activeFmt =
        activeColId.isNotEmpty ? _cellFormat(_selectedRow, activeColId) : const {};
    final activeFontSize = (activeFmt['fontSize'] as num?)?.toInt() ?? 12;

    return Scaffold(
      backgroundColor: canvas,
      body: SafeArea(
        child: Column(
          children: [
            // Top Google-Sheets-style Header Bar
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: surface,
                border: Border(bottom: BorderSide(color: border)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => context.go(projectsBase),
                      icon: const Icon(Icons.arrow_back, size: 15),
                      label: const Text('Projects'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryInk,
                        side: BorderSide(color: border),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () =>
                          context.go('$projectsBase/${widget.projectId}/details'),
                      icon: const Icon(Icons.folder_outlined, size: 15),
                      label: const Text('Workspace'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryInk,
                        side: BorderSide(color: border),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: const Color(0xFFDCFCE7),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(
                        Icons.grid_on,
                        color: Color(0xFF16A34A),
                        size: 19,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              projName,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                            const SizedBox(width: 8),
                            StatusBadge(label: projCode, tone: BadgeTone.primary),
                            const SizedBox(width: 8),
                            Icon(
                              _saving ? Icons.sync : Icons.cloud_done_outlined,
                              size: 14,
                              color: _saving ? AppColors.primary : AppColors.success,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _saving ? 'Saving...' : 'Saved to Drive',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: _saving ? AppColors.primary : AppColors.success,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            _MenuLabel(
                              'File',
                              items: const [('export', 'Export CSV'), ('refresh', 'Reload Sheet')],
                              onSelect: (v) {
                                if (v == 'export') _exportCsvDialog();
                                if (v == 'refresh') _fetchAll();
                              },
                            ),
                            _MenuLabel(
                              'Edit',
                              items: const [('undo', 'Undo'), ('redo', 'Redo'), ('find', 'Find in Sheet')],
                              onSelect: (v) {
                                if (v == 'undo') _undo();
                                if (v == 'redo') _redo();
                                if (v == 'find') setState(() => _showFindBar = !_showFindBar);
                              },
                            ),
                            _MenuLabel(
                              'View',
                              items: const [('full', 'Toggle Full Screen'), ('mod', 'Module Index')],
                              onSelect: (v) {
                                if (v == 'full') setState(() => _fullScreen = !_fullScreen);
                                if (v == 'mod') _openModuleIndexDialog();
                              },
                            ),
                            if (canEdit)
                              _MenuLabel(
                                'Insert',
                                items: const [
                                  ('r1', 'Insert 1 Row'),
                                  ('r10', 'Insert 10 Rows'),
                                  ('col', 'Insert Column'),
                                  ('tab', 'New Sheet Tab'),
                                ],
                                onSelect: (v) {
                                  if (v == 'r1') _addRows(1);
                                  if (v == 'r10') _addRows(10);
                                  if (v == 'col') _addColumnDialog();
                                  if (v == 'tab') _createSheetTabDialog();
                                },
                              ),
                            if (canEdit)
                              _MenuLabel(
                                'Format',
                                items: const [
                                  ('bold', 'Bold'),
                                  ('italic', 'Italic'),
                                  ('clear', 'Clear Formatting'),
                                  ('std', 'Apply 21-Col Test Format'),
                                ],
                                onSelect: (v) {
                                  if (v == 'bold') _toggleFormatFlag('bold');
                                  if (v == 'italic') _toggleFormatFlag('italic');
                                  if (v == 'clear') _clearSelectedFormatting();
                                  if (v == 'std') _applyStandardFormat();
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(width: 18),
                    const StatusBadge(label: '• Live Sync', tone: BadgeTone.success),
                    const SizedBox(width: 8),
                    StatusBadge(label: '• Pass: $passPct%', tone: BadgeTone.success),
                    const SizedBox(width: 8),
                    StatusBadge(label: '• Issues: $issuesCount', tone: BadgeTone.danger),
                    const SizedBox(width: 8),
                    if (firstFailedWithoutTicket != null)
                      ElevatedButton.icon(
                        onPressed: () =>
                            _raiseTicketForFailedRow(firstFailedWithoutTicket!),
                        icon: const Icon(Icons.bug_report_outlined, size: 15),
                        label: const Text('Raise Ticket'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.danger,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                      )
                    else
                      const StatusBadge(
                        label: 'All Tickets Raised ✓',
                        tone: BadgeTone.success,
                      ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _fullScreen = !_fullScreen),
                      icon: Icon(
                        _fullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
                        size: 16,
                      ),
                      label: Text(_fullScreen ? 'Exit Full' : 'Full Screen'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: primaryInk,
                        side: BorderSide(color: border),
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      onPressed: _exportCsvDialog,
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: const Text('Export'),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Formatting & Spreadsheet Toolbar Strip
            if (!_fullScreen)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: surface,
                  border: Border(bottom: BorderSide(color: border)),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      if (canEdit) ...[
                        _ToolIconBtn(
                          tooltip: 'Undo',
                          icon: Icons.undo,
                          onTap: _undoStack.isEmpty ? null : _undo,
                        ),
                        _ToolIconBtn(
                          tooltip: 'Redo',
                          icon: Icons.redo,
                          onTap: _redoStack.isEmpty ? null : _redo,
                        ),
                        _ToolDivider(border),
                        PopupMenuButton<double>(
                          tooltip: 'Zoom',
                          initialValue: _zoom,
                          onSelected: (z) => setState(() => _zoom = z),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 0.9, child: Text('90%')),
                            PopupMenuItem(value: 1.0, child: Text('100%')),
                            PopupMenuItem(value: 1.15, child: Text('115%')),
                          ],
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: border),
                            ),
                            child: Text(
                              '${(_zoom * 100).round()}%',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _ToolIconBtn(
                          tooltip: 'Decrease font size',
                          icon: Icons.remove,
                          onTap: () => _updateSelectedFormatting({
                            'fontSize': (activeFontSize - 1).clamp(10, 22),
                          }),
                        ),
                        Text(
                          '$activeFontSize',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Increase font size',
                          icon: Icons.add,
                          onTap: () => _updateSelectedFormatting({
                            'fontSize': (activeFontSize + 1).clamp(10, 22),
                          }),
                        ),
                        _ToolDivider(border),
                        _ToolIconBtn(
                          tooltip: 'Bold',
                          icon: Icons.format_bold,
                          active: activeFmt['bold'] == true,
                          onTap: () => _toggleFormatFlag('bold'),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Italic',
                          icon: Icons.format_italic,
                          active: activeFmt['italic'] == true,
                          onTap: () => _toggleFormatFlag('italic'),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Underline',
                          icon: Icons.format_underlined,
                          active: activeFmt['underline'] == true,
                          onTap: () => _toggleFormatFlag('underline'),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Strikethrough',
                          icon: Icons.format_strikethrough,
                          active: activeFmt['strikethrough'] == true,
                          onTap: () => _toggleFormatFlag('strikethrough'),
                        ),
                        PopupMenuButton<int>(
                          tooltip: 'Text Color',
                          onSelected: (c) => _updateSelectedFormatting({'color': c}),
                          itemBuilder: (_) => [
                            PopupMenuItem<int>(
                              enabled: false,
                              child: Wrap(
                                spacing: 8,
                                children: _textPalette
                                    .map(
                                      (col) => InkWell(
                                        onTap: () {
                                          Navigator.of(context).pop();
                                          _updateSelectedFormatting({'color': col.toARGB32()});
                                        },
                                        child: CircleAvatar(radius: 11, backgroundColor: col),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ],
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.format_color_text, size: 17),
                          ),
                        ),
                        PopupMenuButton<int>(
                          tooltip: 'Fill Color',
                          onSelected: (c) => _updateSelectedFormatting({'bgColor': c}),
                          itemBuilder: (_) => [
                            PopupMenuItem<int>(
                              enabled: false,
                              child: Wrap(
                                spacing: 8,
                                children: _fillPalette
                                    .map(
                                      (col) => InkWell(
                                        onTap: () {
                                          Navigator.of(context).pop();
                                          _updateSelectedFormatting({
                                            'bgColor': col == Colors.transparent
                                                ? null
                                                : col.toARGB32(),
                                          });
                                        },
                                        child: Container(
                                          width: 22,
                                          height: 22,
                                          decoration: BoxDecoration(
                                            color: col == Colors.transparent
                                                ? Colors.white
                                                : col,
                                            shape: BoxShape.circle,
                                            border: Border.all(color: border),
                                          ),
                                        ),
                                      ),
                                    )
                                    .toList(),
                              ),
                            ),
                          ],
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.format_color_fill, size: 17),
                          ),
                        ),
                        _ToolDivider(border),
                        _ToolIconBtn(
                          tooltip: 'Align Left',
                          icon: Icons.format_align_left,
                          active: (activeFmt['align'] ?? 'left') == 'left',
                          onTap: () => _updateSelectedFormatting({'align': 'left'}),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Align Center',
                          icon: Icons.format_align_center,
                          active: activeFmt['align'] == 'center',
                          onTap: () => _updateSelectedFormatting({'align': 'center'}),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Align Right',
                          icon: Icons.format_align_right,
                          active: activeFmt['align'] == 'right',
                          onTap: () => _updateSelectedFormatting({'align': 'right'}),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Clear Formatting',
                          icon: Icons.format_clear,
                          onTap: _clearSelectedFormatting,
                        ),
                        _ToolDivider(border),
                        OutlinedButton.icon(
                          onPressed: () => _addRows(_addRowCount),
                          icon: const Icon(Icons.add, size: 15),
                          label: Text('Row $_addRowCount'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            side: BorderSide(color: border),
                          ),
                        ),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: _addColumnDialog,
                          icon: const Icon(Icons.view_column_outlined, size: 15),
                          label: const Text('Column'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            side: BorderSide(color: border),
                          ),
                        ),
                        _ToolIconBtn(
                          tooltip: 'Delete Selected Row',
                          icon: Icons.delete_outline,
                          onTap: _deleteSelectedRow,
                        ),
                      ] else
                        const StatusBadge(label: 'Read Only', tone: BadgeTone.neutral),
                      _ToolDivider(border),
                      OutlinedButton.icon(
                        onPressed: () => setState(() => _showFindBar = !_showFindBar),
                        icon: const Icon(Icons.search, size: 15),
                        label: const Text('Find'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          side: BorderSide(color: border),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _openModuleIndexDialog,
                        icon: const Icon(Icons.list_alt_outlined, size: 15),
                        label: const Text('Module Index'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          side: BorderSide(color: border),
                        ),
                      ),
                      if (canEdit) ...[
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _applyStandardFormat,
                          icon: const Icon(Icons.table_chart_outlined, size: 15),
                          label: const Text('21-Col Format'),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            side: BorderSide(color: border),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

            // Optional Find Bar
            if (_showFindBar)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: surface,
                  border: Border(bottom: BorderSide(color: border)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.search, size: 17, color: AppColors.textSecondary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _findCtrl,
                        onChanged: (v) => setState(() => _findQuery = v.trim().toLowerCase()),
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          hintText: 'Find text across cells...',
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 17),
                      onPressed: () => setState(() {
                        _showFindBar = false;
                        _findQuery = '';
                        _findCtrl.clear();
                      }),
                    ),
                  ],
                ),
              ),

            // Formula Bar
            Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: surface,
                border: Border(bottom: BorderSide(color: border)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: canvas,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: border),
                    ),
                    child: Text(
                      _selectedCellRef,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: primaryInk,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'fx',
                    style: TextStyle(
                      fontStyle: FontStyle.italic,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _formulaCtrl,
                      enabled: canEdit &&
                          _selectedRow < rows.length &&
                          _selectedCol < cols.length,
                      style: TextStyle(fontSize: 13, color: primaryInk),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        isDense: true,
                        hintText: 'Type value or formula for selected cell...',
                        contentPadding: EdgeInsets.symmetric(vertical: 6),
                      ),
                      onChanged: (val) {
                        if (_selectedRow < rows.length && _selectedCol < cols.length) {
                          final colId = (cols[_selectedCol]['id'] ?? '').toString();
                          _updateCellValue(_selectedRow, colId, val, recordUndo: false);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),

            // Main Spreadsheet Grid
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, style: const TextStyle(color: AppColors.danger)),
                              const SizedBox(height: 10),
                              ElevatedButton(
                                onPressed: () => _fetchAll(),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : Scrollbar(
                          controller: _vScroll,
                          child: SingleChildScrollView(
                            controller: _vScroll,
                            child: SingleChildScrollView(
                              controller: _hScroll,
                              scrollDirection: Axis.horizontal,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Column Letters (A, B, C...)
                                  Row(
                                    children: [
                                      _GridCellBox(
                                        width: 48 * _zoom,
                                        height: 26,
                                        bg: canvas,
                                        borderColor: border,
                                        child: const SizedBox.shrink(),
                                      ),
                                      for (var c = 0; c < cols.length; c++)
                                        _GridCellBox(
                                          width: (((cols[c]['width'] as num?)?.toDouble() ?? 160)
                                                  .clamp(100, 320)) *
                                              _zoom,
                                          height: 26,
                                          bg: canvas,
                                          borderColor: border,
                                          child: Center(
                                            child: Text(
                                              _colLetter(c),
                                              style: const TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  // Column Headers
                                  Row(
                                    children: [
                                      _GridCellBox(
                                        width: 48 * _zoom,
                                        height: 36,
                                        bg: canvas,
                                        borderColor: border,
                                        child: const Center(
                                          child: Text(
                                            '#',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                      for (var c = 0; c < cols.length; c++)
                                        _GridCellBox(
                                          width: (((cols[c]['width'] as num?)?.toDouble() ?? 160)
                                                  .clamp(100, 320)) *
                                              _zoom,
                                          height: 36,
                                          bg: canvas,
                                          borderColor: border,
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: Text(
                                              (cols[c]['label'] ?? '').toString().toUpperCase(),
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: primaryInk,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  // Data Rows
                                  for (var r = 0; r < rows.length; r++)
                                    _buildSheetRow(
                                      r,
                                      rows[r],
                                      cols,
                                      statusColId,
                                      canEdit,
                                      surface,
                                      canvas,
                                      border,
                                      primaryInk,
                                      isDark,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
            ),

            // Bottom Sheet Tabs Bar
            Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: surface,
                border: Border(top: BorderSide(color: border)),
              ),
              child: Row(
                children: [
                  if (canEdit)
                    IconButton(
                      tooltip: 'Add Sheet Tab',
                      onPressed: _createSheetTabDialog,
                      icon: const Icon(Icons.add, size: 19),
                    ),
                  Expanded(
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _sheets.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (_, i) {
                        final active = i == _activeSheetIdx;
                        return Center(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () {
                              setState(() {
                                _activeSheetIdx = i;
                                _selectedRow = 0;
                                _selectedCol = 0;
                                _editingRow = null;
                                _editingCol = null;
                                _syncFormulaBar();
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 7,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? (isDark
                                        ? AppColors.primary.withValues(alpha: 0.22)
                                        : AppColors.primarySoft)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(8),
                                border: active
                                    ? Border.all(color: AppColors.primary)
                                    : Border.all(color: Colors.transparent),
                              ),
                              child: Text(
                                (_sheets[i]['sheet_name'] ?? 'Sheet ${i + 1}').toString(),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                  color: active ? AppColors.primary : AppColors.textSecondary,
                                ),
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
          ],
        ),
      ),
    );
  }

  Widget _buildSheetRow(
    int rowIdx,
    Map<String, dynamic> row,
    List<Map<String, dynamic>> cols,
    String statusColId,
    bool canEdit,
    Color surface,
    Color canvas,
    Color border,
    Color primaryInk,
    bool isDark,
  ) {
    final rowStatus =
        statusColId.isNotEmpty ? (row[statusColId] ?? '').toString().toLowerCase() : '';
    final rowBg = switch (rowStatus) {
      'pass' => isDark ? const Color(0xFF052E16) : const Color(0xFFF0FDF4),
      'fail' => isDark ? const Color(0xFF450A0A) : const Color(0xFFFEF2F2),
      _ => surface,
    };

    return Row(
      children: [
        _GridCellBox(
          width: 48 * _zoom,
          height: 38 * _zoom,
          bg: _selectedRow == rowIdx ? AppColors.primary : canvas,
          borderColor: border,
          child: Center(
            child: Text(
              '${rowIdx + 1}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: _selectedRow == rowIdx ? Colors.white : AppColors.textSecondary,
              ),
            ),
          ),
        ),
        for (var c = 0; c < cols.length; c++) ...[
          _buildDataCell(
            rowIdx: rowIdx,
            colIdx: c,
            col: cols[c],
            value: (row[cols[c]['id']] ?? '').toString(),
            canEdit: canEdit,
            rowBg: rowBg,
            border: border,
            primaryInk: primaryInk,
          ),
        ],
      ],
    );
  }

  Widget _buildDataCell({
    required int rowIdx,
    required int colIdx,
    required Map<String, dynamic> col,
    required String value,
    required bool canEdit,
    required Color rowBg,
    required Color border,
    required Color primaryInk,
  }) {
    final colId = (col['id'] ?? '').toString();
    final type = (col['type'] ?? 'text').toString();
    final width =
        (((col['width'] as num?)?.toDouble() ?? 160).clamp(100, 320)) * _zoom;
    final height = 38 * _zoom;
    final isSelected = _selectedRow == rowIdx && _selectedCol == colIdx;
    final isEditing = _editingRow == rowIdx && _editingCol == colIdx;
    final fmt = _cellFormat(rowIdx, colId);

    final matchHighlight = _findQuery.isNotEmpty &&
        value.toLowerCase().contains(_findQuery);
    final customBg = fmt['bgColor'] is int ? Color(fmt['bgColor'] as int) : null;
    final cellBg = matchHighlight
        ? const Color(0xFFFEF08A)
        : (customBg ?? rowBg);

    final textColor = fmt['color'] is int
        ? Color(fmt['color'] as int)
        : (value.toLowerCase() == 'fail'
            ? AppColors.danger
            : value.toLowerCase() == 'pass'
                ? AppColors.success
                : primaryInk);

    final decoration = TextDecoration.combine([
      if (fmt['underline'] == true) TextDecoration.underline,
      if (fmt['strikethrough'] == true) TextDecoration.lineThrough,
    ]);

    final align = switch (fmt['align']) {
      'center' => Alignment.center,
      'right' => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };

    if (canEdit &&
        (type == 'priority' ||
            type == 'severity' ||
            type == 'test_type' ||
            type == 'status')) {
      final options = switch (type) {
        'priority' => _priorities,
        'severity' => _severities,
        'test_type' => _testTypes,
        _ => _statuses,
      };
      return PopupMenuButton<String>(
        initialValue: options.contains(value) ? value : options.first,
        onSelected: (v) {
          _selectCell(rowIdx, colIdx);
          _updateCellValue(rowIdx, colId, v);
          _formulaCtrl.text = v;
        },
        itemBuilder: (_) => options
            .map(
              (o) => PopupMenuItem<String>(
                value: o,
                height: 34,
                child: Text(o, style: const TextStyle(fontSize: 12.5)),
              ),
            )
            .toList(),
        child: _GridCellBox(
          width: width,
          height: height,
          bg: cellBg,
          borderColor: isSelected ? AppColors.primary : border,
          borderWidth: isSelected ? 1.8 : 1,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  value.isEmpty ? (type == 'priority' ? 'Medium' : '—') : value,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: ((fmt['fontSize'] as num?)?.toDouble() ?? 12.5) * _zoom,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  ),
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 16, color: AppColors.textSecondary),
            ],
          ),
        ),
      );
    }

    if (isEditing && canEdit) {
      return _GridCellBox(
        width: width,
        height: height,
        bg: cellBg,
        borderColor: AppColors.primary,
        borderWidth: 1.8,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Center(
          child: TextField(
            controller: _inlineCtrl,
            autofocus: true,
            style: TextStyle(
              fontSize: ((fmt['fontSize'] as num?)?.toDouble() ?? 12.5) * _zoom,
              fontWeight: fmt['bold'] == true ? FontWeight.w700 : FontWeight.w400,
              fontStyle: fmt['italic'] == true ? FontStyle.italic : FontStyle.normal,
              decoration: decoration,
              color: textColor,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: (v) {
              _formulaCtrl.text = v;
              _updateCellValue(rowIdx, colId, v, recordUndo: false);
            },
            onSubmitted: (_) => setState(() {
              _editingRow = null;
              _editingCol = null;
            }),
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: () => _selectCell(rowIdx, colIdx),
      onDoubleTap: canEdit ? () => _selectCell(rowIdx, colIdx, startEditing: true) : null,
      child: _GridCellBox(
        width: width,
        height: height,
        bg: cellBg,
        borderColor: isSelected ? AppColors.primary : border,
        borderWidth: isSelected ? 1.8 : 1,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Align(
          alignment: align,
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: ((fmt['fontSize'] as num?)?.toDouble() ?? 12.5) * _zoom,
              fontWeight: fmt['bold'] == true ? FontWeight.w700 : FontWeight.w400,
              fontStyle: fmt['italic'] == true ? FontStyle.italic : FontStyle.normal,
              decoration: decoration,
              color: textColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _MenuLabel extends StatelessWidget {
  const _MenuLabel(
    this.label, {
    required this.items,
    required this.onSelect,
  });

  final String label;
  final List<(String, String)> items;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: onSelect,
      offset: const Offset(0, 26),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      itemBuilder: (_) => items
          .map(
            (e) => PopupMenuItem<String>(
              value: e.$1,
              height: 36,
              child: Text(e.$2, style: const TextStyle(fontSize: 12.5)),
            ),
          )
          .toList(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _ToolIconBtn extends StatelessWidget {
  const _ToolIconBtn({
    required this.tooltip,
    required this.icon,
    this.active = false,
    this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.primarySoft : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(
            icon,
            size: 17,
            color: onTap == null
                ? AppColors.textPlaceholder
                : (active ? AppColors.primary : AppColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

class _ToolDivider extends StatelessWidget {
  const _ToolDivider(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 20,
      margin: const EdgeInsets.symmetric(horizontal: 8),
      color: color,
    );
  }
}

class _GridCellBox extends StatelessWidget {
  const _GridCellBox({
    required this.width,
    required this.height,
    required this.bg,
    required this.borderColor,
    required this.child,
    this.borderWidth = 1,
    this.padding = EdgeInsets.zero,
  });

  final double width;
  final double height;
  final Color bg;
  final Color borderColor;
  final double borderWidth;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: child,
    );
  }
}
