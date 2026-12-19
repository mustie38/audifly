import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/track.dart';
import 'telegram_service.dart';

enum AudiflyRepeatMode { off, all, one }

class AudioController extends ChangeNotifier {
  static const _kToken = 'tg_bot_token';
  static const _kChatId = 'tg_chat_id';
  static const _kPlaylists = 'cached_playlists_v1';

  final TelegramService telegram;
  final AudioPlayer player = AudioPlayer();

  String botToken = '';
  String chatId = '';
  List<AudiflyPlaylist> playlists = const [];
  int activePlaylistIndex = 0;

  List<AudiflyTrack> _queue = const [];
  int _currentIndex = -1;
  bool isLoadingTrack = false;
  bool isSyncing = false;
  bool shuffle = false;
  AudiflyRepeatMode repeatMode = AudiflyRepeatMode.off;
  String? statusBanner;

  final Set<String> cachedTrackIds = {};
  final Random _rng = Random();
  StreamSubscription<PlayerState>? _stateSub;

  AudioController({TelegramService? telegramService})
      : telegram = telegramService ?? TelegramService() {
    _stateSub = player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        _handleTrackCompleted();
      }
      notifyListeners();
    });
  }

  bool get isConfigured =>
      botToken.trim().isNotEmpty && chatId.trim().isNotEmpty;

  AudiflyPlaylist? get activePlaylist =>
      playlists.isNotEmpty && activePlaylistIndex < playlists.length
          ? playlists[activePlaylistIndex]
          : null;

  AudiflyTrack? get currentTrack =>
      _currentIndex >= 0 && _currentIndex < _queue.length
          ? _queue[_currentIndex]
          : null;

  bool get isPlaying => player.playing;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    botToken = prefs.getString(_kToken) ?? '';
    chatId = prefs.getString(_kChatId) ?? '';
    final rawPl = prefs.getString(_kPlaylists);
    if (rawPl != null && rawPl.isNotEmpty) {
      try {
        playlists = AudiflyPlaylist.decodeList(rawPl);
      } catch (_) {}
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
    if (index < 0 || index >= playlists.length) return;
    activePlaylistIndex = index;
    notifyListeners();
  }

  Future<SyncResult> syncFromTelegram() async {
    isSyncing = true;
    statusBanner = 'Telegram\'dan senkronize ediliyor…';
    notifyListeners();
    try {
      final res = await telegram.syncFromTelegram(botToken, chatId);
      if (res.ok) {
        playlists = res.playlists;
        if (activePlaylistIndex >= playlists.length) activePlaylistIndex = 0;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kPlaylists, AudiflyPlaylist.encodeList(playlists));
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
    for (final pl in playlists) {
      for (final t in pl.tracks) {
        if (await telegram.findCachedFile(t.trackId) != null) {
          cachedTrackIds.add(t.trackId);
        }
      }
    }
  }

  Future<void> playFromPlaylist(List<AudiflyTrack> tracks, int index) async {
    if (index < 0 || index >= tracks.length) return;
    _queue = List<AudiflyTrack>.from(tracks);
    _currentIndex = index;
    await _playCurrent();
  }

  Future<void> _playCurrent() async {
    final track = currentTrack;
    if (track == null) return;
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
      await player.play();
    } catch (e) {
      statusBanner = 'Oynatma hatası: $e';
    } finally {
      isLoadingTrack = false;
      notifyListeners();
    }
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
    if (_queue.isEmpty) return;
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
    await _playCurrent();
  }

  Future<void> playPrevious() async {
    if (_queue.isEmpty) return;
    if (player.position.inSeconds > 3) {
      await player.seek(Duration.zero);
      return;
    }
    if (_currentIndex > 0) {
      _currentIndex--;
    } else if (repeatMode == AudiflyRepeatMode.all) {
      _currentIndex = _queue.length - 1;
    }
    await _playCurrent();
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

  Future<void> _handleTrackCompleted() async {
    if (repeatMode == AudiflyRepeatMode.one) {
      await player.seek(Duration.zero);
      await player.play();
      return;
    }
    await playNext();
  }

  Future<({int count, int bytes})> clearOfflineCache() async {
    final res = await telegram.clearCache();
    cachedTrackIds.clear();
    notifyListeners();
    return res;
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    player.dispose();
    telegram.dispose();
    super.dispose();
  }
}
