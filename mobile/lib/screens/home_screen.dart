import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/audio_controller.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  final AudioController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(controller: widget.controller),
      ),
    );
  }

  Future<void> _showSendLinkDialog() async {
    final linkCtrl = TextEditingController();
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161622),
        title: const Text('📲 Gruba YouTube Linki Gönder'),
        content: TextField(
          controller: linkCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https://youtu.be/... veya playlist linki',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Gönder'),
          ),
        ],
      ),
    );
    if (sent == true && linkCtrl.text.trim().isNotEmpty) {
      final ok = await widget.controller.telegram.sendLinkToGroup(
        widget.controller.botToken,
        widget.controller.chatId,
        linkCtrl.text.trim(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? '✈️ Link gruba gönderildi — PC Audifly otomatik ekleyip yükleyecek!'
              : '🔴 Gönderilemedi. Ayarları kontrol et.'),
        ),
      );
    }
    linkCtrl.dispose();
  }

  void _openNowPlayingSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D0D18),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _NowPlayingSheet(controller: widget.controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final activePl = ctrl.activePlaylist;
    final allTracks = activePl?.tracks ?? const <AudiflyTrack>[];
    final filtered = _query.isEmpty
        ? allTracks
        : allTracks
            .where((t) =>
                t.title.toLowerCase().contains(_query) ||
                t.artist.toLowerCase().contains(_query))
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.graphic_eq, color: Color(0xFF8B5CF6)),
            SizedBox(width: 8),
            Text('Audifly', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          if (ctrl.isConfigured)
            IconButton(
              tooltip: 'Gruba YouTube Linki Gönder',
              icon: const Icon(Icons.add_link),
              onPressed: _showSendLinkDialog,
            ),
          IconButton(
            tooltip: 'Telegram\'dan Senkronize Et',
            icon: ctrl.isSyncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            onPressed: ctrl.isSyncing
                ? null
                : () async {
                    if (!ctrl.isConfigured) {
                      _openSettings();
                      return;
                    }
                    final res = await ctrl.syncFromTelegram();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(res.message)),
                    );
                  },
          ),
          IconButton(
            tooltip: 'Ayarlar',
            icon: const Icon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: Column(
        children: [
          if (!ctrl.isConfigured)
            _buildSetupBanner()
          else ...[
            // Playlist çipleri
            if (ctrl.playlists.isNotEmpty)
              SizedBox(
                height: 48,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  scrollDirection: Axis.horizontal,
                  itemCount: ctrl.playlists.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final pl = ctrl.playlists[i];
                    final selected = i == ctrl.activePlaylistIndex;
                    return ChoiceChip(
                      label: Text('${pl.name} (${pl.tracks.length})'),
                      selected: selected,
                      selectedColor: const Color(0xFF6D5EF0),
                      backgroundColor: const Color(0xFF161622),
                      onSelected: (_) => ctrl.selectPlaylist(i),
                    );
                  },
                ),
              ),
            // Arama çubuğu
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  hintText: 'Şarkı veya sanatçı ara…',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  isDense: true,
                  filled: true,
                  fillColor: const Color(0xFF161622),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ],
          if (ctrl.statusBanner != null && ctrl.statusBanner!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  ctrl.statusBanner!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ),
            ),
          // Şarkı listesi
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      ctrl.isConfigured
                          ? 'Henüz şarkı yok. Sağ üstten 🔄 Senkronize Et\'e bas.'
                          : 'Başlamak için Telegram Bot Token ve Chat ID gir.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white54),
                    ),
                  )
                : ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (_, idx) {
                      final track = filtered[idx];
                      final isCurrent =
                          ctrl.currentTrack?.trackId == track.trackId;
                      final isOffline =
                          ctrl.cachedTrackIds.contains(track.trackId);
                      return ListTile(
                        leading: _TrackThumb(
                          url: track.thumbnailUrl,
                          isCurrent: isCurrent,
                        ),
                        title: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                isCurrent ? FontWeight.bold : FontWeight.w500,
                            color: isCurrent
                                ? const Color(0xFFA78BFA)
                                : Colors.white,
                          ),
                        ),
                        subtitle: Text(
                          track.artist.isNotEmpty
                              ? track.artist
                              : formatBytes(track.sizeBytes),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isOffline
                                  ? Icons.check_circle
                                  : Icons.cloud_done_outlined,
                              size: 16,
                              color: isOffline
                                  ? const Color(0xFF34D399)
                                  : const Color(0xFF38BDF8),
                            ),
                            if (track.durationSeconds > 0) ...[
                              const SizedBox(width: 8),
                              Text(
                                formatDuration(
                                    Duration(seconds: track.durationSeconds)),
                                style: const TextStyle(
                                    color: Colors.white54, fontSize: 12),
                              ),
                            ],
                          ],
                        ),
                        onTap: () => ctrl.playFromPlaylist(filtered, idx),
                      );
                    },
                  ),
          ),
          // Mini oynatıcı barı
          if (ctrl.currentTrack != null)
            _MiniPlayerBar(
              controller: ctrl,
              onTap: _openNowPlayingSheet,
            ),
        ],
      ),
    );
  }

  Widget _buildSetupBanner() {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF231E4A), Color(0xFF161622)],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF6D5EF0).withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '✈️ Telegram Bulut Arşivine Bağlan',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          const Text(
            'PC\'deki Audifly ile aynı Bot Token ve Chat ID\'yi girerek tüm şarkılarını '
            've listelerini telefonunda reklamsız ve çevrimdışı dinle.',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _openSettings,
            icon: const Icon(Icons.settings),
            label: const Text('Ayarları Aç'),
          ),
        ],
      ),
    );
  }
}

