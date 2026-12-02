import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

int _previewViewCounter = 0;

Widget buildWebBlobPreview({
  required Uint8List bytes,
  required String mimeType,
  required bool isVideo,
  required String fileName,
  required VoidCallback onDownload,
}) {
  return _WebBlobPreviewWidget(
    bytes: bytes,
    mimeType: mimeType,
    isVideo: isVideo,
  );
}

class _WebBlobPreviewWidget extends StatefulWidget {
  const _WebBlobPreviewWidget({
    required this.bytes,
    required this.mimeType,
    required this.isVideo,
  });

  final Uint8List bytes;
  final String mimeType;
  final bool isVideo;

  @override
  State<_WebBlobPreviewWidget> createState() => _WebBlobPreviewWidgetState();
}

class _WebBlobPreviewWidgetState extends State<_WebBlobPreviewWidget> {
  late final String _viewType;
  late final String _blobUrl;

  @override
  void initState() {
    super.initState();
    _previewViewCounter++;
    _viewType = 'doc-preview-$_previewViewCounter';

    final parts = <JSAny>[widget.bytes.toJS].toJS;
    final blob = web.Blob(
      parts,
      web.BlobPropertyBag(type: widget.mimeType),
    );
    _blobUrl = web.URL.createObjectURL(blob);

    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      if (widget.isVideo) {
        final video = web.HTMLVideoElement()
          ..src = _blobUrl
          ..controls = true
          ..autoplay = false
          ..style.width = '100%'
          ..style.height = '100%'
          ..style.backgroundColor = '#000000'
          ..style.borderRadius = '10px';
        return video;
      } else {
        final iframe = web.HTMLIFrameElement()
          ..src = _blobUrl
          ..style.width = '100%'
          ..style.height = '100%'
          ..style.border = 'none'
          ..style.borderRadius = '10px';
        return iframe;
      }
    });
  }

  @override
  void dispose() {
    web.URL.revokeObjectURL(_blobUrl);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView(viewType: _viewType);
  }
}
