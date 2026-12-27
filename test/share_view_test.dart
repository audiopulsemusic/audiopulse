import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:audiopulse_flutter/models/app_view.dart';
import 'package:audiopulse_flutter/providers/audio_provider.dart';
import 'package:audiopulse_flutter/services/app_update_service.dart';
import 'package:audiopulse_flutter/services/audio_player_service.dart';
import 'package:audiopulse_flutter/views/share_view.dart';

void main() {
  testWidgets('ShareView renders and reliably switches between all 3 iOS QR codes and Android', (tester) async {
    // Vérifie aussi qu'une URL personnalisée corrompue / non-HTTPS en cache est ignorée
    SharedPreferences.setMockInitialValues({
      'share_url_ios': 'http://insecure.local/broken.ipa',
    });

    final playerService = AudioPlayerService();
    final audioProvider = AudioProvider(playerService);
    audioProvider.setActiveView(AppView.share);

    await tester.pumpWidget(
      MaterialApp(
        home: ChangeNotifierProvider<AudioProvider>.value(
          value: audioProvider,
          child: const ShareView(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Check header
    expect(find.text('Partager Audio Pulse'), findsOneWidget);
    expect(find.text('PARTAGE INSTANTANÉ'), findsOneWidget);
    expect(find.text('LUMINOSITÉ MAX'), findsNothing);

    // Check platform buttons
    expect(find.text('iOS (iPhone)'), findsOneWidget);
    expect(find.text('Android'), findsOneWidget);

    // QR #1 : SideStore par défaut
    expect(find.text('Téléchargement pour iOS'), findsOneWidget);
    expect(find.text('SideStore'), findsOneWidget);
    expect(find.text('AltStore'), findsOneWidget);
    expect(find.text('Fichier .ipa'), findsOneWidget);
    expect(find.text('Installation recommandée sur iPhone (SideStore)'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>(AppUpdateService.buildSideStoreAddSourceUri().toString())),
      findsOneWidget,
    );
    final sideStoreQr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(sideStoreQr.gapless, isTrue);
    expect(sideStoreQr.errorCorrectionLevel, QrErrorCorrectLevel.L);

    // QR #2 : AltStore
    await tester.tap(find.text('AltStore'));
    await tester.pumpAndSettle();
    expect(find.text('Installation sur iPhone (AltStore)'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>(AppUpdateService.buildAltStoreAddSourceUri().toString())),
      findsOneWidget,
    );

    // QR #3 : Fichier .ipa (ignore l'URL http:// corrompue en prefs et utilise l'URL HTTPS officielle)
    await tester.tap(find.text('Fichier .ipa'));
    await tester.pumpAndSettle();
    expect(find.text('Installation manuelle (.ipa / Sideloadly)'), findsOneWidget);
    expect(find.text('Modifier'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>(
          'https://github.com/audiopulsemusic/audiopulse/releases/latest/download/AudioPulse.ipa',
        ),
      ),
      findsOneWidget,
    );
    final ipaQr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(ipaQr.errorCorrectionLevel, QrErrorCorrectLevel.M);

    // QR #4 : Web App (PWA Safari sans PC)
    await tester.tap(find.text('Web App'));
    await tester.pumpAndSettle();
    expect(find.text('Installation instantanée sans PC (Web App Safari)'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('https://audiopulse.pages.dev')),
      findsOneWidget,
    );

    // Tap Android button
    await tester.tap(find.text('Android'));
    await tester.pumpAndSettle();

    expect(find.text('Téléchargement pour Android'), findsOneWidget);
    expect(find.text('Installation sur Android'), findsOneWidget);

    // Check actions
    expect(find.text('Copier le lien'), findsOneWidget);
    expect(find.text('Modifier'), findsOneWidget);
  });
}
