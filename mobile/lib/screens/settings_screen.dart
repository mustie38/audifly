import 'package:flutter/material.dart';

import '../models/track.dart';
import '../services/audio_controller.dart';

class SettingsScreen extends StatefulWidget {
  final AudioController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _chatCtrl;
  bool _obscureToken = true;
  bool _busy = false;
  String _status = '';
  String _cacheText = 'Hesaplanıyor…';

  @override
  void initState() {
    super.initState();
    _tokenCtrl = TextEditingController(text: widget.controller.botToken);
    _chatCtrl = TextEditingController(text: widget.controller.chatId);
    _refreshCacheStats();
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _chatCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshCacheStats() async {
    final stats = await widget.controller.telegram.cacheStats();
    if (!mounted) return;
    setState(() {
      _cacheText =
          'Telefonda önbellekli: ${stats.count} şarkı (${formatBytes(stats.bytes)})';
    });
  }

  Future<void> _testConnection() async {
    setState(() {
      _busy = true;
      _status = '⏳ Bağlantı test ediliyor…';
    });
    final res = await widget.controller.telegram
        .testConnection(_tokenCtrl.text, _chatCtrl.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = '${res.ok ? "🟢" : "🔴"} ${res.message}';
    });
  }

  Future<void> _saveAndSync() async {
    setState(() {
      _busy = true;
      _status = '⏳ Kaydedilip Telegram\'dan senkronize ediliyor…';
    });
    await widget.controller
        .saveCredentials(_tokenCtrl.text, _chatCtrl.text);
    final res = await widget.controller.syncFromTelegram();
    await _refreshCacheStats();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = '${res.ok ? "🟢" : "🔴"} ${res.message}';
    });
  }

  Future<void> _clearCache() async {
    final res = await widget.controller.clearOfflineCache();
    await _refreshCacheStats();
    if (!mounted) return;
    setState(() {
      _status =
          '🧹 ${res.count} dosya (${formatBytes(res.bytes)}) telefondan temizlendi.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Telegram Bulut Ayarları')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF161622),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '✈️ Telegram Bağlantısı',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                const Text(
                  'PC\'deki Audifly ile aynı Bot Token ve Grup/Kanal Chat ID bilgilerini gir. '
                  'Tüm çalma listelerin ve Telegram\'a yüklenen şarkılar telefonuna gelir.',
                  style: TextStyle(color: Colors.white60, fontSize: 12.5),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _tokenCtrl,
                  obscureText: _obscureToken,
                  decoration: InputDecoration(
                    labelText: 'Bot Token',
                    hintText: '123456789:AAH...',
                    filled: true,
                    fillColor: const Color(0xFF0D0D18),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureToken
                          ? Icons.visibility
                          : Icons.visibility_off),
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _chatCtrl,
                  decoration: InputDecoration(
                    labelText: 'Grup / Kanal Chat ID',
                    hintText: '-1001234567890',
                    filled: true,
                    fillColor: const Color(0xFF0D0D18),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _testConnection,
                        icon: const Icon(Icons.wifi_tethering, size: 18),
                        label: const Text('Test Et'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _saveAndSync,
                        icon: const Icon(Icons.sync, size: 18),
                        label: const Text('Kaydet & Çek'),
                      ),
                    ),
                  ],
                ),
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(_status,
                      style: const TextStyle(
                          color: Colors.white70, fontSize: 12.5)),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF161622),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '💾 Çevrimdışı Telefon Önbelleği',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(_cacheText,
                    style: const TextStyle(color: Colors.white60, fontSize: 13)),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _clearCache,
                    icon: const Icon(Icons.cleaning_services_outlined, size: 18),
                    label: const Text('Telefon Önbelleğini Temizle'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
