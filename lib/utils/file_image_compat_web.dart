import 'package:flutter/widgets.dart';

/// On Flutter Web, offline artwork is served via `NetworkImage('/offline-media/covers/...')`
/// rather than `dart:io` `FileImage`. These fallbacks are only for compile-time parity.
ImageProvider<Object> createFileImageProvider(String path) =>
    NetworkImage(path);

Widget createFileImageWidget(
  String path, {
  double? width,
  double? height,
  BoxFit? fit,
  int? cacheWidth,
  int? cacheHeight,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  return Image.network(
    path,
    width: width,
    height: height,
    fit: fit,
    cacheWidth: cacheWidth,
    cacheHeight: cacheHeight,
    errorBuilder: errorBuilder,
  );
}
