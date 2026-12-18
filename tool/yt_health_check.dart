// ignore_for_file: avoid_print

import 'dart:io';

import 'package:audiopulse_flutter/services/fetch/innertube/yt_innertube.dart';
import 'package:flutter_test/flutter_test.dart';

/// Outil de veille & diagnostic en 1 commande du moteur InnerTube autonome.
///
/// Exécution :
///   flutter test --reporter expanded tool/yt_health_check.dart
///
/// Teste individuellement chaque profil client (`android_sdkless`, `android_vr`,
/// `ios`, `android`), la lecture HTTP Range réelle (début + seek > 1 Mo),
/// ainsi que `searchVideos`, `searchPlaylists`, `searchChannels`, `getPlaylist`
/// et `getChannelDetails`.
void main() {
  HttpOverrides.global = null;

  test('Diagnostic complet en direct du moteur InnerTube autonome', () async {
    const testVideoId = 'bKRCnm0T5ok';
    const testQuery = 'Daft Punk Veridis Quo';

    final client = YtInnertubeClient();
    int healthyPlayerProfiles = 0;
    bool catalogHealthy = true;

    print('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    print(' 🩺 DIAGNOSTIC MOTEUR INNERTUBE AUTONOME (AudioPulse)');
    print('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n');

    print('1️⃣  Test des profils de streaming (/youtubei/v1/player + Range > 1 Mo)');
    for (final profile in YtClientProfiles.defaultPlayerProfiles) {
      final sw = Stopwatch()..start();
      try {
        final manifest = await client.getStreamManifest(
          testVideoId,
          profiles: [profile],
          verifyStreamReachability: true,
        );
        final bestAudio = manifest.audioOnly.withHighestBitrateOrNull();
        final bestMuxed = manifest.muxed.withHighestBitrateOrNull();
        final candidate = bestAudio ?? bestMuxed;

        if (candidate == null) {
          print('  ❌ [${profile.id.padRight(15)}] Manifeste vide (${sw.elapsedMilliseconds} ms)');
          continue;
        }

        // Test réel d'un seek au-delà de 1 Mo (ou à 50 % si fichier < 2 Mo)
        final seekStart = candidate.totalBytes > 1200000
            ? 1048576
            : (candidate.totalBytes ~/ 2);
        final seekEnd = (seekStart + 32768).clamp(0, candidate.totalBytes);
        int received = 0;
        await for (final chunk in client.openByteStream(
          candidate,
          start: seekStart,
          endExclusive: seekEnd,
        )) {
          received += chunk.length;
        }
        sw.stop();

        if (received > 0) {
          healthyPlayerProfiles++;
          print(
            '  ✅ [${profile.id.padRight(15)}] OK en ${sw.elapsedMilliseconds} ms | '
            'audioOnly=${manifest.audioOnly.length}, muxed=${manifest.muxed.length} | '
            'best: itag ${candidate.tag} (${candidate.container.name}, ${candidate.trueAudioBitrateKbps} kbps) | '
            'seek @$seekStart -> $received octets',
          );
        } else {
          print('  ⚠️ [${profile.id.padRight(15)}] 0 octet reçu au seek @$seekStart');
        }
      } catch (e) {
        sw.stop();
        print('  ❌ [${profile.id.padRight(15)}] ÉCHEC (${sw.elapsedMilliseconds} ms): $e');
      }
    }

    print('\n2️⃣  Test Recherche & Navigation JSON (/youtubei/v1/search & browse)');
    try {
      final sw = Stopwatch()..start();
      final videos = await client.searchVideos(testQuery, limit: 5);
      print('  ${videos.isNotEmpty ? "✅" : "❌"} searchVideos     : ${videos.length} résultats (${sw.elapsedMilliseconds} ms)${videos.isNotEmpty ? " -> ${videos.first.title} [${videos.first.id}]" : ""}');
      if (videos.isEmpty) catalogHealthy = false;

      sw..reset()..start();
      final playlists = await client.searchPlaylists('Daft Punk Discovery', limit: 5);
      print('  ${playlists.isNotEmpty ? "✅" : "❌"} searchPlaylists  : ${playlists.length} résultats (${sw.elapsedMilliseconds} ms)${playlists.isNotEmpty ? " -> ${playlists.first.title} [${playlists.first.id}]" : ""}');
      if (playlists.isEmpty) catalogHealthy = false;

      if (playlists.isNotEmpty) {
        sw..reset()..start();
        final pl = await client.getPlaylist(playlists.first.id, maxVideos: 15);
        final count = pl?.videos.length ?? 0;
        print('  ${count > 0 ? "✅" : "❌"} getPlaylist      : $count pistes extraites (${sw.elapsedMilliseconds} ms)');
        if (count == 0) catalogHealthy = false;
      }

      sw..reset()..start();
      final channels = await client.searchChannels('Daft Punk', limit: 3);
      print('  ${channels.isNotEmpty ? "✅" : "❌"} searchChannels   : ${channels.length} résultats (${sw.elapsedMilliseconds} ms)${channels.isNotEmpty ? " -> ${channels.first.title} [${channels.first.id}]" : ""}');
      if (channels.isEmpty) catalogHealthy = false;

      if (channels.isNotEmpty) {
        sw..reset()..start();
        final ch = await client.getChannelDetails(channels.first.id);
        final ok = ch != null && ch.logoUrl.isNotEmpty;
        print('  ${ok ? "✅" : "❌"} getChannelDetails: ${ch?.title ?? "null"} | logo=${ch?.logoUrl.isNotEmpty ?? false} | banner=${ch?.bannerUrl.isNotEmpty ?? false} (${sw.elapsedMilliseconds} ms)');
        if (!ok) catalogHealthy = false;
      }
    } catch (e) {
      catalogHealthy = false;
      print('  ❌ Erreur catalogue: $e');
    } finally {
      client.close();
    }

    print('\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');
    print(
      ' BILAN : $healthyPlayerProfiles/${YtClientProfiles.defaultPlayerProfiles.length} profils player actifs | '
      'Catalogue JSON : ${catalogHealthy ? "OK" : "DÉGRADÉ"}',
    );
    print('━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━');

    expect(
      healthyPlayerProfiles,
      greaterThan(0),
      reason: 'Au moins un profil player InnerTube doit résoudre et streamer avec succès.',
    );
    expect(
      catalogHealthy,
      isTrue,
      reason: 'Les endpoints JSON search/browse doivent retourner des résultats valides.',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
