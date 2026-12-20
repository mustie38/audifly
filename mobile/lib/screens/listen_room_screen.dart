import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/audio_controller.dart';
import '../services/firebase_sync_service.dart';

/// Firebase Firestore üzerinden 6 haneli oda koduyla PC ↔ Mobil ortak Birlikte Dinle odası.
class ListenRoomScreen extends StatefulWidget {
  final AudioController controller;

  const ListenRoomScreen({super.key, required this.controller});

  @override
  State<ListenRoomScreen> createState() => _ListenRoomScreenState();
}

class _ListenRoomScreenState extends State<ListenRoomScreen> {
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _msgCtrl = TextEditingController();
  ListenRoomState? _room;
  Timer? _pollTimer;
  bool _busy = false;
  String _status = '';
  String _lastSyncedTrackKey = '';

  @override
  void dispose() {
    _pollTimer?.cancel();
    _codeCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  String _myName() {
    final c = widget.controller;
    if (c.profileDisplayName.isNotEmpty) return c.profileDisplayName;
    if (c.firebaseUsername.isNotEmpty) return '@${c.firebaseUsername}';
    return 'Dinleyici';
  }

  String _generateCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rng = Random();
    return List.generate(6, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  bool get _isHost =>
      _room != null && _room!.hostUid == widget.controller.firebase.uid;

  Future<void> _createRoom() async {
    final ctrl = widget.controller;
    if (!ctrl.isFirebaseSignedIn) {
      setState(() => _status = 'Önce Ayarlar\'dan Google/Firebase girişi yap.');
      return;
    }
    setState(() {
      _busy = true;
      _status = '⏳ Oda oluşturuluyor…';
    });
    final code = _generateCode();
    final cur = ctrl.currentTrack;
    final room = ListenRoomState(
      code: code,
      hostUid: ctrl.firebase.uid,
      hostName: _myName(),
      trackKey: cur?.trackId ?? '',
      title: cur?.title ?? '',
      artist: cur?.artist ?? '',
      playing: ctrl.isPlaying,
      positionMs: ctrl.player.position.inMilliseconds,
      members: [_myName()],
      messages: ['🎵 ${_myName()} odayı kurdu!'],
    );
    final ok = await ctrl.firebase.putRoom(room);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _room = room;
        _status = '🟢 Oda hazır: $code';
        _startPolling();
      } else {
        _status = '🔴 Oda oluşturulamadı.';
      }
    });
  }

  Future<void> _joinRoom() async {
    final ctrl = widget.controller;
    final code = _codeCtrl.text.trim().toUpperCase();
    if (code.length != 6) {
      setState(() => _status = '6 haneli oda kodunu gir (ör. AF82K1).');
      return;
    }
    if (!ctrl.isFirebaseSignedIn) {
      setState(() => _status = 'Önce Ayarlar\'dan Google/Firebase girişi yap.');
      return;
    }
    setState(() {
      _busy = true;
      _status = '⏳ Odaya katılınıyor…';
    });
    final existing = await ctrl.firebase.getRoom(code);
    if (!mounted) return;
    if (existing == null) {
      setState(() {
        _busy = false;
        _status = '🔴 "$code" kodlu oda bulunamadı.';
      });
      return;
    }
    final me = _myName();
    final updatedMembers = [...existing.members];
    if (!updatedMembers.contains(me)) updatedMembers.add(me);
    final updatedMsgs = [...existing.messages, '👋 $me odaya katıldı!'];
    final joined = ListenRoomState(
      code: existing.code,
      hostUid: existing.hostUid,
      hostName: existing.hostName,
      trackKey: existing.trackKey,
      title: existing.title,
      artist: existing.artist,
      playing: existing.playing,
      positionMs: existing.positionMs,
      members: updatedMembers,
      messages: updatedMsgs,
    );
    await ctrl.firebase.putRoom(joined);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _room = joined;
      _status = '🟢 Odaya katıldın: $code';
    });
    _startPolling();
    _syncGuestPlayback(joined);
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
      final r = _room;
      if (r == null || !mounted) return;
      final ctrl = widget.controller;
      if (_isHost) {
        final cur = ctrl.currentTrack;
        final latest = await ctrl.firebase.getRoom(r.code);
        if (!mounted || _room == null || _room!.code != r.code) return;
        final updated = ListenRoomState(
          code: r.code,
          hostUid: r.hostUid,
          hostName: r.hostName,
          trackKey: cur?.trackId ?? '',
          title: cur?.title ?? '',
          artist: cur?.artist ?? '',
          playing: ctrl.isPlaying,
          positionMs: ctrl.player.position.inMilliseconds,
          members: latest?.members ?? r.members,
          messages: latest?.messages ?? r.messages,
        );
        await ctrl.firebase.putRoom(updated);
        if (mounted && _room != null && _room!.code == r.code) {
          setState(() => _room = updated);
        }
      } else {
        final latest = await ctrl.firebase.getRoom(r.code);
        if (latest != null && mounted && _room != null && _room!.code == r.code) {
          setState(() => _room = latest);
          await _syncGuestPlayback(latest);
        }
      }
    });
  }

  Future<void> _syncGuestPlayback(ListenRoomState room) async {
    final ctrl = widget.controller;
    if (room.trackKey.isEmpty) return;
    if (room.trackKey != _lastSyncedTrackKey) {
      final all = ctrl.allArchiveTracks;
      final idx = all.indexWhere((t) => t.trackId == room.trackKey);
      if (idx >= 0) {
        _lastSyncedTrackKey = room.trackKey;
        await ctrl.playFromPlaylist(all, idx);
        if (room.positionMs > 3000) {
          try {
            await ctrl.player.seek(Duration(milliseconds: room.positionMs));
          } catch (_) {}
        }
      }
    }
    if (!room.playing && ctrl.isPlaying) {
      await ctrl.player.pause();
    } else if (room.playing && !ctrl.isPlaying && ctrl.currentTrack?.trackId == room.trackKey) {
      unawaited(ctrl.player.play());
    }
  }

  Future<void> _sendMessage() async {
    final r = _room;
    final text = _msgCtrl.text.trim();
    if (r == null || text.isEmpty) return;
    _msgCtrl.clear();
    final updated = ListenRoomState(
      code: r.code,
      hostUid: r.hostUid,
      hostName: r.hostName,
      trackKey: r.trackKey,
      title: r.title,
      artist: r.artist,
      playing: r.playing,
      positionMs: r.positionMs,
      members: r.members,
      messages: [...r.messages, '${_myName()}: $text'],
    );
    await widget.controller.firebase.putRoom(updated);
    if (mounted) setState(() => _room = updated);
  }

  void _leaveRoom() {
    _pollTimer?.cancel();
    setState(() {
      _room = null;
      _lastSyncedTrackKey = '';
      _status = 'Odadan ayrıldın.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.controller.theme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('👥 Birlikte Dinle'),
        actions: [
          if (_room != null)
            TextButton.icon(
              onPressed: _leaveRoom,
              icon: const Icon(Icons.exit_to_app, color: Colors.redAccent),
              label: const Text('Ayrıl',
                  style: TextStyle(color: Colors.redAccent)),
            ),
        ],
      ),
      body: _room == null
          ? ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '🎵 Ortak Dinleme Odası',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '6 haneli oda koduyla arkadaşlarınla aynı şarkıyı eşzamanlı dinle ve canlı sohbet et.',
                        style: TextStyle(color: Colors.white60, fontSize: 13),
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _createRoom,
                          icon: const Icon(Icons.add_circle_outline),
                          label: const Text('Yeni Oda Oluştur'),
                        ),
                      ),
                      const SizedBox(height: 18),
                      const Divider(color: Colors.white12),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _codeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: '6 Haneli Oda Kodu',
                          hintText: 'ör. AF82K1',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : _joinRoom,
                          icon: const Icon(Icons.login),
                          label: const Text('Odaya Katıl'),
                        ),
                      ),
                      if (_status.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(_status, style: const TextStyle(fontSize: 12.5)),
                      ],
                    ],
                  ),
                ),
              ],
            )
          : Column(
              children: [
                Container(
                  margin: const EdgeInsets.all(14),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: t.accent.withValues(alpha: 0.4)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Oda Kodu: ${_room!.code}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: t.accentLight,
                              letterSpacing: 1.5,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: 'Kodu Kopyala',
                            icon: const Icon(Icons.copy, size: 19),
                            onPressed: () {
                              Clipboard.setData(
                                  ClipboardData(text: _room!.code));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                      '📋 Oda kodu kopyalandı: ${_room!.code}'),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      Text(
                        '${_isHost ? "👑 Ev Sahibisin" : "🎧 Misafir"} • ${_room!.members.length} kişi: ${_room!.members.join(", ")}',
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _room!.title.isNotEmpty
                            ? '🎵 Çalan: ${_room!.title}${_room!.artist.isNotEmpty ? " — ${_room!.artist}" : ""}'
                            : 'Henüz şarkı başlatılmadı',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    itemCount: _room!.messages.length,
                    itemBuilder: (_, i) => Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(_room!.messages[i],
                          style: const TextStyle(fontSize: 13)),
                    ),
                  ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _msgCtrl,
                            onSubmitted: (_) => _sendMessage(),
                            decoration: InputDecoration(
                              hintText: 'Odaya mesaj yaz…',
                              isDense: true,
                              filled: true,
                              fillColor: t.surface,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _sendMessage,
                          icon: const Icon(Icons.send, size: 18),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
