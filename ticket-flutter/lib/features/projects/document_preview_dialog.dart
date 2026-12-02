import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import '../../core/theme/app_theme.dart';
import 'document_preview_stub.dart'
    if (dart.library.js_interop) 'document_preview_web.dart';

Future<void> showDocumentPreviewDialog({
  required BuildContext context,
  required String fileName,
  required String fileType,
  required Uint8List? bytes,
  required String? loadError,
  required VoidCallback onDownload,
}) async {
  final lowerName = fileName.toLowerCase();
  final lowerType = fileType.toLowerCase();
  final ext = lowerName.contains('.') ? lowerName.split('.').last : '';

  final isImage = lowerType.contains('image') ||
      const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'}.contains(ext);
  final isVideo = lowerType.contains('video') ||
      const {'mp4', 'webm', 'mov', 'm4v', 'ogg', 'ogv'}.contains(ext);
  final isPdf = lowerType.contains('pdf') || ext == 'pdf';
  final isCsv = ext == 'csv' || lowerType.contains('csv');
  final isXlsx = ext == 'xlsx' ||
      lowerType.contains('spreadsheetml') ||
      lowerType.contains('excel');
  final isDocx = ext == 'docx' ||
      lowerType.contains('wordprocessingml') ||
      lowerType.contains('msword');
  final isText = lowerType.contains('text') ||
      lowerType.contains('json') ||
      const {
        'txt',
        'md',
        'json',
        'log',
        'xml',
        'yaml',
        'yml',
        'dart',
        'js',
        'ts',
        'html',
        'css',
      }.contains(ext);

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      Widget body;
      if (loadError != null || bytes == null || bytes.isEmpty) {
        body = Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              loadError ?? 'Document preview is unavailable.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
        );
      } else if (isImage) {
        body = InteractiveViewer(
          minScale: 0.5,
          maxScale: 4,
          child: Center(
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Text('Unable to render image.'),
            ),
          ),
        );
      } else if (isPdf && kIsWeb) {
        body = buildWebBlobPreview(
          bytes: bytes,
          mimeType: 'application/pdf',
          isVideo: false,
          fileName: fileName,
          onDownload: () {
            Navigator.of(ctx).pop();
            onDownload();
          },
        );
      } else if (isVideo && kIsWeb) {
        final mime = switch (ext) {
          'webm' => 'video/webm',
          'ogg' || 'ogv' => 'video/ogg',
          'mov' => 'video/quicktime',
          _ => 'video/mp4',
        };
        body = buildWebBlobPreview(
          bytes: bytes,
          mimeType: mime,
          isVideo: true,
          fileName: fileName,
          onDownload: () {
            Navigator.of(ctx).pop();
            onDownload();
          },
        );
      } else if (isText) {
        final text = utf8.decode(bytes, allowMalformed: true);
        body = SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: SelectableText(
            text,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
          ),
        );
      } else if (isCsv) {
        body = _CsvPreview(bytes: bytes);
      } else if (isXlsx) {
        body = _XlsxPreview(bytes: bytes, onDownload: () {
          Navigator.of(ctx).pop();
          onDownload();
        });
      } else if (isDocx) {
        body = _DocxPreview(bytes: bytes, onDownload: () {
          Navigator.of(ctx).pop();
          onDownload();
        });
      } else {
        body = _DownloadOnlyPreview(
          fileName: fileName,
          onDownload: () {
            Navigator.of(ctx).pop();
            onDownload();
          },
        );
      }

      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880, maxHeight: 680),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.visibility_outlined,
                      color: AppColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: onDownload,
                      icon: const Icon(Icons.download_outlined, size: 16),
                      label: const Text('Download'),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 16),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _DownloadOnlyPreview extends StatelessWidget {
  const _DownloadOnlyPreview({
    required this.fileName,
    required this.onDownload,
  });

  final String fileName;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.description_outlined,
              size: 48,
              color: AppColors.primary,
            ),
            const SizedBox(height: 12),
            Text(
              fileName,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              'Inline preview is not available for this file type. Download the file to open it locally.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: onDownload,
              icon: const Icon(Icons.download_outlined, size: 16),
              label: const Text('Download File'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CsvPreview extends StatelessWidget {
  const _CsvPreview({required this.bytes});

  final Uint8List bytes;

  @override
  Widget build(BuildContext context) {
    final raw = utf8.decode(bytes, allowMalformed: true);
    final lines = const LineSplitter()
        .convert(raw)
        .where((l) => l.trim().isNotEmpty)
        .take(200)
        .toList();
    if (lines.isEmpty) {
      return const Center(child: Text('Spreadsheet is empty.'));
    }
    final rows = lines.map(_parseCsvLine).toList();
    final maxCols = rows.fold<int>(
      1,
      (prev, r) => r.length > prev ? r.length : prev,
    );
    return _SpreadsheetTable(rows: rows, maxCols: maxCols);
  }

  List<String> _parseCsvLine(String line) {
    final out = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (ch == ',' && !inQuotes) {
        out.add(buf.toString().trim());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString().trim());
    return out;
  }
}

class _XlsxPreview extends StatefulWidget {
  const _XlsxPreview({required this.bytes, required this.onDownload});

  final Uint8List bytes;
  final VoidCallback onDownload;

  @override
  State<_XlsxPreview> createState() => _XlsxPreviewState();
}

class _XlsxPreviewState extends State<_XlsxPreview> {
  int _activeSheet = 0;

  @override
  Widget build(BuildContext context) {
    try {
      final archive = ZipDecoder().decodeBytes(widget.bytes);
      final sharedStrings = <String>[];
      final sharedFile = archive.findFile('xl/sharedStrings.xml');
      if (sharedFile != null) {
        final doc = XmlDocument.parse(
          utf8.decode(sharedFile.content as List<int>, allowMalformed: true),
        );
        for (final si in doc.findAllElements('si')) {
          sharedStrings.add(si.findAllElements('t').map((e) => e.innerText).join());
        }
      }

      final sheetEntries = archive.files
          .where(
            (f) =>
                f.isFile &&
                f.name.startsWith('xl/worksheets/sheet') &&
                f.name.endsWith('.xml'),
          )
          .toList()
        ..sort((a, b) => a.name.compareTo(b.name));

      if (sheetEntries.isEmpty) {
        return _DownloadOnlyPreview(
          fileName: 'Excel Workbook',
          onDownload: widget.onDownload,
        );
      }

      final safeIdx = _activeSheet.clamp(0, sheetEntries.length - 1);
      final sheetDoc = XmlDocument.parse(
        utf8.decode(
          sheetEntries[safeIdx].content as List<int>,
          allowMalformed: true,
        ),
      );

      final parsedRows = <List<String>>[];
      var maxCols = 1;
      for (final rowEl in sheetDoc.findAllElements('row').take(200)) {
        final cells = <int, String>{};
        var rowMax = 0;
        for (final c in rowEl.findElements('c')) {
          final ref = c.getAttribute('r') ?? '';
          final colIdx = _colIndexFromRef(ref);
          if (colIdx > rowMax) rowMax = colIdx;
          final type = c.getAttribute('t') ?? '';
          String val = '';
          if (type == 'inlineStr') {
            val = c.findAllElements('t').map((e) => e.innerText).join();
          } else {
            final vText = c.getElement('v')?.innerText ?? '';
            if (type == 's') {
              final sIdx = int.tryParse(vText);
              val = (sIdx != null && sIdx >= 0 && sIdx < sharedStrings.length)
                  ? sharedStrings[sIdx]
                  : vText;
            } else {
              val = vText;
            }
          }
          cells[colIdx] = val;
        }
        if (rowMax + 1 > maxCols) maxCols = rowMax + 1;
        parsedRows.add([
          for (var c = 0; c <= rowMax; c++) cells[c] ?? '',
        ]);
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (sheetEntries.length > 1) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < sheetEntries.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    ChoiceChip(
                      label: Text('Sheet ${i + 1}'),
                      selected: i == safeIdx,
                      onSelected: (_) => setState(() => _activeSheet = i),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          Expanded(
            child: parsedRows.isEmpty
                ? const Center(child: Text('Worksheet is empty.'))
                : _SpreadsheetTable(rows: parsedRows, maxCols: maxCols),
          ),
        ],
      );
    } catch (_) {
      return _DownloadOnlyPreview(
        fileName: 'Excel Workbook',
        onDownload: widget.onDownload,
      );
    }
  }

  int _colIndexFromRef(String ref) {
    var result = 0;
    for (var i = 0; i < ref.length; i++) {
      final code = ref.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        result = result * 26 + (code - 64);
      } else if (code >= 97 && code <= 122) {
        result = result * 26 + (code - 96);
      } else {
        break;
      }
    }
    return result > 0 ? result - 1 : 0;
  }
}

class _SpreadsheetTable extends StatelessWidget {
  const _SpreadsheetTable({required this.rows, required this.maxCols});

  final List<List<String>> rows;
  final int maxCols;

  @override
  Widget build(BuildContext context) {
    final headers = rows.first;
    final body = rows.length > 1 ? rows.sublist(1) : const <List<String>>[];
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: [
            for (var c = 0; c < maxCols; c++)
              DataColumn(
                label: Text(
                  c < headers.length && headers[c].isNotEmpty
                      ? headers[c]
                      : 'Col ${c + 1}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
          ],
          rows: [
            for (final r in body)
              DataRow(
                cells: [
                  for (var c = 0; c < maxCols; c++)
                    DataCell(Text(c < r.length ? r[c] : '')),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _DocxPreview extends StatelessWidget {
  const _DocxPreview({required this.bytes, required this.onDownload});

  final Uint8List bytes;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final docFile = archive.findFile('word/document.xml');
      if (docFile == null) {
        return _DownloadOnlyPreview(
          fileName: 'Word Document',
          onDownload: onDownload,
        );
      }
      final doc = XmlDocument.parse(
        utf8.decode(docFile.content as List<int>, allowMalformed: true),
      );
      final paragraphs = <String>[];
      for (final p in doc.findAllElements('w:p')) {
        final text = p.findAllElements('w:t').map((t) => t.innerText).join();
        if (text.trim().isNotEmpty) {
          paragraphs.add(text);
        }
      }
      if (paragraphs.isEmpty) {
        return const Center(child: Text('Document has no readable text.'));
      }
      return SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SelectableText(
          paragraphs.join('\n\n'),
          style: const TextStyle(fontSize: 13.5, height: 1.6),
        ),
      );
    } catch (_) {
      return _DownloadOnlyPreview(
        fileName: 'Word Document',
        onDownload: onDownload,
      );
    }
  }
}
