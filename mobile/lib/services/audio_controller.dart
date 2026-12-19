import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'lyrics_service.dart';
import 'telegram_service.dart';

enum AudiflyRepeatMode { off, all, one }

enum AudiflySpeedMode {
  normal('🎵 Normal', 1.0, 1.0),
  slowed('🌙 Slowed', 0.84, 0.90),
  speedUp('⚡ Speed Up', 1.18, 1.0),
  nightcore('✨ Nightcore', 1.25, 1.16);

  final String label;
  final double speed;
  final double pitch;
  const AudiflySpeedMode(this.label, this.speed, this.pitch);
}

class AudioController extends ChangeNotifier {
  static const _kToken = 'tg_bot_token';
  static const _kChatId = 'tg_chat_id';
  static const _kPlaylists = 'cached_playlists_v1';
  static const _kLiked = 'liked_track_ids_v1';

  final TelegramService telegram;
  final MobileLyricsService lyrics;
  final AudioPlayer player = AudioPlayer();

  String botToken = '';
  String chatId = '';
  List<AudiflyPlaylist> _rawPlaylists = const [];
  int activePlaylistIndex = 0;

  List<AudiflyTrack> _queue = const [];
  final List<AudiflyTrack> upNextQueue = [];
  int _currentIndex = -1;
  AudiflyTrack? _currentTrackOverride;

  bool isLoadingTrack = false;
  bool isSyncing = false;
  bool shuffle = false;
  AudiflyRepeatMode repeatMode = AudiflyRepeatMode.off;
  AudiflySpeedMode speedMode = AudiflySpeedMode.normal;
  String? statusBanner;

  final Set<String> cachedTrackIds = {};
  final Set<String> likedTrackIds = {};
  final Set<String> _prefetching = {};

  // Toplu çevrimdışı indirme durumu
  bool isBatchDownloading = false;
  bool _batchCancelRequested = false;
  int batchDone = 0;
  int batchTotal = 0;

  // Uyku zamanlayıcısı
  DateTime? _sleepUntil;
  bool sleepAfterCurrentTrack = false;
  Timer? _sleepTimer;

  final Random _rng = Random();
  StreamSubscription<PlayerState>? _stateSub;

