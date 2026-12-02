import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/dio_client.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/status_badge.dart';

Future<void> showTicketDetailDialog({
  required BuildContext context,
  required Dio dio,
  required Map<String, dynamic> ticket,
  required void Function(String message, {bool isError}) onSnack,
  Future<void> Function()? onUpdated,
}) async {
  final code = (ticket['ticket_code'] ?? '#${ticket['id']}').toString();
  final title = (ticket['title'] ?? 'Untitled Ticket').toString();
  final desc = (ticket['description'] ?? 'No description provided.').toString();
  final project =
      (ticket['project_name'] ?? ticket['project_code'] ?? 'General').toString();
  final raisedBy = (ticket['raised_by'] ?? ticket['reporter'] ?? '—').toString();
  final assignee = (ticket['assigned_to'] ?? 'Unassigned').toString();
  final severity = (ticket['severity'] ?? ticket['priority'] ?? 'Medium').toString();
  final type = (ticket['type'] ?? 'Bug').toString();
  final origin = dio.options.baseUrl.replaceFirst(RegExp(r'/api/?$'), '');

  String currentStatus = (ticket['status'] ?? 'Open').toString();
  bool updating = false;
  String? downloadingKey;

  final attachments = _normalizeAttachments(ticket['attachments'], origin);
  final resolutionAttachments =
      _normalizeAttachments(ticket['resolution_attachments'], origin);
  final historyItems = _buildHistoryItems(ticket, attachments.length);

  await showDialog<void>(
    context: context,
    builder: (dialogCtx) {
      return StatefulBuilder(
        builder: (ctx, setDialogState) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final border = isDark ? AppColors.darkBorder : AppColors.border;
          final primaryInk = isDark ? Colors.white : AppColors.textPrimary;
          final subSurface =
              isDark ? AppColors.darkSurface : const Color(0xFFF8FAFC);
          final softBlue = isDark
              ? AppColors.primary.withValues(alpha: 0.18)
              : AppColors.primarySoft;

          Future<void> changeStatus(String nextStatus) async {
            setDialogState(() => updating = true);
            try {
              await dio.put('/admin/tickets/${ticket['id']}/status', data: {
                'status': nextStatus,
              });
              setDialogState(() {
                currentStatus = nextStatus;
                updating = false;
              });
              onSnack('Updated $code to $nextStatus.');
              if (onUpdated != null) await onUpdated();
            } catch (err) {
              setDialogState(() => updating = false);
              onSnack(DioClient.parseError(err).message, isError: true);
            }
          }

          Future<void> downloadProof(_ProofAttachment item, String key) async {
            setDialogState(() => downloadingKey = key);
            try {
              Uint8List? bytes;
              if (item.url.startsWith('data:')) {
                final commaIdx = item.url.indexOf(',');
                if (commaIdx != -1) {
                  bytes = base64Decode(item.url.substring(commaIdx + 1));
                }
              } else {
                final res = await dio.get<List<int>>(
                  item.url,
                  options: Options(responseType: ResponseType.bytes),
                );
                if (res.data != null) {
                  bytes = Uint8List.fromList(res.data!);
                }
              }

              if (bytes == null || bytes.isEmpty) {
                onSnack('Proof file is empty or unavailable.', isError: true);
                return;
              }

              final savedPath = await FilePicker.saveFile(
                dialogTitle: 'Download Proof',
                fileName: item.name,
                bytes: bytes,
              );
              if (savedPath != null && savedPath.toString().isNotEmpty) {
                onSnack('Downloaded "${item.name}".');
              } else {
                onSnack('Saved "${item.name}".');
              }
            } catch (err) {
              onSnack(DioClient.parseError(err).message, isError: true);
            } finally {
              if (ctx.mounted) {
                setDialogState(() => downloadingKey = null);
              }
            }
          }

          return Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680, maxHeight: 760),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Header
                      Row(
                        children: [
                          StatusBadge(label: code, tone: BadgeTone.primary),
                          const SizedBox(width: 8),
                          StatusBadge(
                            label: currentStatus,
                            tone: _statusTone(currentStatus),
                          ),
                          const SizedBox(width: 8),
                          StatusBadge(
                            label: severity,
                            tone: _severityTone(severity),
                          ),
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
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: primaryInk,
                        ),
                      ),
                      const Divider(height: 22),

                      // Description
                      const Text(
                        'DESCRIPTION',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        desc.trim().isEmpty ? 'No description provided.' : desc,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.5,
                          color: primaryInk,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Metadata & Raised By with Date & Time
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: subSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'TICKET METADATA',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 20,
                              runSpacing: 10,
                              children: [
                                _MetaItem(
                                  label: 'Project',
                                  value: project,
                                  primaryInk: primaryInk,
                                ),
                                _MetaItem(
                                  label: 'Type',
                                  value: type,
                                  primaryInk: primaryInk,
                                ),
                                _MetaItem(
                                  label: 'Assignee',
                                  value: assignee,
                                  primaryInk: primaryInk,
                                ),
                                _MetaItem(
                                  label: 'Raised By',
                                  value: raisedBy,
                                  primaryInk: primaryInk,
                                ),
                                _MetaItem(
                                  label: 'Raised Date & Time',
                                  value: _formatDateTime(
                                    ticket['raised_at'] ?? ticket['created_at'],
                                  ),
                                  primaryInk: primaryInk,
                                ),
                                if ((ticket['resolved_by'] ?? '').toString().trim().isNotEmpty)
                                  _MetaItem(
                                    label: 'Resolved By',
                                    value: ticket['resolved_by'].toString(),
                                    primaryInk: primaryInk,
                                  ),
                                if ((ticket['resolved_at'] ?? '').toString().trim().isNotEmpty)
                                  _MetaItem(
                                    label: 'Resolved Date & Time',
                                    value: _formatDateTime(ticket['resolved_at']),
                                    primaryInk: primaryInk,
                                  ),
                                if ((ticket['closed_by'] ?? '').toString().trim().isNotEmpty)
                                  _MetaItem(
                                    label: 'Closed By',
                                    value: ticket['closed_by'].toString(),
                                    primaryInk: primaryInk,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Attached Proof Section
                      Row(
                        children: [
                          const Icon(
                            Icons.attach_file,
                            size: 16,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Attached Proof (${attachments.length})',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: primaryInk,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (attachments.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: subSurface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: border),
                          ),
                          child: const Text(
                            'No proof attached to this ticket.',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        )
                      else
                        for (var i = 0; i < attachments.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _ProofRow(
                            item: attachments[i],
                            subSurface: subSurface,
                            softBlue: softBlue,
                            border: border,
                            primaryInk: primaryInk,
                            downloading: downloadingKey == 'att_$i',
                            onPreview: () => _openProofPreview(ctx, attachments[i]),
                            onDownload: () => downloadProof(attachments[i], 'att_$i'),
                          ),
                        ],

                      if (resolutionAttachments.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            const Icon(
                              Icons.verified_outlined,
                              size: 16,
                              color: AppColors.success,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Resolution Proof (${resolutionAttachments.length})',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: primaryInk,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (var i = 0; i < resolutionAttachments.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          _ProofRow(
                            item: resolutionAttachments[i],
                            subSurface: subSurface,
                            softBlue: softBlue,
                            border: border,
                            primaryInk: primaryInk,
                            downloading: downloadingKey == 'res_$i',
                            onPreview: () =>
                                _openProofPreview(ctx, resolutionAttachments[i]),
                            onDownload: () =>
                                downloadProof(resolutionAttachments[i], 'res_$i'),
                          ),
                        ],
                      ],
                      const SizedBox(height: 16),

                      // Activity & History Section
                      Row(
                        children: [
                          const Icon(
                            Icons.history,
                            size: 16,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Activity & History (${historyItems.length})',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: primaryInk,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: subSurface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: border),
                        ),
                        child: historyItems.isEmpty
                            ? const Text(
                                'No activity recorded yet.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.textSecondary,
                                ),
                              )
                            : Column(
                                children: [
                                  for (var i = 0; i < historyItems.length; i++) ...[
                                    if (i > 0) const SizedBox(height: 12),
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          margin: const EdgeInsets.only(top: 5),
                                          width: 8,
                                          height: 8,
                                          decoration: const BoxDecoration(
                                            color: AppColors.primary,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                historyItems[i].action,
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color: primaryInk,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '${historyItems[i].performedBy} • ${historyItems[i].timestamp}',
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  color: AppColors.textSecondary,
                                                ),
                                              ),
                                              if (historyItems[i].details.isNotEmpty) ...[
                                                const SizedBox(height: 3),
                                                Text(
                                                  historyItems[i].details,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    color: AppColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                      ),
                      const Divider(height: 24),

                      // Update Status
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

class _MetaItem extends StatelessWidget {
  const _MetaItem({
    required this.label,
    required this.value,
    required this.primaryInk,
  });

  final String label;
  final String value;
  final Color primaryInk;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 185,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: primaryInk,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProofRow extends StatelessWidget {
  const _ProofRow({
    required this.item,
    required this.subSurface,
    required this.softBlue,
    required this.border,
    required this.primaryInk,
    required this.downloading,
    required this.onPreview,
    required this.onDownload,
  });

  final _ProofAttachment item;
  final Color subSurface;
  final Color softBlue;
  final Color border;
  final Color primaryInk;
  final bool downloading;
  final VoidCallback onPreview;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: subSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: 48,
              height: 48,
              color: softBlue,
              child: item.isImage
                  ? _buildThumb(item)
                  : Icon(
                      item.isVideo
                          ? Icons.videocam_outlined
                          : Icons.insert_drive_file_outlined,
                      color: AppColors.primary,
                      size: 22,
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: primaryInk,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  item.isVideo
                      ? 'VIDEO PROOF'
                      : (item.isImage ? 'IMAGE PROOF' : 'FILE PROOF'),
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onPreview,
            icon: const Icon(Icons.visibility_outlined, size: 16),
            label: const Text('Preview'),
          ),
          const SizedBox(width: 4),
          OutlinedButton.icon(
            onPressed: downloading ? null : onDownload,
            icon: downloading
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined, size: 16),
            label: Text(downloading ? 'Saving...' : 'Download'),
          ),
        ],
      ),
    );
  }

  Widget _buildThumb(_ProofAttachment item) {
    if (item.url.startsWith('data:')) {
      try {
        final commaIdx = item.url.indexOf(',');
        if (commaIdx != -1) {
          final bytes = base64Decode(item.url.substring(commaIdx + 1));
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) =>
                const Icon(Icons.image_outlined, color: AppColors.primary),
          );
        }
      } catch (_) {}
    }
    return Image.network(
      item.url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) =>
          const Icon(Icons.image_outlined, color: AppColors.primary),
    );
  }
}

void _openProofPreview(BuildContext context, _ProofAttachment item) {
  showDialog<void>(
    context: context,
    builder: (ctx) {
      Widget body;
      if (item.isImage) {
        Widget img;
        if (item.url.startsWith('data:')) {
          final commaIdx = item.url.indexOf(',');
          final bytes = commaIdx != -1
              ? base64Decode(item.url.substring(commaIdx + 1))
              : Uint8List(0);
          img = Image.memory(bytes, fit: BoxFit.contain);
        } else {
          img = Image.network(
            item.url,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const Padding(
              padding: EdgeInsets.all(32),
              child: Text('Unable to load image preview.'),
            ),
          );
        }
        body = InteractiveViewer(
          minScale: 0.5,
          maxScale: 4,
          child: Center(child: img),
        );
      } else {
        body = Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  item.isVideo
                      ? Icons.videocam_outlined
                      : Icons.insert_drive_file_outlined,
                  size: 48,
                  color: AppColors.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  item.name,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Use the Download button to save and open this proof file.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
        );
      }

      return Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 620),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.visibility_outlined, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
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

class _ProofAttachment {
  const _ProofAttachment({
    required this.name,
    required this.url,
    required this.isImage,
    required this.isVideo,
  });

  final String name;
  final String url;
  final bool isImage;
  final bool isVideo;
}

List<_ProofAttachment> _normalizeAttachments(dynamic raw, String origin) {
  if (raw is! List) return const [];
  final list = <_ProofAttachment>[];
  for (var i = 0; i < raw.length; i++) {
    final item = raw[i];
    String url = '';
    String name = 'Proof ${i + 1}';
    String mediaType = '';

    if (item is String) {
      url = item.trim();
    } else if (item is Map) {
      url = (item['url'] ?? '').toString().trim();
      name = (item['name'] ?? item['original_name'] ?? name).toString();
      mediaType = (item['mediaType'] ?? item['type'] ?? '').toString().toLowerCase();
    }
    if (url.isEmpty) continue;
    if (url.startsWith('/')) {
      url = '$origin$url';
    }
    if (name == 'Proof ${i + 1}' && !url.startsWith('data:')) {
      final seg = Uri.tryParse(url)?.pathSegments.lastOrNull;
      if (seg != null && seg.isNotEmpty) name = seg;
    }

    final lowerUrl = url.toLowerCase();
    final isVideo = mediaType.contains('video') ||
        RegExp(r'\.(mp4|webm|ogg|mov|m4v|avi|mkv)(\?|$)').hasMatch(lowerUrl);
    final isImage = !isVideo &&
        (mediaType.contains('image') ||
            url.startsWith('data:image/') ||
            RegExp(r'\.(png|jpe?g|gif|webp|bmp|svg)(\?|$)').hasMatch(lowerUrl));

    list.add(
      _ProofAttachment(
        name: name,
        url: url,
        isImage: isImage,
        isVideo: isVideo,
      ),
    );
  }
  return list;
}

class _HistoryEntry {
  const _HistoryEntry({
    required this.action,
    required this.performedBy,
    required this.timestamp,
    this.details = '',
  });

  final String action;
  final String performedBy;
  final String timestamp;
  final String details;
}

List<_HistoryEntry> _buildHistoryItems(
  Map<String, dynamic> ticket,
  int attachmentCount,
) {
  final rawHistory = ticket['history'];
  if (rawHistory is List && rawHistory.isNotEmpty) {
    return rawHistory.whereType<Map>().map((h) {
      return _HistoryEntry(
        action: (h['action'] ?? 'Updated').toString(),
        performedBy: (h['performed_by'] ?? 'System').toString(),
        timestamp: _formatDateTime(h['created_at']),
        details: (h['details'] ?? '').toString().trim(),
      );
    }).toList();
  }

  final items = <_HistoryEntry>[];
  final raisedBy = (ticket['raised_by'] ?? ticket['reporter'] ?? 'QA Member').toString();
  final raisedAt = _formatDateTime(ticket['raised_at'] ?? ticket['created_at']);
  items.add(
    _HistoryEntry(
      action: 'Ticket Raised',
      performedBy: raisedBy,
      timestamp: raisedAt,
      details: attachmentCount > 0
          ? 'Submitted with $attachmentCount proof attachment${attachmentCount == 1 ? '' : 's'}.'
          : 'Initial defect ticket submitted.',
    ),
  );

  final assignee = (ticket['assigned_to'] ?? '').toString().trim();
  if (assignee.isNotEmpty && assignee.toLowerCase() != 'unassigned') {
    items.add(
      _HistoryEntry(
        action: 'Assigned to Developer',
        performedBy: assignee,
        timestamp: raisedAt,
      ),
    );
  }

  final status = (ticket['status'] ?? 'Open').toString();
  if (status.toLowerCase() == 'in progress') {
    items.add(
      _HistoryEntry(
        action: 'Work In Progress',
        performedBy: assignee.isNotEmpty ? assignee : 'Developer',
        timestamp: _formatDateTime(ticket['locked_at'] ?? ticket['updated_at'] ?? ticket['created_at']),
      ),
    );
  }

  final resolvedBy = (ticket['resolved_by'] ?? '').toString().trim();
  if (resolvedBy.isNotEmpty || (ticket['resolved_at'] ?? '').toString().isNotEmpty) {
    items.add(
      _HistoryEntry(
        action: 'Marked Resolved',
        performedBy: resolvedBy.isNotEmpty ? resolvedBy : 'Developer',
        timestamp: _formatDateTime(ticket['resolved_at']),
        details: (ticket['resolution_notes'] ?? '').toString().trim(),
      ),
    );
  }

  final closedBy = (ticket['closed_by'] ?? '').toString().trim();
  if (closedBy.isNotEmpty || (ticket['closed_at'] ?? '').toString().isNotEmpty) {
    items.add(
      _HistoryEntry(
        action: 'Verified & Closed',
        performedBy: closedBy.isNotEmpty ? closedBy : 'QA Member',
        timestamp: _formatDateTime(ticket['closed_at']),
      ),
    );
  }

  return items;
}

String _formatDateTime(dynamic raw) {
  final s = (raw ?? '').toString().trim();
  if (s.isEmpty) return '—';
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
  final hour12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final amPm = local.hour >= 12 ? 'PM' : 'AM';
  final min = local.minute.toString().padLeft(2, '0');
  return '${local.day.toString().padLeft(2, '0')} ${months[local.month - 1]} ${local.year}, $hour12:$min $amPm';
}

BadgeTone _statusTone(String status) {
  switch (status.trim().toLowerCase()) {
    case 'resolved':
    case 'closed':
    case 'verified':
      return BadgeTone.success;
    case 'in progress':
      return BadgeTone.warning;
    case 'reopened':
      return BadgeTone.danger;
    default:
      return BadgeTone.primary;
  }
}

BadgeTone _severityTone(String severity) {
  switch (severity.trim().toLowerCase()) {
    case 'critical':
    case 'high':
      return BadgeTone.danger;
    case 'medium':
      return BadgeTone.warning;
    default:
      return BadgeTone.neutral;
  }
}
