import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Exports a CSV string on Web: uses the native iOS Share Sheet
/// (`navigator.share({ files })`) when supported (iOS Safari PWA), falling back
/// to a standard `<a download>` trigger on desktop browsers.
Future<bool> webExportCsvFile(String filename, String content) async {
  try {
    final bytes = utf8.encode(content);
    final file = web.File(
      <JSAny>[bytes.toJS].toJS,
      filename,
      web.FilePropertyBag(type: 'text/csv;charset=utf-8'),
    );

    try {
      final shareData = web.ShareData(
        title: filename,
        files: <web.File>[file].toJS,
      );
      if (web.window.navigator.canShare(shareData)) {
        await web.window.navigator.share(shareData).toDart;
        return true;
      }
    } catch (_) {
      // Fall through to anchor download if Web Share was unavailable or unsupported.
    }

    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'text/csv;charset=utf-8'),
    );
    final objectUrl = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = objectUrl
      ..download = filename
      ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
    Future<void>.delayed(const Duration(seconds: 5), () {
      web.URL.revokeObjectURL(objectUrl);
    });
    return true;
  } catch (_) {
    return false;
  }
}

/// Opens the native browser / iOS Files picker for a `.csv` file and returns
/// its UTF-8 text content (strictly bounded to [maxBytes]).
Future<String?> webPickCsvFile({int maxBytes = 2 * 1024 * 1024}) async {
  final completer = Completer<String?>();
  final input = web.document.createElement('input') as web.HTMLInputElement
    ..type = 'file'
    ..accept = '.csv,text/csv,text/plain'
    ..style.display = 'none';

  void finish(String? value) {
    if (!completer.isCompleted) {
      completer.complete(value);
    }
    input.remove();
  }

  input.addEventListener(
    'change',
    (web.Event _) {
      final files = input.files;
      if (files == null || files.length == 0) {
        finish(null);
        return;
      }
      final file = files.item(0);
      if (file == null) {
        finish(null);
        return;
      }
      if (file.size > maxBytes) {
        if (!completer.isCompleted) {
          completer.completeError(
            const FormatException('Fichier CSV supérieur à 2 Mo.'),
          );
        }
        input.remove();
        return;
      }
      final reader = web.FileReader();
      reader.addEventListener(
        'load',
        (web.Event _) {
          final result = reader.result;
          finish(result != null ? (result as JSString).toDart : null);
        }.toJS,
      );
      reader.addEventListener(
        'error',
        ((web.Event _) => finish(null)).toJS,
      );
      reader.readAsText(file, 'utf-8');
    }.toJS,
  );

  input.addEventListener(
    'cancel',
    ((web.Event _) => finish(null)).toJS,
  );

  web.document.body?.appendChild(input);
  input.click();
  return completer.future;
}
