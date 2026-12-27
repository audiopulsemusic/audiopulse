/// Native stub for Web CSV file picker and Web Share API export.
Future<bool> webExportCsvFile(String filename, String content) async => false;

Future<String?> webPickCsvFile({int maxBytes = 2 * 1024 * 1024}) async => null;
