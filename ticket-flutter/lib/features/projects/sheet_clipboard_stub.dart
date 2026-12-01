import 'package:flutter/foundation.dart';

/// Reads an image from the system clipboard as a base64 `data:image/...` URI
/// when running on Web. Returns `null` on unsupported platforms or if empty.
Future<String?> readClipboardImageDataUrl() async => null;

/// Registers a global paste listener for clipboard images on Web.
VoidCallback registerWebImagePasteListener(void Function(String dataUrl) onImage) =>
    () {};
