import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/audio_controller.dart';

class ArtistScreen extends StatelessWidget {
  final AudioController controller;
  final String artist;

  const ArtistScreen({
    super.key,
    required this.controller,
    required this.artist,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final theme = controller.theme;
        final tracks = controller.tracksByArtist(artist);
        return Scaffold(
          appBar: AppBar(title: Text(artist)),
          body: Column(
            children: [
              Container(
                width: double.infinity,
                margin: const EdgeInsets.all(14),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [theme.gradientTop, theme.surface],
                  ),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      artist,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${tracks.length} şarkı arşivde',
                      style:
                          const TextStyle(color: Colors.white60, fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: tracks.isEmpty
                                ? null
                                : () => controller.shuffleAndPlay(tracks),
                            icon: const Icon(Icons.shuffle, size: 18),
                            label: const Text('Karışık Çal'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: tracks.isEmpty
                                ? null
                                : () =>
                                    controller.downloadPlaylistOffline(tracks),
                            icon: const Icon(
                                Icons.download_for_offline_outlined,
                                size: 18),
                            label: const Text('İndir'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: tracks.length,
                  itemBuilder: (_, idx) {
                    final t = tracks[idx];
                    final isCurrent = controller.currentTrack?.trackId == t.trackId;
                    final isOffline =
                        controller.cachedTrackIds.contains(t.trackId);
                    return ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            isCurrent ? theme.accent : theme.surface,
                        child: Text(
                          '${idx + 1}',
                          style: const TextStyle(
                              color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                      title: Text(
                        t.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.bold : FontWeight.w500,
                          color: isCurrent ? theme.accentLight : Colors.white,
                        ),
                      ),
                      subtitle: Text(
                        t.durationSeconds > 0
                            ? formatDuration(
                                Duration(seconds: t.durationSeconds))
                            : formatBytes(t.sizeBytes),
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                      trailing: Icon(
                        isOffline
                            ? Icons.check_circle
                            : Icons.cloud_done_outlined,
                        size: 16,
                        color: isOffline
                            ? const Color(0xFF34D399)
                            : const Color(0xFF38BDF8),
                      ),
                      onTap: () => controller.playFromPlaylist(tracks, idx),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
