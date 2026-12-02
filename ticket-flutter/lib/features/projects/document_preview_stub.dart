import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';

Widget buildWebBlobPreview({
  required Uint8List bytes,
  required String mimeType,
  required bool isVideo,
  required String fileName,
  required VoidCallback onDownload,
}) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isVideo ? Icons.videocam_outlined : Icons.picture_as_pdf_outlined,
            size: 48,
          ),
          const SizedBox(height: 12),
          Text(
            fileName,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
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
