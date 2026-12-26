import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';

import '../models/album.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import '../theme/scroll_light_physics.dart';
import '../views/search/artist_group_widgets.dart';
import '../views/search/search_skeletons.dart';
import '../views/share_view.dart';
import '../widgets/album_horizontal_carousel.dart';
import '../widgets/album_playlist_stage.dart';
import '../widgets/app_network_image.dart';
import '../widgets/apple_music_import_wizard.dart';
import '../widgets/audio_quality_badge.dart';
import '../widgets/bottom_nav.dart';
import '../widgets/ghost_candidate_picker_sheet.dart';
import '../widgets/glass_surface.dart';
import '../widgets/track_actions_modal.dart';
import '../widgets/track_metadata_badges.dart';
import '../widgets/track_tile.dart';
import '../widgets/update_available_dialog.dart';
import '../widgets/view_hero_banner.dart';
import 'uikit_data.dart';

/// Identifiants des sections du catalogue UI Kit.
enum UiKitSectionId {
  tokens('Tokens & Palette', LucideIcons.palette),
  logos('Logos & Icônes OS', LucideIcons.gem),
  surfaces('Matières & Verre', LucideIcons.layers),
  controls('Boutons & Contrôles', LucideIcons.mouse_pointer_click),
  badges('Bannières, Badges & Squelettes', LucideIcons.tag),
  library('Pistes, Albums & Artistes', LucideIcons.disc),
  player('Dock, Lecteur & Partage', LucideIcons.play),
  modals('Modales, Scènes & Dialogues', LucideIcons.panel_bottom);

  final String label;
  final IconData icon;

  const UiKitSectionId(this.label, this.icon);
}

class UiKitSectionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String sourceFile;
  final Widget child;

  const UiKitSectionCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.sourceFile,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.blackCardDecoration(borderRadius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: const Color(0x12FFFFFF),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Text(
                  sourceFile,
                  style: const TextStyle(
                    fontSize: 10.5,
                    color: AppTheme.textSecondary,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}

/// Section 1 : Couleurs, typographie et tempérage minéral `AppTheme`.
class UiKitTokensSection extends StatefulWidget {
  const UiKitTokensSection({super.key});

  @override
  State<UiKitTokensSection> createState() => _UiKitTokensSectionState();
}

class _UiKitTokensSectionState extends State<UiKitTokensSection> {
  Color _rawSeed = const Color(0xFF9D4EDD);

  static const _swatches = <({String name, Color color})>[
    (name: 'background', color: AppTheme.background),
    (name: 'surfaceElevated', color: AppTheme.surfaceElevated),
    (name: 'surfaceSheet', color: AppTheme.surfaceSheet),
    (name: 'surfaceToast', color: AppTheme.surfaceToast),
    (name: 'surfaceCard', color: AppTheme.surfaceCard),
    (name: 'surfaceActive', color: AppTheme.surfaceActive),
    (name: 'accentPure', color: AppTheme.accentPure),
    (name: 'textSilver', color: AppTheme.textSilver),
    (name: 'textSecondary', color: AppTheme.textSecondary),
    (name: 'textMuted', color: AppTheme.textMuted),
    (name: 'accentDestructive', color: AppTheme.accentDestructive),
    (name: 'accentDestructiveSoft', color: AppTheme.accentDestructiveSoft),
  ];

  static const _mineralCandidates = <Color>[
    Color(0xFF9D4EDD),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFE11D48),
    Color(0xFFA1A1AA),
  ];

  @override
  Widget build(BuildContext context) {
    final tempered = AppTheme.toMatteMineralColor(_rawSeed);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'Palette Monochrome Black Card & Sémantique',
          subtitle:
              'Tokens OLED noirs profonds, hiérarchie platine/graphite et unique accent carmin destructeur.',
          sourceFile: 'lib/theme/app_theme.dart',
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _swatches.map((swatch) {
              return Container(
                width: 146,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0x0AFFFFFF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: swatch.color,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: AppTheme.borderMedium),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            swatch.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          Text(
                            '#${swatch.color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}',
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: AppTheme.textMuted,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
        UiKitSectionCard(
          title: 'Tempérage Minéral (toMatteMineralColor)',
          subtitle:
              'Convertit une couleur extraite de pochette en teinte minérale mate infusée dans le verre sablé.',
          sourceFile: 'AppTheme.toMatteMineralColor',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _mineralCandidates.map((c) {
                  final selected = c == _rawSeed;
                  return InkWell(
                    onTap: () => setState(() => _rawSeed = c),
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? Colors.white : AppTheme.borderLight,
                          width: selected ? 2.2 : 1.0,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _rawSeed.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: _rawSeed.withValues(alpha: 0.6)),
                      ),
                      child: const Text(
                        'Couleur brute (pochette)',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(LucideIcons.arrow_right, size: 16),
                  ),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(14),
                      decoration: AppTheme.matteRoughGlassDecoration(
                        borderRadius: 14,
                        isActive: true,
                        accentColor: tempered,
                      ),
                      child: const Text(
                        'Verre sablé minéral actif',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Section 2 : Logos officiels & déclinaisons iOS / Android / Desktop.
class UiKitLogosSection extends StatefulWidget {
  const UiKitLogosSection({super.key});

  @override
  State<UiKitLogosSection> createState() => _UiKitLogosSectionState();
}

class _UiKitLogosSectionState extends State<UiKitLogosSection> {
  bool _showSafeZoneGrid = true;
  Color _tintColor = const Color(0xFF94A3B8);

  static const _tintPalette = <Color>[
    Color(0xFF94A3B8),
    Color(0xFF38BDF8),
    Color(0xFFA78BFA),
    Color(0xFFF472B6),
    Color(0xFF34D399),
    Color(0xFFFBBF24),
  ];

  Widget _buildVariantPreview(
    String webRelativePath, {
    required double size,
    Widget? fallback,
  }) {
    final assetFallback = fallback ??
        Image.asset(
          'assets/icon/app_icon.png',
          width: size,
          height: size,
          fit: BoxFit.cover,
        );
    if (!kIsWeb) return assetFallback;
    return Image.network(
      webRelativePath,
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => assetFallback,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'Logo Master — Verre Optique (1024×1024)',
          subtitle:
              'Actif principal `assets/icon/app_icon.png` : croche en verre sculpté calibrée à 50,5 % de hauteur sur fond obsidienne #08080A.',
          sourceFile: 'assets/icon/app_icon.png',
          child: Wrap(
            spacing: 20,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppTheme.borderMedium),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: Image.asset(
                    'assets/icon/app_icon.png',
                    width: 148,
                    height: 148,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Déclinaisons multi-tailles (Desktop, Dock, Favicon)',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 14,
                    runSpacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    children: [
                      for (final size in [96.0, 64.0, 40.0, 24.0, 16.0])
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(size * 0.22),
                              child: Image.asset(
                                'assets/icon/app_icon.png',
                                width: size,
                                height: size,
                                fit: BoxFit.cover,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${size.round()}px',
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: AppTheme.textSecondary,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
        UiKitSectionCard(
          title: 'Déclinaisons iOS & Android Adaptive (Safe Zone 66/108dp)',
          subtitle:
              'Vérification visuelle des masques système (Squircle iOS, iOS 18 Tinted, Cercle/Squircle Android et Monochrome Material You).',
          sourceFile: 'assets/icon_variants/*',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 18,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Switch(
                        value: _showSafeZoneGrid,
                        onChanged: (v) => setState(() => _showSafeZoneGrid = v),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'Grille Safe Zone (66dp)',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSilver),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Teinte Tinted / Material You :',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSilver),
                      ),
                      const SizedBox(width: 8),
                      for (final c in _tintPalette)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            onTap: () => setState(() => _tintColor = c),
                            borderRadius: BorderRadius.circular(999),
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: c == _tintColor
                                      ? Colors.white
                                      : AppTheme.borderLight,
                                  width: c == _tintColor ? 2.0 : 1.0,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 18,
                runSpacing: 18,
                children: [
                  _buildOsIconTile(
                    label: 'iOS Squircle',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset(
                        'assets/icon/app_icon.png',
                        width: 108,
                        height: 108,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  _buildOsIconTile(
                    label: 'iOS 18 Tinted',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: ColorFiltered(
                        colorFilter: ColorFilter.mode(
                          _tintColor,
                          BlendMode.modulate,
                        ),
                        child: _buildVariantPreview(
                          'icon_variants/ios_tinted.png',
                          size: 108,
                        ),
                      ),
                    ),
                  ),
                  _buildOsIconTile(
                    label: 'Android Cercle (72dp)',
                    child: _buildAdaptiveAndroidPreview(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  _buildOsIconTile(
                    label: 'Android Squircle (72dp)',
                    child: _buildAdaptiveAndroidPreview(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                  _buildOsIconTile(
                    label: 'Android Monochrome',
                    child: ClipOval(
                      child: Container(
                        width: 108,
                        height: 108,
                        color: _tintColor.withValues(alpha: 0.22),
                        child: Transform.scale(
                          scale: 1.5,
                          child: ColorFiltered(
                            colorFilter: ColorFilter.mode(
                              _tintColor,
                              BlendMode.srcIn,
                            ),
                            child: _buildVariantPreview(
                              'icon_variants/android_monochrome.png',
                              size: 108,
                              fallback: const Center(
                                child: Icon(
                                  LucideIcons.eighth_note,
                                  size: 40,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAdaptiveAndroidPreview({required BorderRadius borderRadius}) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: SizedBox(
        width: 108,
        height: 108,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(color: const Color(0xFF08080A)),
            // Simule exactement le crop Android 108dp -> 72dp (zoom 1.5x sur le canevas)
            Transform.scale(
              scale: 1.5,
              child: _buildVariantPreview(
                'icon_variants/android_foreground.png',
                size: 108,
                fallback: Transform.scale(
                  scale: 0.70,
                  child: Image.asset(
                    'assets/icon/app_icon.png',
                    width: 108,
                    height: 108,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
            if (_showSafeZoneGrid)
              IgnorePointer(
                child: Container(
                  width: 99, // 66/72 * 108 = 99px safe-zone circle
                  height: 99,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0x8838BDF8),
                      width: 1.0,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildOsIconTile({required String label, required Widget child}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        const SizedBox(height: 8),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// Section 3 : GlassSurface, verre sablé mat, pilules verre poli et cartes Black Card.
class UiKitSurfacesSection extends StatefulWidget {
  const UiKitSurfacesSection({super.key});

  @override
  State<UiKitSurfacesSection> createState() => _UiKitSurfacesSectionState();
}

class _UiKitSurfacesSectionState extends State<UiKitSurfacesSection> {
  double _blurSigma = 22;
  bool _specular = true;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'GlassSurface & ScrollLightPhysics',
          subtitle:
              'Verre poli transparent avec flou optique, biseau spéculaire et dispersion lumineuse réactive au défilement.',
          sourceFile: 'lib/widgets/glass_surface.dart',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'blurSigma : ${_blurSigma.round()}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSilver,
                          ),
                        ),
                        Slider(
                          value: _blurSigma,
                          min: 0,
                          max: 36,
                          activeColor: AppTheme.accentPure,
                          onChanged: (v) => setState(() => _blurSigma = v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Row(
                    children: [
                      const Text(
                        'Reflet spéculaire',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSilver),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: _specular,
                        onChanged: (v) => setState(() => _specular = v),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  height: 150,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Color(0xFF3B0764),
                                Color(0xFF0F172A),
                                Color(0xFF065F46),
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              Container(
                                width: 84,
                                height: 84,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xAAEC4899),
                                ),
                              ),
                              Container(
                                width: 96,
                                height: 96,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xAA38BDF8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: GlassSurface(
                          blurSigma: _blurSigma,
                          topSpecularHighlight: _specular,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 16,
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                LucideIcons.sparkles,
                                size: 18,
                                color: AppTheme.textPrimary,
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'Surface GlassSurface (faites défiler la page pour animer la dispersion lumineuse)',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                              ElevatedButton(
                                onPressed: () {
                                  ScrollLightPhysics.instance.handleScrollNotification(
                                    ScrollUpdateNotification(
                                      metrics: FixedScrollMetrics(
                                        minScrollExtent: 0,
                                        maxScrollExtent: 1000,
                                        pixels: ScrollLightPhysics.instance.offset + 120,
                                        viewportDimension: 600,
                                        axisDirection: AxisDirection.down,
                                        devicePixelRatio: 1.0,
                                      ),
                                      context: context,
                                      scrollDelta: 36,
                                    ),
                                  );
                                },
                                style: AppTheme.primaryCtaStyle(
                                  borderRadius: 10,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                ),
                                child: const Text(
                                  'Impulsion',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        UiKitSectionCard(
          title: 'Décorations AppTheme (Verre sablé, Pilules & Black Card)',
          subtitle:
              'Toutes les variantes `BoxDecoration` exposées dans `AppTheme`.',
          sourceFile: 'lib/theme/app_theme.dart',
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _decorationPreview(
                'matteRoughGlass (repos)',
                AppTheme.matteRoughGlassDecoration(),
              ),
              _decorationPreview(
                'matteRoughGlass (actif minéral)',
                AppTheme.matteRoughGlassDecoration(
                  isActive: true,
                  accentColor: const Color(0xFF0EA5E9),
                ),
              ),
              _decorationPreview(
                'blackCardDecoration',
                AppTheme.blackCardDecoration(),
              ),
              _decorationPreview(
                'blackCard (elevated)',
                AppTheme.blackCardDecoration(elevated: true),
              ),
              _decorationPreview(
                'polishedGlassPill (repos)',
                AppTheme.polishedGlassPill(borderRadius: 16),
              ),
              Container(
                width: 210,
                padding: const EdgeInsets.all(14),
                decoration: AppTheme.polishedGlassPill(
                  borderRadius: 16,
                  isActive: true,
                  highContrastActive: true,
                ),
                child: const Text(
                  'polishedGlassPill (highContrast)',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.inkInverse,
                  ),
                ),
              ),
              _decorationPreview('glassPanel', AppTheme.glassPanel()),
              _decorationPreview(
                'glassPanelElevated',
                AppTheme.glassPanelElevated(borderRadius: 16),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _decorationPreview(String label, BoxDecoration decoration) {
    return Container(
      width: 210,
      padding: const EdgeInsets.all(14),
      decoration: decoration,
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppTheme.textPrimary,
        ),
      ),
    );
  }
}

/// Section 3 : Boutons, Switch, Progress, Toasts.
class UiKitControlsSection extends StatefulWidget {
  const UiKitControlsSection({super.key});

  @override
  State<UiKitControlsSection> createState() => _UiKitControlsSectionState();
}

class _UiKitControlsSectionState extends State<UiKitControlsSection> {
  bool _switchValue = true;
  double _progress = 0.64;

  @override
  Widget build(BuildContext context) {
    return UiKitSectionCard(
      title: 'Boutons, Contrôles & Feedback',
      subtitle:
          'Boutons CTA, verre fumé, actions destructrices, Switch et indicateurs de progression.',
      sourceFile: 'lib/theme/app_theme.dart',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: () =>
                    AppTheme.showToast(context, 'Action CTA principale déclenchée.'),
                style: AppTheme.primaryCtaStyle(),
                icon: const Icon(LucideIcons.play, size: 15),
                label: const Text(
                  'Primary CTA',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              ElevatedButton(
                onPressed: null,
                style: AppTheme.primaryCtaStyle(),
                child: const Text('CTA désactivé'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    AppTheme.showToast(context, 'Bouton secondaire verre fumé.'),
                style: AppTheme.glassOutlinedStyle(),
                icon: const Icon(LucideIcons.copy, size: 14),
                label: const Text('Glass Outlined'),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: AppTheme.polishedGlassPill(
                  borderRadius: 999,
                  isActive: false,
                ),
                child: const Icon(
                  LucideIcons.shuffle,
                  size: 15,
                  color: AppTheme.textSilver,
                ),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: AppTheme.polishedGlassPill(
                  borderRadius: 999,
                  isActive: true,
                ),
                child: const Icon(
                  LucideIcons.play,
                  size: 15,
                  color: AppTheme.textPrimary,
                ),
              ),
              ElevatedButton.icon(
                onPressed: () =>
                    AppTheme.showToast(context, 'Action destructrice (soft).'),
                style: AppTheme.destructiveButtonStyle(),
                icon: const Icon(LucideIcons.trash, size: 14),
                label: const Text('Supprimer'),
              ),
              ElevatedButton(
                onPressed: () =>
                    AppTheme.showToast(context, 'Action destructrice (solid).'),
                style: AppTheme.destructiveButtonStyle(solid: true),
                child: const Text('Confirmer suppression'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Switch(
                value: _switchValue,
                onChanged: (v) => setState(() => _switchValue = v),
              ),
              const SizedBox(width: 8),
              Text(
                _switchValue ? 'Switch activé' : 'Switch désactivé',
                style: const TextStyle(fontSize: 13, color: AppTheme.textSilver),
              ),
              const SizedBox(width: 24),
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2.2),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: _progress, minHeight: 6),
          ),
          Slider(
            value: _progress,
            activeColor: AppTheme.accentPure,
            onChanged: (v) => setState(() => _progress = v),
          ),
        ],
      ),
    );
  }
}

/// Section 4 : ViewHeroBanner, Badges audio/source/explicite, AppNetworkImage et Skeletons.
class UiKitBadgesSection extends StatelessWidget {
  const UiKitBadgesSection({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'ViewHeroBanner',
          subtitle: 'Bannière d\'en-tête unifiée des écrans principaux.',
          sourceFile: 'lib/widgets/view_hero_banner.dart',
          child: ViewHeroBanner(
            tagIcon: LucideIcons.sliders_horizontal,
            tagLabel: 'EXEMPLE D\'EN-TÊTE',
            title: 'Bibliothèque & Découverte',
            subtitle:
                'Finition verre poli transparent, reflet spéculaire supérieur et pilule badge.',
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: AppTheme.polishedGlassPill(),
              child: const Text(
                'v2.0.2',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ),
        ),
        UiKitSectionCard(
          title: 'Badges Métadonnées & Qualité Audio',
          subtitle:
              'AudioQualityBadge (`ECO`, `HQ`, `HI-FI`), TrackSourceBadge (`M`, `Y`), TrackExplicitBadge (`E`) et TrackBadgesRow.',
          sourceFile: 'audio_quality_badge.dart & track_metadata_badges.dart',
          child: Wrap(
            spacing: 16,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AudioQualityBadge(bitrate: 64),
                  AudioQualityBadge(bitrate: 112),
                  AudioQualityBadge(bitrate: 160),
                ],
              ),
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TrackSourceBadge(source: 'music'),
                  TrackSourceBadge(source: 'youtube'),
                  TrackExplicitBadge(),
                ],
              ),
              TrackBadgesRow(track: UiKitData.tracks.first),
              TrackBadgesRow(track: UiKitData.tracks[2]),
            ],
          ),
        ),
        UiKitSectionCard(
          title: 'AppNetworkImage & SearchSkeletons',
          subtitle:
              'Affichage de pochette (Data URI / réseau), fallback sans image et squelettes de chargement.',
          sourceFile: 'app_network_image.dart & search_skeletons.dart',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 14,
                runSpacing: 14,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AppNetworkImage(
                    imageUrl: UiKitData.coverObsidianRose,
                    width: 68,
                    height: 68,
                    borderRadius: 14,
                  ),
                  AppNetworkImage(
                    imageUrl: UiKitData.coverCyanMineral,
                    width: 68,
                    height: 68,
                    borderRadius: 34,
                  ),
                  const AppNetworkImage(
                    imageUrl: '',
                    width: 68,
                    height: 68,
                    borderRadius: 14,
                  ),
                  const SkeletonBox(width: 68, height: 68, borderRadius: 14),
                ],
              ),
              const SizedBox(height: 16),
              SearchSkeletons.buildSkeletonSearchResults(),
            ],
          ),
        ),
      ],
    );
  }
}

/// Section 5 : TrackTile, AlbumHorizontalCarousel, ArtistGroupBlock.
class UiKitLibrarySection extends StatelessWidget {
  const UiKitLibrarySection({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'TrackTile (Interactif)',
          subtitle:
              'Cliquez sur une piste pour basculer la lecture active ; appui long / clic droit pour ouvrir `TrackActionsModal`.',
          sourceFile: 'lib/widgets/track_tile.dart',
          child: ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: UiKitData.tracks.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, idx) => TrackTile(
              track: UiKitData.tracks[idx],
              playlistContext: UiKitData.tracks,
            ),
          ),
        ),
        UiKitSectionCard(
          title: 'AlbumHorizontalCarousel & ArtistGroupBlock',
          subtitle:
              'Carrousel horizontal d\'albums/EP/singles/playlists et bloc groupé de recherche artiste.',
          sourceFile: 'album_horizontal_carousel.dart & artist_group_widgets.dart',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AlbumHorizontalCarousel(
                items: UiKitData.albums,
                onAlbumTap: (album) => AlbumPlaylistStage.showAsBottomSheet(
                  context,
                  localTracks: album.tracks,
                  title: album.title,
                  artist: album.artist,
                  coverUrl: album.coverUrl,
                  genre: album.genre,
                  ambientColor: AppTheme.parseHexColor(album.ambientColor),
                ),
              ),
              const SizedBox(height: 18),
              ArtistGroupBlock(
                artistName: 'Klara Vance',
                artistId: 'artist-klara',
                tracks: UiKitData.tracks.take(2).toList(),
                artistAvatarUrl: UiKitData.coverObsidianRose,
                artistReleases: UiKitData.albums.take(2).toList(),
                artistPlaylists: [UiKitData.albums.last],
                onAlbumTap: (Album album) => AlbumPlaylistStage.showAsBottomSheet(
                  context,
                  localTracks: album.tracks,
                  title: album.title,
                  artist: album.artist,
                  coverUrl: album.coverUrl,
                  genre: album.genre,
                  ambientColor: AppTheme.parseHexColor(album.ambientColor),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Section 6 : Dock (`BottomNavBar` + `MiniPlayer`), `FullScreenPlayer`, `QueueDrawer` et `ShareView`.
class UiKitPlayerAndShareSection extends StatelessWidget {
  const UiKitPlayerAndShareSection({super.key});

  @override
  Widget build(BuildContext context) {
    final audio = context.watch<AudioProvider>();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'Dock Golden Arc (`BottomNavBar` + `MiniPlayer`)',
          subtitle:
              'Barre flottante en verre poli avec arc de progression et contrôles de lecture reliés à `UiKitAudioProvider`.',
          sourceFile: 'bottom_nav.dart & mini_player.dart',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF1E1B4B), Color(0xFF09090B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: const BottomNavBar(),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => audio.setIsFullPlayerOpen(true),
                    style: AppTheme.primaryCtaStyle(),
                    icon: const Icon(LucideIcons.maximize_2, size: 15),
                    label: const Text(
                      'Ouvrir FullScreenPlayer',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => audio.setIsQueueOpen(true),
                    style: AppTheme.glassOutlinedStyle(),
                    icon: const Icon(LucideIcons.list_music, size: 15),
                    label: const Text('Ouvrir QueueDrawer'),
                  ),
                ],
              ),
            ],
          ),
        ),
        UiKitSectionCard(
          title: 'ShareView (QR codes iOS & Android)',
          subtitle:
              'Vue complète de partage avec les 3 modes iOS (SideStore, AltStore, .ipa) et Android.',
          sourceFile: 'lib/views/share_view.dart',
          child: SizedBox(
            height: 760,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8),
                child: ShareView(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Section 7 : Scènes, Modales & Dialogues (`AlbumPlaylistStage`, `GhostCandidatePickerSheet`, `UpdateAvailableDialog`, `TrackActionsModal`, `AppleMusicImportWizard`).
class UiKitModalsSection extends StatelessWidget {
  const UiKitModalsSection({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        UiKitSectionCard(
          title: 'Modales & Dialogues interactifs',
          subtitle:
              'Déclenchez chaque modale ou dialogue réel de l\'application pour inspecter ses états et animations.',
          sourceFile: 'widgets/*_dialog.dart & *_sheet.dart & *_modal.dart',
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: () => AlbumPlaylistStage.showAsBottomSheet(
                  context,
                  localTracks: UiKitData.tracks,
                  title: 'Obsidian Sessions',
                  artist: 'Klara Vance',
                  coverUrl: UiKitData.coverObsidianRose,
                  genre: 'Album • 2026',
                  ambientColor: const Color(0xFF9D4EDD),
                ),
                style: AppTheme.primaryCtaStyle(),
                icon: const Icon(LucideIcons.disc, size: 15),
                label: const Text(
                  'AlbumPlaylistStage',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => TrackActionsModal.show(
                  context,
                  UiKitData.tracks.first,
                ),
                style: AppTheme.glassOutlinedStyle(),
                icon: const Icon(LucideIcons.ellipsis, size: 15),
                label: const Text('TrackActionsModal'),
              ),
              OutlinedButton.icon(
                onPressed: () => GhostCandidatePickerSheet.show(
                  context,
                  UiKitData.buildGhostRequest(),
                ),
                style: AppTheme.glassOutlinedStyle(),
                icon: const Icon(LucideIcons.compass, size: 15),
                label: const Text('GhostCandidatePickerSheet'),
              ),
              OutlinedButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => UpdateAvailableDialog(
                    updateInfo: UiKitData.sampleAndroidUpdateWithSha,
                    isAndroidOverride: true,
                    isIosOverride: false,
                  ),
                ),
                style: AppTheme.glassOutlinedStyle(),
                icon: const Icon(LucideIcons.shield_check, size: 15),
                label: const Text('UpdateDialog (Android SHA-256)'),
              ),
              OutlinedButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => UpdateAvailableDialog(
                    updateInfo: UiKitData.sampleAndroidUpdateWithoutSha,
                    isAndroidOverride: true,
                    isIosOverride: false,
                  ),
                ),
                style: AppTheme.glassOutlinedStyle(),
                icon: const Icon(Icons.warning_amber_rounded, size: 15),
                label: const Text('UpdateDialog (Sans SHA-256)'),
              ),
              OutlinedButton.icon(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => UpdateAvailableDialog(
                    updateInfo: UiKitData.sampleIosUpdate,
                    isAndroidOverride: false,
                    isIosOverride: true,
                    canLaunchUri: (uri) async => uri.scheme == 'sidestore',
                  ),
                ),
                style: AppTheme.glassOutlinedStyle(),
                icon: const Icon(LucideIcons.apple, size: 15),
                label: const Text('UpdateDialog (iOS SideStore)'),
              ),
            ],
          ),
        ),
        UiKitSectionCard(
          title: 'AlbumPlaylistStage (Aperçu intégré)',
          subtitle:
              'Scène unifiée réutilisée dans le lecteur plein écran, les vues d\'album et la bibliothèque.',
          sourceFile: 'lib/widgets/album_playlist_stage.dart',
          child: SizedBox(
            height: 520,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Container(
                color: AppTheme.surfaceSheet,
                child: AlbumPlaylistStage(
                  title: 'Obsidian Sessions',
                  artist: 'Klara Vance',
                  coverUrl: UiKitData.coverObsidianRose,
                  genre: 'Album',
                  ambientColor: const Color(0xFF9D4EDD),
                  localTracks: UiKitData.tracks,
                ),
              ),
            ),
          ),
        ),
        UiKitSectionCard(
          title: 'AppleMusicImportWizard (Aperçu intégré)',
          subtitle: 'Assistant d\'importation Apple Music / CSV.',
          sourceFile: 'lib/widgets/apple_music_import_wizard.dart',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: const AppleMusicImportWizard(
              mode: ImportSourceMode.csvFile,
            ),
          ),
        ),
      ],
    );
  }
}
