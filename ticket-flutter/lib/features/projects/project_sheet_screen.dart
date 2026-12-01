import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_config.dart';
import '../../core/network/dio_client.dart';
import '../../core/network/socket_service.dart';
import '../../core/routing/role_routes.dart';
import '../../core/storage/auth_storage.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/status_badge.dart';
import 'sheet_clipboard_helper.dart';

typedef _SheetSelection = ({
  int row,
  int col,
  int? fullRow,
  int? fullCol,
  bool fullSheet,
});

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
  static const _statuses = [
    '—',
    'Pass',
    'Fail',
    'Recommendation',
    'Blocked',
    'In Progress',
  ];

  static const _textPalette = [
    Color(0xFF0F172A),
    Color(0xFFFFFFFF),
    Color(0xFF475569),
    Color(0xFF64748B),
    Color(0xFF1E3A8A),
    Color(0xFF2563EB),
    Color(0xFF0284C7),
    Color(0xFF0D9488),
    Color(0xFF16A34A),
    Color(0xFFD97706),
    Color(0xFFEA580C),
    Color(0xFFDC2626),
    Color(0xFFBE123C),
    Color(0xFF7C3AED),
    Color(0xFF4F46E5),
  ];

  static const _fillPalette = [
    Colors.transparent,
    Color(0xFF1D65A6),
    Color(0xFF1E3A8A),
    Color(0xFF2563EB),
    Color(0xFF0F766E),
    Color(0xFF15803D),
    Color(0xFFD97706),
    Color(0xFFDC2626),
    Color(0xFF7C3AED),
    Color(0xFF334155),
    Color(0xFFF1F5F9),
    Color(0xFFE2E8F0),
    Color(0xFFEFF6FF),
    Color(0xFFDBEAFE),
    Color(0xFFECFEFF),
    Color(0xFFCCFBF1),
    Color(0xFFDCFCE7),
    Color(0xFFECFCCB),
    Color(0xFFFEF3C7),
    Color(0xFFFFEDD5),
    Color(0xFFFEE2E2),
    Color(0xFFFCE7F3),
    Color(0xFFF3E8FF),
  ];

  static const _headerBlueDefault = Color(0xFF1D65A6);
  static const _headerPalette = [
    Color(0xFF1D65A6),
    Color(0xFF1E3A8A),
    Color(0xFF2563EB),
    Color(0xFF0F766E),
    Color(0xFF15803D),
    Color(0xFFD97706),
    Color(0xFFDC2626),
    Color(0xFF7C3AED),
    Color(0xFF334155),
    Color(0xFFF8FAFC),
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
        {'id': 'status', 'label': 'Status', 'width': 135, 'type': 'status'},
        {'id': 'test_evidence', 'label': 'Test Evidence', 'width': 195, 'type': 'image'},
        {'id': 'defect_id', 'label': 'Defect ID', 'width': 120, 'type': 'text'},
        {'id': 'severity', 'label': 'Severity', 'width': 120, 'type': 'severity'},
        {'id': 'comments', 'label': 'Comments', 'width': 190, 'type': 'text'},
        {'id': 'tested_by', 'label': 'Tested By', 'width': 140, 'type': 'text'},
        {'id': 'tested_date', 'label': 'Tested Date', 'width': 130, 'type': 'text'},
        {'id': 'revision_check', 'label': '1 st Revision check', 'width': 150, 'type': 'status'},
        {'id': 'rev_test_evidence', 'label': 'Test Evidence', 'width': 195, 'type': 'image'},
        {'id': 'rev_comments', 'label': 'Comments', 'width': 190, 'type': 'text'},
        {'id': 'rev_tested_by', 'label': 'Tested By', 'width': 140, 'type': 'text'},
        {'id': 'rev_tested_date', 'label': 'Tested Date', 'width': 130, 'type': 'text'},
      ];

  bool _loading = true;
  bool _saving = false;
  String? _error;
  bool _fullScreen = false;
  double _zoom = 1.0;
  bool _showFindBar = false;
  String _findQuery = '';

  Map<String, dynamic> _project = const {};
  List<Map<String, dynamic>> _sheets = [];
  List<Map<String, dynamic>> _projectTickets = [];
  int _activeSheetIdx = 0;

  int _selectedRow = 0;
  int _selectedCol = 0;
  int? _fullSelectedRow;
  int? _fullSelectedCol;
  bool _fullSheetSelected = false;
  int? _editingRow;
  int? _editingCol;
  final ValueNotifier<_SheetSelection> _selectionNotifier = ValueNotifier((
    row: 0,
    col: 0,
    fullRow: null,
    fullCol: null,
    fullSheet: false,
  ));

  final List<Map<String, dynamic>> _undoStack = [];
  final List<Map<String, dynamic>> _redoStack = [];

  final _formulaCtrl = TextEditingController();
  final _inlineCtrl = TextEditingController();
  final _findCtrl = TextEditingController();
  final _rowsToAddCtrl = TextEditingController(text: '100');
  final _gridFocus = FocusNode();

  // Synchronized scroll controllers for frozen header + frozen row numbers
  final _hHeaderScroll = ScrollController();
  final _hBodyScroll = ScrollController();
  final _vRowNumScroll = ScrollController();
  final _vBodyScroll = ScrollController();
  bool _syncingH = false;
  bool _syncingV = false;

  Timer? _saveDebounce;
  StreamSubscription<SocketEvent>? _socketSub;
  VoidCallback? _removeWebPasteListener;
  ValueChanged<String>? _activeDialogImagePasteCallback;
  DateTime? _lastWebImagePasteAt;
  final Map<int, double> _autoHeightCache = {};

  @override
  void initState() {
    super.initState();
    _hBodyScroll.addListener(() {
      if (_syncingH) return;
      _syncingH = true;
      if (_hHeaderScroll.hasClients) {
        _hHeaderScroll.jumpTo(_hBodyScroll.offset);
      }
      _syncingH = false;
    });
    _hHeaderScroll.addListener(() {
      if (_syncingH) return;
      _syncingH = true;
      if (_hBodyScroll.hasClients) {
        _hBodyScroll.jumpTo(_hHeaderScroll.offset);
      }
      _syncingH = false;
    });
    _vBodyScroll.addListener(() {
      if (_syncingV) return;
      _syncingV = true;
      if (_vRowNumScroll.hasClients) {
        _vRowNumScroll.jumpTo(_vBodyScroll.offset);
      }
      _syncingV = false;
    });
    _vRowNumScroll.addListener(() {
      if (_syncingV) return;
      _syncingV = true;
      if (_vBodyScroll.hasClients) {
        _vBodyScroll.jumpTo(_vRowNumScroll.offset);
      }
      _syncingV = false;
    });

    _fetchAll();
    final socket = ref.read(socketServiceProvider);
    socket.connect(userId: ref.read(authProvider).userId);
    _socketSub = socket.events.listen((event) {
      if (const {'data_synced', 'sheet_cell_updated', 'ticket_updated'}
          .contains(event.name)) {
        _fetchAll(silent: true);
      }
    });
    _removeWebPasteListener = registerWebImagePasteListener(_handleWebImagePaste);
  }

  @override
  void dispose() {
    _removeWebPasteListener?.call();
    _saveDebounce?.cancel();
    _socketSub?.cancel();
    _formulaCtrl.dispose();
    _inlineCtrl.dispose();
    _findCtrl.dispose();
    _rowsToAddCtrl.dispose();
    _selectionNotifier.dispose();
    _gridFocus.dispose();
    _hHeaderScroll.dispose();
    _hBodyScroll.dispose();
    _vRowNumScroll.dispose();
    _vBodyScroll.dispose();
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

  String _rowHeightKey(int rowIdx, List<Map<String, dynamic>> rows) {
    if (rowIdx >= 0 && rowIdx < rows.length) {
      return (rows[rowIdx]['id'] ?? 'r$rowIdx').toString();
    }
    return 'r$rowIdx';
  }

  void _invalidateRowHeightCache([int? rowIdx]) {
    if (rowIdx == null) {
      _autoHeightCache.clear();
    } else {
      _autoHeightCache.remove(rowIdx);
    }
  }

  double _rawColWidth(Map<String, dynamic> col) {
    final isImg = _isImageColumn(col);
    return ((col['width'] as num?)?.toDouble() ?? (isImg ? 195.0 : 160.0))
        .clamp(68.0, 720.0);
  }

  double _colWidth(Map<String, dynamic> col) => _rawColWidth(col) * _zoom;

  Map<String, dynamic> get _customRowHeights {
    final raw = _formatting['__rowHeights'];
    if (raw is Map) return raw.cast<String, dynamic>();
    return const {};
  }

  static const double _commonRowHeight = 40.0;

  double _measureWrappedRowHeight(
    int rowIdx,
    List<Map<String, dynamic>> cols,
    List<Map<String, dynamic>> rows,
  ) {
    if (rowIdx < 0 || rowIdx >= rows.length) return _commonRowHeight;
    final row = rows[rowIdx];
    var maxNeeded = _commonRowHeight;
    for (var c = 0; c < cols.length; c++) {
      final col = cols[c];
      final type = (col['type'] ?? 'text').toString();
      if (type == 'priority' ||
          type == 'severity' ||
          type == 'test_type' ||
          type == 'status') {
        continue;
      }
      final colId = (col['id'] ?? '').toString();
      final val = (row[colId] ?? '').toString();
      if (val.trim().isEmpty) continue;
      if (_isImageColumn(col) && _isImageValue(val)) continue;

      final fmt = _cellFormat(rowIdx, colId);
      final fontSize = (fmt['fontSize'] as num?)?.toDouble() ?? 12.0;
      final fontWeight =
          fmt['bold'] == true ? FontWeight.w700 : FontWeight.w400;
      final fontStyle =
          fmt['italic'] == true ? FontStyle.italic : FontStyle.normal;
      final fontFamily = fmt['fontFamily']?.toString();
      final rawW = _rawColWidth(col);
      final availW = math.max(40.0, rawW - (_isImageColumn(col) ? 62.0 : 20.0));

      final tp = TextPainter(
        text: TextSpan(
          text: val,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            fontWeight: fontWeight,
            fontStyle: fontStyle,
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: availW);

      final needed = (tp.height + 14.0).clamp(_commonRowHeight, 480.0);
      if (needed > maxNeeded) maxNeeded = needed;
    }
    return maxNeeded;
  }

  double _baseRowHeight(
    int rowIdx,
    List<Map<String, dynamic>> cols,
    List<Map<String, dynamic>> rows,
  ) {
    if (rowIdx < 0 || rowIdx >= rows.length) return _commonRowHeight;
    final rKey = _rowHeightKey(rowIdx, rows);
    final custom = _customRowHeights[rKey];
    if (custom is num) {
      return custom.toDouble().clamp(28.0, 600.0);
    }

    // Keep common compact row height unless actively editing or cell Wrap Text is explicitly on
    final isEditingThisRow = _editingRow == rowIdx;
    final cached = _autoHeightCache[rowIdx];
    if (cached != null && !isEditingThisRow) return cached;

    final row = rows[rowIdx];
    var maxNeeded = _commonRowHeight;
    for (var c = 0; c < cols.length; c++) {
      final col = cols[c];
      final type = (col['type'] ?? 'text').toString();
      if (type == 'priority' ||
          type == 'severity' ||
          type == 'test_type' ||
          type == 'status') {
        continue;
      }
      final colId = (col['id'] ?? '').toString();
      final fmt = _cellFormat(rowIdx, colId);
      final isExplicitWrap = fmt['wrap'] == true;
      final isEditingCell = isEditingThisRow && _editingCol == c;
      if (!isExplicitWrap && !isEditingCell) continue;

      final val = isEditingCell ? _inlineCtrl.text : (row[colId] ?? '').toString();
      if (val.trim().isEmpty) continue;
      if (_isImageColumn(col) && _isImageValue(val)) continue;

      final fontSize = (fmt['fontSize'] as num?)?.toDouble() ?? 12.0;
      final fontWeight =
          fmt['bold'] == true ? FontWeight.w700 : FontWeight.w400;
      final fontStyle =
          fmt['italic'] == true ? FontStyle.italic : FontStyle.normal;
      final fontFamily = fmt['fontFamily']?.toString();
      final rawW = _rawColWidth(col);
      final availW = math.max(40.0, rawW - (_isImageColumn(col) ? 62.0 : 20.0));

      if (!val.contains('\n') && val.length * (fontSize * 0.56) < availW) {
        continue;
      }

      final tp = TextPainter(
        text: TextSpan(
          text: val,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            fontWeight: fontWeight,
            fontStyle: fontStyle,
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: availW);

      final needed = (tp.height + 14.0).clamp(_commonRowHeight, 480.0);
      if (needed > maxNeeded) maxNeeded = needed;
    }

    if (!isEditingThisRow) {
      _autoHeightCache[rowIdx] = maxNeeded;
    }
    return maxNeeded;
  }

  double _rowHeight(
    int rowIdx,
    List<Map<String, dynamic>> cols,
    List<Map<String, dynamic>> rows,
  ) =>
      _baseRowHeight(rowIdx, cols, rows) * _zoom;

  void _resizeColumn(int colIdx, double deltaPx, {bool save = false}) {
    final sheet = _activeSheet;
    final cols = _columns.map((c) => Map<String, dynamic>.from(c)).toList();
    if (sheet == null || colIdx < 0 || colIdx >= cols.length) return;
    final current = _rawColWidth(cols[colIdx]);
    final next = (current + deltaPx / _zoom).clamp(68.0, 720.0);
    cols[colIdx] = {...cols[colIdx], 'width': next.roundToDouble()};
    _invalidateRowHeightCache();
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'columns': cols};
    });
    if (save) _scheduleSave();
  }

  void _resizeRow(int rowIdx, double deltaPx, {bool save = false}) {
    final sheet = _activeSheet;
    final cols = _columns;
    final rows = _rows;
    if (sheet == null || rowIdx < 0 || rowIdx >= rows.length) return;
    final current = _baseRowHeight(rowIdx, cols, rows);
    final next = (current + deltaPx / _zoom).clamp(28.0, 600.0);
    final nextFmt = Map<String, dynamic>.from(_formatting);
    final heights = Map<String, dynamic>.from(_customRowHeights);
    heights[_rowHeightKey(rowIdx, rows)] = next.roundToDouble();
    nextFmt['__rowHeights'] = heights;
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'formatting': nextFmt};
    });
    if (save) _scheduleSave();
  }

  void _clearCustomRowHeight(int rowIdx) {
    final sheet = _activeSheet;
    final cols = _columns;
    final rows = _rows;
    if (sheet == null || rowIdx < 0 || rowIdx >= rows.length) return;
    final rKey = _rowHeightKey(rowIdx, rows);
    final nextFmt = Map<String, dynamic>.from(_formatting);
    final heights = Map<String, dynamic>.from(_customRowHeights);

    final currentH = _baseRowHeight(rowIdx, cols, rows);
    final fitH = _measureWrappedRowHeight(rowIdx, cols, rows);
    // Toggle between auto-fitted wrapped height and compact common height
    if (heights.containsKey(rKey) && currentH >= fitH - 4 && fitH > _commonRowHeight + 4) {
      heights.remove(rKey);
    } else if (fitH > currentH + 4) {
      heights[rKey] = fitH.roundToDouble();
    } else {
      heights.remove(rKey);
    }

    if (heights.isEmpty) {
      nextFmt.remove('__rowHeights');
    } else {
      nextFmt['__rowHeights'] = heights;
    }
    _invalidateRowHeightCache(rowIdx);
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'formatting': nextFmt};
    });
    _scheduleSave();
  }

  void _autoFitColumn(int colIdx, {bool expandIfAlreadyFitting = false}) {
    final sheet = _activeSheet;
    final cols = _columns.map((c) => Map<String, dynamic>.from(c)).toList();
    final rows = _rows;
    if (sheet == null || colIdx < 0 || colIdx >= cols.length) return;
    _pushUndoSnapshot();

    final col = cols[colIdx];
    final colId = (col['id'] ?? '').toString();
    final currentW = _rawColWidth(col);
    final label = (col['label'] ?? '').toString().toUpperCase();
    final headerTp = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    var bestW = math.max(105.0, headerTp.width + 34.0);

    final scanLimit = math.min(rows.length, 300);
    for (var r = 0; r < scanLimit; r++) {
      final val = (rows[r][colId] ?? '').toString();
      if (val.trim().isEmpty) continue;
      if (_isImageColumn(col) && _isImageValue(val)) {
        bestW = math.max(bestW, 215.0);
        continue;
      }
      final lines = val.split('\n');
      for (final line in lines) {
        final lineTrim = line.trim();
        if (lineTrim.isEmpty) continue;
        final tp = TextPainter(
          text: TextSpan(
            text: lineTrim,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        bestW = math.max(bestW, math.min(640.0, tp.width + 36.0));
      }
    }

    var targetW = bestW.clamp(90.0, 640.0);
    if (expandIfAlreadyFitting && targetW <= currentW + 6.0) {
      targetW = (currentW + 56.0).clamp(90.0, 640.0);
    }

    cols[colIdx] = {...col, 'width': targetW.roundToDouble()};
    _invalidateRowHeightCache();
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'columns': cols};
    });
    _scheduleSave();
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
      final res = await dio.get<Map<String, dynamic>>(
        '/admin/projects/${widget.projectId}/sheets',
      );
      final data = res.data ?? const <String, dynamic>{};
      final proj = (data['project'] as Map?)?.cast<String, dynamic>() ?? const {};
      final sheetList = ((data['sheets'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();

      List<Map<String, dynamic>> ticketList = _projectTickets;
      try {
        final tRes = await dio.get<List<dynamic>>(
          '/admin/tickets',
          queryParameters: {'project_id': widget.projectId},
        );
        ticketList = (tRes.data ?? const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
      } catch (_) {}

      if (!mounted) return;
      final normalized = _normalizeSheetsWithMinRows(sheetList);
      _invalidateRowHeightCache();
      setState(() {
        _project = proj;
        _sheets = normalized.sheets;
        _projectTickets = ticketList;
        if (_activeSheetIdx >= _sheets.length) _activeSheetIdx = 0;
        _syncFormulaBar();
        _error = null;
      });
    } catch (err) {
      if (!mounted) return;
      setState(() => _error = DioClient.parseError(err).message);
    } finally {
      if (mounted && !silent) {
        setState(() => _loading = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _gridFocus.requestFocus();
        });
      }
    }
  }

  Map<String, dynamic> _buildEmptyRow(
    int index,
    List<Map<String, dynamic>> cols, {
    int? baseTs,
  }) {
    final ts = baseTs ?? DateTime.now().millisecondsSinceEpoch;
    final row = <String, dynamic>{'id': 'row_${ts}_$index'};
    for (final col in cols) {
      final cid = (col['id'] ?? '').toString();
      final type = (col['type'] ?? '').toString();
      row[cid] = (type == 'priority' || type == 'severity')
          ? 'Medium'
          : type == 'status'
              ? '—'
              : '';
    }
    return row;
  }

  ({List<Map<String, dynamic>> sheets, bool paddedActive})
      _normalizeSheetsWithMinRows(
    List<Map<String, dynamic>> rawSheets, {
    int minRows = 200,
  }) {
    final baseTs = DateTime.now().millisecondsSinceEpoch;
    var paddedActive = false;
    final out = <Map<String, dynamic>>[];

    for (var sIdx = 0; sIdx < rawSheets.length; sIdx++) {
      final sheet = Map<String, dynamic>.from(rawSheets[sIdx]);
      final rawCols = ((sheet['columns'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
      final cols = rawCols.isNotEmpty
          ? rawCols
          : standardTestCaseColumns
              .map((c) => Map<String, dynamic>.from(c))
              .toList();
      final rows = ((sheet['rows'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
          .toList();

      if (rows.length < minRows || rawCols.isEmpty) {
        if (sIdx == _activeSheetIdx || (sIdx == 0 && _activeSheetIdx >= rawSheets.length)) {
          paddedActive = true;
        }
        final needed = minRows - rows.length;
        for (var i = 0; i < needed; i++) {
          rows.add(_buildEmptyRow(rows.length, cols, baseTs: baseTs + sIdx * 1000));
        }
      }

      sheet['columns'] = cols;
      sheet['rows'] = rows;
      out.add(sheet);
    }
    return (sheets: out, paddedActive: paddedActive);
  }

  void _pushUndoSnapshot() {
    final sheet = _activeSheet;
    if (sheet == null) return;
    _undoStack.add({
      'rows': List<Map<String, dynamic>>.from(_rows),
      'columns': List<Map<String, dynamic>>.from(_columns),
      'formatting': Map<String, dynamic>.from(_formatting),
    });
    if (_undoStack.length > 30) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty || _activeSheet == null) return;
    final sheet = _activeSheet!;
    _redoStack.add({
      'rows': List<Map<String, dynamic>>.from(_rows),
      'columns': List<Map<String, dynamic>>.from(_columns),
      'formatting': Map<String, dynamic>.from(_formatting),
    });
    final prev = _undoStack.removeLast();
    _invalidateRowHeightCache();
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
      'rows': List<Map<String, dynamic>>.from(_rows),
      'columns': List<Map<String, dynamic>>.from(_columns),
      'formatting': Map<String, dynamic>.from(_formatting),
    });
    final next = _redoStack.removeLast();
    _invalidateRowHeightCache();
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

  int _countFindMatches() {
    if (_findQuery.isEmpty) return 0;
    var count = 0;
    final cols = _columns;
    for (final r in _rows) {
      for (final c in cols) {
        final v = (r[c['id']] ?? '').toString().toLowerCase();
        if (v.contains(_findQuery)) count++;
      }
    }
    return count;
  }

  Future<void> _renameSheetTabDialog(int idx) async {
    if (idx < 0 || idx >= _sheets.length) return;
    final ctrl = TextEditingController(
      text: (_sheets[idx]['sheet_name'] ?? '').toString(),
    );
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
                  'Rename Sheet Tab',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: ctrl,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Sheet Name'),
                  onSubmitted: (v) async {
                    final name = v.trim();
                    if (name.isEmpty) return;
                    Navigator.of(ctx).pop();
                    await _renameSheetTab(idx, name);
                  },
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
                        final name = ctrl.text.trim();
                        if (name.isEmpty) return;
                        Navigator.of(ctx).pop();
                        await _renameSheetTab(idx, name);
                      },
                      child: const Text('Rename'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    ctrl.dispose();
  }

  Future<void> _renameSheetTab(int idx, String name) async {
    if (idx < 0 || idx >= _sheets.length) return;
    final sheet = _sheets[idx];
    setState(() {
      _sheets[idx] = {...sheet, 'sheet_name': name};
    });
    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.put(
        '/admin/projects/${widget.projectId}/sheets/${sheet['id']}',
        data: {
          'sheet_name': name,
          'columns': sheet['columns'],
          'rows': sheet['rows'],
          'formatting': sheet['formatting'] ?? const {},
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Renamed sheet to "$name".'),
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

  Future<void> _deleteSheetTabDialog(int idx) async {
    if (_sheets.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot delete the only remaining sheet tab.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (idx < 0 || idx >= _sheets.length) return;
    final sheet = _sheets[idx];
    final sheetName = (sheet['sheet_name'] ?? 'Sheet ${idx + 1}').toString();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppColors.dangerSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.delete_outline,
                        color: AppColors.danger,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Delete "$sheetName"?',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'This will permanently delete this sheet tab and all rows inside it. This action cannot be undone.',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.danger,
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('Delete Sheet'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (confirmed != true) return;

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.delete(
        '/admin/projects/${widget.projectId}/sheets/${sheet['id']}',
      );
      await _fetchAll(silent: true);
      if (mounted) {
        setState(() {
          if (_activeSheetIdx >= _sheets.length) {
            _activeSheetIdx = math.max(0, _sheets.length - 1);
          }
          _selectedRow = 0;
          _selectedCol = 0;
          _syncFormulaBar();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Deleted sheet "$sheetName".'),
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

  bool _isRowPopulated(Map<String, dynamic> row, List<Map<String, dynamic>> cols) {
    for (final c in cols) {
      final cid = (c['id'] ?? '').toString();
      final val = (row[cid] ?? '').toString().trim();
      if (val.isNotEmpty && val != '—' && val != 'Medium') {
        return true;
      }
    }
    return false;
  }

  void _copyRowFormatting(
    Map<String, dynamic> srcFmt,
    String srcRowId,
    String dstRowId,
    Map<String, dynamic> dstFmt,
  ) {
    final prefix = '${srcRowId}__';
    for (final entry in srcFmt.entries) {
      if (entry.key == '__rowHeights' && entry.value is Map) {
        final hMap = (entry.value as Map);
        final hVal = hMap[srcRowId];
        if (hVal != null) {
          final dstHeights = Map<String, dynamic>.from(
            (dstFmt['__rowHeights'] as Map?)?.cast<String, dynamic>() ?? const {},
          );
          dstHeights[dstRowId] = hVal;
          dstFmt['__rowHeights'] = dstHeights;
        }
      } else if (entry.key.startsWith(prefix)) {
        final colPart = entry.key.substring(prefix.length);
        dstFmt['${dstRowId}__$colPart'] = entry.value;
      }
    }
  }

  Future<void> _mergeSheetsDialog({int? initialTargetIdx}) async {
    if (_sheets.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Create at least 2 sheet tabs before merging.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final selectedSourceIndices = <int>{0, if (_sheets.length > 1) 1};
    var createNewSheet = true;
    var targetIdx = (initialTargetIdx ?? _activeSheetIdx).clamp(0, _sheets.length - 1);
    var deleteSourcesAfter = false;
    final nameCtrl = TextEditingController(text: 'Merged QA Sheet');

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 500, maxHeight: 620),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.merge_type,
                          color: AppColors.primary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Merge Sheets',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Combine rows & columns from selected sheet tabs into one sheet.',
                              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Select Sheets to Merge (min 2)',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Flexible(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _sheets.length,
                        itemBuilder: (_, i) {
                          final s = _sheets[i];
                          final sCols = ((s['columns'] as List?) ?? const [])
                              .whereType<Map>()
                              .map((e) => e.cast<String, dynamic>())
                              .toList();
                          final sRows = ((s['rows'] as List?) ?? const [])
                              .whereType<Map>()
                              .map((e) => e.cast<String, dynamic>())
                              .toList();
                          final used = sRows.where((r) => _isRowPopulated(r, sCols)).length;
                          final checked = selectedSourceIndices.contains(i);
                          return CheckboxListTile(
                            dense: true,
                            value: checked,
                            onChanged: (v) {
                              setLocal(() {
                                if (v == true) {
                                  selectedSourceIndices.add(i);
                                } else {
                                  selectedSourceIndices.remove(i);
                                }
                              });
                            },
                            title: Text(
                              (s['sheet_name'] ?? 'Sheet ${i + 1}').toString(),
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                            ),
                            subtitle: Text(
                              '$used populated row(s) • ${sCols.length} columns',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Create New Sheet'),
                          selected: createNewSheet,
                          onSelected: (_) => setLocal(() => createNewSheet = true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Append to Existing'),
                          selected: !createNewSheet,
                          onSelected: (_) => setLocal(() => createNewSheet = false),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (createNewSheet)
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Merged Sheet Name',
                        hintText: 'e.g. Combined Test Suite',
                      ),
                    )
                  else
                    DropdownButtonFormField<int>(
                      initialValue: targetIdx,
                      decoration: const InputDecoration(labelText: 'Target Sheet'),
                      items: [
                        for (var i = 0; i < _sheets.length; i++)
                          DropdownMenuItem(
                            value: i,
                            child: Text(
                              (_sheets[i]['sheet_name'] ?? 'Sheet ${i + 1}').toString(),
                            ),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => targetIdx = v);
                      },
                    ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: deleteSourcesAfter,
                    onChanged: (v) => setLocal(() => deleteSourcesAfter = v == true),
                    title: const Text(
                      'Delete source sheet tabs after merging',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: selectedSourceIndices.length < 2
                            ? null
                            : () async {
                                Navigator.of(ctx).pop();
                                await _executeMergeSheets(
                                  sourceIndices: selectedSourceIndices.toList()..sort(),
                                  createNewSheet: createNewSheet,
                                  newSheetName: nameCtrl.text.trim().isEmpty
                                      ? 'Merged QA Sheet'
                                      : nameCtrl.text.trim(),
                                  targetIdx: targetIdx,
                                  deleteSourcesAfter: deleteSourcesAfter,
                                );
                              },
                        icon: const Icon(Icons.merge_type, size: 17),
                        label: const Text('Merge Sheets'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    nameCtrl.dispose();
  }

  Future<void> _executeMergeSheets({
    required List<int> sourceIndices,
    required bool createNewSheet,
    required String newSheetName,
    required int targetIdx,
    required bool deleteSourcesAfter,
  }) async {
    try {
      final dio = ref.read(dioClientProvider).dio;
      final ts = DateTime.now().millisecondsSinceEpoch;
      final mergedCols = <Map<String, dynamic>>[];
      final seenColIds = <String>{};
      final mergedRows = <Map<String, dynamic>>[];
      final mergedFmt = <String, dynamic>{};

      if (!createNewSheet) {
        final target = _sheets[targetIdx];
        final tCols = ((target['columns'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
            .toList();
        for (final c in tCols) {
          final id = (c['id'] ?? '').toString();
          if (seenColIds.add(id)) mergedCols.add(c);
        }
        final tFmt = (target['formatting'] as Map?)?.cast<String, dynamic>() ?? const {};
        final tRows = ((target['rows'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
            .toList();
        for (final r in tRows) {
          if (_isRowPopulated(r, mergedCols)) {
            final rowId = (r['id'] ?? 'row_${ts}_${mergedRows.length}').toString();
            mergedRows.add({...r, 'id': rowId});
            _copyRowFormatting(tFmt, rowId, rowId, mergedFmt);
          }
        }
      }

      for (final idx in sourceIndices) {
        if (!createNewSheet && idx == targetIdx) continue;
        final src = _sheets[idx];
        final sCols = ((src['columns'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
            .toList();
        for (final c in sCols) {
          final id = (c['id'] ?? '').toString();
          if (seenColIds.add(id)) mergedCols.add(c);
        }
        final sFmt = (src['formatting'] as Map?)?.cast<String, dynamic>() ?? const {};
        final sRows = ((src['rows'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
            .toList();
        for (final r in sRows) {
          if (!_isRowPopulated(r, sCols)) continue;
          final srcRowId = (r['id'] ?? '').toString();
          final dstRowId = 'row_${ts}_${mergedRows.length}';
          final nextRow = <String, dynamic>{...r, 'id': dstRowId};
          mergedRows.add(nextRow);
          if (srcRowId.isNotEmpty) {
            _copyRowFormatting(sFmt, srcRowId, dstRowId, mergedFmt);
          }
        }
      }

      while (mergedRows.length < 200) {
        mergedRows.add(_buildEmptyRow(mergedRows.length, mergedCols, baseTs: ts));
      }

      if (createNewSheet) {
        await dio.post(
          '/admin/projects/${widget.projectId}/sheets',
          data: {
            'sheet_name': newSheetName,
            'columns': mergedCols,
            'rows': mergedRows,
            'formatting': mergedFmt,
          },
        );
      } else {
        final target = _sheets[targetIdx];
        await dio.put(
          '/admin/projects/${widget.projectId}/sheets/${target['id']}',
          data: {
            'sheet_name': target['sheet_name'],
            'columns': mergedCols,
            'rows': mergedRows,
            'formatting': mergedFmt,
          },
        );
      }

      if (deleteSourcesAfter) {
        for (final idx in sourceIndices) {
          if (!createNewSheet && idx == targetIdx) continue;
          final idToDelete = _sheets[idx]['id'];
          if (idToDelete != null) {
            await dio.delete('/admin/projects/${widget.projectId}/sheets/$idToDelete');
          }
        }
      }

      await _fetchAll(silent: true);
      if (mounted) {
        setState(() {
          _activeSheetIdx = createNewSheet
              ? math.max(0, _sheets.length - 1)
              : targetIdx.clamp(0, math.max(0, _sheets.length - 1));
          _invalidateRowHeightCache();
          _syncFormulaBar();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              createNewSheet
                  ? 'Merged ${sourceIndices.length} sheets into "$newSheetName".'
                  : 'Merged selected sheets into "${_sheets[_activeSheetIdx]['sheet_name']}".',
            ),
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

  Future<void> _splitSheetDialog(int sheetIdx) async {
    if (sheetIdx < 0 || sheetIdx >= _sheets.length) return;
    final srcSheet = _sheets[sheetIdx];
    final srcName = (srcSheet['sheet_name'] ?? 'Sheet ${sheetIdx + 1}').toString();
    final cols = ((srcSheet['columns'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
        .toList();
    final rows = ((srcSheet['rows'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
        .toList();
    if (rows.isEmpty) return;

    var lastPopulated = 0;
    for (var i = 0; i < rows.length; i++) {
      if (_isRowPopulated(rows[i], cols)) lastPopulated = i;
    }

    final defaultFrom = (_selectedRow + 1).clamp(1, rows.length);
    final defaultTo = math.max(defaultFrom, lastPopulated + 1);
    final fromCtrl = TextEditingController(text: '$defaultFrom');
    final toCtrl = TextEditingController(text: '$defaultTo');
    final nameCtrl = TextEditingController(text: '$srcName (Split)');
    var moveRows = true;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final parsedFrom = int.tryParse(fromCtrl.text.trim()) ?? defaultFrom;
          final parsedTo = int.tryParse(toCtrl.text.trim()) ?? defaultTo;
          final validRange = parsedFrom >= 1 &&
              parsedTo >= parsedFrom &&
              parsedTo <= rows.length;
          final count = validRange ? (parsedTo - parsedFrom + 1) : 0;

          return Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.call_split,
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
                                'Split "$srcName"',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Total rows: ${rows.length} (last populated row: ${lastPopulated + 1})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close, size: 20),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: fromCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Split From Row #',
                              hintText: 'e.g. 15',
                            ),
                            onChanged: (_) => setLocal(() {}),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: toCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'To Row #',
                              hintText: 'e.g. 50',
                            ),
                            onChanged: (_) => setLocal(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'New Split Sheet Name',
                        hintText: 'e.g. Module 2 QA',
                      ),
                    ),
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: moveRows,
                      onChanged: (v) => setLocal(() => moveRows = v == true),
                      title: const Text(
                        'Move rows (remove split rows from original sheet)',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                      decoration: BoxDecoration(
                        color: validRange ? AppColors.primarySoft : AppColors.dangerSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        validRange
                            ? 'Rows $parsedFrom to $parsedTo ($count row${count == 1 ? '' : 's'}) will be ${moveRows ? 'moved' : 'copied'} into "${nameCtrl.text.trim().isEmpty ? '$srcName (Split)' : nameCtrl.text.trim()}".'
                            : 'Enter a valid range between Row 1 and Row ${rows.length}.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: validRange ? AppColors.primary : AppColors.danger,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: !validRange
                              ? null
                              : () async {
                                  Navigator.of(ctx).pop();
                                  await _executeSplitSheet(
                                    sheetIdx: sheetIdx,
                                    fromRowOneBased: parsedFrom,
                                    toRowOneBased: parsedTo,
                                    newSheetName: nameCtrl.text.trim().isEmpty
                                        ? '$srcName (Split)'
                                        : nameCtrl.text.trim(),
                                    moveRows: moveRows,
                                  );
                                },
                          icon: const Icon(Icons.call_split, size: 17),
                          label: const Text('Split Sheet'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    fromCtrl.dispose();
    toCtrl.dispose();
    nameCtrl.dispose();
  }

  Future<void> _executeSplitSheet({
    required int sheetIdx,
    required int fromRowOneBased,
    required int toRowOneBased,
    required String newSheetName,
    required bool moveRows,
  }) async {
    final srcSheet = _sheets[sheetIdx];
    final cols = ((srcSheet['columns'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
        .toList();
    final rows = ((srcSheet['rows'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e.cast<String, dynamic>()))
        .toList();
    final srcFmt = Map<String, dynamic>.from(
      (srcSheet['formatting'] as Map?)?.cast<String, dynamic>() ?? const {},
    );

    final startIdx = (fromRowOneBased - 1).clamp(0, rows.length - 1);
    final endIdx = (toRowOneBased - 1).clamp(startIdx, rows.length - 1);
    final ts = DateTime.now().millisecondsSinceEpoch;

    final splitRows = <Map<String, dynamic>>[];
    final splitFmt = <String, dynamic>{};

    for (var i = startIdx; i <= endIdx; i++) {
      final origRow = rows[i];
      final oldId = (origRow['id'] ?? '').toString();
      final newId = 'row_${ts}_${splitRows.length}';
      splitRows.add({...origRow, 'id': newId});
      if (oldId.isNotEmpty) {
        _copyRowFormatting(srcFmt, oldId, newId, splitFmt);
      }
    }
    while (splitRows.length < 200) {
      splitRows.add(_buildEmptyRow(splitRows.length, cols, baseTs: ts));
    }

    try {
      final dio = ref.read(dioClientProvider).dio;
      await dio.post(
        '/admin/projects/${widget.projectId}/sheets',
        data: {
          'sheet_name': newSheetName,
          'columns': cols,
          'rows': splitRows,
          'formatting': splitFmt,
        },
      );

      if (moveRows) {
        final remainingRows = <Map<String, dynamic>>[
          ...rows.sublist(0, startIdx),
          ...rows.sublist(endIdx + 1),
        ];
        while (remainingRows.length < 200) {
          remainingRows.add(
            _buildEmptyRow(remainingRows.length, cols, baseTs: ts + 100),
          );
        }
        await dio.put(
          '/admin/projects/${widget.projectId}/sheets/${srcSheet['id']}',
          data: {
            'sheet_name': srcSheet['sheet_name'],
            'columns': cols,
            'rows': remainingRows,
            'formatting': srcFmt,
          },
        );
      }

      await _fetchAll(silent: true);
      if (mounted) {
        setState(() {
          _activeSheetIdx = math.max(0, _sheets.length - 1);
          _selectedRow = 0;
          _selectedCol = 0;
          _invalidateRowHeightCache();
          _syncFormulaBar();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Split Rows $fromRowOneBased–$toRowOneBased into "$newSheetName".',
            ),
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

  Future<void> _showSheetTabMenu(int idx, {Offset? globalPos}) async {
    if (idx < 0 || idx >= _sheets.length) return;
    final pos = globalPos ?? const Offset(160, 620);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy - 190, pos.dx + 1, pos.dy),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      items: [
        const PopupMenuItem(
          value: 'rename',
          height: 36,
          child: Row(
            children: [
              Icon(Icons.edit_outlined, size: 16),
              SizedBox(width: 8),
              Text('Rename Sheet', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'split',
          height: 36,
          child: Row(
            children: [
              Icon(Icons.call_split, size: 16),
              SizedBox(width: 8),
              Text('Split Sheet from Row...', style: TextStyle(fontSize: 13)),
            ],
          ),
        ),
        if (_sheets.length >= 2)
          const PopupMenuItem(
            value: 'merge',
            height: 36,
            child: Row(
              children: [
                Icon(Icons.merge_type, size: 16),
                SizedBox(width: 8),
                Text('Merge Sheets...', style: TextStyle(fontSize: 13)),
              ],
            ),
          ),
        const PopupMenuDivider(height: 6),
        PopupMenuItem(
          value: 'delete',
          enabled: _sheets.length > 1,
          height: 36,
          child: Row(
            children: [
              Icon(
                Icons.delete_outline,
                size: 16,
                color: _sheets.length > 1 ? AppColors.danger : AppColors.textMuted,
              ),
              const SizedBox(width: 8),
              Text(
                'Delete Sheet',
                style: TextStyle(
                  fontSize: 13,
                  color: _sheets.length > 1 ? AppColors.danger : AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    switch (action) {
      case 'rename':
        await _renameSheetTabDialog(idx);
      case 'split':
        await _splitSheetDialog(idx);
      case 'merge':
        await _mergeSheetsDialog(initialTargetIdx: idx);
      case 'delete':
        await _deleteSheetTabDialog(idx);
    }
  }

  static const String _imageFormulaPlaceholder =
      '📷 [Image Evidence] — click cell to Preview, Paste, or Replace';

  bool _isFailStatus(String v) {
    final s = v.trim().toLowerCase();
    return s == 'fail' || s == 'failed';
  }

  bool _isRecommendStatus(String v) {
    final s = v.trim().toLowerCase();
    return s == 'recommend' || s == 'recommended' || s == 'recommendation';
  }

  bool _isIssueStatus(String v) => _isFailStatus(v) || _isRecommendStatus(v);

  bool _isImageColumn(Map<String, dynamic> col) {
    final id = (col['id'] ?? '').toString().toLowerCase();
    final type = (col['type'] ?? '').toString().toLowerCase();
    return type == 'image' ||
        id == 'test_evidence' ||
        id.startsWith('rev_test_evidence') ||
        id.contains('screenshot') ||
        id.contains('evidence');
  }

  bool _isImageValue(String val) {
    final v = val.trim().toLowerCase();
    if (v.isEmpty) return false;
    return v.startsWith('data:image/') ||
        v.startsWith('/uploads/') ||
        v.startsWith('http://') ||
        v.startsWith('https://');
  }

  String _resolveImageUrl(String val) {
    final v = val.trim();
    if (v.startsWith('/')) {
      final base = AppConfig.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
      return '$base$v';
    }
    return v;
  }

  Uint8List? _decodeBase64DataUri(String uri) {
    final idx = uri.indexOf(',');
    if (idx < 0 || idx + 1 >= uri.length) return null;
    try {
      return base64Decode(uri.substring(idx + 1).trim());
    } catch (_) {
      return null;
    }
  }

  int? _targetEvidenceColForRow(int rowIdx, int selectedCol) {
    final cols = _columns;
    if (cols.isEmpty) return null;
    if (selectedCol >= 0 &&
        selectedCol < cols.length &&
        _isImageColumn(cols[selectedCol])) {
      return selectedCol;
    }
    for (var i = 0; i < cols.length; i++) {
      if ((cols[i]['id'] ?? '').toString() == 'test_evidence') return i;
    }
    for (var i = 0; i < cols.length; i++) {
      if (_isImageColumn(cols[i])) return i;
    }
    return null;
  }

  void _handleWebImagePaste(String dataUrl) {
    if (!mounted) return;
    _lastWebImagePasteAt = DateTime.now();

    if (_activeDialogImagePasteCallback != null) {
      _activeDialogImagePasteCallback!(dataUrl);
      return;
    }

    final role = ref.read(authProvider).role;
    if (!_canEdit(role) || _editingRow != null) return;
    final cols = _columns;
    final rows = _rows;
    if (cols.isEmpty || rows.isEmpty || _selectedRow >= rows.length) return;

    final targetCol = _targetEvidenceColForRow(_selectedRow, _selectedCol);
    if (targetCol == null || targetCol >= cols.length) return;
    final colId = (cols[targetCol]['id'] ?? '').toString();
    final colLabel = (cols[targetCol]['label'] ?? 'Test Evidence').toString();
    _updateCellValue(_selectedRow, colId, dataUrl);
    _selectCell(_selectedRow, targetCol);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Pasted evidence image into Row ${_selectedRow + 1} ($colLabel).',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _pickAndInsertImageForCell(int rowIdx, int colIdx) async {
    final cols = _columns;
    final rows = _rows;
    if (rowIdx < 0 ||
        rowIdx >= rows.length ||
        colIdx < 0 ||
        colIdx >= cols.length) {
      return;
    }
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty) return;

      final dotIdx = picked.name.lastIndexOf('.');
      final ext = dotIdx >= 0
          ? picked.name.substring(dotIdx + 1).toLowerCase()
          : 'png';
      final mime = switch (ext) {
        'jpg' || 'jpeg' => 'jpeg',
        'webp' => 'webp',
        'gif' => 'gif',
        _ => 'png',
      };
      final dataUrl = 'data:image/$mime;base64,${base64Encode(bytes)}';
      final colId = (cols[colIdx]['id'] ?? '').toString();
      _updateCellValue(rowIdx, colId, dataUrl);
      _selectCell(rowIdx, colIdx);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Inserted image "${picked.name}" into ${_colLetter(colIdx)}${rowIdx + 1}.',
            ),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not read image: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  void _syncFormulaBar() {
    final cols = _columns;
    final rows = _rows;
    if (_selectedRow >= rows.length || _selectedCol >= cols.length) {
      _formulaCtrl.text = '';
      return;
    }
    final colId = (cols[_selectedCol]['id'] ?? '').toString();
    final raw = (rows[_selectedRow][colId] ?? '').toString();
    _formulaCtrl.text = raw.trim().toLowerCase().startsWith('data:image/')
        ? _imageFormulaPlaceholder
        : raw;
  }

  void _ensureCellVisible(int row, int col) {
    final cols = _columns;
    final rows = _rows;
    if (_vBodyScroll.hasClients && rows.isNotEmpty) {
      final pos = _vBodyScroll.position;
      double cellTop = 0;
      for (var i = 0; i < row && i < rows.length; i++) {
        cellTop += _rowHeight(i, cols, rows);
      }
      final cellHeight = row < rows.length ? _rowHeight(row, cols, rows) : 38 * _zoom;
      final cellBottom = cellTop + cellHeight;
      if (cellTop < pos.pixels) {
        _vBodyScroll.jumpTo(cellTop.clamp(0.0, pos.maxScrollExtent));
      } else if (cellBottom > pos.pixels + pos.viewportDimension) {
        _vBodyScroll.jumpTo(
          (cellBottom - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent),
        );
      }
    }
    if (_hBodyScroll.hasClients) {
      double cellLeft = 0;
      for (var i = 0; i < col && i < cols.length; i++) {
        cellLeft += _colWidth(cols[i]);
      }
      final cellWidth = col < cols.length ? _colWidth(cols[col]) : 160.0 * _zoom;
      final cellRight = cellLeft + cellWidth;
      final pos = _hBodyScroll.position;
      if (cellLeft < pos.pixels) {
        _hBodyScroll.jumpTo(cellLeft.clamp(0.0, pos.maxScrollExtent));
      } else if (cellRight > pos.pixels + pos.viewportDimension) {
        _hBodyScroll.jumpTo(
          (cellRight - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent),
        );
      }
    }
  }

  void _emitSelection() {
    _selectionNotifier.value = (
      row: _selectedRow,
      col: _selectedCol,
      fullRow: _fullSelectedRow,
      fullCol: _fullSelectedCol,
      fullSheet: _fullSheetSelected,
    );
  }

  String _selectionLabel(_SheetSelection sel) {
    if (sel.fullSheet) return 'All Cells';
    if (sel.fullRow != null) return 'Row ${sel.fullRow! + 1}';
    if (sel.fullCol != null) return 'Col ${_colLetter(sel.fullCol!)}';
    return '${_colLetter(sel.col)}${sel.row + 1}';
  }

  void _selectEntireRow(int row) {
    if (_rows.isEmpty) return;
    final r = row.clamp(0, _rows.length - 1);
    final wasEditing = _editingRow != null || _editingCol != null;
    _selectedRow = r;
    _selectedCol = 0;
    _fullSelectedRow = r;
    _fullSelectedCol = null;
    _fullSheetSelected = false;
    _editingRow = null;
    _editingCol = null;
    _syncFormulaBar();
    _emitSelection();
    _gridFocus.requestFocus();
    if (wasEditing && mounted) setState(() {});
  }

  void _selectEntireCol(int col) {
    if (_columns.isEmpty) return;
    final c = col.clamp(0, _columns.length - 1);
    final wasEditing = _editingRow != null || _editingCol != null;
    _selectedRow = 0;
    _selectedCol = c;
    _fullSelectedRow = null;
    _fullSelectedCol = c;
    _fullSheetSelected = false;
    _editingRow = null;
    _editingCol = null;
    _syncFormulaBar();
    _emitSelection();
    _gridFocus.requestFocus();
    if (wasEditing && mounted) setState(() {});
  }

  void _selectEntireSheet() {
    if (_rows.isEmpty || _columns.isEmpty) return;
    final wasEditing = _editingRow != null || _editingCol != null;
    _selectedRow = 0;
    _selectedCol = 0;
    _fullSelectedRow = null;
    _fullSelectedCol = null;
    _fullSheetSelected = true;
    _editingRow = null;
    _editingCol = null;
    _syncFormulaBar();
    _emitSelection();
    _gridFocus.requestFocus();
    if (wasEditing && mounted) setState(() {});
  }

  void _selectCell(
    int row,
    int col, {
    bool startEditing = false,
    String? initialChar,
  }) {
    final maxRow = _rows.isEmpty ? 0 : _rows.length - 1;
    final maxCol = _columns.isEmpty ? 0 : _columns.length - 1;
    final clampedRow = row.clamp(0, maxRow);
    final clampedCol = col.clamp(0, maxCol);
    final editChanged = startEditing || _editingRow != null || _editingCol != null;

    _selectedRow = clampedRow;
    _selectedCol = clampedCol;
    _fullSelectedRow = null;
    _fullSelectedCol = null;
    _fullSheetSelected = false;
    _syncFormulaBar();

    if (startEditing) {
      _editingRow = clampedRow;
      _editingCol = clampedCol;
      if (initialChar != null) {
        _inlineCtrl.text = initialChar;
        _inlineCtrl.selection = TextSelection.collapsed(
          offset: initialChar.length,
        );
        _formulaCtrl.text = initialChar;
        if (clampedCol < _columns.length) {
          final colId = (_columns[clampedCol]['id'] ?? '').toString();
          _updateCellValue(clampedRow, colId, initialChar, recordUndo: false);
        }
      } else {
        _inlineCtrl.text = _formulaCtrl.text;
      }
    } else {
      _editingRow = null;
      _editingCol = null;
    }

    // Notify only affected rows/badges without rebuilding the entire screen.
    _emitSelection();
    if (editChanged && mounted) {
      setState(() {});
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ensureCellVisible(clampedRow, clampedCol);
    });
  }

  KeyEventResult _handleGridKey(KeyEvent event, bool canEdit) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (_editingRow != null) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final isCtrl = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final isShift = HardwareKeyboard.instance.isShiftPressed;

    if (isShift && !isCtrl && key == LogicalKeyboardKey.space) {
      _selectEntireRow(_selectedRow);
      return KeyEventResult.handled;
    }
    if (isCtrl && !isShift && key == LogicalKeyboardKey.space) {
      _selectEntireCol(_selectedCol);
      return KeyEventResult.handled;
    }

    if (isCtrl) {
      if (key == LogicalKeyboardKey.keyA) {
        _selectEntireSheet();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyZ && canEdit) {
        _undo();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyY && canEdit) {
        _redo();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyC) {
        _copySelectedCell();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyX && canEdit) {
        _cutSelectedCell();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyV && canEdit) {
        _pasteToSelectedCell();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyB && canEdit) {
        _toggleFormatFlag('bold');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyI && canEdit) {
        _toggleFormatFlag('italic');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyU && canEdit) {
        _toggleFormatFlag('underline');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyF) {
        setState(() => _showFindBar = !_showFindBar);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyS && canEdit) {
        _saveActiveSheet();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyD && canEdit && _selectedRow > 0) {
        final cols = _columns;
        final rows = _rows;
        if (_selectedCol < cols.length && _selectedRow < rows.length) {
          final colId = (cols[_selectedCol]['id'] ?? '').toString();
          final aboveVal = (rows[_selectedRow - 1][colId] ?? '').toString();
          _formulaCtrl.text = aboveVal;
          _updateCellValue(_selectedRow, colId, aboveVal);
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.home) {
        _selectCell(0, 0);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.end) {
        _selectCell(_rows.length - 1, _columns.length - 1);
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.arrowDown ||
        (key == LogicalKeyboardKey.enter && !isShift)) {
      _selectCell(_selectedRow + 1, _selectedCol);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        (key == LogicalKeyboardKey.enter && isShift)) {
      _selectCell(_selectedRow - 1, _selectedCol);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        (key == LogicalKeyboardKey.tab && !isShift)) {
      _selectCell(_selectedRow, _selectedCol + 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        (key == LogicalKeyboardKey.tab && isShift)) {
      _selectCell(_selectedRow, _selectedCol - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      _selectCell(_selectedRow + 15, _selectedCol);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      _selectCell(_selectedRow - 15, _selectedCol);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _selectCell(_selectedRow, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _selectCell(_selectedRow, _columns.length - 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f2 && canEdit) {
      _selectCell(_selectedRow, _selectedCol, startEditing: true);
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.delete || key == LogicalKeyboardKey.backspace) &&
        canEdit &&
        _selectedRow < _rows.length &&
        _selectedCol < _columns.length) {
      _clearCurrentSelection();
      return KeyEventResult.handled;
    }

    // Direct typing on any selected cell (just like Excel / Google Sheets)
    final char = event.character;
    if (canEdit &&
        !isCtrl &&
        char != null &&
        char.isNotEmpty &&
        char.codeUnitAt(0) >= 32) {
      final colType = _selectedCol < _columns.length
          ? (_columns[_selectedCol]['type'] ?? 'text').toString()
          : 'text';
      if (colType == 'text' || colType == 'date') {
        _selectCell(
          _selectedRow,
          _selectedCol,
          startEditing: true,
          initialChar: char,
        );
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _updateCellValue(
    int rowIdx,
    String colId,
    String value, {
    bool recordUndo = true,
    bool rebuild = true,
  }) {
    final sheet = _activeSheet;
    if (sheet == null) return;
    final rawRows = sheet['rows'];
    if (rawRows is! List || rowIdx < 0 || rowIdx >= rawRows.length) return;

    if (!recordUndo) {
      final prevH = _autoHeightCache[rowIdx];
      final row = rawRows[rowIdx];
      if (row is Map) {
        row[colId] = value;
      }
      _invalidateRowHeightCache(rowIdx);
      final nextH = _baseRowHeight(rowIdx, _columns, _rows);
      if (prevH != null && prevH != nextH && mounted) {
        setState(() {});
      }
      _scheduleSave();
      return;
    }

    _pushUndoSnapshot();
    final rows = List<Map<String, dynamic>>.from(
      rawRows.whereType<Map>().map((r) => r.cast<String, dynamic>()),
    );
    if (rowIdx >= rows.length) return;
    rows[rowIdx] = Map<String, dynamic>.from(rows[rowIdx])..[colId] = value;
    _invalidateRowHeightCache(rowIdx);

    _sheets[_activeSheetIdx] = {...sheet, 'rows': rows};
    if (rebuild && mounted) {
      setState(() {});
    }
    _scheduleSave();
  }

  void _clearCurrentSelection() {
    final sheet = _activeSheet;
    final cols = _columns;
    final rows = _rows;
    if (sheet == null || rows.isEmpty || cols.isEmpty) return;

    if (_fullSheetSelected) {
      _pushUndoSnapshot();
      final nextRows = rows.map((r) {
        final copy = Map<String, dynamic>.from(r);
        for (final c in cols) {
          copy[(c['id'] ?? '').toString()] = '';
        }
        return copy;
      }).toList();
      _formulaCtrl.clear();
      _invalidateRowHeightCache();
      setState(() => _sheets[_activeSheetIdx] = {...sheet, 'rows': nextRows});
      _scheduleSave();
      return;
    }

    if (_fullSelectedRow != null) {
      final rIdx = _fullSelectedRow!;
      if (rIdx >= rows.length) return;
      _pushUndoSnapshot();
      final nextRows = List<Map<String, dynamic>>.from(rows);
      final cleared = Map<String, dynamic>.from(nextRows[rIdx]);
      for (final c in cols) {
        cleared[(c['id'] ?? '').toString()] = '';
      }
      nextRows[rIdx] = cleared;
      _formulaCtrl.clear();
      _invalidateRowHeightCache(rIdx);
      setState(() => _sheets[_activeSheetIdx] = {...sheet, 'rows': nextRows});
      _scheduleSave();
      return;
    }

    if (_fullSelectedCol != null) {
      final cIdx = _fullSelectedCol!;
      if (cIdx >= cols.length) return;
      _pushUndoSnapshot();
      final colId = (cols[cIdx]['id'] ?? '').toString();
      final nextRows = rows.map((r) {
        final copy = Map<String, dynamic>.from(r);
        copy[colId] = '';
        return copy;
      }).toList();
      _formulaCtrl.clear();
      _invalidateRowHeightCache();
      setState(() => _sheets[_activeSheetIdx] = {...sheet, 'rows': nextRows});
      _scheduleSave();
      return;
    }

    if (_selectedRow < rows.length && _selectedCol < cols.length) {
      final colId = (cols[_selectedCol]['id'] ?? '').toString();
      _formulaCtrl.clear();
      _updateCellValue(_selectedRow, colId, '');
    }
  }

  void _updateSelectedFormatting(Map<String, dynamic> patch) {
    final sheet = _activeSheet;
    final cols = _columns;
    final rows = _rows;
    if (sheet == null || _selectedRow >= rows.length || _selectedCol >= cols.length) {
      return;
    }
    _pushUndoSnapshot();
    final nextFmt = Map<String, dynamic>.from(_formatting);

    void patchCell(int r, int c) {
      final colId = (cols[c]['id'] ?? '').toString();
      final key = _cellKey(r, colId);
      final existing = (nextFmt[key] as Map?)?.cast<String, dynamic>() ?? {};
      nextFmt[key] = {...existing, ...patch};
    }

    if (_fullSheetSelected) {
      for (var r = 0; r < rows.length; r++) {
        for (var c = 0; c < cols.length; c++) {
          patchCell(r, c);
        }
      }
    } else if (_fullSelectedRow != null) {
      final r = _fullSelectedRow!;
      if (r < rows.length) {
        for (var c = 0; c < cols.length; c++) {
          patchCell(r, c);
        }
      }
    } else if (_fullSelectedCol != null) {
      final c = _fullSelectedCol!;
      if (c < cols.length) {
        for (var r = 0; r < rows.length; r++) {
          patchCell(r, c);
        }
      }
    } else {
      patchCell(_selectedRow, _selectedCol);
    }

    _invalidateRowHeightCache();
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

  void _setColumnHeaderColor(
    int colIdx,
    Color bgColor, {
    bool applyToAll = false,
  }) {
    final sheet = _activeSheet;
    final cols = _columns.map((c) => Map<String, dynamic>.from(c)).toList();
    if (sheet == null || cols.isEmpty) return;
    _pushUndoSnapshot();
    final bgInt = bgColor.toARGB32();
    final fgInt =
        bgColor.computeLuminance() > 0.55 ? 0xFF0F172A : 0xFFFFFFFF;
    if (applyToAll) {
      for (var i = 0; i < cols.length; i++) {
        cols[i] = {...cols[i], 'headerBg': bgInt, 'headerColor': fgInt};
      }
    } else if (colIdx >= 0 && colIdx < cols.length) {
      cols[colIdx] = {...cols[colIdx], 'headerBg': bgInt, 'headerColor': fgInt};
    }
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'columns': cols};
    });
    _scheduleSave();
  }

  Future<void> _openColumnColorDialog(int colIdx) async {
    final cols = _columns;
    if (colIdx < 0 || colIdx >= cols.length) return;
    final colLabel = (cols[colIdx]['label'] ?? _colLetter(colIdx)).toString();
    var applyAllHeaders = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.palette_outlined, color: AppColors.primary, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Column Colors — $colLabel',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Column Header Fill Color',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _headerPalette
                        .map(
                          (color) => InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () {
                              _setColumnHeaderColor(
                                colIdx,
                                color,
                                applyToAll: applyAllHeaders,
                              );
                            },
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: color,
                                shape: BoxShape.circle,
                                border: Border.all(color: AppColors.border, width: 1.5),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: applyAllHeaders,
                    onChanged: (v) => setLocal(() => applyAllHeaders = v ?? false),
                    title: const Text(
                      'Apply header color to all columns',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const Divider(height: 16),
                  const Text(
                    'Fill All Cells in This Column',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _fillPalette
                        .map(
                          (color) => InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () {
                              _selectEntireCol(colIdx);
                              final isClear = color == Colors.transparent;
                              final darkFill = !isClear && color.computeLuminance() < 0.35;
                              _updateSelectedFormatting({
                                'bgColor': isClear ? null : color.toARGB32(),
                                if (darkFill) 'color': 0xFFFFFFFF,
                                if (isClear) 'color': null,
                              });
                            },
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: color == Colors.transparent ? Colors.white : color,
                                shape: BoxShape.circle,
                                border: Border.all(color: AppColors.border),
                              ),
                              child: color == Colors.transparent
                                  ? const Icon(Icons.block, size: 13, color: AppColors.danger)
                                  : null,
                            ),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      ElevatedButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _clearSelectedFormatting() {
    final sheet = _activeSheet;
    final cols = _columns;
    final rows = _rows;
    if (sheet == null || _selectedCol >= cols.length) return;
    _pushUndoSnapshot();
    final nextFmt = Map<String, dynamic>.from(_formatting);
    if (_fullSheetSelected) {
      final savedHeights = nextFmt['__rowHeights'];
      nextFmt.clear();
      if (savedHeights != null) nextFmt['__rowHeights'] = savedHeights;
    } else if (_fullSelectedRow != null) {
      final r = _fullSelectedRow!;
      for (var c = 0; c < cols.length; c++) {
        nextFmt.remove(_cellKey(r, (cols[c]['id'] ?? '').toString()));
      }
    } else if (_fullSelectedCol != null) {
      final colId = (cols[_fullSelectedCol!]['id'] ?? '').toString();
      for (var r = 0; r < rows.length; r++) {
        nextFmt.remove(_cellKey(r, colId));
      }
    } else {
      final colId = (cols[_selectedCol]['id'] ?? '').toString();
      nextFmt.remove(_cellKey(_selectedRow, colId));
    }
    _invalidateRowHeightCache();
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'formatting': nextFmt};
    });
    _scheduleSave();
  }

  Future<void> _copySelectedCell() async {
    if (_selectedRow >= _rows.length || _selectedCol >= _columns.length) return;
    final cols = _columns;
    final rows = _rows;
    String val;
    String label;
    if (_fullSelectedRow != null && _fullSelectedRow! < rows.length) {
      final r = rows[_fullSelectedRow!];
      val = cols.map((c) => (r[c['id']] ?? '').toString()).join('\t');
      label = 'Row ${_fullSelectedRow! + 1}';
    } else if (_fullSelectedCol != null && _fullSelectedCol! < cols.length) {
      final colId = (cols[_fullSelectedCol!]['id'] ?? '').toString();
      var lastNonEmpty = 0;
      for (var i = 0; i < rows.length; i++) {
        if ((rows[i][colId] ?? '').toString().isNotEmpty) lastNonEmpty = i;
      }
      val = [
        for (var i = 0; i <= lastNonEmpty; i++) (rows[i][colId] ?? '').toString(),
      ].join('\n');
      label = 'Column ${_colLetter(_fullSelectedCol!)}';
    } else {
      final colId = (cols[_selectedCol]['id'] ?? '').toString();
      val = (rows[_selectedRow][colId] ?? '').toString();
      label = 'cell $_selectedCellRef';
    }
    await Clipboard.setData(ClipboardData(text: val));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Copied $label.'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _cutSelectedCell() async {
    if (_selectedRow >= _rows.length || _selectedCol >= _columns.length) return;
    await _copySelectedCell();
    _clearCurrentSelection();
  }

  void _addRowsFromInput(String raw, {int? insertAt}) {
    final parsed = int.tryParse(raw.trim());
    final count = (parsed ?? 100).clamp(1, 1000);
    _rowsToAddCtrl.text = '$count';
    _addRows(count, insertAt: insertAt);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added $count row(s). Total: ${_rows.length} rows.'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  List<List<String>> _parseTsvMatrix(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < normalized.length && normalized[i + 1] == '"') {
            cell.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          cell.write(ch);
        }
      } else {
        if (ch == '"' && cell.isEmpty) {
          inQuotes = true;
        } else if (ch == '\t') {
          row.add(cell.toString());
          cell.clear();
        } else if (ch == '\n') {
          row.add(cell.toString());
          cell.clear();
          rows.add(row);
          row = [];
        } else {
          cell.write(ch);
        }
      }
    }
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      rows.add(row);
    }
    if (rows.length > 1 &&
        rows.last.length == 1 &&
        rows.last.first.isEmpty) {
      rows.removeLast();
    }
    return rows;
  }

  void _applyPastedText(String text, {int? startRow, int? startCol}) {
    final sheet = _activeSheet;
    if (sheet == null) return;
    final matrix = _parseTsvMatrix(text);
    if (matrix.isEmpty) return;

    final r0 = (startRow ?? _selectedRow).clamp(0, _rows.length).toInt();
    final c0 = (startCol ?? _selectedCol)
        .clamp(0, math.max(0, _columns.length - 1))
        .toInt();

    if (matrix.length == 1 && matrix.first.length == 1) {
      if (r0 < _rows.length && c0 < _columns.length) {
        final colId = (_columns[c0]['id'] ?? '').toString();
        final singleVal = matrix.first.first;
        _formulaCtrl.text = singleVal;
        _updateCellValue(r0, colId, singleVal);
      }
      return;
    }

    _pushUndoSnapshot();
    final cols = _columns.map((c) => Map<String, dynamic>.from(c)).toList();
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();

    var maxColsNeeded = 0;
    for (final line in matrix) {
      if (line.length > maxColsNeeded) maxColsNeeded = line.length;
    }
    while (cols.length < c0 + maxColsNeeded) {
      final idx = cols.length;
      cols.add({
        'id': 'col_${DateTime.now().millisecondsSinceEpoch}_$idx',
        'label': _colLetter(idx),
        'width': 160,
        'type': 'text',
      });
    }
    final neededRows = r0 + matrix.length - rows.length;
    for (var i = 0; i < neededRows; i++) {
      rows.add(_buildEmptyRow(rows.length, cols));
    }

    for (var r = 0; r < matrix.length; r++) {
      final targetRow = rows[r0 + r];
      final rowVals = matrix[r];
      for (var c = 0; c < rowVals.length; c++) {
        final colId = (cols[c0 + c]['id'] ?? '').toString();
        targetRow[colId] = rowVals[c].trim();
      }
    }

    _invalidateRowHeightCache();
    setState(() {
      _editingRow = null;
      _editingCol = null;
      _sheets[_activeSheetIdx] = {
        ...sheet,
        'columns': cols,
        'rows': rows,
      };
      _syncFormulaBar();
    });
    _gridFocus.requestFocus();
    _scheduleSave();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Pasted ${matrix.length} row(s) × $maxColsNeeded column(s) starting at ${_colLetter(c0)}${r0 + 1}.',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _pasteToSelectedCell({bool tryImageFirst = true}) async {
    if (_selectedRow >= _rows.length || _selectedCol >= _columns.length) return;
    if (_lastWebImagePasteAt != null &&
        DateTime.now().difference(_lastWebImagePasteAt!).inMilliseconds < 400) {
      return;
    }

    final cols = _columns;
    final col = cols[_selectedCol];
    if (tryImageFirst && _isImageColumn(col)) {
      final clipImg = await readClipboardImageDataUrl();
      if (clipImg != null && clipImg.isNotEmpty) {
        final colId = (col['id'] ?? '').toString();
        _updateCellValue(_selectedRow, colId, clipImg);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Pasted screenshot into ${_colLetter(_selectedCol)}${_selectedRow + 1}.'),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
            ),
          );
        }
        return;
      }
    }

    final data = await Clipboard.getData('text/plain');
    final text = data?.text ?? '';
    if (text.isEmpty) {
      if (tryImageFirst) {
        final clipImg = await readClipboardImageDataUrl();
        if (clipImg != null && clipImg.isNotEmpty) {
          final targetCol = _targetEvidenceColForRow(_selectedRow, _selectedCol);
          if (targetCol != null && targetCol < cols.length) {
            final colId = (cols[targetCol]['id'] ?? '').toString();
            _updateCellValue(_selectedRow, colId, clipImg);
            _selectCell(_selectedRow, targetCol);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Pasted screenshot into Row ${_selectedRow + 1} Test Evidence.'),
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 2),
                ),
              );
            }
          }
        }
      }
      return;
    }
    _applyPastedText(text, startRow: _selectedRow, startCol: _selectedCol);
  }

  void _sortBySelectedColumn({bool ascending = true}) {
    final sheet = _activeSheet;
    if (sheet == null || _selectedCol >= _columns.length) return;
    _pushUndoSnapshot();
    final colId = (_columns[_selectedCol]['id'] ?? '').toString();
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();
    rows.sort((a, b) {
      final av = (a[colId] ?? '').toString().toLowerCase();
      final bv = (b[colId] ?? '').toString().toLowerCase();
      return ascending ? av.compareTo(bv) : bv.compareTo(av);
    });
    _invalidateRowHeightCache();
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'rows': rows};
      _syncFormulaBar();
    });
    _saveActiveSheet();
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

  void _addRows(int count, {int? insertAt}) {
    final sheet = _activeSheet;
    if (sheet == null) return;
    _pushUndoSnapshot();
    final cols = _columns;
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();
    final baseTs = DateTime.now().millisecondsSinceEpoch;
    final created = <Map<String, dynamic>>[];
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
      created.add(newRow);
    }
    if (insertAt != null && insertAt >= 0 && insertAt <= rows.length) {
      rows.insertAll(insertAt, created);
    } else {
      rows.addAll(created);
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

  String _ordinal(int n) {
    final mod100 = n % 100;
    if (mod100 >= 11 && mod100 <= 13) return '${n}th';
    return switch (n % 10) {
      1 => '${n}st',
      2 => '${n}nd',
      3 => '${n}rd',
      _ => '${n}th',
    };
  }

  List<int> get _revisionNumbers {
    final nums = <int>{};
    for (final c in _columns) {
      final id = (c['id'] ?? '').toString();
      if (id == 'revision_check' || id == 'revision_check_1') {
        nums.add(1);
      } else if (id.startsWith('revision_check_')) {
        final parsed = int.tryParse(id.substring('revision_check_'.length));
        if (parsed != null && parsed > 0) nums.add(parsed);
      }
    }
    final list = nums.toList()..sort();
    return list;
  }

  List<Map<String, dynamic>> _revisionColumnsFor(int revNum) {
    if (revNum <= 1) {
      return [
        {'id': 'revision_check', 'label': '1 st Revision check', 'width': 150, 'type': 'status'},
        {'id': 'rev_test_evidence', 'label': 'Test Evidence', 'width': 195, 'type': 'image'},
        {'id': 'rev_comments', 'label': 'Comments', 'width': 190, 'type': 'text'},
        {'id': 'rev_tested_by', 'label': 'Tested By', 'width': 140, 'type': 'text'},
        {'id': 'rev_tested_date', 'label': 'Tested Date', 'width': 130, 'type': 'text'},
      ];
    }
    final ord = _ordinal(revNum);
    return [
      {'id': 'revision_check_$revNum', 'label': '$ord Revision check', 'width': 155, 'type': 'status'},
      {'id': 'rev_test_evidence_$revNum', 'label': '$ord Rev Evidence', 'width': 195, 'type': 'image'},
      {'id': 'rev_comments_$revNum', 'label': '$ord Rev Comments', 'width': 190, 'type': 'text'},
      {'id': 'rev_tested_by_$revNum', 'label': '$ord Rev Tested By', 'width': 140, 'type': 'text'},
      {'id': 'rev_tested_date_$revNum', 'label': '$ord Rev Date', 'width': 130, 'type': 'text'},
    ];
  }

  void _setRevisionCount(int targetCount) {
    final sheet = _activeSheet;
    if (sheet == null) return;
    final clamped = targetCount.clamp(1, 20);
    _pushUndoSnapshot();

    final cols = _columns.map((c) => Map<String, dynamic>.from(c)).toList();
    final rows = _rows.map((r) => Map<String, dynamic>.from(r)).toList();

    // Remove revision columns above targetCount
    final removeIds = <String>{};
    cols.removeWhere((c) {
      final id = (c['id'] ?? '').toString();
      int? revNum;
      for (final prefix in const [
        'revision_check_',
        'rev_test_evidence_',
        'rev_comments_',
        'rev_tested_by_',
        'rev_tested_date_',
      ]) {
        if (id.startsWith(prefix)) {
          revNum = int.tryParse(id.substring(prefix.length));
          break;
        }
      }
      if (revNum != null && revNum > clamped) {
        removeIds.add(id);
        return true;
      }
      return false;
    });
    if (removeIds.isNotEmpty) {
      for (final r in rows) {
        for (final id in removeIds) {
          r.remove(id);
        }
      }
    }

    // Add missing revision blocks 1..clamped
    final existingIds = cols.map((c) => (c['id'] ?? '').toString()).toSet();
    for (var rev = 1; rev <= clamped; rev++) {
      final block = _revisionColumnsFor(rev);
      for (final colDef in block) {
        final cid = colDef['id'].toString();
        if (!existingIds.contains(cid)) {
          cols.add(colDef);
          existingIds.add(cid);
          final defaultVal = colDef['type'] == 'status' ? '—' : '';
          for (final r in rows) {
            r.putIfAbsent(cid, () => defaultVal);
          }
        }
      }
    }

    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'columns': cols, 'rows': rows};
      if (_selectedCol >= cols.length && cols.isNotEmpty) {
        _selectedCol = cols.length - 1;
      }
      _syncFormulaBar();
    });
    _saveActiveSheet();
  }

  void _jumpToRevisionColumn(int revNum) {
    final targetId = revNum <= 1 ? 'revision_check' : 'revision_check_$revNum';
    final cols = _columns;
    final idx = cols.indexWhere((c) => (c['id'] ?? '').toString() == targetId);
    if (idx < 0) return;
    _selectCell(_selectedRow, idx);
    double offset = 0;
    for (var i = 0; i < idx; i++) {
      offset += _colWidth(cols[i]);
    }
    if (_hBodyScroll.hasClients) {
      _hBodyScroll.animateTo(
        offset.clamp(0, _hBodyScroll.position.maxScrollExtent),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _insertColumnAtDialog(int insertIdx) async {
    final nameCtrl = TextEditingController();
    var colType = 'text';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Insert Column (${_colLetter(insertIdx)})',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: nameCtrl,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Column Header',
                      hintText: 'e.g. Browser / Build',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: colType,
                    decoration: const InputDecoration(labelText: 'Column Type'),
                    items: const [
                      DropdownMenuItem(value: 'text', child: Text('Text')),
                      DropdownMenuItem(value: 'status', child: Text('Status (Pass/Fail)')),
                      DropdownMenuItem(value: 'priority', child: Text('Priority')),
                      DropdownMenuItem(value: 'severity', child: Text('Severity')),
                    ],
                    onChanged: (v) => setLocal(() => colType = v ?? 'text'),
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
                          final rows = _rows
                              .map((r) => Map<String, dynamic>.from(r))
                              .toList();
                          final cid = 'col_${DateTime.now().millisecondsSinceEpoch}';
                          final clampedIdx = insertIdx.clamp(0, cols.length);
                          cols.insert(clampedIdx, {
                            'id': cid,
                            'label': label,
                            'width': 160,
                            'type': colType,
                          });
                          final defVal = (colType == 'priority' || colType == 'severity')
                              ? 'Medium'
                              : colType == 'status'
                                  ? '—'
                                  : '';
                          for (final r in rows) {
                            r[cid] = defVal;
                          }
                          setState(() {
                            _sheets[_activeSheetIdx] = {
                              ...sheet,
                              'columns': cols,
                              'rows': rows,
                            };
                            _selectedCol = clampedIdx;
                            _syncFormulaBar();
                          });
                          Navigator.of(ctx).pop();
                          _saveActiveSheet();
                        },
                        child: const Text('Insert'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _deleteColumnAt(int colIdx) {
    final sheet = _activeSheet;
    final cols = _columns.map((c) => Map<String, dynamic>.from(c)).toList();
    if (sheet == null || cols.length <= 1 || colIdx < 0 || colIdx >= cols.length) {
      return;
    }
    _pushUndoSnapshot();
    final removedId = (cols[colIdx]['id'] ?? '').toString();
    cols.removeAt(colIdx);
    final rows = _rows.map((r) {
      final copy = Map<String, dynamic>.from(r);
      copy.remove(removedId);
      return copy;
    }).toList();
    setState(() {
      _sheets[_activeSheetIdx] = {...sheet, 'columns': cols, 'rows': rows};
      if (_selectedCol >= cols.length) _selectedCol = cols.length - 1;
      _syncFormulaBar();
    });
    _saveActiveSheet();
  }

  Future<void> _showGridContextMenu(
    Offset globalPos, {
    required String targetType,
    int? rowIdx,
    int? colIdx,
    required bool canEdit,
  }) async {
    final r = rowIdx ?? _selectedRow;
    final c = colIdx ?? _selectedCol;
    final items = <PopupMenuEntry<String>>[];

    if (targetType == 'cell') {
      final col = (c >= 0 && c < _columns.length) ? _columns[c] : null;
      final isImgCol = col != null && _isImageColumn(col);
      final cellVal = (col != null && r >= 0 && r < _rows.length)
          ? (_rows[r][col['id']] ?? '').toString()
          : '';
      final hasImg = _isImageValue(cellVal);

      if (canEdit) {
        items.addAll([
          if (isImgCol || _targetEvidenceColForRow(r, c) != null) ...[
            const PopupMenuItem(
              value: 'insert_img',
              height: 34,
              child: Text('Insert / Upload Evidence Image', style: TextStyle(fontSize: 12.5)),
            ),
            const PopupMenuItem(
              value: 'paste_img',
              height: 34,
              child: Text('Paste Screenshot Image', style: TextStyle(fontSize: 12.5)),
            ),
          ],
          if (isImgCol || hasImg)
            PopupMenuItem(
              value: 'view_img',
              height: 34,
              child: Text(
                hasImg ? 'Preview / Manage Evidence' : 'Open Evidence Studio',
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          if (isImgCol || hasImg || _targetEvidenceColForRow(r, c) != null)
            const PopupMenuDivider(height: 6),
          const PopupMenuItem(value: 'row_above', height: 34, child: Text('Insert Row Above', style: TextStyle(fontSize: 12.5))),
          const PopupMenuItem(value: 'row_below', height: 34, child: Text('Insert Row Below', style: TextStyle(fontSize: 12.5))),
          const PopupMenuItem(value: 'col_left', height: 34, child: Text('Insert Column Left', style: TextStyle(fontSize: 12.5))),
          const PopupMenuItem(value: 'col_right', height: 34, child: Text('Insert Column Right', style: TextStyle(fontSize: 12.5))),
          const PopupMenuDivider(height: 6),
        ]);
      } else if (hasImg || isImgCol) {
        items.add(
          const PopupMenuItem(
            value: 'view_img',
            height: 34,
            child: Text('Preview Evidence Image', style: TextStyle(fontSize: 12.5)),
          ),
        );
      }
      items.addAll([
        const PopupMenuItem(value: 'copy', height: 34, child: Text('Copy Cell', style: TextStyle(fontSize: 12.5))),
        if (canEdit) ...const [
          PopupMenuItem(value: 'cut', height: 34, child: Text('Cut Cell', style: TextStyle(fontSize: 12.5))),
          PopupMenuItem(value: 'paste', height: 34, child: Text('Paste Cell', style: TextStyle(fontSize: 12.5))),
          PopupMenuItem(value: 'clear', height: 34, child: Text('Clear Cell', style: TextStyle(fontSize: 12.5))),
          PopupMenuDivider(height: 6),
          PopupMenuItem(value: 'del_row', height: 34, child: Text('Delete Row', style: TextStyle(fontSize: 12.5, color: AppColors.danger))),
        ],
      ]);
    } else if (targetType == 'row') {
      if (canEdit) {
        items.addAll(const [
          PopupMenuItem(value: 'fit_row', height: 34, child: Text('Auto-fit Row Height', style: TextStyle(fontSize: 12.5))),
          PopupMenuDivider(height: 6),
          PopupMenuItem(value: 'row_above', height: 34, child: Text('Insert Row Above', style: TextStyle(fontSize: 12.5))),
          PopupMenuItem(value: 'row_below', height: 34, child: Text('Insert Row Below', style: TextStyle(fontSize: 12.5))),
          PopupMenuDivider(height: 6),
          PopupMenuItem(value: 'del_row', height: 34, child: Text('Delete Row', style: TextStyle(fontSize: 12.5, color: AppColors.danger))),
        ]);
      }
    } else if (targetType == 'col') {
      if (canEdit) {
        items.addAll(const [
          PopupMenuItem(value: 'col_color', height: 34, child: Text('Column & Header Colors...', style: TextStyle(fontSize: 12.5))),
          PopupMenuItem(value: 'fit_col', height: 34, child: Text('Auto-fit Column Width', style: TextStyle(fontSize: 12.5))),
          PopupMenuDivider(height: 6),
          PopupMenuItem(value: 'col_left', height: 34, child: Text('Insert Column Left', style: TextStyle(fontSize: 12.5))),
          PopupMenuItem(value: 'col_right', height: 34, child: Text('Insert Column Right', style: TextStyle(fontSize: 12.5))),
          PopupMenuDivider(height: 6),
          PopupMenuItem(value: 'sort_az', height: 34, child: Text('Sort A → Z', style: TextStyle(fontSize: 12.5))),
          PopupMenuItem(value: 'sort_za', height: 34, child: Text('Sort Z → A', style: TextStyle(fontSize: 12.5))),
          PopupMenuDivider(height: 6),
          PopupMenuItem(value: 'del_col', height: 34, child: Text('Delete Column', style: TextStyle(fontSize: 12.5, color: AppColors.danger))),
        ]);
      }
    }

    if (items.isEmpty) return;
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPos.dx,
        globalPos.dy,
        globalPos.dx + 1,
        globalPos.dy + 1,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      items: items,
    );
    if (action == null) return;
    _selectCell(r, c);
    switch (action) {
      case 'col_color':
        await _openColumnColorDialog(c);
      case 'fit_row':
        _clearCustomRowHeight(r);
      case 'fit_col':
        _autoFitColumn(c);
      case 'insert_img':
        final targetCol = _targetEvidenceColForRow(r, c) ?? c;
        await _pickAndInsertImageForCell(r, targetCol);
      case 'paste_img':
        final targetCol = _targetEvidenceColForRow(r, c) ?? c;
        _selectCell(r, targetCol);
        await _pasteToSelectedCell(tryImageFirst: true);
      case 'view_img':
        await _openEvidenceDialog(r, c, canEdit: canEdit);
      case 'row_above':
        _addRows(1, insertAt: r);
      case 'row_below':
        _addRows(1, insertAt: r + 1);
      case 'col_left':
        await _insertColumnAtDialog(c);
      case 'col_right':
        await _insertColumnAtDialog(c + 1);
      case 'copy':
        await _copySelectedCell();
      case 'cut':
        await _cutSelectedCell();
      case 'paste':
        await _pasteToSelectedCell();
      case 'clear':
        final cols = _columns;
        if (c < cols.length) {
          _updateCellValue(r, (cols[c]['id'] ?? '').toString(), '');
        }
      case 'del_row':
        _deleteSelectedRow();
      case 'del_col':
        _deleteColumnAt(c);
      case 'sort_az':
        _sortBySelectedColumn(ascending: true);
      case 'sort_za':
        _sortBySelectedColumn(ascending: false);
    }
  }

  Future<void> _openRevisionManagerDialog(bool canEdit) async {
    final existing = _revisionNumbers;
    var targetCount = existing.isEmpty ? 1 : existing.last;
    final countCtrl = TextEditingController(text: '$targetCount');

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final revNums = _revisionNumbers;
          final rows = _rows;
          return Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620, maxHeight: 560),
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.primarySoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.history_edu_outlined,
                            color: AppColors.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Revisions & Live Update Summary',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              Text(
                                'Configure N revisions (1st, 2nd, ..., Nth) and track pass/fail updates.',
                                style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (canEdit)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.canvas,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          children: [
                            const Text(
                              'Total Revisions (N):',
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(width: 10),
                            IconButton(
                              onPressed: targetCount > 1
                                  ? () {
                                      setLocal(() {
                                        targetCount--;
                                        countCtrl.text = '$targetCount';
                                      });
                                    }
                                  : null,
                              icon: const Icon(Icons.remove_circle_outline, size: 20),
                            ),
                            SizedBox(
                              width: 58,
                              child: TextField(
                                controller: countCtrl,
                                textAlign: TextAlign.center,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(vertical: 8),
                                ),
                                onChanged: (v) {
                                  final parsed = int.tryParse(v.trim());
                                  if (parsed != null) {
                                    targetCount = parsed.clamp(1, 20);
                                  }
                                },
                              ),
                            ),
                            IconButton(
                              onPressed: targetCount < 20
                                  ? () {
                                      setLocal(() {
                                        targetCount++;
                                        countCtrl.text = '$targetCount';
                                      });
                                    }
                                  : null,
                              icon: const Icon(Icons.add_circle_outline, size: 20),
                            ),
                            const Spacer(),
                            ElevatedButton.icon(
                              onPressed: () {
                                final parsed = int.tryParse(countCtrl.text.trim());
                                _setRevisionCount((parsed ?? targetCount).clamp(1, 20));
                                setLocal(() {});
                              },
                              icon: const Icon(Icons.check, size: 16),
                              label: const Text('Apply N Revisions'),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 14),
                    Expanded(
                      child: revNums.isEmpty
                          ? const Center(
                              child: Text(
                                'No revision columns yet. Click "Apply N Revisions" above to generate them.',
                                style: TextStyle(color: AppColors.textSecondary),
                              ),
                            )
                          : ListView.separated(
                              itemCount: revNums.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (_, idx) {
                                final rev = revNums[idx];
                                final colId = rev <= 1 ? 'revision_check' : 'revision_check_$rev';
                                var pass = 0;
                                var fail = 0;
                                var blocked = 0;
                                var pending = 0;
                                for (final r in rows) {
                                  final v = (r[colId] ?? '').toString().toLowerCase().trim();
                                  if (v == 'pass') {
                                    pass++;
                                  } else if (v == 'fail') {
                                    fail++;
                                  } else if (v == 'blocked' || v == 'in progress') {
                                    blocked++;
                                  } else {
                                    pending++;
                                  }
                                }
                                final executed = pass + fail + blocked;
                                final pct = executed > 0 ? ((pass * 100) / executed).round() : 0;

                                return Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: AppColors.border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(
                                            '${_ordinal(rev)} Revision Check',
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          StatusBadge(
                                            label: '$pct% Pass',
                                            tone: fail > 0 ? BadgeTone.warning : BadgeTone.success,
                                          ),
                                          const Spacer(),
                                          OutlinedButton.icon(
                                            onPressed: () {
                                              Navigator.of(ctx).pop();
                                              _jumpToRevisionColumn(rev);
                                            },
                                            icon: const Icon(Icons.arrow_forward, size: 14),
                                            label: const Text('Go to Column'),
                                            style: OutlinedButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              textStyle: const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 6,
                                        children: [
                                          StatusBadge(label: 'Pass: $pass', tone: BadgeTone.success),
                                          StatusBadge(label: 'Fail: $fail', tone: BadgeTone.danger),
                                          StatusBadge(label: 'In Progress/Blocked: $blocked', tone: BadgeTone.warning),
                                          StatusBadge(label: 'Pending: $pending', tone: BadgeTone.neutral),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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
                          final cols = standardTestCaseColumns;
                          final initialRows = List.generate(
                            200,
                            (i) => _buildEmptyRow(i, cols),
                          );
                          await dio.post(
                            '/admin/projects/${widget.projectId}/sheets',
                            data: {
                              'sheet_name': name,
                              'columns': cols,
                              'rows': initialRows,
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

  Future<void> _raiseTicketForFailedRow(int rowIdx) async {
    final rows = _rows;
    final cols = _columns;
    if (rowIdx < 0 || rowIdx >= rows.length) return;
    final row = rows[rowIdx];
    final statusCol = cols.where((c) => c['type'] == 'status').firstOrNull;
    final statusColId = (statusCol?['id'] ?? 'status').toString();
    final rowStatus = (row[statusColId] ?? '').toString();
    final isRec = _isRecommendStatus(rowStatus);
    final title = (row['test_scenario'] ??
            row['title'] ??
            row['test_case'] ??
            '${isRec ? 'Recommendation' : 'Failed QA Test Case'} #${rowIdx + 1}')
        .toString()
        .trim();
    final severity = (row['severity'] ?? row['priority'] ?? 'High').toString();
    final evidence = (row['test_evidence'] ?? row['col_screenshot'] ?? '').toString().trim();
    final hasImageEvidence = _isImageValue(evidence);
    final extraEvidenceNote =
        (!hasImageEvidence && evidence.isNotEmpty) ? '\nEvidence Note: $evidence' : '';

    try {
      final dio = ref.read(dioClientProvider).dio;
      final mod = (row['module'] ?? row['col_module'] ?? '').toString().trim();
      final res = await dio.post<Map<String, dynamic>>('/admin/tickets', data: {
        'title': title.isEmpty
            ? '${isRec ? 'Recommendation' : 'Failed Test Case'} #${rowIdx + 1}'
            : title,
        'description':
            'Expected: ${row['expected_result'] ?? '—'}\nActual: ${row['actual_result'] ?? '—'}\nSteps: ${row['test_steps'] ?? '—'}$extraEvidenceNote',
        'project_id': int.tryParse(widget.projectId),
        if (mod.isNotEmpty) 'module': mod,
        'severity': severity,
        'priority': severity,
        'type': isRec ? 'Recommendation' : 'Bug',
        if (hasImageEvidence) 'attachments': [evidence],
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
    buffer.writeln(
      cols
          .map((c) => '"${(c['label'] ?? '').toString().replaceAll('"', '""')}"')
          .join(','),
    );
    for (final r in rows) {
      buffer.writeln(
        cols
            .map((c) => '"${(r[c['id']] ?? '').toString().replaceAll('"', '""')}"')
            .join(','),
      );
    }
    Clipboard.setData(ClipboardData(text: buffer.toString()));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Exported ${rows.length} rows as CSV to clipboard.'),
        behavior: SnackBarBehavior.floating,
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
    final gridBorder =
        isDark ? const Color(0xFF475569) : const Color(0xFF94A3B8);
    final headerGridBorder = const Color(0xFF64748B);
    final primaryInk = isDark ? Colors.white : AppColors.textPrimary;

    final projectsBase = RoleRoutes.getRolePath('/projects', role);
    final projName = (_project['name'] ?? 'TESTING').toString();
    final projCode = (_project['project_code'] ?? 'PRJ').toString();
    final cols = _columns;
    final rows = _rows;

    var passed = 0;
    var failed = 0;
    var recommended = 0;
    var totalExecuted = 0;
    int? firstIssueWithoutTicket;
    var firstIssueIsRecommend = false;
    final statusCol = cols.where((c) => c['type'] == 'status').firstOrNull;
    final statusColId = (statusCol?['id'] ?? 'status').toString();
    for (var i = 0; i < rows.length; i++) {
      final v = (rows[i][statusColId] ?? '').toString().trim().toLowerCase();
      if (v == 'pass') {
        passed++;
        totalExecuted++;
      } else if (_isFailStatus(v)) {
        failed++;
        totalExecuted++;
        final defId = (rows[i]['defect_id'] ?? '').toString().trim();
        if (defId.isEmpty && firstIssueWithoutTicket == null) {
          firstIssueWithoutTicket = i;
          firstIssueIsRecommend = false;
        }
      } else if (_isRecommendStatus(v)) {
        recommended++;
        totalExecuted++;
        final defId = (rows[i]['defect_id'] ?? '').toString().trim();
        if (defId.isEmpty && firstIssueWithoutTicket == null) {
          firstIssueWithoutTicket = i;
          firstIssueIsRecommend = true;
        }
      } else if (v == 'blocked' || v == 'in progress') {
        totalExecuted++;
      }
    }
    final passPct = totalExecuted > 0 ? ((passed * 100) / totalExecuted).round() : 0;
    final issuesCount = _projectTickets.isNotEmpty
        ? _projectTickets.length
        : (failed + recommended);

    final activeColId = _selectedCol < cols.length
        ? (cols[_selectedCol]['id'] ?? '').toString()
        : '';
    final activeFmt =
        activeColId.isNotEmpty ? _cellFormat(_selectedRow, activeColId) : const {};
    final activeFontSize = (activeFmt['fontSize'] as num?)?.toInt() ?? 12;

    final rowNumColWidth = 50 * _zoom;
    final headerHeight = 26.0 + 36.0;

    return Scaffold(
      backgroundColor: canvas,
      body: SafeArea(
        child: Focus(
          focusNode: _gridFocus,
          onKeyEvent: (_, ev) => _handleGridKey(ev, canEdit),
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
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: _saving
                                      ? AppColors.primarySoft
                                      : const Color(0xFFECFDF5),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: _saving
                                        ? AppColors.primaryBorder
                                        : const Color(0xFFA7F3D0),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _saving
                                          ? Icons.sync
                                          : Icons.cloud_done_outlined,
                                      size: 13,
                                      color: _saving
                                          ? AppColors.primary
                                          : AppColors.success,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _saving ? 'Saving...' : 'Synced',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: _saving
                                            ? AppColors.primary
                                            : AppColors.success,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            (_activeSheet?['sheet_name'] ?? 'Test Execution Sheet')
                                .toString(),
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 18),
                      StatusBadge(label: '• Pass: $passPct%', tone: BadgeTone.success),
                      const SizedBox(width: 8),
                      StatusBadge(label: '• Issues: $issuesCount', tone: BadgeTone.danger),
                      if (recommended > 0) ...[
                        const SizedBox(width: 8),
                        StatusBadge(
                          label: '• Recommend: $recommended',
                          tone: BadgeTone.warning,
                        ),
                      ],
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => _openRevisionManagerDialog(canEdit),
                        child: StatusBadge(
                          label: 'Revisions: ${_revisionNumbers.length}',
                          tone: BadgeTone.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (firstIssueWithoutTicket != null)
                        ElevatedButton.icon(
                          onPressed: () =>
                              _raiseTicketForFailedRow(firstIssueWithoutTicket!),
                          icon: Icon(
                            firstIssueIsRecommend
                                ? Icons.lightbulb_outline
                                : Icons.bug_report_outlined,
                            size: 15,
                          ),
                          label: Text(
                            firstIssueIsRecommend ? 'Raise Recommend' : 'Raise Ticket',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: firstIssueIsRecommend
                                ? AppColors.warning
                                : AppColors.danger,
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
                          PopupMenuButton<String>(
                            tooltip: 'Font Family',
                            initialValue: (activeFmt['fontFamily'] ?? 'Arial').toString(),
                            onSelected: (f) => _updateSelectedFormatting({'fontFamily': f}),
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'Arial', child: Text('Arial')),
                              PopupMenuItem(value: 'Roboto', child: Text('Roboto')),
                              PopupMenuItem(value: 'Courier New', child: Text('Courier New')),
                              PopupMenuItem(value: 'Georgia', child: Text('Georgia')),
                            ],
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(color: border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    (activeFmt['fontFamily'] ?? 'Arial').toString(),
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(Icons.arrow_drop_down, size: 15),
                                ],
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
                            tooltip: 'Text Color (Cell / Row / Column)',
                            onSelected: (c) => _updateSelectedFormatting({'color': c}),
                            itemBuilder: (_) => [
                              PopupMenuItem<int>(
                                enabled: false,
                                child: SizedBox(
                                  width: 220,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text(
                                        'Text Color (Cell / Row / Col)',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: _textPalette
                                            .map(
                                              (col) => InkWell(
                                                onTap: () {
                                                  Navigator.of(context).pop();
                                                  _updateSelectedFormatting({
                                                    'color': col.toARGB32(),
                                                  });
                                                },
                                                child: Container(
                                                  width: 22,
                                                  height: 22,
                                                  decoration: BoxDecoration(
                                                    color: col,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: col == Colors.white
                                                          ? AppColors.border
                                                          : Colors.transparent,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            )
                                            .toList(),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                            child: const Padding(
                              padding: EdgeInsets.all(6),
                              child: Icon(Icons.format_color_text, size: 17),
                            ),
                          ),
                          PopupMenuButton<int>(
                            tooltip: 'Fill Color (Cell / Row / Column / Header)',
                            onSelected: (c) => _updateSelectedFormatting({'bgColor': c}),
                            itemBuilder: (_) => [
                              PopupMenuItem<int>(
                                enabled: false,
                                child: SizedBox(
                                  width: 244,
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text(
                                        'Fill Color (Cell / Row / Column)',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: _fillPalette
                                            .map(
                                              (col) => InkWell(
                                                onTap: () {
                                                  Navigator.of(context).pop();
                                                  final isClear = col == Colors.transparent;
                                                  final isDarkFill = !isClear &&
                                                      col.computeLuminance() < 0.35;
                                                  _updateSelectedFormatting({
                                                    'bgColor':
                                                        isClear ? null : col.toARGB32(),
                                                    if (isDarkFill) 'color': 0xFFFFFFFF,
                                                    if (isClear) 'color': null,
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
                                                  child: col == Colors.transparent
                                                      ? const Icon(
                                                          Icons.block,
                                                          size: 13,
                                                          color: AppColors.textMuted,
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            )
                                            .toList(),
                                      ),
                                      const Divider(height: 16),
                                      const Text(
                                        'Column Header Bar Color (Active / All)',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: _headerPalette
                                            .map(
                                              (col) => InkWell(
                                                onTap: () {
                                                  Navigator.of(context).pop();
                                                  _setColumnHeaderColor(
                                                    _selectedCol,
                                                    col,
                                                    applyToAll: _fullSheetSelected,
                                                  );
                                                },
                                                child: Container(
                                                  width: 22,
                                                  height: 22,
                                                  decoration: BoxDecoration(
                                                    color: col,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(color: border),
                                                  ),
                                                ),
                                              ),
                                            )
                                            .toList(),
                                      ),
                                      const SizedBox(height: 8),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton(
                                          onPressed: () {
                                            Navigator.of(context).pop();
                                            _openColumnColorDialog(_selectedCol);
                                          },
                                          style: TextButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 2,
                                            ),
                                            minimumSize: const Size(0, 26),
                                          ),
                                          child: const Text(
                                            'More Column Options...',
                                            style: TextStyle(fontSize: 11.5),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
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
                            tooltip: 'Align Top',
                            icon: Icons.vertical_align_top,
                            active: activeFmt['verticalAlign'] == 'top',
                            onTap: () => _updateSelectedFormatting({'verticalAlign': 'top'}),
                          ),
                          _ToolIconBtn(
                            tooltip: 'Align Middle',
                            icon: Icons.vertical_align_center,
                            active: (activeFmt['verticalAlign'] ?? 'middle') == 'middle',
                            onTap: () => _updateSelectedFormatting({'verticalAlign': 'middle'}),
                          ),
                          _ToolIconBtn(
                            tooltip: 'Align Bottom',
                            icon: Icons.vertical_align_bottom,
                            active: activeFmt['verticalAlign'] == 'bottom',
                            onTap: () => _updateSelectedFormatting({'verticalAlign': 'bottom'}),
                          ),
                          _ToolIconBtn(
                            tooltip: 'Wrap Text (Auto-fit Rows)',
                            icon: Icons.wrap_text,
                            active: activeFmt['wrap'] == true,
                            onTap: () => _toggleFormatFlag('wrap'),
                          ),
                          _ToolIconBtn(
                            tooltip: 'Clear Formatting',
                            icon: Icons.format_clear,
                            onTap: _clearSelectedFormatting,
                          ),
                          _ToolDivider(border),
                          _ToolIconBtn(
                            tooltip: 'Copy Cell (Ctrl+C)',
                            icon: Icons.copy_outlined,
                            onTap: _copySelectedCell,
                          ),
                          _ToolIconBtn(
                            tooltip: 'Cut Cell (Ctrl+X)',
                            icon: Icons.content_cut_outlined,
                            onTap: _cutSelectedCell,
                          ),
                          _ToolIconBtn(
                            tooltip: 'Paste Cell / Image (Ctrl+V)',
                            icon: Icons.paste_outlined,
                            onTap: _pasteToSelectedCell,
                          ),
                          if (canEdit)
                            _ToolIconBtn(
                              tooltip: 'Insert Test Evidence Image',
                              icon: Icons.add_photo_alternate_outlined,
                              onTap: () {
                                final targetCol = _targetEvidenceColForRow(
                                      _selectedRow,
                                      _selectedCol,
                                    ) ??
                                    _selectedCol;
                                _openEvidenceDialog(
                                  _selectedRow,
                                  targetCol,
                                  canEdit: canEdit,
                                );
                              },
                            ),
                          _ToolIconBtn(
                            tooltip: 'Sort Column A-Z',
                            icon: Icons.sort_by_alpha,
                            onTap: () => _sortBySelectedColumn(ascending: true),
                          ),
                          _ToolDivider(border),
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  borderRadius: const BorderRadius.horizontal(
                                    left: Radius.circular(7),
                                  ),
                                  onTap: () => _addRowsFromInput(_rowsToAddCtrl.text),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 6,
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.add, size: 15),
                                        const SizedBox(width: 3),
                                        Text(
                                          'Row',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: primaryInk,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                Container(width: 1, height: 22, color: border),
                                SizedBox(
                                  width: 48,
                                  child: TextField(
                                    controller: _rowsToAddCtrl,
                                    textAlign: TextAlign.center,
                                    keyboardType: TextInputType.number,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: primaryInk,
                                    ),
                                    decoration: const InputDecoration(
                                      isDense: true,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      filled: false,
                                      contentPadding: EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 6,
                                      ),
                                    ),
                                    onSubmitted: (v) => _addRowsFromInput(v),
                                  ),
                                ),
                              ],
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
                      if (_findQuery.isNotEmpty) ...[
                        StatusBadge(
                          label: '${_countFindMatches()} matches',
                          tone: BadgeTone.primary,
                        ),
                        const SizedBox(width: 8),
                      ],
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
                      child: ValueListenableBuilder<_SheetSelection>(
                        valueListenable: _selectionNotifier,
                        builder: (_, sel, _) => Text(
                          _selectionLabel(sel),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: primaryInk,
                          ),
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
                          if (val == _imageFormulaPlaceholder) return;
                          if (val.contains('\t')) {
                            _applyPastedText(
                              val,
                              startRow: _selectedRow,
                              startCol: _selectedCol,
                            );
                            return;
                          }
                          if (_selectedRow < rows.length && _selectedCol < cols.length) {
                            final colId = (cols[_selectedCol]['id'] ?? '').toString();
                            final existing = (rows[_selectedRow][colId] ?? '').toString();
                            if (existing.trim().toLowerCase().startsWith('data:image/') &&
                                val.startsWith('📷 [Image Evidence]')) {
                              return;
                            }
                            _updateCellValue(_selectedRow, colId, val, recordUndo: false);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // Above-Grid Cell / Row / Column / Revision Quick Action Bar
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: canvas,
                  border: Border(bottom: BorderSide(color: border)),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: constraints.maxWidth),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ValueListenableBuilder<_SheetSelection>(
                                valueListenable: _selectionNotifier,
                                builder: (_, sel, _) => StatusBadge(
                                  label: sel.fullSheet ||
                                          sel.fullRow != null ||
                                          sel.fullCol != null
                                      ? _selectionLabel(sel)
                                      : 'Cell ${_selectionLabel(sel)}',
                                  tone: BadgeTone.primary,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: surface,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: border),
                                ),
                                child: Text(
                                  '${rows.length} Rows × ${cols.length} Cols',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: primaryInk,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(width: 14),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (canEdit) ...[
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      _addRows(1, insertAt: _selectedRow + 1),
                                  icon: const Icon(Icons.add, size: 15),
                                  label: const Text('Row Below'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: primaryInk,
                                    backgroundColor: surface,
                                    side: BorderSide(color: border),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton.icon(
                                  onPressed: () =>
                                      _insertColumnAtDialog(_selectedCol + 1),
                                  icon: const Icon(
                                    Icons.view_column_outlined,
                                    size: 15,
                                  ),
                                  label: const Text('Column Right'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: primaryInk,
                                    backgroundColor: surface,
                                    side: BorderSide(color: border),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    if (_selectedRow > 0 &&
                                        _selectedRow < rows.length &&
                                        _selectedCol < cols.length) {
                                      final colId =
                                          (cols[_selectedCol]['id'] ?? '')
                                              .toString();
                                      final aboveVal =
                                          (rows[_selectedRow - 1][colId] ?? '')
                                              .toString();
                                      _formulaCtrl.text = aboveVal;
                                      _updateCellValue(
                                        _selectedRow,
                                        colId,
                                        aboveVal,
                                      );
                                    }
                                  },
                                  icon: const Icon(Icons.south, size: 14),
                                  label: const Text('Fill Above'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: primaryInk,
                                    backgroundColor: surface,
                                    side: BorderSide(color: border),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton.icon(
                                  onPressed: _clearCurrentSelection,
                                  icon: const Icon(
                                    Icons.backspace_outlined,
                                    size: 14,
                                  ),
                                  label: const Text('Clear Cell'),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: primaryInk,
                                    backgroundColor: surface,
                                    side: BorderSide(color: border),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton.icon(
                                  onPressed: () {
                                    final cur = _revisionNumbers.isEmpty
                                        ? 0
                                        : _revisionNumbers.last;
                                    _setRevisionCount(cur + 1);
                                    _jumpToRevisionColumn(cur + 1);
                                  },
                                  icon: const Icon(Icons.playlist_add, size: 15),
                                  label: Text(
                                    '+ ${_ordinal((_revisionNumbers.isEmpty ? 0 : _revisionNumbers.last) + 1)} Revision',
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primary,
                                    backgroundColor: AppColors.primarySoft,
                                    side: const BorderSide(
                                      color: AppColors.primaryBorder,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              ElevatedButton.icon(
                                onPressed: () =>
                                    _openRevisionManagerDialog(canEdit),
                                icon: const Icon(
                                  Icons.history_edu_outlined,
                                  size: 15,
                                ),
                                label: Text(
                                  'Revisions (${_revisionNumbers.length})',
                                ),
                                style: ElevatedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  textStyle: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Frozen-Header & Frozen-Row-Number Excel Spreadsheet Grid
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
                        : Column(
                            children: [
                              // Top Frozen Header Row (Corner + Horizontal Scrollable Column Headers)
                              SizedBox(
                                height: headerHeight,
                                child: Row(
                                  children: [
                                    GestureDetector(
                                      onTap: _selectEntireSheet,
                                      child: Column(
                                        children: [
                                          _GridCellBox(
                                            width: rowNumColWidth,
                                            height: 26,
                                            bg: canvas,
                                            borderColor: headerGridBorder,
                                            child: const SizedBox.shrink(),
                                          ),
                                          _GridCellBox(
                                            width: rowNumColWidth,
                                            height: 36,
                                            bg: _headerBlueDefault,
                                            borderColor: Colors.white.withValues(alpha: 0.4),
                                            child: const Center(
                                              child: Text(
                                                '#',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w800,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      child: SingleChildScrollView(
                                        controller: _hHeaderScroll,
                                        scrollDirection: Axis.horizontal,
                                        child: ValueListenableBuilder<_SheetSelection>(
                                          valueListenable: _selectionNotifier,
                                          builder: (_, sel, _) => Row(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              for (var c = 0; c < cols.length; c++)
                                                SizedBox(
                                                  width: _colWidth(cols[c]),
                                                  height: headerHeight,
                                                  child: Stack(
                                                    children: [
                                                      Column(
                                                        children: [
                                                          GestureDetector(
                                                            onTap: () => _selectEntireCol(c),
                                                            onDoubleTap: () => _autoFitColumn(
                                                              c,
                                                              expandIfAlreadyFitting: true,
                                                            ),
                                                            onSecondaryTapDown: (d) =>
                                                                _showGridContextMenu(
                                                              d.globalPosition,
                                                              targetType: 'col',
                                                              colIdx: c,
                                                              canEdit: canEdit,
                                                            ),
                                                            onLongPressStart: (d) =>
                                                                _showGridContextMenu(
                                                              d.globalPosition,
                                                              targetType: 'col',
                                                              colIdx: c,
                                                              canEdit: canEdit,
                                                            ),
                                                            child: _GridCellBox(
                                                              width: _colWidth(cols[c]),
                                                              height: 26,
                                                              bg: (sel.fullSheet || sel.fullCol == c)
                                                                  ? AppColors.primary
                                                                  : sel.col == c
                                                                      ? AppColors.primarySoft
                                                                      : canvas,
                                                              borderColor: headerGridBorder,
                                                              child: Center(
                                                                child: Text(
                                                                  _colLetter(c),
                                                                  style: TextStyle(
                                                                    fontSize: 11,
                                                                    fontWeight: FontWeight.w700,
                                                                    color: (sel.fullSheet ||
                                                                            sel.fullCol == c)
                                                                        ? Colors.white
                                                                        : sel.col == c
                                                                            ? AppColors.primary
                                                                            : AppColors.textSecondary,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                          GestureDetector(
                                                            onTap: () => _selectEntireCol(c),
                                                            onDoubleTap: () => _autoFitColumn(
                                                              c,
                                                              expandIfAlreadyFitting: true,
                                                            ),
                                                            onSecondaryTapDown: (d) =>
                                                                _showGridContextMenu(
                                                              d.globalPosition,
                                                              targetType: 'col',
                                                              colIdx: c,
                                                              canEdit: canEdit,
                                                            ),
                                                            child: Builder(
                                                              builder: (_) {
                                                                final headerBg = cols[c]['headerBg'] is int
                                                                    ? Color(cols[c]['headerBg'] as int)
                                                                    : _headerBlueDefault;
                                                                final isLightHeader =
                                                                    headerBg.computeLuminance() > 0.55;
                                                                final headerFg = cols[c]['headerColor'] is int
                                                                    ? Color(cols[c]['headerColor'] as int)
                                                                    : (isLightHeader
                                                                        ? primaryInk
                                                                        : Colors.white);
                                                                final isColSel = sel.fullSheet || sel.fullCol == c;
                                                                return _GridCellBox(
                                                                  width: _colWidth(cols[c]),
                                                                  height: 36,
                                                                  bg: isColSel
                                                                      ? Color.lerp(headerBg, Colors.black, 0.14) ?? headerBg
                                                                      : headerBg,
                                                                  borderColor: isColSel
                                                                      ? Colors.white
                                                                      : (isLightHeader
                                                                          ? headerGridBorder
                                                                          : Colors.white.withValues(alpha: 0.45)),
                                                                  borderWidth: isColSel ? 1.5 : 1,
                                                                  padding: const EdgeInsets.symmetric(
                                                                    horizontal: 10,
                                                                  ),
                                                                  child: Align(
                                                                    alignment: Alignment.centerLeft,
                                                                    child: Text(
                                                                      (cols[c]['label'] ?? '').toString(),
                                                                      overflow: TextOverflow.ellipsis,
                                                                      style: TextStyle(
                                                                        fontSize: 12,
                                                                        fontWeight: FontWeight.w700,
                                                                        color: headerFg,
                                                                      ),
                                                                    ),
                                                                  ),
                                                                );
                                                              },
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                      Positioned(
                                                        top: 0,
                                                        bottom: 0,
                                                        right: 0,
                                                        width: 9,
                                                        child: MouseRegion(
                                                          cursor: SystemMouseCursors.resizeColumn,
                                                          child: GestureDetector(
                                                            behavior: HitTestBehavior.translucent,
                                                            onDoubleTap: () => _autoFitColumn(
                                                              c,
                                                              expandIfAlreadyFitting: true,
                                                            ),
                                                            onHorizontalDragUpdate: (d) =>
                                                                _resizeColumn(c, d.delta.dx),
                                                            onHorizontalDragEnd: (_) {
                                                              if (canEdit) _scheduleSave();
                                                            },
                                                            child: Align(
                                                              alignment: Alignment.centerRight,
                                                              child: Container(
                                                                width: 2,
                                                                margin: const EdgeInsets.symmetric(
                                                                  vertical: 6,
                                                                ),
                                                                color: AppColors.border
                                                                    .withValues(alpha: 0.55),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),

                              // Frozen Left Row Numbers + Scrollable Spreadsheet Body
                              Expanded(
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: rowNumColWidth,
                                      child: ListView.builder(
                                        controller: _vRowNumScroll,
                                        itemCount: rows.length,
                                        itemExtentBuilder: (index, _) =>
                                            _rowHeight(index, cols, rows),
                                        addAutomaticKeepAlives: false,
                                        itemBuilder: (_, r) {
                                          final rHeight = _rowHeight(r, cols, rows);
                                          return _RowSelectionBuilder(
                                            rowIdx: r,
                                            selection: _selectionNotifier,
                                            builder: (_, sel) => SizedBox(
                                              width: rowNumColWidth,
                                              height: rHeight,
                                              child: Stack(
                                                children: [
                                                  GestureDetector(
                                                    onTap: () => _selectEntireRow(r),
                                                    onDoubleTap: () => _clearCustomRowHeight(r),
                                                    onSecondaryTapDown: (d) =>
                                                        _showGridContextMenu(
                                                      d.globalPosition,
                                                      targetType: 'row',
                                                      rowIdx: r,
                                                      canEdit: canEdit,
                                                    ),
                                                    onLongPressStart: (d) =>
                                                        _showGridContextMenu(
                                                      d.globalPosition,
                                                      targetType: 'row',
                                                      rowIdx: r,
                                                      canEdit: canEdit,
                                                    ),
                                                    child: _GridCellBox(
                                                      width: rowNumColWidth,
                                                      height: rHeight,
                                                      bg: (sel.fullSheet ||
                                                              sel.fullRow == r ||
                                                              sel.row == r)
                                                          ? AppColors.primary
                                                          : canvas,
                                                      borderColor: headerGridBorder,
                                                      child: Center(
                                                        child: Text(
                                                          '${r + 1}',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            fontWeight: FontWeight.w700,
                                                            color: (sel.fullSheet ||
                                                                    sel.fullRow == r ||
                                                                    sel.row == r)
                                                                ? Colors.white
                                                                : AppColors.textSecondary,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  Positioned(
                                                    left: 0,
                                                    right: 0,
                                                    bottom: 0,
                                                    height: 6,
                                                    child: MouseRegion(
                                                      cursor: SystemMouseCursors.resizeRow,
                                                      child: GestureDetector(
                                                        behavior: HitTestBehavior.translucent,
                                                        onDoubleTap: () =>
                                                            _clearCustomRowHeight(r),
                                                        onVerticalDragUpdate: (d) =>
                                                            _resizeRow(r, d.delta.dy),
                                                        onVerticalDragEnd: (_) {
                                                          if (canEdit) _scheduleSave();
                                                        },
                                                        child: const SizedBox.expand(),
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    Expanded(
                                      child: SingleChildScrollView(
                                        controller: _hBodyScroll,
                                        scrollDirection: Axis.horizontal,
                                        child: SizedBox(
                                          width: cols.fold<double>(
                                            0,
                                            (sum, c) => sum + _colWidth(c),
                                          ),
                                          child: RepaintBoundary(
                                            child: ListView.builder(
                                              controller: _vBodyScroll,
                                              itemCount: rows.length,
                                              itemExtentBuilder: (index, _) =>
                                                  _rowHeight(index, cols, rows),
                                              addAutomaticKeepAlives: false,
                                              itemBuilder: (_, r) => RepaintBoundary(
                                                child: _RowSelectionBuilder(
                                                  rowIdx: r,
                                                  selection: _selectionNotifier,
                                                  builder: (_, _) => _buildDataRowCells(
                                                    r,
                                                    rows[r],
                                                    cols,
                                                    _rowHeight(r, cols, rows),
                                                    statusColId,
                                                    canEdit,
                                                    surface,
                                                    gridBorder,
                                                    primaryInk,
                                                    isDark,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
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
                    if (canEdit) ...[
                      IconButton(
                        tooltip: 'Add Sheet Tab',
                        onPressed: _createSheetTabDialog,
                        icon: const Icon(Icons.add, size: 19),
                      ),
                      TextButton.icon(
                        onPressed: () => _splitSheetDialog(_activeSheetIdx),
                        icon: const Icon(Icons.call_split, size: 15),
                        label: const Text('Split'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: const Size(0, 30),
                          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (_sheets.length >= 2)
                        TextButton.icon(
                          onPressed: () => _mergeSheetsDialog(initialTargetIdx: _activeSheetIdx),
                          icon: const Icon(Icons.merge_type, size: 15),
                          label: const Text('Merge'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: const Size(0, 30),
                            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      const SizedBox(width: 6),
                    ],
                    Expanded(
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _sheets.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (_, i) {
                          final active = i == _activeSheetIdx;
                          return Center(
                            child: GestureDetector(
                              onSecondaryTapDown: canEdit
                                  ? (d) => _showSheetTabMenu(
                                        i,
                                        globalPos: d.globalPosition,
                                      )
                                  : null,
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onDoubleTap: canEdit ? () => _renameSheetTabDialog(i) : null,
                                onLongPress: canEdit ? () => _renameSheetTabDialog(i) : null,
                                onTap: () {
                                  _invalidateRowHeightCache();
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
                                  padding: EdgeInsets.only(
                                    left: 12,
                                    right: canEdit ? 4 : 12,
                                    top: 6,
                                    bottom: 6,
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
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        (_sheets[i]['sheet_name'] ?? 'Sheet ${i + 1}').toString(),
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                          color: active ? AppColors.primary : AppColors.textSecondary,
                                        ),
                                      ),
                                      if (canEdit) ...[
                                        const SizedBox(width: 2),
                                        Builder(
                                          builder: (tabCtx) => InkWell(
                                            borderRadius: BorderRadius.circular(4),
                                            onTap: () {
                                              final box = tabCtx.findRenderObject() as RenderBox?;
                                              final origin = box?.localToGlobal(Offset.zero) ?? Offset.zero;
                                              _showSheetTabMenu(
                                                i,
                                                globalPos: Offset(origin.dx, origin.dy - 140),
                                              );
                                            },
                                            child: Padding(
                                              padding: const EdgeInsets.all(2),
                                              child: Icon(
                                                Icons.arrow_drop_down,
                                                size: 16,
                                                color: active ? AppColors.primary : AppColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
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
      ),
    );
  }

  Widget _buildEvidenceImage(String value, {BoxFit fit = BoxFit.contain}) {
    final trimmed = value.trim();
    if (trimmed.toLowerCase().startsWith('data:image/')) {
      final bytes = _decodeBase64DataUri(trimmed);
      if (bytes != null) {
        return Image.memory(
          bytes,
          fit: fit,
          errorBuilder: (_, _, _) => const Icon(
            Icons.broken_image_outlined,
            size: 18,
            color: AppColors.textMuted,
          ),
        );
      }
    }
    return Image.network(
      _resolveImageUrl(trimmed),
      fit: fit,
      errorBuilder: (_, _, _) => const Icon(
        Icons.broken_image_outlined,
        size: 18,
        color: AppColors.textMuted,
      ),
    );
  }

  Future<void> _openEvidenceDialog(
    int rowIdx,
    int colIdx, {
    required bool canEdit,
  }) async {
    final cols = _columns;
    final rows = _rows;
    if (rowIdx < 0 || rowIdx >= rows.length || colIdx < 0 || colIdx >= cols.length) {
      return;
    }
    final col = cols[colIdx];
    final colId = (col['id'] ?? '').toString();
    final colLabel = (col['label'] ?? 'Test Evidence').toString();
    final statusCol = cols.where((c) => c['type'] == 'status').firstOrNull;
    final statusColId = (statusCol?['id'] ?? 'status').toString();
    final rowStatus = (rows[rowIdx][statusColId] ?? '').toString().trim();

    var currentValue = (rows[rowIdx][colId] ?? '').toString();
    final noteCtrl = TextEditingController(
      text: _isImageValue(currentValue) ? '' : currentValue,
    );

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) {
            _activeDialogImagePasteCallback = canEdit
                ? (dataUrl) {
                    setLocal(() {
                      currentValue = dataUrl;
                      noteCtrl.clear();
                    });
                    _updateCellValue(rowIdx, colId, dataUrl);
                  }
                : null;

            final hasImg = _isImageValue(currentValue);
            final refLabel = '${_colLetter(colIdx)}${rowIdx + 1}';

            return Dialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: AppColors.primarySoft,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.add_photo_alternate_outlined,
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
                                  '$colLabel — $refLabel (Row ${rowIdx + 1})',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                const Text(
                                  'Upload screenshot, press Ctrl+V to paste directly, or enter image URL / note.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (rowStatus.isNotEmpty && rowStatus != '—') ...[
                            StatusBadge(
                              label: rowStatus,
                              tone: _isFailStatus(rowStatus)
                                  ? BadgeTone.danger
                                  : _isRecommendStatus(rowStatus)
                                      ? BadgeTone.warning
                                      : rowStatus.toLowerCase() == 'pass'
                                          ? BadgeTone.success
                                          : BadgeTone.primary,
                            ),
                            const SizedBox(width: 8),
                          ],
                          IconButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            icon: const Icon(Icons.close, size: 20),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Flexible(
                        child: Container(
                          width: double.infinity,
                          constraints: const BoxConstraints(minHeight: 240, maxHeight: 360),
                          decoration: BoxDecoration(
                            color: AppColors.canvas,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.border, width: 1.5),
                          ),
                          child: hasImg
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(11),
                                  child: InteractiveViewer(
                                    minScale: 0.5,
                                    maxScale: 4,
                                    child: Center(
                                      child: _buildEvidenceImage(currentValue),
                                    ),
                                  ),
                                )
                              : Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.image_search_outlined,
                                          size: 42,
                                          color: AppColors.textMuted,
                                        ),
                                        const SizedBox(height: 10),
                                        const Text(
                                          'No Evidence Screenshot Attached Yet',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        const Text(
                                          'Take a screenshot (Win+Shift+S) and press Ctrl+V here, or click Upload / Paste.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: AppColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                      ),
                      if (canEdit) ...[
                        const SizedBox(height: 12),
                        TextField(
                          controller: noteCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Or paste Image URL / text note',
                            hintText: 'https://... or text evidence note',
                          ),
                          onSubmitted: (val) {
                            final trimmed = val.trim();
                            setLocal(() => currentValue = trimmed);
                            _updateCellValue(rowIdx, colId, trimmed);
                          },
                        ),
                      ],
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.end,
                        children: [
                          if (canEdit) ...[
                            OutlinedButton.icon(
                              onPressed: () async {
                                await _pickAndInsertImageForCell(rowIdx, colIdx);
                                final updated =
                                    (_rows[rowIdx][colId] ?? '').toString();
                                setLocal(() {
                                  currentValue = updated;
                                  if (_isImageValue(updated)) noteCtrl.clear();
                                });
                              },
                              icon: const Icon(Icons.upload_file_outlined, size: 17),
                              label: Text(hasImg ? 'Replace Image' : 'Upload Image'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final clipImg = await readClipboardImageDataUrl();
                                if (clipImg != null && clipImg.isNotEmpty) {
                                  _updateCellValue(rowIdx, colId, clipImg);
                                  setLocal(() {
                                    currentValue = clipImg;
                                    noteCtrl.clear();
                                  });
                                  return;
                                }
                                final clipText =
                                    (await Clipboard.getData('text/plain'))?.text ?? '';
                                if (clipText.trim().isNotEmpty) {
                                  final v = clipText.trim();
                                  _updateCellValue(rowIdx, colId, v);
                                  setLocal(() {
                                    currentValue = v;
                                    noteCtrl.text = _isImageValue(v) ? '' : v;
                                  });
                                } else if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'No screenshot or URL found on clipboard. Try pressing Ctrl+V directly.',
                                      ),
                                      behavior: SnackBarBehavior.floating,
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.content_paste_go_outlined, size: 17),
                              label: const Text('Paste Screenshot'),
                            ),
                            if (currentValue.trim().isNotEmpty)
                              TextButton.icon(
                                onPressed: () {
                                  _updateCellValue(rowIdx, colId, '');
                                  setLocal(() {
                                    currentValue = '';
                                    noteCtrl.clear();
                                  });
                                },
                                icon: const Icon(Icons.delete_outline, size: 17, color: AppColors.danger),
                                label: const Text(
                                  'Remove',
                                  style: TextStyle(color: AppColors.danger),
                                ),
                              ),
                          ],
                          ElevatedButton(
                            onPressed: () {
                              if (canEdit) {
                                final typed = noteCtrl.text.trim();
                                if (typed.isNotEmpty && typed != currentValue) {
                                  _updateCellValue(rowIdx, colId, typed);
                                }
                              }
                              Navigator.of(ctx).pop();
                            },
                            child: const Text('Done'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      _activeDialogImagePasteCallback = null;
      noteCtrl.dispose();
    }
  }

  Widget _buildDataRowCells(
    int rowIdx,
    Map<String, dynamic> row,
    List<Map<String, dynamic>> cols,
    double rowHeight,
    String statusColId,
    bool canEdit,
    Color surface,
    Color border,
    Color primaryInk,
    bool isDark,
  ) {
    final rowStatus =
        statusColId.isNotEmpty ? (row[statusColId] ?? '').toString().toLowerCase() : '';
    final rowBg = rowStatus == 'pass'
        ? (isDark ? const Color(0xFF052E16) : const Color(0xFFF0FDF4))
        : _isFailStatus(rowStatus)
            ? (isDark ? const Color(0xFF450A0A) : const Color(0xFFFEF2F2))
            : _isRecommendStatus(rowStatus)
                ? (isDark ? const Color(0xFF451A03) : const Color(0xFFFFFBEB))
                : surface;

    return Row(
      children: [
        for (var c = 0; c < cols.length; c++)
          _buildDataCell(
            rowIdx: rowIdx,
            colIdx: c,
            col: cols[c],
            value: (row[cols[c]['id']] ?? '').toString(),
            rowHeight: rowHeight,
            rowStatus: rowStatus,
            canEdit: canEdit,
            rowBg: rowBg,
            border: border,
            primaryInk: primaryInk,
          ),
      ],
    );
  }

  Widget _buildDataCell({
    required int rowIdx,
    required int colIdx,
    required Map<String, dynamic> col,
    required String value,
    required double rowHeight,
    required String rowStatus,
    required bool canEdit,
    required Color rowBg,
    required Color border,
    required Color primaryInk,
  }) {
    final colId = (col['id'] ?? '').toString();
    final type = (col['type'] ?? 'text').toString();
    final isImgCol = _isImageColumn(col);
    final width = _colWidth(col);
    final height = rowHeight;
    final isFullSelected = _fullSheetSelected ||
        _fullSelectedRow == rowIdx ||
        _fullSelectedCol == colIdx;
    final isSelected = (_selectedRow == rowIdx && _selectedCol == colIdx) || isFullSelected;
    final isEditing = _editingRow == rowIdx && _editingCol == colIdx;
    final fmt = _cellFormat(rowIdx, colId);

    final matchHighlight =
        _findQuery.isNotEmpty && value.toLowerCase().contains(_findQuery);
    final customBg = fmt['bgColor'] is int ? Color(fmt['bgColor'] as int) : null;
    final cellBorderColor = isSelected ? AppColors.primary : border;
    final cellBorderWidth = isSelected ? 1.8 : 1.0;
    final cellBg = matchHighlight
        ? const Color(0xFFFEF08A)
        : isFullSelected
            ? AppColors.primary.withValues(alpha: 0.12)
            : (customBg ?? rowBg);

    final textColor = fmt['color'] is int
        ? Color(fmt['color'] as int)
        : (_isFailStatus(value)
            ? AppColors.danger
            : _isRecommendStatus(value)
                ? AppColors.warning
                : value.toLowerCase() == 'pass'
                    ? AppColors.success
                    : primaryInk);

    final decoration = TextDecoration.combine([
      if (fmt['underline'] == true) TextDecoration.underline,
      if (fmt['strikethrough'] == true) TextDecoration.lineThrough,
    ]);

    final align = switch ((fmt['align'] ?? 'left', fmt['verticalAlign'] ?? 'middle')) {
      ('center', 'top') => Alignment.topCenter,
      ('right', 'top') => Alignment.topRight,
      (_, 'top') => Alignment.topLeft,
      ('center', 'bottom') => Alignment.bottomCenter,
      ('right', 'bottom') => Alignment.bottomRight,
      (_, 'bottom') => Alignment.bottomLeft,
      ('center', _) => Alignment.center,
      ('right', _) => Alignment.centerRight,
      _ => Alignment.centerLeft,
    };
    final textAlign = switch (fmt['align'] ?? 'left') {
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.left,
    };
    final isWrap = fmt['wrap'] == true;
    final fontFamily = fmt['fontFamily']?.toString();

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
      return GestureDetector(
        onTapDown: (d) async {
          _gridFocus.requestFocus();
          _selectCell(rowIdx, colIdx);
          final picked = await showMenu<String>(
            context: context,
            position: RelativeRect.fromLTRB(
              d.globalPosition.dx,
              d.globalPosition.dy,
              d.globalPosition.dx + 1,
              d.globalPosition.dy + 1,
            ),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            items: options
                .map(
                  (o) => PopupMenuItem<String>(
                    value: o,
                    height: 34,
                    child: Text(o, style: const TextStyle(fontSize: 12.5)),
                  ),
                )
                .toList(),
          );
          if (picked != null) {
            _updateCellValue(rowIdx, colId, picked);
            _formulaCtrl.text = picked;
          }
        },
        onSecondaryTapDown: (d) => _showGridContextMenu(
          d.globalPosition,
          targetType: 'cell',
          rowIdx: rowIdx,
          colIdx: colIdx,
          canEdit: canEdit,
        ),
        child: _GridCellBox(
          width: width,
          height: height,
          bg: cellBg,
          borderColor: cellBorderColor,
          borderWidth: cellBorderWidth,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  value.isEmpty ? (type == 'priority' ? 'Medium' : '—') : value,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: fontFamily,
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
      return Focus(
        onKeyEvent: (_, ev) {
          if (ev is! KeyDownEvent) return KeyEventResult.ignored;
          final k = ev.logicalKey;
          final shift = HardwareKeyboard.instance.isShiftPressed;
          if (k == LogicalKeyboardKey.escape) {
            _selectCell(rowIdx, colIdx);
            _gridFocus.requestFocus();
            return KeyEventResult.handled;
          }
          if (k == LogicalKeyboardKey.tab) {
            _updateCellValue(rowIdx, colId, _inlineCtrl.text, rebuild: false);
            _selectCell(rowIdx, shift ? colIdx - 1 : colIdx + 1);
            _gridFocus.requestFocus();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: _GridCellBox(
          width: width,
          height: height,
          bg: cellBg,
          borderColor: AppColors.primary,
          borderWidth: 1.8,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Align(
            alignment: align,
            child: SingleChildScrollView(
              child: TextField(
                controller: _inlineCtrl,
                autofocus: true,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.done,
                textAlign: textAlign,
                style: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: ((fmt['fontSize'] as num?)?.toDouble() ?? 12.5) * _zoom,
                  fontWeight: fmt['bold'] == true ? FontWeight.w700 : FontWeight.w400,
                  fontStyle: fmt['italic'] == true ? FontStyle.italic : FontStyle.normal,
                  decoration: decoration,
                  height: 1.35,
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
                if (v.contains('\t')) {
                  _applyPastedText(v, startRow: rowIdx, startCol: colIdx);
                  return;
                }
                _formulaCtrl.text = v;
                _updateCellValue(rowIdx, colId, v, recordUndo: false);
              },
              onSubmitted: (v) {
                _updateCellValue(rowIdx, colId, v, rebuild: false);
                final shift = HardwareKeyboard.instance.isShiftPressed;
                _selectCell(shift ? rowIdx - 1 : rowIdx + 1, colIdx);
                _gridFocus.requestFocus();
              },
            ),
            ),
          ),
        ),
      );
    }

    if (isImgCol && !isEditing) {
      final hasImg = _isImageValue(value);
      final hasText = value.trim().isNotEmpty && !hasImg;
      final isIssueRow = _isIssueStatus(rowStatus);
      final isRecRow = _isRecommendStatus(rowStatus);
      final promptColor = isRecRow
          ? AppColors.warning
          : isIssueRow
              ? AppColors.danger
              : AppColors.textSecondary;

      return GestureDetector(
        onTap: () {
          _gridFocus.requestFocus();
          _selectCell(rowIdx, colIdx);
        },
        onDoubleTap: () => _openEvidenceDialog(rowIdx, colIdx, canEdit: canEdit),
        onSecondaryTapDown: (d) => _showGridContextMenu(
          d.globalPosition,
          targetType: 'cell',
          rowIdx: rowIdx,
          colIdx: colIdx,
          canEdit: canEdit,
        ),
        onLongPressStart: (d) => _showGridContextMenu(
          d.globalPosition,
          targetType: 'cell',
          rowIdx: rowIdx,
          colIdx: colIdx,
          canEdit: canEdit,
        ),
        child: _GridCellBox(
          width: width,
          height: height,
          bg: cellBg,
          borderColor: cellBorderColor,
          borderWidth: cellBorderWidth,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: hasImg
              ? Row(
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(5),
                      onTap: () =>
                          _openEvidenceDialog(rowIdx, colIdx, canEdit: canEdit),
                      child: Container(
                        width: 28 * _zoom,
                        height: 26 * _zoom,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: border),
                          color: Colors.white,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: _buildEvidenceImage(value, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        onTap: () =>
                            _openEvidenceDialog(rowIdx, colIdx, canEdit: canEdit),
                        child: Text(
                          'View Image',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5 * _zoom,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                    ),
                    if (canEdit) ...[
                      Tooltip(
                        message: 'Replace / Insert Image',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => _pickAndInsertImageForCell(rowIdx, colIdx),
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 15,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Paste Screenshot',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () {
                            _selectCell(rowIdx, colIdx);
                            _pasteToSelectedCell(tryImageFirst: true);
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(
                              Icons.content_paste_go_outlined,
                              size: 14,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Remove Evidence',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => _updateCellValue(rowIdx, colId, ''),
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(
                              Icons.close,
                              size: 14,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                )
              : Row(
                  children: [
                    Expanded(
                      child: hasText
                          ? Text(
                              value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: fontFamily,
                                fontSize:
                                    ((fmt['fontSize'] as num?)?.toDouble() ?? 12.0) *
                                        _zoom,
                                fontWeight: fmt['bold'] == true
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: textColor,
                              ),
                            )
                          : InkWell(
                              borderRadius: BorderRadius.circular(5),
                              onTap: canEdit
                                  ? () => _openEvidenceDialog(
                                        rowIdx,
                                        colIdx,
                                        canEdit: canEdit,
                                      )
                                  : null,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: isIssueRow
                                      ? promptColor.withValues(alpha: 0.1)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: isIssueRow
                                        ? promptColor.withValues(alpha: 0.45)
                                        : border,
                                  ),
                                ),
                                child: Text(
                                  isIssueRow ? 'Add Proof' : 'No Image',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11 * _zoom,
                                    fontWeight: isIssueRow
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: promptColor,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    if (canEdit) ...[
                      const SizedBox(width: 4),
                      Tooltip(
                        message: 'Insert / Upload Image',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () => _pickAndInsertImageForCell(rowIdx, colIdx),
                          child: Padding(
                            padding: const EdgeInsets.all(3),
                            child: Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 15,
                              color: isIssueRow ? promptColor : AppColors.primary,
                            ),
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Paste Screenshot (Ctrl+V)',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(5),
                          onTap: () {
                            _selectCell(rowIdx, colIdx);
                            _pasteToSelectedCell(tryImageFirst: true);
                          },
                          child: const Padding(
                            padding: EdgeInsets.all(3),
                            child: Icon(
                              Icons.content_paste_go_outlined,
                              size: 14,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      );
    }

    return GestureDetector(
      onTap: () {
        _gridFocus.requestFocus();
        _selectCell(rowIdx, colIdx);
      },
      onDoubleTap: canEdit ? () => _selectCell(rowIdx, colIdx, startEditing: true) : null,
      onSecondaryTapDown: (d) => _showGridContextMenu(
        d.globalPosition,
        targetType: 'cell',
        rowIdx: rowIdx,
        colIdx: colIdx,
        canEdit: canEdit,
      ),
      onLongPressStart: (d) => _showGridContextMenu(
        d.globalPosition,
        targetType: 'cell',
        rowIdx: rowIdx,
        colIdx: colIdx,
        canEdit: canEdit,
      ),
      child: _GridCellBox(
        width: width,
        height: height,
        bg: cellBg,
        borderColor: cellBorderColor,
        borderWidth: cellBorderWidth,
        padding: EdgeInsets.symmetric(
          horizontal: 10,
          vertical: (isWrap || height > (_commonRowHeight + 6.0) * _zoom) ? 6 : 3,
        ),
        child: Align(
          alignment: align,
          child: Text(
            value,
            softWrap: true,
            textAlign: textAlign,
            maxLines:
                (isWrap || height > (_commonRowHeight + 6.0) * _zoom) ? null : 2,
            overflow: (isWrap || height > (_commonRowHeight + 6.0) * _zoom)
                ? TextOverflow.clip
                : TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: fontFamily,
              fontSize: ((fmt['fontSize'] as num?)?.toDouble() ?? 12.0) * _zoom,
              fontWeight: fmt['bold'] == true ? FontWeight.w700 : FontWeight.w400,
              fontStyle: fmt['italic'] == true ? FontStyle.italic : FontStyle.normal,
              decoration: decoration,
              height: 1.25,
              color: textColor,
            ),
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

/// Rebuilds only the row that lost selection or gained selection, keeping
/// navigation and scrolling at 60fps across 200+ rows.
class _RowSelectionBuilder extends StatefulWidget {
  const _RowSelectionBuilder({
    required this.rowIdx,
    required this.selection,
    required this.builder,
  });

  final int rowIdx;
  final ValueNotifier<_SheetSelection> selection;
  final Widget Function(BuildContext, _SheetSelection) builder;

  @override
  State<_RowSelectionBuilder> createState() => _RowSelectionBuilderState();
}

class _RowSelectionBuilderState extends State<_RowSelectionBuilder> {
  late bool _wasSelected;
  int? _lastFullCol;
  bool _lastFullSheet = false;

  bool _isRowSelected(_SheetSelection sel) =>
      sel.fullSheet || sel.fullRow == widget.rowIdx || sel.row == widget.rowIdx;

  @override
  void initState() {
    super.initState();
    final sel = widget.selection.value;
    _wasSelected = _isRowSelected(sel);
    _lastFullCol = sel.fullCol;
    _lastFullSheet = sel.fullSheet;
    widget.selection.addListener(_onSelectionChanged);
  }

  @override
  void didUpdateWidget(covariant _RowSelectionBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selection != widget.selection) {
      oldWidget.selection.removeListener(_onSelectionChanged);
      widget.selection.addListener(_onSelectionChanged);
    }
    final sel = widget.selection.value;
    _wasSelected = _isRowSelected(sel);
    _lastFullCol = sel.fullCol;
    _lastFullSheet = sel.fullSheet;
  }

  void _onSelectionChanged() {
    final sel = widget.selection.value;
    final isNowSelected = _isRowSelected(sel);
    final colOrSheetChanged =
        sel.fullCol != _lastFullCol || sel.fullSheet != _lastFullSheet;
    if (isNowSelected || _wasSelected || colOrSheetChanged) {
      _wasSelected = isNowSelected;
      _lastFullCol = sel.fullCol;
      _lastFullSheet = sel.fullSheet;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    widget.selection.removeListener(_onSelectionChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, widget.selection.value);
  }
}
