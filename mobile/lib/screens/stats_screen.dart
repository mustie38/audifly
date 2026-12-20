import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/audio_controller.dart';
import 'wrapped_screen.dart';

class StatsScreen extends StatelessWidget {
  final AudioController controller;
  final bool embedded;

  const StatsScreen({
    super.key,
    required this.controller,
    this.embedded = false,
  });

  String _formatTotalTime(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    if (h > 0) return '$h sa $m dk';
    return '$m dk';
  }

  @override
  Widget build(BuildContext context) {
    final theme = controller.theme;
    final allTracks = controller.allArchiveTracks;
    final byId = {for (final t in allTracks) t.trackId: t};

    final topEntries = controller.playCounts.entries
        .where((e) => e.value > 0 && byId.containsKey(e.key))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topTracks = topEntries.take(10).map((e) => byId[e.key]!).toList();

    final Map<String, int> artistCounts = {};
    for (final e in topEntries) {
      final t = byId[e.key]!;
      if (t.artist.trim().isNotEmpty) {
        artistCounts[t.artist.trim()] =
            (artistCounts[t.artist.trim()] ?? 0) + e.value;
      }
    }
    final topArtists = artistCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(
              children: [
                Icon(
                  controller.isFirebaseSignedIn
                      ? Icons.cloud_done_rounded
                      : Icons.cloud_off_rounded,
                  color: controller.isFirebaseSignedIn
                      ? const Color(0xFF34D399)
                      : Colors.white38,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        controller.isFirebaseSignedIn
                            ? 'Bulut Senkron Aktif${controller.firebaseUsername.isNotEmpty ? " (@${controller.firebaseUsername})" : ""}'
                            : 'Bulut Senkron Kapalı',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Arşiv: ${allTracks.length} • Çevrimdışı: ${controller.cachedTrackIds.length} • PC Bekleyen: ${controller.pendingInboxUrls.length}',
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
                if (controller.isFirebaseSignedIn)
                  IconButton(
                    tooltip: 'Şimdi Eşitle',
                    icon: const Icon(Icons.sync, size: 20),
                    onPressed: () => controller.syncWithFirebase(silent: false),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => WrappedScreen(controller: controller),
                ),
              ),
              icon: const Icon(Icons.auto_awesome),
              label: const Text('🎁 Audifly Wrapped Hikayeni Aç'),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StatBox(
                  surface: theme.surface,
                  accent: theme.accent,
                  label: 'Toplam Dinleme',
                  value: _formatTotalTime(controller.totalListenSeconds),
                  icon: Icons.timer_outlined,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatBox(
                  surface: theme.surface,
                  accent: theme.accentLight,
                  label: 'Toplam Çalma',
                  value:
                      '${controller.playCounts.values.fold<int>(0, (a, b) => a + b)}',
                  icon: Icons.play_arrow_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _StatBox(
                  surface: theme.surface,
                  accent: const Color(0xFF34D399),
                  label: 'Çevrimdışı Hazır',
                  value: '${controller.cachedTrackIds.length}',
                  icon: Icons.check_circle_outline,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatBox(
                  surface: theme.surface,
                  accent: const Color(0xFFFF6B8A),
                  label: 'Beğenilenler',
                  value: '${controller.likedTrackIds.length}',
                  icon: Icons.favorite_border,
                ),
              ),
            ],
          ),
          if (topArtists.isNotEmpty) ...[
            const SizedBox(height: 22),
            const Text('🎤 En Çok Dinlenen Sanatçılar',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in topArtists.take(8))
                  Chip(
                    backgroundColor: theme.surface,
                    label: Text('${a.key} (${a.value})'),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 22),
          const Text('🔥 En Çok Dinlenen Şarkılar',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (topTracks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'Henüz dinleme verisi yok. Birkaç şarkı çaldıkça burası dolacak.',
                style: TextStyle(color: Colors.white54),
              ),
            )
          else
            for (int i = 0; i < topTracks.length; i++)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: CircleAvatar(
                  backgroundColor: theme.accent.withValues(alpha: 0.2),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                        color: theme.accentLight, fontWeight: FontWeight.bold),
                  ),
                ),
                title: Text(topTracks[i].title,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  topTracks[i].artist.isNotEmpty
                      ? topTracks[i].artist
                      : formatBytes(topTracks[i].sizeBytes),
                  maxLines: 1,
                ),
                trailing: Text(
                  '${controller.playCounts[topTracks[i].trackId] ?? 0} kez',
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
                onTap: () {
                  controller.playFromPlaylist(topTracks, i);
                  if (!embedded) Navigator.pop(context);
                },
              ),
        ],
      );
    if (embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('📊 Dinleme İstatistikleri')),
      body: body,
    );
  }
}

class _StatBox extends StatelessWidget {
  final Color surface;
  final Color accent;
  final String label;
  final String value;
  final IconData icon;

  const _StatBox({
    required this.surface,
    required this.accent,
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border(left: BorderSide(color: accent, width: 3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: accent),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
            ],
          ),
          const SizedBox(height: 8),
          Text(value,
              style:
                  const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