  AudioController({
    TelegramService? telegramService,
    MobileLyricsService? lyricsService,
  })  : telegram = telegramService ?? TelegramService(),
        lyrics = lyricsService ?? MobileLyricsService() {
    _stateSub = player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _handleTrackCompleted();
      }
      notifyListeners();
    });
  }

  bool get isConfigured =>
      botToken.trim().isNotEmpty && chatId.trim().isNotEmpty;

  /// Tüm listeler + beğenilen şarkılar varsa otomatik "❤️ Beğenilenler" listesi.
  List<AudiflyPlaylist> get playlists {
    if (_rawPlaylists.isEmpty) return const [];
    final allTracks = _rawPlaylists.first.tracks;
    final likedTracks =
        allTracks.where((t) => likedTrackIds.contains(t.trackId)).toList();
    if (likedTracks.isEmpty) return _rawPlaylists;
    return [
      _rawPlaylists.first,
      AudiflyPlaylist(name: '❤️ Beğenilenler', tracks: likedTracks),
      ..._rawPlaylists.skip(1),
    ];
  }

  AudiflyPlaylist? get activePlaylist {
    final pls = playlists;
    if (pls.isEmpty) return null;
    final idx = activePlaylistIndex.clamp(0, pls.length - 1);
    return pls[idx];
  }

  AudiflyTrack? get currentTrack =>
      _currentTrackOverride ??
      (_currentIndex >= 0 && _currentIndex < _queue.length
          ? _queue[_currentIndex]
          : null);

  bool get isPlaying => player.playing;

  bool isLiked(String trackId) => likedTrackIds.contains(trackId);

  Duration? get sleepRemaining {
    if (_sleepUntil == null) return null;
    final diff = _sleepUntil!.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get hasSleepTimer => _sleepUntil != null || sleepAfterCurrentTrack;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    botToken = prefs.getString(_kToken) ?? '';
    chatId = prefs.getString(_kChatId) ?? '';
    final rawPl = prefs.getString(_kPlaylists);
    if (rawPl != null && rawPl.isNotEmpty) {
      try {
        _rawPlaylists = AudiflyPlaylist.decodeList(rawPl);
      } catch (_) {}
    }
    final savedLiked = prefs.getStringList(_kLiked);
    if (savedLiked != null) {
      likedTrackIds.addAll(savedLiked);
    }
    await _refreshCachedIds();
    notifyListeners();
  }

  Future<void> saveCredentials(String token, String cid) async {
    botToken = token.trim();
    chatId = cid.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kToken, botToken);
    await prefs.setString(_kChatId, chatId);
    notifyListeners();
  }

  void selectPlaylist(int index) {
    final pls = playlists;
    if (index < 0 || index >= pls.length) return;
    activePlaylistIndex = index;
    notifyListeners();
  }

  Future<void> toggleLike(AudiflyTrack track) async {
    if (likedTrackIds.contains(track.trackId)) {
      likedTrackIds.remove(track.trackId);
    } else {
      likedTrackIds.add(track.trackId);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kLiked, likedTrackIds.toList());
    notifyListeners();
  }

  // --- Manuel Kuyruk ("Sıradaki") ---
  void addToQueue(AudiflyTrack track) {
    upNextQueue.add(track);
    statusBanner = '➕ Kuyruğa eklendi: ${track.title}';
    notifyListeners();
  }

  void playNextTrack(AudiflyTrack track) {
    upNextQueue.insert(0, track);
    statusBanner = '⏭ Sırada çalınacak: ${track.title}';
    notifyListeners();
  }

  void removeFromQueue(int index) {
    if (index < 0 || index >= upNextQueue.length) return;
    upNextQueue.removeAt(index);
    notifyListeners();
  }

  void clearQueue() {
    upNextQueue.clear();
    notifyListeners();
  }

  Future<void> playFromUpNext(int index) async {
    if (index < 0 || index >= upNextQueue.length) return;
    final track = upNextQueue.removeAt(index);
    _currentTrackOverride = track;
    await _playTrack(track);
  }

  // --- Senkronizasyon ---
  Future<SyncResult> syncFromTelegram() async {
    isSyncing = true;
    statusBanner = 'Telegram\'dan senkronize ediliyor…';
    notifyListeners();
    try {
      final res = await telegram.syncFromTelegram(botToken, chatId);
      if (res.ok) {
        _rawPlaylists = res.playlists;
        if (activePlaylistIndex >= playlists.length) activePlaylistIndex = 0;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
            _kPlaylists, AudiflyPlaylist.encodeList(_rawPlaylists));
        await _refreshCachedIds();
      }
      statusBanner = res.message;
      return res;
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> _refreshCachedIds() async {
    cachedTrackIds.clear();
    for (final pl in _rawPlaylists) {
      for (final t in pl.tracks) {
        if (await telegram.findCachedFile(t.trackId) != null) {
          cachedTrackIds.add(t.trackId);
        }
      }
    }
  }

  // --- Oynatma + Arka Plan Ön Yükleme ---
  Future<void> playFromPlaylist(List<AudiflyTrack> tracks, int index) async {
    if (index < 0 || index >= tracks.length) return;
    _queue = List<AudiflyTrack>.from(tracks);
    _currentIndex = index;
    _currentTrackOverride = null;
    await _playTrack(_queue[_currentIndex]);
  }

  Future<void> shuffleAndPlay(List<AudiflyTrack> tracks) async {
    if (tracks.isEmpty) return;
    shuffle = true;
    final startIdx = _rng.nextInt(tracks.length);
    await playFromPlaylist(tracks, startIdx);
  }

  Future<void> _playTrack(AudiflyTrack track) async {
    isLoadingTrack = true;
    statusBanner = null;
    notifyListeners();
    try {
      final file = await telegram.resolveLocalAudioFile(botToken, track);
      if (file == null) {
        statusBanner = 'Şarkı Telegram\'dan indirilemedi: ${track.title}';
        isLoadingTrack = false;
        notifyListeners();
        return;
      }
      cachedTrackIds.add(track.trackId);

      final artUri = (track.thumbnailUrl != null &&
              track.thumbnailUrl!.startsWith('http'))
          ? Uri.tryParse(track.thumbnailUrl!)
          : null;

      final source = AudioSource.file(
        file.path,
        tag: MediaItem(
          id: track.trackId,
          title: track.title,
          artist: track.artist.isNotEmpty ? track.artist : 'Audifly',
          duration: track.durationSeconds > 0
              ? Duration(seconds: track.durationSeconds)
              : null,
          artUri: artUri,
        ),
      );
      await player.setAudioSource(source);
      await _applySpeedModeToPlayer();
      await player.play();
      _prefetchNext();
    } catch (e) {
      statusBanner = 'Oynatma hatası: $e';
    } finally {
      isLoadingTrack = false;
      notifyListeners();
    }
  }

  /// Sıradaki şarkıyı arka planda sessizce telefon önbelleğine indirir (0 ms geçiş).
  void _prefetchNext() {
    AudiflyTrack? nextTrack;
    if (upNextQueue.isNotEmpty) {
      nextTrack = upNextQueue.first;
    } else if (_queue.isNotEmpty && _currentIndex + 1 < _queue.length) {
      nextTrack = _queue[_currentIndex + 1];
    }
    if (nextTrack == null) return;
    if (cachedTrackIds.contains(nextTrack.trackId) ||
        _prefetching.contains(nextTrack.trackId)) {
      return;
    }
    final target = nextTrack;
    _prefetching.add(target.trackId);
    telegram.resolveLocalAudioFile(botToken, target).then((file) {
      _prefetching.remove(target.trackId);
      if (file != null) {
        cachedTrackIds.add(target.trackId);
        notifyListeners();
      }
    }).catchError((_) {
      _prefetching.remove(target.trackId);
    });
  }

  Future<void> togglePlayPause() async {
    if (player.playing) {
      await player.pause();
    } else if (currentTrack != null) {
      await player.play();
    }
    notifyListeners();
  }

  Future<void> playNext() async {
    if (upNextQueue.isNotEmpty) {
      final next = upNextQueue.removeAt(0);
      _currentTrackOverride = next;
      await _playTrack(next);
      return;
    }
    if (_queue.isEmpty) return;
    _currentTrackOverride = null;
    if (shuffle && _queue.length > 1) {
      int next = _currentIndex;
      while (next == _currentIndex) {
        next = _rng.nextInt(_queue.length);
      }
      _currentIndex = next;
    } else if (_currentIndex + 1 < _queue.length) {
      _currentIndex++;
    } else if (repeatMode == AudiflyRepeatMode.all) {
      _currentIndex = 0;
    } else {
      return;
    }
    await _playTrack(_queue[_currentIndex]);
  }

  Future<void> playPrevious() async {
    if (_queue.isEmpty && _currentTrackOverride == null) return;
    if (player.position.inSeconds > 3) {
      await player.seek(Duration.zero);
      return;
    }
    _currentTrackOverride = null;
    if (_currentIndex > 0) {
      _currentIndex--;
    } else if (repeatMode == AudiflyRepeatMode.all && _queue.isNotEmpty) {
      _currentIndex = _queue.length - 1;
    }
    if (_currentIndex >= 0 && _currentIndex < _queue.length) {
      await _playTrack(_queue[_currentIndex]);
    }
  }

  void toggleShuffle() {
    shuffle = !shuffle;
    notifyListeners();
  }

  void cycleRepeat() {
    repeatMode = switch (repeatMode) {
      AudiflyRepeatMode.off => AudiflyRepeatMode.all,
      AudiflyRepeatMode.all => AudiflyRepeatMode.one,
      AudiflyRepeatMode.one => AudiflyRepeatMode.off,
    };
    notifyListeners();
  }

  // --- Ses Hızı / Modları (Normal / Slowed / Speed Up / Nightcore) ---
  Future<void> setSpeedMode(AudiflySpeedMode mode) async {
    speedMode = mode;
    await _applySpeedModeToPlayer();
    statusBanner = '${mode.label} (${mode.speed.toStringAsFixed(2)}x)';
    notifyListeners();
  }

  Future<void> _applySpeedModeToPlayer() async {
    try {
      await player.setSpeed(speedMode.speed);
      await player.setPitch(speedMode.pitch);
    } catch (_) {}
  }

  // --- Uyku Zamanlayıcısı ---
  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepAfterCurrentTrack = false;
    if (duration == null) {
      _sleepUntil = null;
      statusBanner = '🌙 Uyku zamanlayıcısı iptal edildi.';
      notifyListeners();
      return;
    }
    _sleepUntil = DateTime.now().add(duration);
    statusBanner = '🌙 Uyku zamanlayıcısı: ${duration.inMinutes} dk';
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (_sleepUntil == null) return;
      if (DateTime.now().isAfter(_sleepUntil!)) {
        _sleepTimer?.cancel();
        _sleepTimer = null;
        _sleepUntil = null;
        await player.pause();
        statusBanner = '🌙 Uyku zamanlayıcısı doldu, müzik duraklatıldı.';
        notifyListeners();
      } else {
        notifyListeners();
      }
    });
    notifyListeners();
  }

  void setSleepAfterTrack() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepUntil = null;
    sleepAfterCurrentTrack = true;
    statusBanner = '🌙 Bu şarkı bitince duraklatılacak.';
    notifyListeners();
  }

  Future<void> _handleTrackCompleted() async {
    if (sleepAfterCurrentTrack) {
      sleepAfterCurrentTrack = false;
      await player.pause();
      statusBanner = '🌙 Şarkı bitti, müzik duraklatıldı.';
      notifyListeners();
      return;
    }
    if (repeatMode == AudiflyRepeatMode.one) {
      await player.seek(Duration.zero);
      await player.play();
      return;
    }
    await playNext();
  }

  // --- Tek Şarkı & Tüm Liste Çevrimdışı İndirme ---
  Future<bool> downloadSingleOffline(AudiflyTrack track) async {
    if (cachedTrackIds.contains(track.trackId)) return true;
    statusBanner = '⬇️ İndiriliyor: ${track.title}';
    notifyListeners();
    final file = await telegram.resolveLocalAudioFile(botToken, track);
    if (file != null) {
      cachedTrackIds.add(track.trackId);
      statusBanner = '✅ Çevrimdışı hazır: ${track.title}';
      notifyListeners();
      return true;
    }
    statusBanner = '🔴 İndirilemedi: ${track.title}';
    notifyListeners();
    return false;
  }

  Future<void> downloadPlaylistOffline(List<AudiflyTrack> tracks) async {
    if (isBatchDownloading) return;
    final missing =
        tracks.where((t) => !cachedTrackIds.contains(t.trackId)).toList();
    if (missing.isEmpty) {
      statusBanner = '✅ Bu listedeki tüm şarkılar zaten telefonda çevrimdışı hazır!';
      notifyListeners();
      return;
    }
    isBatchDownloading = true;
    _batchCancelRequested = false;
    batchDone = 0;
    batchTotal = missing.length;
    notifyListeners();

    int okCount = 0;
    for (final track in missing) {
      if (_batchCancelRequested) break;
      final file = await telegram.resolveLocalAudioFile(botToken, track);
      batchDone++;
      if (file != null) {
        cachedTrackIds.add(track.trackId);
        okCount++;
      }
      notifyListeners();
    }
    isBatchDownloading = false;
    statusBanner = _batchCancelRequested
        ? '⏹ İndirme iptal edildi ($okCount/$batchTotal indirildi).'
        : '✅ Çevrimdışı indirme tamamlandı ($okCount/$batchTotal şarkı hazır)!';
    notifyListeners();
  }

  void cancelBatchDownload() {
    _batchCancelRequested = true;
  }

  Future<({int count, int bytes})> clearOfflineCache() async {
    final res = await telegram.clearCache();
    cachedTrackIds.clear();
    notifyListeners();
    return res;
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _stateSub?.cancel();
    player.dispose();
    telegram.dispose();
    lyrics.dispose();
    super.dispose();
  }
}
