import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';

import 'providers/audio_provider.dart';
import 'theme/app_theme.dart';
import 'theme/scroll_light_physics.dart';
import 'uikit/uikit_audio_provider.dart';
import 'uikit/uikit_sections.dart';
import 'widgets/fullscreen_player.dart';
import 'widgets/queue_drawer.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AudioPulseUiKitApp());
}

/// Application autonome dédiée au UI Kit d'Audio Pulse.
///
/// Ce point d'entrée (`flutter run -t lib/main_uikit.dart` ou
/// `flutter build web -t lib/main_uikit.dart`) est totalement exclu des builds
/// mobiles/desktop standards (`lib/main.dart`), tout en étant directement relié
/// aux vrais tokens et composants du projet.
class AudioPulseUiKitApp extends StatelessWidget {
  const AudioPulseUiKitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AudioProvider>(
      create: (_) => UiKitAudioProvider(),
      child: MaterialApp(
        title: 'Audio Pulse — UI Kit',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        home: const _UiKitShell(),
      ),
    );
  }
}

class _UiKitShell extends StatefulWidget {
  const _UiKitShell();

  @override
  State<_UiKitShell> createState() => _UiKitShellState();
}

class _UiKitShellState extends State<_UiKitShell> {
  UiKitSectionId? _selectedSection;
  bool _mobilePreviewFrame = false;
  String _query = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  static const Map<UiKitSectionId, String> _searchKeywords = {
    UiKitSectionId.tokens:
        'palette couleur color theme apppalette black card obsidian mineral matte',
    UiKitSectionId.logos:
        'logo icon icone ios android adaptive monochrome tinted squircle glass verre',
    UiKitSectionId.surfaces:
        'glass surface blur verre poli sable matte rough card panel pill scroll physics',
    UiKitSectionId.controls:
        'bouton button cta outlined destructive switch progress slider toast',
    UiKitSectionId.badges:
        'banner hero view badge eco hq hifi explicit source image network skeleton',
    UiKitSectionId.library:
        'track tile album carousel artist group block recherche piste',
    UiKitSectionId.player:
        'bottom nav dock mini player fullscreen queue drawer share qr sidestore altstore',
    UiKitSectionId.modals:
        'modal sheet dialog album stage ghost candidate update dialog actions import wizard',
  };

  List<UiKitSectionId> get _visibleSections {
    final q = _query.trim().toLowerCase();
    final base = _selectedSection != null
        ? [_selectedSection!]
        : UiKitSectionId.values;
    if (q.isEmpty) return base;
    return base.where((section) {
      final haystack =
          '${section.label.toLowerCase()} ${_searchKeywords[section] ?? ''}';
      return haystack.contains(q);
    }).toList();
  }

