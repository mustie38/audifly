import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/audio_controller.dart';
import '../services/lyrics_service.dart';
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

  void _openTrackMenu(AudiflyTrack track) {
    final ctrl = widget.controller;
    final liked = ctrl.isLiked(track.trackId);
    final isOffline = ctrl.cachedTrackIds.contains(track.trackId);
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF161622),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: _TrackThumb(url: track.thumbnailUrl, isCurrent: false),
              title: Text(track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              subtitle: Text(
                  track.artist.isNotEmpty ? track.artist : 'Audifly Bulut',
                  maxLines: 1),
            ),
            const Divider(height: 1, color: Colors.white12),
            ListTile(
              leading: const Icon(Icons.playlist_play),
              title: const Text('⏭ Sırada Çal'),
              onTap: () {
                Navigator.pop(ctx);
                ctrl.playNextTrack(track);
              },
            ),
            ListTile(
              leading: const Icon(Icons.queue_music),
              title: const Text('➕ Kuyruğa Ekle'),
              onTap: () {
                Navigator.pop(ctx);
                ctrl.addToQueue(track);
              },
            ),
            ListTile(
              leading: Icon(
                liked ? Icons.favorite : Icons.favorite_border,
                color: liked ? const Color(0xFFFF6B8A) : null,
              ),
              title: Text(liked ? 'Beğenmekten Vazgeç' : 'Beğen'),
              onTap: () {
                Navigator.pop(ctx);
                ctrl.toggleLike(track);
              },
            ),
            if (!isOffline)
              ListTile(
                leading: const Icon(Icons.download_for_offline_outlined),
                title: const Text('💾 Çevrimdışı İndir'),
                onTap: () {
                  Navigator.pop(ctx);
                  ctrl.downloadSingleOffline(track);
                },
              ),
          ],
        ),
      ),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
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
            if (filtered.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
                child: ctrl.isBatchDownloading
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: const Color(0xFF161622),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '⬇️ Çevrimdışı indiriliyor: ${ctrl.batchDone}/${ctrl.batchTotal}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  const SizedBox(height: 6),
                                  LinearProgressIndicator(
                                    value: ctrl.batchTotal > 0
                                        ? ctrl.batchDone / ctrl.batchTotal
                                        : null,
                                    color: const Color(0xFF8B5CF6),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              tooltip: 'İptal',
                              icon: const Icon(Icons.close, size: 20),
                              onPressed: ctrl.cancelBatchDownload,
                            ),
                          ],
                        ),
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () => ctrl.shuffleAndPlay(filtered),
                              icon: const Icon(Icons.shuffle, size: 18),
                              label: const Text('Karışık Çal'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  ctrl.downloadPlaylistOffline(filtered),
                              icon: const Icon(
                                  Icons.download_for_offline_outlined,
                                  size: 18),
                              label: const Text('Çevrimdışı İndir'),
                            ),
                          ),
                        ],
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
                      final liked = ctrl.isLiked(track.trackId);
                      return ListTile(
                        contentPadding:
                            const EdgeInsets.only(left: 14, right: 4),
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
                            if (liked)
                              const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: Icon(Icons.favorite,
                                    size: 15, color: Color(0xFFFF6B8A)),
                              ),
                            Icon(
                              isOffline
                                  ? Icons.check_circle
                                  : Icons.cloud_done_outlined,
                              size: 15,
                              color: isOffline
                                  ? const Color(0xFF34D399)
                                  : const Color(0xFF38BDF8),
                            ),
                            IconButton(
                              icon: const Icon(Icons.more_vert,
                                  size: 20, color: Colors.white54),
                              onPressed: () => _openTrackMenu(track),
                            ),
                          ],
                        ),
                        onTap: () => ctrl.playFromPlaylist(filtered, idx),
                      );
                    },
                  ),
          ),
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
        border: Border.all(
            color: const Color(0xFF6D5EF0).withValues(alpha: 0.5)),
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
        decoration: const BoxDecoration(
          color: Color(0xFF161624),
          border: Border(top: BorderSide(color: Colors.white12)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StreamBuilder<Duration>(
                stream: controller.player.positionStream,
                builder: (_, snap) {
                  final pos = snap.data ?? Duration.zero;
                  final dur = controller.player.duration ??
                      Duration(seconds: track.durationSeconds);
                  final progress = dur.inMilliseconds > 0
                      ? (pos.inMilliseconds / dur.inMilliseconds)
                          .clamp(0.0, 1.0)
                      : 0.0;
                  return LinearProgressIndicator(
                    value: progress,
                    minHeight: 2.5,
                    backgroundColor: Colors.white10,
                    color: const Color(0xFF8B5CF6),
                  );
                },
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                            style: const TextStyle(
                                color: Colors.white60, fontSize: 12),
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

  void _openSpeedPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF161622),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('⚡ Ses Hızı & Mod',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            for (final mode in AudiflySpeedMode.values)
              ListTile(
                title: Text(mode.label),
                subtitle: Text('${mode.speed.toStringAsFixed(2)}x'),
                trailing: controller.speedMode == mode
                    ? const Icon(Icons.check, color: Color(0xFF8B5CF6))
                    : null,
                onTap: () {
                  Navigator.pop(ctx);
                  controller.setSpeedMode(mode);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _openSleepPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF161622),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('🌙 Uyku Zamanlayıcısı',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            for (final mins in const [15, 30, 45, 60])
              ListTile(
                leading: const Icon(Icons.bedtime_outlined),
                title: Text('$mins dakika'),
                onTap: () {
                  Navigator.pop(ctx);
                  controller.setSleepTimer(Duration(minutes: mins));
                },
              ),
            ListTile(
              leading: const Icon(Icons.music_off_outlined),
              title: const Text('Bu şarkı bitince dur'),
              onTap: () {
                Navigator.pop(ctx);
                controller.setSleepAfterTrack();
              },
            ),
            if (controller.hasSleepTimer)
              ListTile(
                leading: const Icon(Icons.cancel_outlined, color: Colors.redAccent),
                title: const Text('Zamanlayıcıyı İptal Et',
                    style: TextStyle(color: Colors.redAccent)),
                onTap: () {
                  Navigator.pop(ctx);
                  controller.setSleepTimer(null);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _openQueueSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161622),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => AnimatedBuilder(
        animation: controller,
        builder: (_, _) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.55,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 12, 8),
                  child: Row(
                    children: [
                      const Text('📋 Sıradaki Kuyruk',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const Spacer(),
                      if (controller.upNextQueue.isNotEmpty)
                        TextButton(
                          onPressed: controller.clearQueue,
                          child: const Text('Temizle'),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Colors.white12),
                Expanded(
                  child: controller.upNextQueue.isEmpty
                      ? const Center(
                          child: Text(
                            'Kuyruk boş.\nŞarkı yanındaki ⋮ menüsünden ekleyebilirsin.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white54),
                          ),
                        )
                      : ListView.builder(
                          itemCount: controller.upNextQueue.length,
                          itemBuilder: (_, i) {
                            final t = controller.upNextQueue[i];
                            return ListTile(
                              leading: _TrackThumb(
                                  url: t.thumbnailUrl, isCurrent: false),
                              title: Text(t.title,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(t.artist, maxLines: 1),
                              trailing: IconButton(
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: () => controller.removeFromQueue(i),
                              ),
                              onTap: () {
                                Navigator.pop(ctx);
                                controller.playFromUpNext(i);
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openLyricsSheet(BuildContext context, AudiflyTrack track) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D0D18),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _LyricsSheet(controller: controller, track: track),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final track = controller.currentTrack;
        if (track == null) return const SizedBox.shrink();
        final liked = controller.isLiked(track.trackId);
        final sleepRem = controller.sleepRemaining;

        return Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1F1940), Color(0xFF0A0A14)],
            ),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
          child: SafeArea(
            top: false,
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
                const SizedBox(height: 22),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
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
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            track.artist.isNotEmpty
                                ? track.artist
                                : 'Audifly Telegram Bulut',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white60, fontSize: 14),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        liked ? Icons.favorite : Icons.favorite_border,
                        color: liked ? const Color(0xFFFF6B8A) : Colors.white70,
                        size: 28,
                      ),
                      onPressed: () => controller.toggleLike(track),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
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
                const SizedBox(height: 8),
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
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _ToolPill(
                      icon: Icons.lyrics_outlined,
                      label: 'Sözler',
                      active: false,
                      onTap: () => _openLyricsSheet(context, track),
                    ),
                    _ToolPill(
                      icon: Icons.speed,
                      label: controller.speedMode == AudiflySpeedMode.normal
                          ? 'Hız'
                          : '${controller.speedMode.speed}x',
                      active: controller.speedMode != AudiflySpeedMode.normal,
                      onTap: () => _openSpeedPicker(context),
                    ),
                    _ToolPill(
                      icon: Icons.bedtime_outlined,
                      label: sleepRem != null
                          ? formatDuration(sleepRem)
                          : (controller.sleepAfterCurrentTrack
                              ? 'Sonunda'
                              : 'Uyku'),
                      active: controller.hasSleepTimer,
                      onTap: () => _openSleepPicker(context),
                    ),
                    _ToolPill(
                      icon: Icons.queue_music,
                      label: controller.upNextQueue.isEmpty
                          ? 'Sıradaki'
                          : 'Sıra (${controller.upNextQueue.length})',
                      active: controller.upNextQueue.isNotEmpty,
                      onTap: () => _openQueueSheet(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ToolPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _ToolPill({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? const Color(0xFFA78BFA) : Colors.white70;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontSize: 11, color: color)),
          ],
        ),
      ),
    );
  }
}

class _LyricsSheet extends StatefulWidget {
  final AudioController controller;
  final AudiflyTrack track;

  const _LyricsSheet({required this.controller, required this.track});

  @override
  State<_LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends State<_LyricsSheet> {
  late final Future<LyricsData?> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.controller.lyrics.fetch(
      widget.track.trackId,
      widget.track.title,
      widget.track.artist,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
              child: Row(
                children: [
                  const Icon(Icons.lyrics, color: Color(0xFF8B5CF6)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Colors.white12),
            Expanded(
              child: FutureBuilder<LyricsData?>(
                future: _future,
                builder: (_, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final data = snap.data;
                  if (data == null || data.isEmpty) {
                    return const Center(
                      child: Text(
                        'Bu şarkı için söz bulunamadı.',
                        style: TextStyle(color: Colors.white54),
                      ),
                    );
                  }
                  if (!data.hasSynced) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        data.plain,
                        style: const TextStyle(
                            fontSize: 16, height: 1.6, color: Colors.white70),
                      ),
                    );
                  }
                  return StreamBuilder<Duration>(
                    stream: widget.controller.player.positionStream,
                    builder: (_, posSnap) {
                      final pos = posSnap.data ?? Duration.zero;
                      int activeIdx = -1;
                      for (int i = 0; i < data.synced.length; i++) {
                        if (pos >= data.synced[i].time) {
                          activeIdx = i;
                        } else {
                          break;
                        }
                      }
                      return ListView.builder(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 16),
                        itemCount: data.synced.length,
                        itemBuilder: (_, i) {
                          final line = data.synced[i];
                          final isCurrent = i == activeIdx;
                          return InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => widget.controller.player.seek(line.time),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                line.text,
                                style: TextStyle(
                                  fontSize: isCurrent ? 20 : 16,
                                  fontWeight: isCurrent
                                      ? FontWeight.bold
                                      : FontWeight.normal,
                                  color: isCurrent
                                      ? const Color(0xFFA78BFA)
                                      : Colors.white54,
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
