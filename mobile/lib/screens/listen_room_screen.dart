import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/audio_controller.dart';

/// Firebase Firestore üzerinden 6 haneli oda koduyla PC ↔ Mobil ortak Birlikte Dinle odası.
/// Oda durumu AudioController'da tutulduğu için geri tuşuna basıp ana ekrandan şarkı
/// değiştirsen bile odadan çıkmazsın — yalnızca "Ayrıl" butonuyla çıkış yapılır.
class ListenRoomScreen extends StatefulWidget {
  final AudioController controller;

  const ListenRoomScreen({super.key, required this.controller});

  @override
  State<ListenRoomScreen> createState() => _ListenRoomScreenState();
}

class _ListenRoomScreenState extends State<ListenRoomScreen> {
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _msgCtrl = TextEditingController();

  @override
  void dispose() {
    _codeCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendMessage() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty) return;
    _msgCtrl.clear();
    await widget.controller.sendRoomMessage(text);
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    return AnimatedBuilder(
      animation: ctrl,
      builder: (context, _) {
        final t = ctrl.theme;
        final room = ctrl.activeRoom;
        final isHost = ctrl.isRoomHost;
        final busy = ctrl.isRoomBusy;
        final status = ctrl.roomStatus;

        return Scaffold(
          appBar: AppBar(
            title: const Text('👥 Birlikte Dinle'),
            actions: [
              if (room != null)
                TextButton.icon(
                  onPressed: ctrl.leaveListenRoom,
                  icon: const Icon(Icons.exit_to_app, color: Colors.redAccent),
                  label: const Text(
                    'Ayrıl',
                    style: TextStyle(color: Colors.redAccent),
                  ),
                ),
            ],
          ),
          body: room == null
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
                            style:
                                TextStyle(color: Colors.white60, fontSize: 13),
                          ),
                          const SizedBox(height: 16),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: busy ? null : ctrl.createListenRoom,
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
                              onPressed: busy
                                  ? null
                                  : () => ctrl.joinListenRoom(_codeCtrl.text),
                              icon: const Icon(Icons.login),
                              label: const Text('Odaya Katıl'),
                            ),
                          ),
                          if (status.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(status,
                                style: const TextStyle(fontSize: 12.5)),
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
                        border: Border.all(
                            color: t.accent.withValues(alpha: 0.4)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'Oda Kodu: ${room.code}',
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
                                      ClipboardData(text: room.code));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          '📋 Oda kodu kopyalandı: ${room.code}'),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                          Text(
                            '${isHost ? "👑 Ev Sahibisin" : "🎧 Misafir"} • ${room.members.length} kişi: ${room.members.join(", ")}',
                            style: const TextStyle(
                                color: Colors.white60, fontSize: 12),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            room.title.isNotEmpty
                                ? '🎵 Çalan: ${room.title}${room.artist.isNotEmpty ? " — ${room.artist}" : ""}'
                                : 'Henüz şarkı başlatılmadı',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          if (status.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              status,
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 12),
                            ),
                          ],
                          const SizedBox(height: 6),
                          Text(
                            isHost
                                ? '💡 Geri dönüp kütüphaneden dilediğin şarkıyı seçebilirsin — oda arka planda aktif kalır.'
                                : '💡 Geri dönüp oynatıcıyı veya sözleri açabilirsin — oda arka planda senkron kalır.',
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        itemCount: room.messages.length,
                        itemBuilder: (_, i) => Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(room.messages[i],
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
      },
    );
  }
}
