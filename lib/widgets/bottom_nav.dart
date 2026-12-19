import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:provider/provider.dart';
import '../models/track.dart';
import '../providers/audio_provider.dart';
import '../theme/app_theme.dart';
import 'mini_player.dart';

class BottomNavBar extends StatelessWidget {
  const BottomNavBar({super.key});

  @override
  Widget build(BuildContext context) {
    final track = context.select<AudioProvider, Track?>((a) => a.currentTrack);
    final hasTrack = track != null;
    final activeView = context.select<AudioProvider, String>((a) => a.activeView);
    final ambientColor = hasTrack ? AppTheme.parseHexColor(track.ambientColor) : AppTheme.primaryPink;

    final navItems = [
      {'id': 'home', 'label': 'Bibliothèque', 'icon': LucideIcons.library},
      {'id': 'search', 'label': 'Recherche', 'icon': LucideIcons.search},
      if (!kIsWeb)
        {'id': 'queueImport', 'label': 'Import', 'icon': LucideIcons.download},
      {'id': 'share', 'label': 'Partager', 'icon': LucideIcons.qr_code},
      {'id': 'settings', 'label': 'Paramètres', 'icon': LucideIcons.settings},
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xF5000000),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: hasTrack ? ambientColor.withValues(alpha: 0.35) : const Color(0x2BFFFFFF),
          width: 1.2,
        ),
        boxShadow: [
          const BoxShadow(
            color: Colors.black,
            blurRadius: 30,
            offset: Offset(0, 10),
          ),
          if (hasTrack)
            BoxShadow(
              color: ambientColor.withValues(alpha: 0.2),
              blurRadius: 22,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1. Mini-lecteur intégré
            if (hasTrack) ...[
              const MiniPlayer(),
              const Divider(color: Color(0x1FFFFFFF), height: 1),
            ],

            // 2. Onglets de navigation
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: navItems.map((item) {
                  final isSelected = activeView == item['id'];
                  return Expanded(
                    child: InkWell(
                      onTap: () => context.read<AudioProvider>().setActiveView(item['id'] as String),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          color: isSelected ? const Color(0x22EC4899) : Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              item['icon'] as IconData,
                              size: 19,
                              color: isSelected ? AppTheme.primaryPink : AppTheme.textSecondary,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item['label'] as String,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                color: isSelected ? Colors.white : AppTheme.textMuted,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
