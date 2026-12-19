import 'package:flutter/material.dart';

import '../models/app_theme.dart';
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
  late final TextEditingController _fbEmailCtrl;
  late final TextEditingController _fbPassCtrl;
  bool _obscureToken = true;
  bool _obscureFbPass = true;
  bool _busy = false;
  bool _fbBusy = false;
  String _status = '';
  String _fbStatus = '';
  String _cacheText = 'Hesaplanıyor…';

  @override
  void initState() {
    super.initState();
    _tokenCtrl = TextEditingController(text: widget.controller.botToken);
    _chatCtrl = TextEditingController(text: widget.controller.chatId);
    _fbEmailCtrl = TextEditingController(text: widget.controller.firebaseEmail);
    _fbPassCtrl = TextEditingController();
    _refreshCacheStats();
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _chatCtrl.dispose();
    _fbEmailCtrl.dispose();
    _fbPassCtrl.dispose();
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

  Future<void> _fbGoogleAuth() async {
    setState(() {
      _fbBusy = true;
      _fbStatus = '🌐 Tarayıcı açılıyor — Google hesabını seç…';
    });
    final res = await widget.controller.firebaseSignInWithGoogle();
    if (!mounted) return;
    if (res.ok) {
      _fbEmailCtrl.text = res.email;
      _fbPassCtrl.clear();
      if (widget.controller.firebaseUsername.isEmpty) {
        await _promptUsernameSetup(res.email);
      }
    }
    setState(() {
      _fbBusy = false;
      _fbStatus = '${res.ok ? "🟢" : "🔴"} ${res.message}';
    });
  }

  Future<void> _promptUsernameSetup(String email) async {
    final prefix = email.split('@').first.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '');
    final suggested = prefix.length >= 3 ? prefix.substring(0, prefix.length > 24 ? 24 : prefix.length) : 'audifly_user';
    final ctrl = TextEditingController(text: suggested);
    String err = '';
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF161622),
          title: const Text('✨ Kullanıcı Adını Oluştur'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Audifly profilin için bir kullanıcı adı seç (3-32 karakter, harf/rakam/./_/-).',
                style: TextStyle(color: Colors.white60, fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Kullanıcı Adı',
                  errorText: err.isEmpty ? null : err,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            FilledButton(
              onPressed: () async {
                final ok = await widget.controller.setFirebaseUsername(ctrl.text);
                if (ok) {
                  if (ctx.mounted) Navigator.pop(ctx);
                } else {
                  setDlgState(() {
                    err = 'Geçersiz kullanıcı adı (en az 3 karakter, harf/rakam/./_/-).';
                  });
                }
              },
              child: const Text('Kaydet'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
  }

  Future<void> _fbAuth({required bool signUp}) async {
    setState(() {
      _fbBusy = true;
      _fbStatus = '⏳ Firebase\'e bağlanılıyor…';
    });
    final res = signUp
        ? await widget.controller.firebaseSignUp(_fbEmailCtrl.text, _fbPassCtrl.text)
        : await widget.controller.firebaseSignIn(_fbEmailCtrl.text, _fbPassCtrl.text);
    if (!mounted) return;
    if (res.ok) _fbPassCtrl.clear();
    setState(() {
      _fbBusy = false;
      _fbStatus = '${res.ok ? "🟢" : "🔴"} ${res.message}';
    });
  }

  Future<void> _fbSyncNow() async {
    setState(() {
      _fbBusy = true;
      _fbStatus = '⏳ Firebase ile senkronize ediliyor…';
    });
    final ok = await widget.controller.syncWithFirebase(silent: false);
    if (!mounted) return;
    setState(() {
      _fbBusy = false;
      _fbStatus = ok
          ? '🟢 PC ile çalma listeleri ve beğeniler eşitlendi!'
          : '🔴 Senkronizasyon başarısız.';
    });
  }

  Future<void> _fbSignOut() async {
    await widget.controller.firebaseSignOut();
    if (!mounted) return;
    setState(() {
      _fbStatus = '⚪ Oturum kapatıldı.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
        appBar: AppBar(title: const Text('Bulut & Uygulama Ayarları')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: widget.controller.theme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '🔥 Firebase Hesap Senkronu (PC ↔ Mobil)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.controller.isFirebaseSignedIn
                      ? '🟢 Bağlı: ${widget.controller.firebaseUsername.isNotEmpty ? "@${widget.controller.firebaseUsername} • " : ""}${widget.controller.firebaseEmail} — Listeler, beğeniler ve PC\'de çalan şarkı otomatik eşitlenir.'
                      : 'Google hesabınla veya e-posta/şifreyle giriş yap; çalma listelerin, beğenilerin ve çalan durumun anında eşitlensin.',
                  style: const TextStyle(color: Colors.white60, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                if (!widget.controller.isFirebaseSignedIn) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _fbBusy ? null : _fbGoogleAuth,
                      icon: const Icon(Icons.g_mobiledata, size: 26),
                      label: const Text('Google ile Giriş Yap'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Row(
                    children: [
                      Expanded(child: Divider(color: Colors.white12)),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 10),
                        child: Text('veya e-posta ile',
                            style: TextStyle(color: Colors.white38, fontSize: 11.5)),
                      ),
                      Expanded(child: Divider(color: Colors.white12)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _fbEmailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'E-posta',
                      hintText: 'ornek@gmail.com',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _fbPassCtrl,
                    obscureText: _obscureFbPass,
                    decoration: InputDecoration(
                      labelText: 'Şifre',
                      hintText: 'En az 6 karakter',
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(_obscureFbPass
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined),
                        onPressed: () =>
                            setState(() => _obscureFbPass = !_obscureFbPass),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _fbBusy ? null : () => _fbAuth(signUp: false),
                          icon: const Icon(Icons.login, size: 18),
                          label: const Text('Giriş Yap'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _fbBusy ? null : () => _fbAuth(signUp: true),
                          icon: const Icon(Icons.person_add_outlined, size: 18),
                          label: const Text('Kayıt Ol'),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _fbBusy ? null : _fbSyncNow,
                          icon: const Icon(Icons.sync, size: 18),
                          label: const Text('Şimdi Eşitle'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: _fbBusy ? null : _fbSignOut,
                        icon: const Icon(Icons.logout, size: 18),
                        label: const Text('Çıkış'),
                      ),
                    ],
                  ),
                ],
                if (_fbStatus.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(_fbStatus, style: const TextStyle(fontSize: 12.5)),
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
              color: widget.controller.theme.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '🎨 Tema & Vurgu Rengi',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in AudiflyTheme.all)
                      ChoiceChip(
                        label: Text(t.label),
                        selected: widget.controller.theme.key == t.key,
                        selectedColor: t.accent,
                        backgroundColor: t.bg,
                        onSelected: (_) async {
                          await widget.controller.setTheme(t.key);
                          if (mounted) setState(() {});
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: widget.controller.theme.surface,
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Çaldıklarımı otomatik cihaza indir'),
                  subtitle: const Text(
                    'Kapalıyken şarkılar telefona indirilmeden doğrudan Telegram\'dan akıtılır (0 MB yer kaplar).',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  value: widget.controller.autoCacheOnPlay,
                  activeThumbColor: widget.controller.theme.accent,
                  onChanged: (v) async {
                    await widget.controller.setAutoCacheOnPlay(v);
                    if (mounted) setState(() {});
                  },
                ),
                const SizedBox(height: 4),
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
