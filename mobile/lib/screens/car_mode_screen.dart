import 'package:flutter/material.dart';

import '../services/audio_controller.dart';

/// Araba / Güvenli Sürüş Modu: devasa dokunmatik butonlar ve yüksek kontrast.
class CarModeScreen extends StatelessWidget {
  final AudioController controller;

  const CarModeScreen({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final t = controller.theme;
        final track = controller.currentTrack;
        final liked = track != null && controller.isLiked(track.trackId);

        return Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            title: const Row(
              children: [
                Icon(Icons.directions_car_filled, size: 22),
                SizedBox(width: 8),
                Text('Araba Modu',
                    style: TextStyle(fontWeight: FontWeight.bold)),
              ],
            ),
            actions: [
              TextButton.icon(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, color: Colors.white),
                label:
                    const Text('Çık', style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Column(
                children: [
                  const Spacer(),
                  if (controller.currentRadio != null) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.redAccent.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.redAccent),
                      ),
                      child: const Text(
                        '● CANLI RADYO',
                        style: TextStyle(
                          color: Colors.redAccent,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Text(
                    track?.title ?? 'Şarkı seçilmedi',
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    (track != null && track.artist.isNotEmpty)
                        ? track.artist
                        : 'Audifly Bulut',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 20, color: Colors.white60),
                  ),
                  if (controller.nextTrackPreview != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      'Sırada: ${controller.nextTrackPreview!.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(fontSize: 14, color: Colors.white38),
                    ),
                  ],
                  const Spacer(),
                  // Devasa Önceki / Oynat-Duraklat / Sonraki butonları
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 112,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: t.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            onPressed: controller.playPrevious,
                            child: const Icon(Icons.skip_previous,
                                size: 54, color: Colors.white),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 112,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: t.accent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            onPressed: controller.togglePlayPause,
                            child: Icon(
                              controller.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 68,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: SizedBox(
                          height: 112,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: t.surface,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                            ),
                            onPressed: controller.playNext,
                            child: const Icon(Icons.skip_next,
                                size: 54, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Alt geniş bar: Beğen & Karışık Çal
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 68,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                  color: liked
                                      ? const Color(0xFFFF6B8A)
                                      : Colors.white24,
                                  width: 1.5),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            onPressed: track == null
                                ? null
                                : () => controller.toggleLike(track),
                            icon: Icon(
                              liked ? Icons.favorite : Icons.favorite_border,
                              size: 28,
                              color: liked
                                  ? const Color(0xFFFF6B8A)
                                  : Colors.white70,
                            ),
                            label: Text(
                              liked ? 'Beğenildi' : 'Beğen',
                              style: const TextStyle(fontSize: 17),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: SizedBox(
                          height: 68,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              side: BorderSide(
                                  color: controller.shuffle
                                      ? t.accent
                                      : Colors.white24,
                                  width: 1.5),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(18),
                              ),
                            ),
                            onPressed: controller.toggleShuffle,
                            icon: Icon(
                              Icons.shuffle,
                              size: 28,
                              color: controller.shuffle
                                  ? t.accentLight
                                  : Colors.white70,
                            ),
                            label: Text(
                              controller.shuffle ? 'Karışık Açık' : 'Karışık',
                              style: const TextStyle(fontSize: 17),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
