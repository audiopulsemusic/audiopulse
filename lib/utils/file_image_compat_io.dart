import 'dart:io' as io;
import 'package:flutter/widgets.dart';

ImageProvider<Object> createFileImageProvider(String path) =>
    FileImage(io.File(path));

Widget createFileImageWidget(
  String path, {
  double? width,
  double? height,
  BoxFit? fit,
  int? cacheWidth,
  int? cacheHeight,
  ImageErrorWidgetBuilder? errorBuilder,
}) {
  return Image.file(
    io.File(path),
    width: width,
    height: height,
    fit: fit,
    cacheWidth: cacheWidth,
    cacheHeight: cacheHeight,
    errorBuilder: errorBuilder,
  );
}
