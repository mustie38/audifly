import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/audio_controller.dart';
import 'listen_room_screen.dart';
import 'settings_screen.dart';
import 'wrapped_screen.dart';

const List<String> kAvatarEmojis = [
  '🎧', '🚀', '🔥', '🪐', '🎵', '🐺', '👑', '⚡',
];

const List<String> kAvatarColors = [
  '#FF7A3D', '#7C3AED', '#1DB954', '#38BDF8', '#F43F5E', '#F59E0B',
];

Color parseHexColor(String hex, {Color fallback = const Color(0xFFFF7A3D)}) {
  final clean = hex.replaceAll('#', '').trim();
  if (clean.length == 6) {
    final v = int.tryParse('FF$clean', radix: 16);
    if (v != null) return Color(v);
  }
  return fallback;
}

Uint8List? decodeAvatarPhotoBytes(String dataUri) {
  final raw = dataUri.trim();
  if (raw.isEmpty) return null;
  final payload = raw.contains(',') ? raw.split(',').last : raw;
  try {
    return base64Decode(payload);
  } catch (_) {
    return null;
  }
}

class ProfileScreen extends StatefulWidget {
  final AudioController controller;

  const ProfileScreen({super.key, required this.controller});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    widget.controller.refreshProfileFromCloud();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _openEditSheet() {
    final ctrl = widget.controller;
    final usernameCtrl = TextEditingController(text: ctrl.firebaseUsername);
    final nameCtrl = TextEditingController(
      text: ctrl.profileDisplayName.isNotEmpty
          ? ctrl.profileDisplayName
          : ctrl.firebaseUsername,
    );
    final bioCtrl = TextEditingController(text: ctrl.profileBio);
    var emoji = ctrl.profileAvatarEmoji;
    var colorHex = ctrl.profileAvatarColor;
    var photoB64 = ctrl.profileAvatarPhoto;
    var usernameErr = '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF141422),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '✏️ Profili Düzenle',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 14),
                if (ctrl.isFirebaseSignedIn && ctrl.firebaseUsername.isEmpty) ...[
                  TextField(
                    controller: usernameCtrl,
                    maxLength: 32,
                    decoration: InputDecoration(
                      labelText: 'Kullanıcı Adı (@)',
                      hintText: 'ör. mustiefly',
                      errorText: usernameErr.isEmpty ? null : usernameErr,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: nameCtrl,
                  maxLength: 60,
                  decoration: const InputDecoration(
                    labelText: 'Görünen Ad',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: bioCtrl,
                  maxLength: 200,
                  decoration: const InputDecoration(
                    labelText: 'Hakkında (Bio)',
                    hintText: 'ör. Gece sürüşü & Lo-Fi 🌙',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await ctrl.pickAvatarPhotoFromGallery();
                          if (picked != null && picked.isNotEmpty) {
                            setSheetState(() => photoB64 = picked);
                          }
                        },
                        icon: const Icon(Icons.photo_library_outlined, size: 18),
                        label: const Text('Galeriden Fotoğraf'),
                      ),
                    ),
                    if (photoB64.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Fotoğrafı Kaldır',
                        icon: const Icon(Icons.delete_outline,
                            color: Colors.redAccent),
                        onPressed: () => setSheetState(() => photoB64 = ''),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 10),
                const Text('Avatar', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final em in kAvatarEmojis)
                      GestureDetector(
                        onTap: () => setSheetState(() => emoji = em),
                        child: Container(
                          width: 42,
                          height: 42,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: em == emoji
                                ? Colors.white24
                                : Colors.white10,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: em == emoji
                                  ? Colors.white
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: Text(em, style: const TextStyle(fontSize: 22)),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('Renk', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  children: [
                    for (final hex in kAvatarColors)
                      GestureDetector(
                        onTap: () => setSheetState(() => colorHex = hex),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: parseHexColor(hex),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: hex == colorHex
                                  ? Colors.white
                                  : Colors.white24,
                              width: hex == colorHex ? 3 : 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      if (ctrl.isFirebaseSignedIn &&
                          ctrl.firebaseUsername.isEmpty &&
                          usernameCtrl.text.trim().isNotEmpty) {
                        final ok = await ctrl.setFirebaseUsername(usernameCtrl.text);
                        if (!ok) {
                          setSheetState(() {
                            usernameErr = '3-32 karakter (harf, rakam, ., _, -)';
                          });
                          return;
                        }
                      }
                      await ctrl.updateProfile(
                        displayName: nameCtrl.text,
                        bio: bioCtrl.text,
                        avatarEmoji: emoji,
                        avatarColor: colorHex,
                        avatarPhoto: photoB64,
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.save_outlined),
                    label: const Text('Kaydet ve Buluta Eşitle'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ).whenComplete(() {
      usernameCtrl.dispose();
      nameCtrl.dispose();
      bioCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final displayName = ctrl.profileDisplayName.isNotEmpty
        ? ctrl.profileDisplayName
        : (ctrl.firebaseUsername.isNotEmpty
            ? ctrl.firebaseUsername
            : 'Audifly Kullanıcısı');
    final avatarBg = parseHexColor(ctrl.profileAvatarColor);
    final totalPlays = ctrl.playCounts.values.fold<int>(0, (a, b) => a + b);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profilim'),
        actions: [
          IconButton(
            tooltip: 'Buluttan Yenile',
            icon: const Icon(Icons.sync),
            onPressed: () => ctrl.refreshProfileFromCloud(),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: ctrl.theme.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white10),
            ),
            child: Column(
              children: [
                Builder(builder: (_) {
                  final bytes = decodeAvatarPhotoBytes(ctrl.profileAvatarPhoto);
                  return CircleAvatar(
                    radius: 44,
                    backgroundColor: avatarBg,
                    backgroundImage: bytes != null ? MemoryImage(bytes) : null,
                    child: bytes == null
                        ? Text(
                            ctrl.profileAvatarEmoji,
                            style: const TextStyle(fontSize: 40),
                          )
                        : null,
                  );
                }),
                const SizedBox(height: 12),
                Text(
                  displayName,
                  style: const TextStyle(
                      fontSize: 22, fontWeight: FontWeight.w800),
                ),
                if (ctrl.firebaseUsername.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    '@${ctrl.firebaseUsername}',
                    style: const TextStyle(
                        color: Colors.white60, fontWeight: FontWeight.w600),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  ctrl.isFirebaseSignedIn
                      ? '🟢 Bulut Senkron Aktif • ${ctrl.firebaseEmail}'
                      : '⚪ Bulut hesabı bağlı değil',
                  style: TextStyle(
                    color: ctrl.isFirebaseSignedIn
                        ? const Color(0xFF34D399)
                        : Colors.white54,
                    fontSize: 12,
                  ),
                ),
                if (ctrl.profileBio.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    ctrl.profileBio,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _openEditSheet,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Profili Düzenle'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: () {
                        if (ctrl.isFirebaseSignedIn) {
                          ctrl.firebaseSignOut();
                        } else {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  SettingsScreen(controller: ctrl),
                            ),
                          );
                        }
                      },
                      icon: Icon(
                        ctrl.isFirebaseSignedIn ? Icons.logout : Icons.login,
                        size: 18,
                      ),
                      label:
                          Text(ctrl.isFirebaseSignedIn ? 'Çıkış' : 'Giriş Yap'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.9,
            children: [
              _StatBox('🎵 Arşiv Şarkı', '${ctrl.allArchiveTracks.length}',
                  ctrl.theme.surface),
              _StatBox('❤️ Beğenilenler', '${ctrl.likedTrackIds.length}',
                  ctrl.theme.surface),
              _StatBox('📂 Özel Listeler', '${ctrl.customPlaylists.length}',
                  ctrl.theme.surface),
              _StatBox('🔥 Toplam Dinlenme', '$totalPlays', ctrl.theme.surface),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => WrappedScreen(controller: ctrl),
                    ),
                  ),
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Audifly Wrapped'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ListenRoomScreen(controller: ctrl),
                    ),
                  ),
                  icon: const Icon(Icons.groups_rounded),
                  label: const Text('Birlikte Dinle'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatBox extends StatelessWidget {
  final String label;
  final String value;
  final Color bg;

  const _StatBox(this.label, this.value, this.bg);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
