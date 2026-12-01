import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

Future<String?> _blobToDataUrl(JSObject blob) {
  final completer = Completer<String?>();
  final readerCtor = globalContext.getProperty<JSFunction>('FileReader'.toJS);
  final reader = readerCtor.callAsConstructor<JSObject>();

  reader.setProperty(
    'onload'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) {
        final result = reader.getProperty<JSAny?>('result'.toJS);
        completer.complete(
          result.isA<JSString>() ? (result as JSString).toDart : null,
        );
      }
    }).toJS,
  );
  reader.setProperty(
    'onerror'.toJS,
    ((JSAny? _) {
      if (!completer.isCompleted) completer.complete(null);
    }).toJS,
  );

  reader.callMethod<JSAny?>('readAsDataURL'.toJS, blob);
  return completer.future;
}

/// Reads the first image from `navigator.clipboard.read()` as a `data:image/...` URL.
Future<String?> readClipboardImageDataUrl() async {
  try {
    final navAny = globalContext.getProperty<JSAny?>('navigator'.toJS);
    if (!navAny.isA<JSObject>()) return null;
    final nav = navAny as JSObject;
    final clipboardAny = nav.getProperty<JSAny?>('clipboard'.toJS);
    if (!clipboardAny.isA<JSObject>()) return null;
    final clipboard = clipboardAny as JSObject;
    final readFn = clipboard.getProperty<JSAny?>('read'.toJS);
    if (!readFn.isA<JSFunction>()) return null;

    final promise = clipboard.callMethod<JSPromise<JSAny?>>('read'.toJS);
    final itemsAny = await promise.toDart;
    if (!itemsAny.isA<JSObject>()) return null;
    final items = itemsAny as JSObject;

    final length =
        (items.getProperty<JSAny?>('length'.toJS) as JSNumber?)?.toDartInt ?? 0;
    for (var i = 0; i < length; i++) {
      final itemAny = items.getProperty<JSAny?>(i.toString().toJS);
      if (!itemAny.isA<JSObject>()) continue;
      final item = itemAny as JSObject;
      final typesAny = item.getProperty<JSAny?>('types'.toJS);
      if (!typesAny.isA<JSObject>()) continue;
      final types = typesAny as JSObject;
      final tLen =
          (types.getProperty<JSAny?>('length'.toJS) as JSNumber?)?.toDartInt ?? 0;
      for (var t = 0; t < tLen; t++) {
        final mimeAny = types.getProperty<JSAny?>(t.toString().toJS);
        final mime = mimeAny.isA<JSString>() ? (mimeAny as JSString).toDart : '';
        if (mime.startsWith('image/')) {
          final blobPromise =
              item.callMethod<JSPromise<JSAny?>>('getType'.toJS, mime.toJS);
          final blobAny = await blobPromise.toDart;
          if (blobAny.isA<JSObject>()) {
            return await _blobToDataUrl(blobAny as JSObject);
          }
        }
      }
    }
  } catch (_) {
    // Clipboard access blocked or unavailable.
  }
  return null;
}

/// Registers a window `paste` listener that captures pasted screenshot images.
VoidCallback registerWebImagePasteListener(void Function(String dataUrl) onImage) {
  final listener = ((JSAny? evAny) {
    if (!evAny.isA<JSObject>()) return;
    final ev = evAny as JSObject;
    final clipAny = ev.getProperty<JSAny?>('clipboardData'.toJS);
    if (!clipAny.isA<JSObject>()) return;
    final clipData = clipAny as JSObject;
    final itemsAny = clipData.getProperty<JSAny?>('items'.toJS);
    if (!itemsAny.isA<JSObject>()) return;
    final items = itemsAny as JSObject;
    final length =
        (items.getProperty<JSAny?>('length'.toJS) as JSNumber?)?.toDartInt ?? 0;
    for (var i = 0; i < length; i++) {
      final itemAny = items.getProperty<JSAny?>(i.toString().toJS);
      if (!itemAny.isA<JSObject>()) continue;
      final item = itemAny as JSObject;
      final typeAny = item.getProperty<JSAny?>('type'.toJS);
      final type = typeAny.isA<JSString>() ? (typeAny as JSString).toDart : '';
      if (type.startsWith('image/')) {
        final fileAny = item.callMethod<JSAny?>('getAsFile'.toJS);
        if (fileAny.isA<JSObject>()) {
          ev.callMethod<JSAny?>('preventDefault'.toJS);
          _blobToDataUrl(fileAny as JSObject).then((dataUrl) {
            if (dataUrl != null && dataUrl.isNotEmpty) {
              onImage(dataUrl);
            }
          });
          return;
        }
      }
    }
  }).toJS;

  globalContext.callMethod<JSAny?>('addEventListener'.toJS, 'paste'.toJS, listener);
  return () {
    globalContext.callMethod<JSAny?>(
      'removeEventListener'.toJS,
      'paste'.toJS,
      listener,
    );
  };
}