  Widget _buildSectionWidget(UiKitSectionId section) {
    switch (section) {
      case UiKitSectionId.tokens:
        return const UiKitTokensSection();
      case UiKitSectionId.logos:
        return const UiKitLogosSection();
      case UiKitSectionId.surfaces:
        return const UiKitSurfacesSection();
      case UiKitSectionId.controls:
        return const UiKitControlsSection();
      case UiKitSectionId.badges:
        return const UiKitBadgesSection();
      case UiKitSectionId.library:
        return const UiKitLibrarySection();
      case UiKitSectionId.player:
        return const UiKitPlayerAndShareSection();
      case UiKitSectionId.modals:
        return const UiKitModalsSection();
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 920;
    final sections = _visibleSections;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: Stack(
        children: [
          SafeArea(
            child: Column(
              children: [
                _buildTopToolbar(isWide: isWide),
                if (!isWide) _buildCompactSectionChips(),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (isWide) _buildSidebar(),
                      Expanded(
                        child: NotificationListener<ScrollNotification>(
                          onNotification:
                              ScrollLightPhysics.instance.handleScrollNotification,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 16, 20, 48),
                            child: Center(
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                curve: Curves.easeOutCubic,
                                width: _mobilePreviewFrame ? 390 : 920,
                                decoration: _mobilePreviewFrame
                                    ? BoxDecoration(
                                        color: AppTheme.background,
                                        borderRadius: BorderRadius.circular(32),
                                        border: Border.all(
                                          color: AppTheme.borderMedium,
                                          width: 1.5,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Color(0xAA000000),
                                            blurRadius: 36,
                                          ),
                                        ],
                                      )
                                    : null,
                                padding: _mobilePreviewFrame
                                    ? const EdgeInsets.all(14)
                                    : EdgeInsets.zero,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    if (sections.isEmpty)
                                      Container(
                                        padding: const EdgeInsets.all(28),
                                        decoration: AppTheme.blackCardDecoration(),
                                        child: const Text(
                                          'Aucun composant ne correspond à cette recherche.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      )
                                    else
                                      for (final section in sections) ...[
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: 12),
                                          child: Row(
                                            children: [
                                              Icon(
                                                section.icon,
                                                size: 16,
                                                color: AppTheme.textSilver,
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                section.label.toUpperCase(),
                                                style: const TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppTheme.textSilver,
                                                  letterSpacing: 1.1,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        _buildSectionWidget(section),
                                        const SizedBox(height: 16),
                                      ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Overlays réels de l'application (déclenchables depuis la section Lecteur)
          const FullScreenPlayer(),
          const QueueDrawer(),
        ],
      ),
    );
  }

  Widget _buildTopToolbar({required bool isWide}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF09090B),
        border: Border(bottom: BorderSide(color: AppTheme.borderSubtle)),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceActive,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderLight),
                ),
                child: const Icon(
                  LucideIcons.sparkles,
                  size: 17,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(width: 10),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Audio Pulse — UI Kit',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  Text(
                    'Catalogue privé • Hors build prod • Relié aux composants',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: isWide ? 260 : 180,
                height: 38,
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  style: const TextStyle(fontSize: 12.5, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Filtrer un composant…',
                    hintStyle: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textMuted,
                    ),
                    prefixIcon: const Icon(
                      LucideIcons.search,
                      size: 14,
                      color: AppTheme.textMuted,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(LucideIcons.x, size: 13),
                          )
                        : null,
                    filled: true,
                    fillColor: AppTheme.surfaceInput,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.borderLight),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppTheme.borderLight),
                    ),
                  ),
                ),
              ),
              if (isWide) ...[
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => setState(
                    () => _mobilePreviewFrame = !_mobilePreviewFrame,
                  ),
                  style: AppTheme.glassOutlinedStyle(
                    borderRadius: 10,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  icon: Icon(
                    _mobilePreviewFrame
                        ? LucideIcons.monitor
                        : LucideIcons.smartphone,
                    size: 14,
                  ),
                  label: Text(
                    _mobilePreviewFrame ? 'Vue Large' : 'Vue Mobile (390px)',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar() {
    return Container(
      width: 248,
      decoration: const BoxDecoration(
        color: Color(0xFF060608),
        border: Border(right: BorderSide(color: AppTheme.borderSubtle)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _buildNavItem(
            selected: _selectedSection == null,
            icon: LucideIcons.layout_grid,
            label: 'Tout afficher (${UiKitSectionId.values.length})',
            onTap: () => setState(() => _selectedSection = null),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(),
          ),
          for (final section in UiKitSectionId.values)
            _buildNavItem(
              selected: _selectedSection == section,
              icon: section.icon,
              label: section.label,
              onTap: () => setState(() => _selectedSection = section),
            ),
        ],
      ),
    );
  }

  Widget _buildNavItem({
    required bool selected,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? AppTheme.surfaceActive : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? AppTheme.borderLight : Colors.transparent,
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? AppTheme.textPrimary : AppTheme.textMuted,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color:
                        selected ? AppTheme.textPrimary : AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactSectionChips() {
    return SizedBox(
      height: 50,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        children: [
          _buildChip(
            selected: _selectedSection == null,
            label: 'Tout',
            onTap: () => setState(() => _selectedSection = null),
          ),
          const SizedBox(width: 8),
          for (final section in UiKitSectionId.values) ...[
            _buildChip(
              selected: _selectedSection == section,
              label: section.label,
              onTap: () => setState(() => _selectedSection = section),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildChip({
    required bool selected,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: AppTheme.polishedGlassPill(
          isActive: selected,
          highContrastActive: selected,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: selected ? AppTheme.inkInverse : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
