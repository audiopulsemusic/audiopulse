/// Native stub for Web Cache Storage offline media store.
class WebOfflineMediaStore {
  WebOfflineMediaStore._();
  static final WebOfflineMediaStore instance = WebOfflineMediaStore._();

  Future<bool> requestPersistentStorage() async => false;

  Future<({int usedBytes, int quotaBytes})?> getStorageEstimate() async => null;

  Future<String?> downloadTrackAudio(
    String trackId,
    Uri streamUri, {
    void Function(double progress)? onProgress,
  }) async =>
      null;

  Future<String?> cacheArtwork(String hash, Uri imageUri) async => null;

  Future<bool> hasOfflineTrack(String trackId) async => false;

  Future<bool> hasOfflineCover(String hash) async => false;

  Future<void> deleteOfflineTrack(String trackId) async {}

  Future<void> deleteOfflineCover(String hash) async {}

  Future<void> clearAll() async {}
}