class _TrackThumb extends StatelessWidget {
  final String? url;
  final bool isCurrent;

  const _TrackThumb({required this.url, required this.isCurrent});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 46,
        height: 46,
        color: isCurrent ? const Color(0xFF4C3FB8) : const Color(0xFF1E1E30),
        child: (url != null && url!.startsWith('http'))
            ? Image.network(
                url!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.music_note, color: Colors.white70),
              )
            : const Icon(Icons.music_note, color: Colors.white70),
      ),
    );
  }
}

class _MiniPlayerBar extends StatelessWidget {
  final AudioController controller;
  final VoidCallback onTap;

  const _MiniPlayerBar({required this.controller, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final track = controller.currentTrack!;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: const BoxDecoration(
          color: Color(0xFF161624),
          border: Border(top: BorderSide(color: Colors.white12)),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
              _TrackThumb(url: track.thumbnailUrl, isCurrent: true),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    Text(
                      controller.isLoadingTrack
                          ? 'Telegram\'dan yükleniyor…'
                          : (track.artist.isNotEmpty
                              ? track.artist
                              : 'Audifly Telegram Bulut'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (controller.isLoadingTrack)
                const Padding(
                  padding: EdgeInsets.all(8.0),
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                IconButton(
                  icon: Icon(
                    controller.isPlaying
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_filled,
                    size: 36,
                    color: const Color(0xFF8B5CF6),
                  ),
                  onPressed: controller.togglePlayPause,
                ),
              IconButton(
                icon: const Icon(Icons.skip_next),
                onPressed: controller.playNext,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlayingSheet extends StatelessWidget {
  final AudioController controller;

  const _NowPlayingSheet({required this.controller});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final track = controller.currentTrack;
        if (track == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 24),
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 240,
                  height: 240,
                  color: const Color(0xFF1E1E30),
                  child: (track.thumbnailUrl != null &&
                          track.thumbnailUrl!.startsWith('http'))
                      ? Image.network(
                          track.thumbnailUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Icon(
                              Icons.music_note,
                              size: 80,
                              color: Colors.white38),
                        )
                      : const Icon(Icons.music_note,
                          size: 80, color: Colors.white38),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                track.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                track.artist.isNotEmpty ? track.artist : 'Audifly Bulut',
                style: const TextStyle(color: Colors.white60, fontSize: 14),
              ),
              const SizedBox(height: 20),
              StreamBuilder<Duration>(
                stream: controller.player.positionStream,
                builder: (_, snap) {
                  final pos = snap.data ?? Duration.zero;
                  final dur = controller.player.duration ??
                      Duration(seconds: track.durationSeconds);
                  final maxMs = dur.inMilliseconds > 0
                      ? dur.inMilliseconds.toDouble()
                      : 1.0;
                  final val = pos.inMilliseconds.toDouble().clamp(0.0, maxMs);
                  return Column(
                    children: [
                      Slider(
                        value: val,
                        max: maxMs,
                        activeColor: const Color(0xFF8B5CF6),
                        onChanged: (v) => controller.player
                            .seek(Duration(milliseconds: v.round())),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(formatDuration(pos),
                              style: const TextStyle(
                                  color: Colors.white54, fontSize: 12)),
                          Text(formatDuration(dur),
                              style: const TextStyle(
                                  color: Colors.white54, fontSize: 12)),
                        ],
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.shuffle,
                      color: controller.shuffle
                          ? const Color(0xFF8B5CF6)
                          : Colors.white54,
                    ),
                    onPressed: controller.toggleShuffle,
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous, size: 36),
                    onPressed: controller.playPrevious,
                  ),
                  IconButton(
                    icon: Icon(
                      controller.isPlaying
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_filled,
                      size: 64,
                      color: const Color(0xFF8B5CF6),
                    ),
                    onPressed: controller.togglePlayPause,
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next, size: 36),
                    onPressed: controller.playNext,
                  ),
                  IconButton(
                    icon: Icon(
                      controller.repeatMode == AudiflyRepeatMode.one
                          ? Icons.repeat_one
                          : Icons.repeat,
                      color: controller.repeatMode != AudiflyRepeatMode.off
                          ? const Color(0xFF8B5CF6)
                          : Colors.white54,
                    ),
                    onPressed: controller.cycleRepeat,
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
