import 'package:audiopulse_flutter/main_uikit.dart';
import 'package:audiopulse_flutter/uikit/uikit_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('AudioPulseUiKitApp monte toutes les sections et ouvre les filtres', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(const AudioPulseUiKitApp());
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Audio Pulse — UI Kit'), findsOneWidget);
    for (final section in UiKitSectionId.values) {
      expect(find.text(section.label), findsOneWidget);
    }

    // Navigation vers la section Logos & Icônes OS
    await tester.tap(find.text(UiKitSectionId.logos.label));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Logo Master — Verre Optique (1024×1024)'), findsOneWidget);
    expect(find.text('iOS Squircle'), findsOneWidget);
    expect(find.text('Android Cercle (72dp)'), findsOneWidget);

    // Navigation vers la section Modales & Scènes
    await tester.tap(find.text(UiKitSectionId.modals.label));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Modales & Dialogues interactifs'), findsOneWidget);

    // Navigation vers la section Pistes, Albums & Artistes
    await tester.tap(find.text(UiKitSectionId.library.label));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('TrackTile (Interactif)'), findsOneWidget);
    expect(find.text('Midnight Glass Resonance'), findsAtLeastNWidgets(1));
  });
}
