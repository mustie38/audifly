import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/audio_controller.dart';

/// Instagram Hikaye tarzında kaydırmalı Audifly Wrapped özeti.
class WrappedScreen extends StatefulWidget {
  final AudioController controller;

  const WrappedScreen({super.key, required this.controller});

  @override
  State<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends State<WrappedScreen> {
  final PageController _pageCtrl = PageController();
  int _page = 0;
  static const _totalPages = 4;

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  String _formatDurationText(int seconds) {
    final mins = seconds ~/ 60;
    final hours = mins ~/ 60;
    if (hours > 0) return '$hours saat ${mins % 60} dakika';
    return '$mins dakika';
  }

  String _listenerPersona(int totalPlays, int uniqueArtists) {
    if (totalPlays >= 200) return '🔥 Müzik Bağımlısı';
    if (uniqueArtists >= 15) return '🌍 Tür Gezgini';
    if (totalPlays >= 50) return '🎧 Sadık Dinleyici';
    return '✨ Yeni Kaşif';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final allTracks = ctrl.allArchiveTracks;
    final byId = {for (final t in allTracks) t.trackId: t};

    final topEntries = ctrl.playCounts.entries
        .where((e) => e.value > 0 && byId.containsKey(e.key))
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top5 = topEntries.take(5).map((e) => (track: byId[e.key]!, count: e.value)).toList();

    final artistCounts = <String, int>{};
    for (final e in topEntries) {
      final a = byId[e.key]!.artist.trim();
      if (a.isNotEmpty) {
        artistCounts[a] = (artistCounts[a] ?? 0) + e.value;
      }
    }
    final topArtists = artistCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topArtist = topArtists.isNotEmpty ? topArtists.first : null;
    final totalPlays = ctrl.playCounts.values.fold<int>(0, (a, b) => a + b);
    final persona = _listenerPersona(totalPlays, artistCounts.length);

    final gradients = const [
      [Color(0xFF4C1D95), Color(0xFF0F172A)],
      [Color(0xFF9A3412), Color(0xFF18181B)],
      [Color(0xFF065F46), Color(0xFF0F172A)],
      [Color(0xFF831843), Color(0xFF09090B)],
    ];

    void shareSummary() {
      final buf = StringBuffer()
        ..writeln('🎁 Audifly Wrapped Özeti')
        ..writeln('👤 ${ctrl.profileDisplayName.isNotEmpty ? ctrl.profileDisplayName : (ctrl.firebaseUsername.isNotEmpty ? "@${ctrl.firebaseUsername}" : "Audifly")}')
        ..writeln('⏱ Toplam Dinleme: ${_formatDurationText(ctrl.totalListenSeconds)} ($totalPlays çalma)')
        ..writeln('🏅 Dinleyici Profili: $persona');
      if (topArtist != null) {
        buf.writeln('🎤 Favori Sanatçı: ${topArtist.key} (${topArtist.value} çalma)');
      }
      if (top5.isNotEmpty) {
        buf.writeln('\n🔥 En Çok Dinlenenler:');
        for (int i = 0; i < top5.length; i++) {
          buf.writeln('${i + 1}. ${top5[i].track.title} (${top5[i].count}x)');
        }
      }
      Clipboard.setData(ClipboardData(text: buf.toString()));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('📋 Wrapped özeti panoya kopyalandı!')),
      );
    }

    return Scaffold(
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: gradients[_page % gradients.length],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // Hikaye ilerleme çubukları
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    for (int i = 0; i < _totalPages; i++)
                      Expanded(
                        child: Container(
                          height: 3.5,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: i <= _page ? Colors.white : Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    const Text(
                      '🎁 Audifly Wrapped',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: 'Özeti Paylaş / Kopyala',
                      icon: const Icon(Icons.share_outlined),
                      onPressed: shareSummary,
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: PageView(
                  controller: _pageCtrl,
                  onPageChanged: (i) => setState(() => _page = i),
                  children: [
                    // 1. Toplam Dinleme & Persona
                    _StoryCard(
                      emoji: '⏱',
                      kicker: 'DİNLEME SÜREN',
                      headline: _formatDurationText(ctrl.totalListenSeconds),
                      subtitle:
                          '$totalPlays toplam çalma • ${ctrl.likedTrackIds.length} beğenilen şarkı\n\nDinleyici rozetin: $persona',
                    ),
                    // 2. Favori Sanatçı
                    _StoryCard(
                      emoji: '🎤',
                      kicker: 'EN ÇOK DİNLEDİĞİN SANATÇI',
                      headline: topArtist?.key ?? 'Henüz veri yok',
                      subtitle: topArtist != null
                          ? 'Tam ${topArtist.value} kez kulaklarında çaldı!'
                          : 'Birkaç şarkı dinledikten sonra favori sanatçın burada parlayacak.',
                    ),
                    // 3. Top 5 Şarkı
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '🔥 EN ÇOK DİNLEDİĞİN 5 ŞARKI',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                              letterSpacing: 1.2,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 18),
                          if (top5.isEmpty)
                            const Text(
                              'Henüz dinleme geçmişi oluşmadı.',
                              style: TextStyle(color: Colors.white60, fontSize: 16),
                            )
                          else
                            for (int i = 0; i < top5.length; i++)
                              Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      '#${i + 1}',
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.amberAccent,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            top5[i].track.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14),
                                          ),
                                          if (top5[i].track.artist.isNotEmpty)
                                            Text(
                                              top5[i].track.artist,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  color: Colors.white60,
                                                  fontSize: 12),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '${top5[i].count}x',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white70),
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ),
                    ),
                    // 4. Özet & Paylaş
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text('🎵', style: TextStyle(fontSize: 56)),
                          const SizedBox(height: 16),
                          const Text(
                            'Müzik Özgürlüktür!',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 28, fontWeight: FontWeight.w900),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Arşivinde ${allTracks.length} şarkı, ${ctrl.customPlaylists.length} özel liste ve $persona rozetiyle harika bir kütüphanen var.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 15),
                          ),
                          const SizedBox(height: 24),
                          FilledButton.icon(
                            onPressed: shareSummary,
                            icon: const Icon(Icons.copy_all_rounded),
                            label: const Text('Özeti Panoya Kopyala'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _page > 0
                          ? () => _pageCtrl.previousPage(
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOut,
                              )
                          : null,
                      child: const Text('← Önceki'),
                    ),
                    Text(
                      '${_page + 1} / $_totalPages',
                      style: const TextStyle(color: Colors.white60),
                    ),
                    TextButton(
                      onPressed: _page < _totalPages - 1
                          ? () => _pageCtrl.nextPage(
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOut,
                              )
                          : () => Navigator.pop(context),
                      child: Text(
                          _page < _totalPages - 1 ? 'Sonraki →' : 'Bitir ✓'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoryCard extends StatelessWidget {
  final String emoji;
  final String kicker;
  final String headline;
  final String subtitle;

  const _StoryCard({
    required this.emoji,
    required this.kicker,
    required this.headline,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(emoji, style: const TextStyle(fontSize: 60)),
          const SizedBox(height: 18),
          Text(
            kicker,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              letterSpacing: 1.4,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            headline,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 14),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 15),
          ),
        ],
      ),
    );
  }
}
