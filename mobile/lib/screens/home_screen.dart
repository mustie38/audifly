import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import '../services/audio_controller.dart';
import '../services/lyrics_service.dart';
import '../services/youtube_search_service.dart';
import '../widgets/neon_visualizer.dart';
import 'artist_screen.dart';
import 'car_mode_screen.dart';
import 'listen_room_screen.dart';
import 'profile_screen.dart';
import 'radio_tab.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';

enum _TrackSort { original, titleAsc, offlineFirst, sizeDesc }

class HomeScreen extends StatefulWidget {
  final AudioController controller;

  const HomeScreen({super.key, required this.controller});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _artistSearchCtrl = TextEditingController();
  String _query = '';
  String _artistQuery = '';
  bool _artistSortAZ = false;
  _TrackSort _sort = _TrackSort.original;
  int _navIndex = 0; // 0: Kütüphane, 1: Sanatçılar, 2: İstatistikler

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _searchCtrl.dispose();
    _artistSearchCtrl.dispose();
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

  void _openCarMode() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CarModeScreen(controller: widget.controller),
      ),
    );
  }

  void _openArtist(String artist) {
    if (artist.trim().isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ArtistScreen(
          controller: widget.controller,
          artist: artist,
        ),
      ),
    );
  }

  Future<void> _showCreatePlaylistDialog() async {
    final nameCtrl = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: widget.controller.theme.surface,
        title: const Text('📂 Yeni Çalma Listesi'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Örn: Gece, Spor, Araba'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('İptal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Oluştur'),
          ),
        ],
      ),
    );
    if (created == true && nameCtrl.text.trim().isNotEmpty) {
      await widget.controller.createCustomPlaylist(nameCtrl.text.trim());
    }
    nameCtrl.dispose();
  }

  Future<void> _showAddToCustomPlaylistSheet(AudiflyTrack track) async {
    final names = widget.controller.customPlaylists.keys.toList();
    if (names.isEmpty) {
      await _showCreatePlaylistDialog();
      final updated = widget.controller.customPlaylists.keys.toList();
      if (updated.isNotEmpty) {
        await widget.controller.addTrackToCustomPlaylist(updated.last, track);
      }
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      backgroundColor: widget.controller.theme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('📂 Hangi listeye eklensin?',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            for (final n in names)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(n),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.controller.addTrackToCustomPlaylist(n, track);
                },
              ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('＋ Yeni Liste Oluştur'),
              onTap: () async {
                Navigator.pop(ctx);
                await _showCreatePlaylistDialog();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSendLinkDialog() async {
    final linkCtrl = TextEditingController();
    final plNames = widget.controller.customPlaylists.keys.toList();
    String selectedPl = '';
    final sent = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: const Color(0xFF161622),
          title: const Text('📲 PC\'ye YouTube Linki Gönder'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: linkCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'https://youtu.be/... veya playlist linki',
                ),
              ),
              if (plNames.isNotEmpty) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedPl,
                  dropdownColor: const Color(0xFF1E1E2E),
                  decoration: const InputDecoration(
                    labelText: 'Hedef Çalma Listesi',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('Varsayılan PC Listesi'),
                    ),
                    for (final name in plNames)
                      DropdownMenuItem(value: name, child: Text('📂 $name')),
                  ],
                  onChanged: (v) => setDlg(() => selectedPl = v ?? ''),
                ),
              ],
            ],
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
      ),
    );
    if (sent == true && linkCtrl.text.trim().isNotEmpty) {
      final ok = await widget.controller.sendYouTubeLinkToPc(
        linkCtrl.text.trim(),
        targetPlaylist: selectedPl.isEmpty ? null : selectedPl,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? '📲 Link kuyruğa eklendi — PC Audifly açılınca otomatik ekleyip yükleyecek!'
              : '🔴 Gönderilemedi. Ayarları kontrol et.'),
        ),
      );
    }
    linkCtrl.dispose();
  }

  void _showPcVolumeSheet() {
    final ctrl = widget.controller;
    double vol = 80;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141422),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.volume_up_rounded, color: ctrl.theme.accentLight),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '🖥️ PC Ses Seviyesi',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  Text(
                    '%${vol.round()}',
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.white70),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Slider(
                min: 0,
                max: 100,
                divisions: 20,
                value: vol,
                activeColor: ctrl.theme.accent,
                onChanged: (v) => setSheet(() => vol = v),
                onChangeEnd: (v) => ctrl.sendPcCommand(
                  'volume',
                  volume: v.round(),
                  label: 'Ses %${v.round()}',
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final preset in const [0, 30, 60, 100])
                    ActionChip(
                      label: Text(preset == 0 ? '🔇 Sessiz' : '%$preset'),
                      onPressed: () {
                        setSheet(() => vol = preset.toDouble());
                        ctrl.sendPcCommand(
                          'volume',
                          volume: preset,
                          label: 'Ses %$preset',
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showPendingInboxDialog() {
    final ctrl = widget.controller;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF161622),
        title: Text('📥 PC\'yi Bekleyen İstekler (${ctrl.pendingInboxUrls.length})'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: ctrl.pendingInboxUrls.length,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(
                '• ${ctrl.pendingInboxUrls[i]}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              ctrl.clearPendingInbox();
            },
            child: const Text('Temizle', style: TextStyle(color: Colors.redAccent)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Tamam'),
          ),
        ],
      ),
    );
  }

  void _openYouTubeSearchSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0D0D18),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _YouTubeSearchSheet(controller: widget.controller),
    );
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

  void _showTrackInfoDialog(AudiflyTrack track) {
    final ctrl = widget.controller;
    final plays = ctrl.playCounts[track.trackId] ?? 0;
    final isOffline = ctrl.cachedTrackIds.contains(track.trackId);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctrl.theme.surface,
        title: const Text('ℹ️ Şarkı Bilgileri'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Başlık: ${track.title}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            if (track.artist.isNotEmpty) Text('Sanatçı: ${track.artist}'),
            const SizedBox(height: 6),
            Text('Boyut: ${formatBytes(track.sizeBytes)}'),
            Text('Süre: ${formatDuration(Duration(seconds: track.durationSeconds))}'),
            Text('Çalma sayısı: $plays kez'),
            Text('Durum: ${isOffline ? "✅ Telefonda çevrimdışı hazır" : "✈️ Telegram bulutunda"}'),
            const SizedBox(height: 6),
            Text('ID: ${track.trackId}',
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Kapat'),
          ),
        ],
      ),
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
              leading: const Icon(Icons.radio),
              title: const Text('📻 Şarkı Radyosu Başlat'),
              onTap: () {
                Navigator.pop(ctx);
                ctrl.startSongRadio(track);
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_play),
              title: const Text('⏭ Sırada Çal'),
              onTap: () {
                Navigator.pop(ctx);
                ctrl.playNextTrack(track);
              },
            ),
            if (ctrl.isFirebaseSignedIn)
              ListTile(
                leading: Icon(Icons.computer, color: ctrl.theme.accentLight),
                title: const Text('🖥️ PC\'de Çal'),
                subtitle: const Text(
                  'Firebase üzerinden doğrudan PC hoparlöründe başlatır',
                  style: TextStyle(color: Colors.white54, fontSize: 11.5),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  ctrl.playTrackOnPc(track);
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
            if (track.artist.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text('👤 ${track.artist}'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openArtist(track.artist);
                },
              ),
            ListTile(
              leading: const Icon(Icons.playlist_add),
              title: const Text('📂 Listeye Ekle…'),
              onTap: () {
                Navigator.pop(ctx);
                _showAddToCustomPlaylistSheet(track);
              },
            ),
            if (ctrl.activePlaylist?.name.startsWith('📂 ') ?? false)
              ListTile(
                leading: const Icon(Icons.remove_circle_outline,
                    color: Colors.redAccent),
                title: const Text('✖ Bu Listeden Çıkar',
                    style: TextStyle(color: Colors.redAccent)),
                onTap: () {
                  final rawPl = ctrl.activePlaylist!.name.substring(3);
                  Navigator.pop(ctx);
                  ctrl.removeTrackFromCustomPlaylist(rawPl, track);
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
              )
            else
              ListTile(
                leading: const Icon(Icons.delete_outline,
                    color: Colors.orangeAccent),
                title: const Text('🗑️ Telefondan Sil (Bulutta Kalır)'),
                onTap: () {
                  Navigator.pop(ctx);
                  ctrl.deleteSingleOfflineCache(track);
                },
              ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('ℹ️ Şarkı Bilgileri'),
              onTap: () {
                Navigator.pop(ctx);
                _showTrackInfoDialog(track);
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
    final filtered = (_query.isEmpty
            ? List<AudiflyTrack>.from(allTracks)
            : allTracks
                .where((t) =>
                    t.title.toLowerCase().contains(_query) ||
                    t.artist.toLowerCase().contains(_query))
                .toList())
      ..sort((a, b) => switch (_sort) {
            _TrackSort.original => 0,
            _TrackSort.titleAsc =>
              a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            _TrackSort.offlineFirst => (ctrl.cachedTrackIds.contains(b.trackId)
                    ? 1
                    : 0)
                .compareTo(ctrl.cachedTrackIds.contains(a.trackId) ? 1 : 0),
            _TrackSort.sizeDesc => b.sizeBytes.compareTo(a.sizeBytes),
          });

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            GestureDetector(
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ProfileScreen(controller: ctrl),
                ),
              ),
              child: Builder(builder: (_) {
                final bytes = decodeAvatarPhotoBytes(ctrl.profileAvatarPhoto);
                return CircleAvatar(
                  radius: 15,
                  backgroundColor: parseHexColor(ctrl.profileAvatarColor),
                  backgroundImage: bytes != null ? MemoryImage(bytes) : null,
                  child: bytes == null
                      ? Text(
                          ctrl.profileAvatarEmoji,
                          style: const TextStyle(fontSize: 15),
                        )
                      : null,
                );
              }),
            ),
            const SizedBox(width: 10),
            const Text('Audifly', style: TextStyle(fontWeight: FontWeight.w800)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Birlikte Dinle Odası',
            icon: const Icon(Icons.groups_rounded),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ListenRoomScreen(controller: ctrl),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Araba Modu',
            icon: const Icon(Icons.directions_car_outlined),
            onPressed: _openCarMode,
          ),
          if (ctrl.isConfigured || ctrl.isFirebaseSignedIn)
            IconButton(
              tooltip: 'YouTube\'da Şarkı Ara',
              icon: const Icon(Icons.travel_explore),
              onPressed: _openYouTubeSearchSheet,
            ),
          if (ctrl.isConfigured || ctrl.isFirebaseSignedIn)
            IconButton(
              tooltip: 'PC\'ye YouTube Linki Gönder',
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
          Expanded(
            child: IndexedStack(
              index: _navIndex,
              children: [
                Column(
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
                  itemCount: ctrl.playlists.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    if (i == ctrl.playlists.length) {
                      return ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: const Text('Yeni Liste'),
                        backgroundColor: ctrl.theme.surface,
                        onPressed: _showCreatePlaylistDialog,
                      );
                    }
                    final pl = ctrl.playlists[i];
                    final selected = i == ctrl.activePlaylistIndex;
                    return GestureDetector(
                      onLongPress: pl.name.startsWith('📂 ')
                          ? () => _openCustomPlaylistActions(pl.name.substring(3))
                          : null,
                      child: ChoiceChip(
                        label: Text('${pl.name} (${pl.tracks.length})'),
                        selected: selected,
                        selectedColor: ctrl.theme.accent,
                        backgroundColor: ctrl.theme.surface,
                        onSelected: (_) => ctrl.selectPlaylist(i),
                      ),
                    );
                  },
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 10, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onChanged: (v) =>
                          setState(() => _query = v.trim().toLowerCase()),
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
                  PopupMenuButton<_TrackSort>(
                    tooltip: 'Sırala',
                    icon: Icon(
                      Icons.sort,
                      color: _sort == _TrackSort.original
                          ? Colors.white70
                          : ctrl.theme.accentLight,
                    ),
                    onSelected: (s) => setState(() => _sort = s),
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: _TrackSort.original, child: Text('Varsayılan')),
                      PopupMenuItem(
                          value: _TrackSort.titleAsc, child: Text('A → Z')),
                      PopupMenuItem(
                          value: _TrackSort.offlineFirst,
                          child: Text('Önce Çevrimdışı')),
                      PopupMenuItem(
                          value: _TrackSort.sizeDesc,
                          child: Text('Boyut (Büyükten Küçüğe)')),
                    ],
                  ),
                ],
              ),
            ),
            if (ctrl.availableUpdate != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Material(
                  color: const Color(0xFF065F46),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => ctrl
                        .openExternalUrl(ctrl.availableUpdate!.downloadUrl),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.system_update_rounded,
                              size: 18, color: Colors.white),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Yeni sürüm hazır: v${ctrl.availableUpdate!.latestVersion}',
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.bold),
                            ),
                          ),
                          const Text(
                            'İndir ⬇',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.amberAccent),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (ctrl.activeRoom != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Material(
                  color: const Color(0xFF2E1065),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ListenRoomScreen(controller: ctrl),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.groups_rounded,
                              size: 17, color: Color(0xFFC4B5FD)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Oda: ${ctrl.activeRoom!.code} (${ctrl.isRoomHost ? "👑 Ev Sahibi" : "🎧 Misafir"})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                          const Text(
                            'Odaya Dön',
                            style: TextStyle(
                                fontSize: 11.5, color: Color(0xFFC4B5FD)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (ctrl.pendingInboxUrls.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Material(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _showPendingInboxDialog,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Row(
                        children: [
                          const Icon(Icons.hourglass_top_rounded,
                              size: 16, color: Color(0xFF38BDF8)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'PC\'yi bekleyen ${ctrl.pendingInboxUrls.length} şarkı isteği var',
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w600),
                            ),
                          ),
                          const Text(
                            'Gör',
                            style: TextStyle(
                                fontSize: 11.5, color: Color(0xFF38BDF8)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (ctrl.remotePlayback != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: ctrl.theme.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: ctrl.theme.accent.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.computer,
                              size: 16, color: ctrl.theme.accentLight),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'PC\'de çalıyor: ${ctrl.remotePlayback!.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                          TextButton(
                            style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              minimumSize: const Size(0, 28),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => ctrl.continueFromRemotePlayback(),
                            child: Text(
                              'Telefona Al 📲',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: ctrl.theme.accentLight,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              ctrl.remotePlayback!.artist.isNotEmpty
                                  ? ctrl.remotePlayback!.artist
                                  : 'Audifly PC',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white60, fontSize: 11.5),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 20,
                            tooltip: 'PC Önceki',
                            icon: const Icon(Icons.skip_previous_rounded),
                            onPressed: () => ctrl.sendPcCommand('prev',
                                label: 'Önceki şarkı'),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 22,
                            tooltip: 'PC Oynat / Duraklat',
                            icon: Icon(ctrl.remotePlayback!.playing
                                ? Icons.pause_circle_filled_rounded
                                : Icons.play_circle_filled_rounded),
                            color: ctrl.theme.accentLight,
                            onPressed: () => ctrl.sendPcCommand('toggle',
                                label: 'Oynat / Duraklat'),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 20,
                            tooltip: 'PC Sonraki',
                            icon: const Icon(Icons.skip_next_rounded),
                            onPressed: () => ctrl.sendPcCommand('next',
                                label: 'Sonraki şarkı'),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            iconSize: 19,
                            tooltip: 'PC Ses Seviyesi',
                            icon: const Icon(Icons.volume_up_rounded),
                            onPressed: _showPcVolumeSheet,
                          ),
                        ],
                      ),
                    ],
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
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  ctrl.downloadPlaylistOffline(filtered),
                              icon: const Icon(
                                  Icons.download_for_offline_outlined,
                                  size: 18),
                              label: const Text('İndir'),
                            ),
                          ),
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: 'Listeyi Panoya Kopyala / Paylaş',
                            icon: const Icon(Icons.share_outlined, size: 20),
                            onPressed: () {
                              final plTitle =
                                  ctrl.activePlaylist?.name ?? 'Audifly Listesi';
                              final lines = <String>[
                                '🎵 $plTitle (${filtered.length} şarkı)',
                                '',
                                for (int i = 0; i < filtered.length; i++)
                                  '${i + 1}. ${filtered[i].artist.isNotEmpty ? "${filtered[i].artist} - " : ""}${filtered[i].title}'
                                      '${filtered[i].webpageUrl != null ? " (${filtered[i].webpageUrl})" : ""}',
                              ];
                              Clipboard.setData(
                                  ClipboardData(text: lines.join('\n')));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      '📋 "$plTitle" (${filtered.length} şarkı) panoya kopyalandı!'),
                                ),
                              );
                            },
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
                : RefreshIndicator(
                    color: ctrl.theme.accent,
                    onRefresh: () async {
                      if (ctrl.isConfigured) {
                        await ctrl.syncFromTelegram();
                      }
                      if (ctrl.isFirebaseSignedIn) {
                        await ctrl.syncWithFirebase(silent: true);
                      }
                    },
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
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
          ),
                ],
              ),
              _buildArtistsTab(ctrl),
              RadioTab(controller: ctrl),
              StatsScreen(controller: ctrl, embedded: true),
              ],
            ),
          ),
          if (ctrl.currentTrack != null)
            _MiniPlayerBar(
              controller: ctrl,
              onTap: _openNowPlayingSheet,
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        height: 64,
        backgroundColor: ctrl.theme.bg,
        indicatorColor: ctrl.theme.accent.withValues(alpha: 0.25),
        selectedIndex: _navIndex,
        onDestinationSelected: (i) => setState(() => _navIndex = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_music_outlined),
            selectedIcon: Icon(Icons.library_music),
            label: 'Kütüphane',
          ),
          NavigationDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: 'Sanatçılar',
          ),
          NavigationDestination(
            icon: Icon(Icons.radio_outlined),
            selectedIcon: Icon(Icons.radio),
            label: 'Radyo',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'İstatistikler',
          ),
        ],
      ),
    );
  }

  Widget _buildArtistsTab(AudioController ctrl) {
    final allArtists = ctrl.allArtistsSummary;
    if (allArtists.isEmpty) {
      return const Center(
        child: Text(
          'Henüz sanatçı bilgisi yok.\nSağ üstten 🔄 Senkronize Et\'e basınca sanatçılar otomatik dolar.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54),
        ),
      );
    }
    final filtered = (_artistQuery.isEmpty
            ? allArtists
            : allArtists
                .where((a) => a.artist.toLowerCase().contains(_artistQuery))
                .toList())
        .toList();
    if (_artistSortAZ) {
      filtered.sort(
          (a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _artistSearchCtrl,
                  onChanged: (v) =>
                      setState(() => _artistQuery = v.trim().toLowerCase()),
                  decoration: InputDecoration(
                    hintText: 'Sanatçı ara (${allArtists.length})…',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _artistQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _artistSearchCtrl.clear();
                              setState(() => _artistQuery = '');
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
              IconButton(
                tooltip: _artistSortAZ ? 'Şarkı Sayısına Göre' : 'A → Z Sırala',
                icon: Icon(
                  _artistSortAZ ? Icons.sort_by_alpha : Icons.bar_chart_rounded,
                  color: _artistSortAZ ? ctrl.theme.accentLight : Colors.white70,
                ),
                onPressed: () =>
                    setState(() => _artistSortAZ = !_artistSortAZ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: filtered.length,
            itemBuilder: (_, i) {
              final item = filtered[i];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: ctrl.theme.surface,
                  backgroundImage:
                      (item.thumb != null && item.thumb!.startsWith('http'))
                          ? NetworkImage(item.thumb!)
                          : null,
                  child: (item.thumb == null || !item.thumb!.startsWith('http'))
                      ? Icon(Icons.person, color: ctrl.theme.accentLight)
                      : null,
                ),
                title: Text(item.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${item.count} şarkı',
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 12)),
                trailing:
                    const Icon(Icons.chevron_right, color: Colors.white38),
                onTap: () => _openArtist(item.artist),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _openCustomPlaylistActions(String rawName) async {
    final ctrl = widget.controller;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: ctrl.theme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('📂 $rawName',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
            ),
            ListTile(
              leading: const Icon(Icons.edit_outlined),
              title: const Text('✏ Yeniden Adlandır'),
              onTap: () async {
                Navigator.pop(ctx);
                final editCtrl = TextEditingController(text: rawName);
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (dCtx) => AlertDialog(
                    backgroundColor: ctrl.theme.surface,
                    title: const Text('Listeyi Yeniden Adlandır'),
                    content: TextField(controller: editCtrl, autofocus: true),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dCtx, false),
                          child: const Text('İptal')),
                      FilledButton(
                          onPressed: () => Navigator.pop(dCtx, true),
                          child: const Text('Kaydet')),
                    ],
                  ),
                );
                if (ok == true && editCtrl.text.trim().isNotEmpty) {
                  await ctrl.renameCustomPlaylist(rawName, editCtrl.text.trim());
                }
                editCtrl.dispose();
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('🗑 Listeyi Sil',
                  style: TextStyle(color: Colors.redAccent)),
              onTap: () async {
                Navigator.pop(ctx);
                await ctrl.deleteCustomPlaylist(rawName);
              },
            ),
          ],
        ),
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
    final isRadio = controller.currentRadio != null;
    return GestureDetector(
      onTap: onTap,
      onHorizontalDragEnd: (details) {
        if (isRadio) return;
        final v = details.primaryVelocity ?? 0;
        if (v < -250) {
          controller.playNext();
        } else if (v > 250) {
          controller.playPrevious();
        }
      },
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
              if (isRadio)
                Container(
                  height: 2.5,
                  width: double.infinity,
                  color: Colors.redAccent,
                )
              else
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
                      color: controller.theme.accent,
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
                          Row(
                            children: [
                              if (isRadio) ...[
                                Container(
                                  margin: const EdgeInsets.only(right: 6),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: Colors.redAccent
                                        .withValues(alpha: 0.2),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.circle,
                                          size: 6, color: Colors.redAccent),
                                      SizedBox(width: 3),
                                      Text(
                                        'CANLI',
                                        style: TextStyle(
                                            fontSize: 9,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.redAccent),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              Expanded(
                                child: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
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
                          color: controller.theme.accent,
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
                      if (controller.upNextQueue.isNotEmpty) ...[
                        TextButton.icon(
                          onPressed: () async {
                            final nameCtrl = TextEditingController();
                            final ok = await showDialog<bool>(
                              context: ctx,
                              builder: (dCtx) => AlertDialog(
                                backgroundColor: controller.theme.surface,
                                title: const Text('Kuyruğu Liste Yap'),
                                content: TextField(
                                  controller: nameCtrl,
                                  autofocus: true,
                                  decoration: const InputDecoration(
                                      hintText: 'Liste adı…'),
                                ),
                                actions: [
                                  TextButton(
                                      onPressed: () =>
                                          Navigator.pop(dCtx, false),
                                      child: const Text('İptal')),
                                  FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(dCtx, true),
                                      child: const Text('Kaydet')),
                                ],
                              ),
                            );
                            if (ok == true && nameCtrl.text.trim().isNotEmpty) {
                              await controller
                                  .saveQueueAsPlaylist(nameCtrl.text.trim());
                            }
                            nameCtrl.dispose();
                          },
                          icon: const Icon(Icons.save_outlined, size: 16),
                          label: const Text('Liste Yap'),
                        ),
                        TextButton(
                          onPressed: controller.clearQueue,
                          child: const Text('Temizle'),
                        ),
                      ],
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
                      : ReorderableListView.builder(
                          itemCount: controller.upNextQueue.length,
                          onReorderItem: controller.reorderQueue,
                          itemBuilder: (_, i) {
                            final t = controller.upNextQueue[i];
                            return ListTile(
                              key: ObjectKey(t),
                              leading: _TrackThumb(
                                  url: t.thumbnailUrl, isCurrent: false),
                              title: Text(t.title,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(t.artist, maxLines: 1),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    onPressed: () =>
                                        controller.removeFromQueue(i),
                                  ),
                                  const Icon(Icons.drag_handle,
                                      size: 20, color: Colors.white38),
                                ],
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

  void _openEqualizerSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF161622),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _EqualizerSheet(controller: controller),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final track = controller.currentTrack;
        if (track == null) return const SizedBox.shrink();
        final radio = controller.currentRadio;
        final isRadio = radio != null;
        final liked = isRadio
            ? controller.isFavoriteRadio(radio.id)
            : controller.isLiked(track.trackId);
        final sleepRem = controller.sleepRemaining;

        final t = controller.theme;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [t.gradientTop, t.bg],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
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
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  child: ClipRRect(
                    key: ValueKey(track.trackId),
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
                ),
                const SizedBox(height: 14),
                NeonVisualizer(
                  playing: controller.isPlaying,
                  color1: t.accent,
                  color2: t.accentLight,
                  height: 34,
                ),
                const SizedBox(height: 12),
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
                          GestureDetector(
                            onTap: track.artist.trim().isNotEmpty
                                ? () {
                                    Navigator.pop(context);
                                    Navigator.of(context).push(
                                      MaterialPageRoute(
                                        builder: (_) => ArtistScreen(
                                          controller: controller,
                                          artist: track.artist,
                                        ),
                                      ),
                                    );
                                  }
                                : null,
                            child: Text(
                              track.artist.isNotEmpty
                                  ? '${track.artist} ›'
                                  : 'Audifly Telegram Bulut',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: track.artist.isNotEmpty
                                    ? t.accentLight
                                    : Colors.white60,
                                fontSize: 14,
                              ),
                            ),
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
                      onPressed: () => isRadio
                          ? controller.toggleFavoriteRadio(radio)
                          : controller.toggleLike(track),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                if (isRadio)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.redAccent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: Colors.redAccent.withValues(alpha: 0.5)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.circle, size: 10, color: Colors.redAccent),
                        SizedBox(width: 6),
                        Text('CANLI YAYIN',
                            style: TextStyle(
                                color: Colors.redAccent,
                                fontWeight: FontWeight.bold,
                                fontSize: 12)),
                      ],
                    ),
                  )
                else
                  StreamBuilder<Duration>(
                    stream: controller.player.positionStream,
                    builder: (_, snap) {
                      final pos = snap.data ?? Duration.zero;
                      final dur = controller.player.duration ??
                          Duration(seconds: track.durationSeconds);
                      final maxMs = dur.inMilliseconds > 0
                          ? dur.inMilliseconds.toDouble()
                          : 1.0;
                      final val =
                          pos.inMilliseconds.toDouble().clamp(0.0, maxMs);
                      return Column(
                        children: [
                          Slider(
                            value: val,
                            max: maxMs,
                            activeColor: t.accent,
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
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.shuffle,
                          size: 22,
                          color: controller.shuffle ? t.accentLight : Colors.white54,
                        ),
                        onPressed: controller.toggleShuffle,
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_previous, size: 32),
                        onPressed: controller.playPrevious,
                      ),
                      if (!isRadio)
                        IconButton(
                          tooltip: '10 sn geri',
                          icon: const Icon(Icons.replay_10, size: 26),
                          onPressed: () =>
                              controller.seekRelative(const Duration(seconds: -10)),
                        ),
                      IconButton(
                        icon: Icon(
                          controller.isPlaying
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_filled,
                          size: 62,
                          color: t.accent,
                        ),
                        onPressed: controller.togglePlayPause,
                      ),
                      if (!isRadio)
                        IconButton(
                          tooltip: '10 sn ileri',
                          icon: const Icon(Icons.forward_10, size: 26),
                          onPressed: () =>
                              controller.seekRelative(const Duration(seconds: 10)),
                        ),
                      IconButton(
                        icon: const Icon(Icons.skip_next, size: 32),
                        onPressed: controller.playNext,
                      ),
                      IconButton(
                        icon: Icon(
                          controller.repeatMode == AudiflyRepeatMode.one
                              ? Icons.repeat_one
                              : Icons.repeat,
                          size: 22,
                          color: controller.repeatMode != AudiflyRepeatMode.off
                              ? t.accentLight
                              : Colors.white54,
                        ),
                        onPressed: controller.cycleRepeat,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (controller.nextTrackPreview != null)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: controller.playNext,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.skip_next,
                              size: 16, color: Colors.white54),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Sırada: ${controller.nextTrackPreview!.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white60, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (!isRadio) ...[
                        _ToolPill(
                          icon: Icons.lyrics_outlined,
                          label: 'Sözler',
                          active: false,
                          onTap: () => _openLyricsSheet(context, track),
                        ),
                        const SizedBox(width: 8),
                      ],
                      if (!isRadio && controller.isFirebaseSignedIn) ...[
                        _ToolPill(
                          icon: Icons.computer,
                          label: 'PC\'ye Aktar',
                          active: false,
                          onTap: () {
                            controller.handoffCurrentTrackToPc();
                            Navigator.pop(context);
                          },
                        ),
                        const SizedBox(width: 8),
                      ],
                      _ToolPill(
                        icon: Icons.equalizer,
                        label: 'EQ',
                        active: controller.eqEnabled ||
                            controller.loudnessBoostDb > 0.1,
                        onTap: () => _openEqualizerSheet(context),
                      ),
                      const SizedBox(width: 8),
                      if (!isRadio) ...[
                        _ToolPill(
                          icon: Icons.speed,
                          label: controller.speedMode == AudiflySpeedMode.normal
                              ? 'Hız'
                              : '${controller.speedMode.speed}x',
                          active: controller.speedMode != AudiflySpeedMode.normal,
                          onTap: () => _openSpeedPicker(context),
                        ),
                        const SizedBox(width: 8),
                      ],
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
                      const SizedBox(width: 8),
                      _ToolPill(
                        icon: Icons.queue_music,
                        label: controller.upNextQueue.isEmpty
                            ? 'Sıra'
                            : 'Sıra (${controller.upNextQueue.length})',
                        active: controller.upNextQueue.isNotEmpty,
                        onTap: () => _openQueueSheet(context),
                      ),
                    ],
                  ),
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
  late AudiflyTrack _activeTrack;
  late Future<LyricsData?> _future;

  @override
  void initState() {
    super.initState();
    _activeTrack = widget.track;
    _future = _loadFor(_activeTrack);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  Future<LyricsData?> _loadFor(AudiflyTrack t) =>
      widget.controller.lyrics.fetch(t.trackId, t.title, t.artist);

  void _onControllerChanged() {
    final now = widget.controller.currentTrack;
    if (now != null && now.trackId != _activeTrack.trackId && mounted) {
      setState(() {
        _activeTrack = now;
        _future = _loadFor(now);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.controller.theme;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
              child: Row(
                children: [
                  Icon(Icons.lyrics, color: t.accentLight),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _activeTrack.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Sözleri Kopyala',
                    icon: const Icon(Icons.copy_all_outlined, size: 20),
                    onPressed: () async {
                      final d = await _future;
                      if (d == null || d.isEmpty) return;
                      final text = d.hasSynced
                          ? d.synced.map((l) => l.text).join('\n')
                          : d.plain;
                      await Clipboard.setData(ClipboardData(text: text));
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text('📋 Şarkı sözleri kopyalandı!')),
                      );
                    },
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
                  // Sadece aktif satır index'i değiştiğinde rebuild et (performans)
                  final activeIndexStream = widget
                      .controller.player.positionStream
                      .map((pos) {
                        int idx = -1;
                        for (int i = 0; i < data.synced.length; i++) {
                          if (pos >= data.synced[i].time) {
                            idx = i;
                          } else {
                            break;
                          }
                        }
                        return idx;
                      })
                      .distinct();
                  return StreamBuilder<int>(
                    stream: activeIndexStream,
                    initialData: -1,
                    builder: (_, idxSnap) {
                      final activeIdx = idxSnap.data ?? -1;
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
                                      ? t.accentLight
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


class _EqualizerSheet extends StatefulWidget {
  final AudioController controller;

  const _EqualizerSheet({required this.controller});

  @override
  State<_EqualizerSheet> createState() => _EqualizerSheetState();
}

class _EqualizerSheetState extends State<_EqualizerSheet> {
  late final Future<AndroidEqualizerParameters> _eqParamsFuture;

  @override
  void initState() {
    super.initState();
    _eqParamsFuture = widget.controller.equalizer.parameters;
  }

  String _fmtFreq(double hz) {
    if (hz >= 1000) {
      return '${(hz / 1000).toStringAsFixed(hz % 1000 == 0 ? 0 : 1)}k';
    }
    return '${hz.round()}Hz';
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.equalizer, color: controller.theme.accentLight),
                  const SizedBox(width: 10),
                  const Text(
                    'Ekolayzer',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const Spacer(),
                  Switch(
                    value: controller.eqEnabled,
                    activeThumbColor: controller.theme.accent,
                    onChanged: controller.setEqEnabled,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final preset in AudioController.eqPresets.keys)
                    ChoiceChip(
                      label: Text(preset),
                      selected: controller.activeEqPreset == preset,
                      selectedColor: controller.theme.accent,
                      backgroundColor: controller.theme.bg,
                      onSelected: (_) => controller.applyEqPreset(preset),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              FutureBuilder<AndroidEqualizerParameters>(
                future: _eqParamsFuture,
                builder: (_, snap) {
                  if (!snap.hasData) {
                    return const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        'Ekolayzer bantları müzik çalarken aktif olur.',
                        style: TextStyle(color: Colors.white54, fontSize: 13),
                      ),
                    );
                  }
                  final params = snap.data!;
                  return SizedBox(
                    height: 190,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final band in params.bands)
                          Expanded(
                            child: Column(
                              children: [
                                StreamBuilder<double>(
                                  stream: band.gainStream,
                                  initialData: band.gain,
                                  builder: (_, gSnap) {
                                    final gain = (gSnap.data ?? 0.0)
                                        .clamp(params.minDecibels,
                                            params.maxDecibels);
                                    return Expanded(
                                      child: Column(
                                        children: [
                                          Text(
                                            '${gain >= 0 ? "+" : ""}${gain.toStringAsFixed(0)}',
                                            style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.white60),
                                          ),
                                          Expanded(
                                            child: RotatedBox(
                                              quarterTurns: 3,
                                              child: Slider(
                                                min: params.minDecibels,
                                                max: params.maxDecibels,
                                                value: gain,
                                                activeColor:
                                                    controller.theme.accent,
                                                onChanged: controller.eqEnabled
                                                    ? (v) => band.setGain(v)
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                                Text(
                                  _fmtFreq(band.centerFrequency),
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.white54),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: Colors.white12),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.volume_up_rounded,
                      size: 20, color: controller.theme.accentLight),
                  const SizedBox(width: 8),
                  const Text('Ses Güçlendirici (Boost)',
                      style: TextStyle(fontSize: 13)),
                  const Spacer(),
                  Text(
                    '+${controller.loudnessBoostDb.toStringAsFixed(0)} dB',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                ],
              ),
              Slider(
                min: 0.0,
                max: 10.0,
                divisions: 10,
                value: controller.loudnessBoostDb,
                activeColor: controller.theme.accent,
                onChanged: controller.setLoudnessBoost,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _YouTubeSearchSheet extends StatefulWidget {
  final AudioController controller;

  const _YouTubeSearchSheet({required this.controller});

  @override
  State<_YouTubeSearchSheet> createState() => _YouTubeSearchSheetState();
}

class _YouTubeSearchSheetState extends State<_YouTubeSearchSheet> {
  final TextEditingController _ctrl = TextEditingController();
  List<YouTubeSearchResult> _results = const [];
  final Set<String> _sentIds = {};
  bool _loading = false;
  String _selectedPlaylist = '';
  String _hint = 'YouTube\'da şarkı veya sanatçı ara…';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _loading = true;
      _hint = 'Aranıyor…';
    });
    final list = await widget.controller.youtubeSearch.search(q);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _results = list;
      _hint = list.isEmpty ? 'Sonuç bulunamadı.' : '';
    });
  }

  Future<void> _sendToLibrary(YouTubeSearchResult item) async {
    final ok = await widget.controller.sendYouTubeLinkToPc(
      item.webpageUrl,
      targetPlaylist: _selectedPlaylist.isEmpty ? null : _selectedPlaylist,
    );
    if (!mounted) return;
    if (ok) {
      setState(() => _sentIds.add(item.videoId));
    }
    final plNote = _selectedPlaylist.isNotEmpty ? ' ("$_selectedPlaylist")' : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok
            ? '📲 "${item.title}"$plNote kuyruğa eklendi — PC otomatik ekleyip yükleyecek!'
            : '🔴 Gönderilemedi. Ayarları kontrol et.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final archiveIds = {for (final t in ctrl.allArchiveTracks) t.trackId: t};
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollCtrl) => Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Icon(Icons.travel_explore, color: ctrl.theme.accentLight),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'YouTube\'da Şarkı Ara',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _ctrl,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: 'Şarkı, sanatçı veya klip adı…',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward_rounded),
                  onPressed: _loading ? null : _search,
                ),
                filled: true,
                fillColor: const Color(0xFF161622),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (ctrl.customPlaylists.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: DropdownButtonFormField<String>(
                initialValue: _selectedPlaylist,
                dropdownColor: const Color(0xFF1E1E2E),
                decoration: const InputDecoration(
                  labelText: 'Eklenecek Hedef Liste',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Varsayılan PC Listesi'),
                  ),
                  for (final name in ctrl.customPlaylists.keys)
                    DropdownMenuItem(value: name, child: Text('📂 $name')),
                ],
                onChanged: (v) => setState(() => _selectedPlaylist = v ?? ''),
              ),
            ),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            )
          else if (_results.isEmpty)
            Expanded(
              child: Center(
                child: Text(
                  _hint,
                  style: const TextStyle(color: Colors.white54),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.builder(
                controller: scrollCtrl,
                itemCount: _results.length,
                itemBuilder: (_, idx) {
                  final item = _results[idx];
                  final inArchive = archiveIds[item.videoId];
                  final sent = _sentIds.contains(item.videoId);
                  return ListTile(
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: item.thumbnailUrl != null
                          ? Image.network(
                              item.thumbnailUrl!,
                              width: 52,
                              height: 40,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) =>
                                  const Icon(Icons.music_note),
                            )
                          : const Icon(Icons.music_note),
                    ),
                    title: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                    subtitle: Text(
                      [
                        if (item.artist.isNotEmpty) item.artist,
                        if (item.durationText.isNotEmpty) item.durationText,
                      ].join(' • '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                    trailing: inArchive != null
                        ? FilledButton.tonalIcon(
                            onPressed: () {
                              Navigator.pop(context);
                              final all = ctrl.allArchiveTracks;
                              final i = all.indexWhere(
                                  (t) => t.trackId == inArchive.trackId);
                              if (i >= 0) ctrl.playFromPlaylist(all, i);
                            },
                            icon: const Icon(Icons.play_arrow, size: 16),
                            label: const Text('Çal'),
                          )
                        : OutlinedButton.icon(
                            onPressed: sent ? null : () => _sendToLibrary(item),
                            icon: Icon(
                              sent ? Icons.check : Icons.send_outlined,
                              size: 16,
                            ),
                            label: Text(sent ? 'Eklendi' : 'Ekle'),
                          ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
