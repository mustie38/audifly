"""Firebase Birlikte Dinle Odası (PC ↔ Android Ortak — 6 Haneli Kod).

Android Audifly Mobile'daki ListenRoomScreen ile birebir aynı `/rooms/{code}`
Firestore şemasını kullanır:
- PC'de oda kur → mobilden 6 haneli kodla katıl
- Mobilde oda kur → PC'den 6 haneli kodla katıl
- Eşzamanlı şarkı/duraklatma takibi + canlı sohbet!
"""
from __future__ import annotations

import random
import threading
import time

from PySide6.QtCore import Qt, QTimer, Signal
from PySide6.QtWidgets import (
    QApplication, QDialog, QHBoxLayout, QLabel, QLineEdit,
    QListWidget, QPushButton, QVBoxLayout, QWidget,
)

from mustiefly_qt.helpers.win_theme import apply_dark_titlebar
from mustiefly_qt.services.telegram_cache import extract_track_id

_CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"


def _gen_room_code() -> str:
    return "".join(random.choice(_CODE_CHARS) for _ in range(6))


class FirebaseRoomDialog(QDialog):
    """6 haneli Firebase oda koduyla PC ↔ Android ortak dinleme penceresi."""

    _roomUpdated = Signal(object, str)  # (room_dict | None, status_text)

    def __init__(self, firebase_sync, store, playback, username: str, settings: dict, parent=None):
        super().__init__(parent)
        self.firebase_sync = firebase_sync
        self.store = store
        self.playback = playback
        self.username = username
        self.settings = settings

        self._room: dict | None = None
        self._joined_as_host = False
        self._last_synced_track_key = ""

        self.setWindowTitle("👥 Birlikte Dinle (Bulut Oda — PC ↔ Android)")
        apply_dark_titlebar(self)
        self.setMinimumSize(460, 480)

        self._poll_timer = QTimer(self)
        self._poll_timer.setInterval(4000)
        self._poll_timer.timeout.connect(self._poll_bg)
        self._roomUpdated.connect(self._on_room_updated)

        self._build_ui()

    def _my_name(self) -> str:
        dn = (self.settings.get("profile_display_name") or "").strip()
        return dn or f"@{self.username}"

    def _is_host(self) -> bool:
        return bool(self._room and self._joined_as_host)

    def _build_ui(self):
        root = QVBoxLayout(self)
        root.setContentsMargins(20, 18, 20, 18)
        root.setSpacing(10)

        info = QLabel(
            "6 haneli oda koduyla telefonunla veya arkadaşlarınla aynı şarkıyı "
            "eşzamanlı dinle ve canlı sohbet et."
        )
        info.setWordWrap(True)
        info.setObjectName("Muted")
        root.addWidget(info)

        # --- Giriş / Oda kurma bölümü ---
        self.lobby_box = QWidget()
        ll = QVBoxLayout(self.lobby_box)
        ll.setContentsMargins(0, 4, 0, 4)
        ll.setSpacing(8)

        self.create_btn = QPushButton("＋  Yeni Oda Oluştur")
        self.create_btn.setObjectName("Primary")
        self.create_btn.setCursor(Qt.PointingHandCursor)
        self.create_btn.clicked.connect(self._create_room)
        ll.addWidget(self.create_btn)

        join_row = QHBoxLayout()
        self.code_edit = QLineEdit()
        self.code_edit.setPlaceholderText("6 haneli oda kodu (ör. AF82K1)")
        self.code_edit.setMaxLength(6)
        self.code_edit.returnPressed.connect(self._join_room)
        join_row.addWidget(self.code_edit, stretch=1)

        self.join_btn = QPushButton("Odaya Katıl")
        self.join_btn.setObjectName("Secondary")
        self.join_btn.setCursor(Qt.PointingHandCursor)
        self.join_btn.clicked.connect(self._join_room)
        join_row.addWidget(self.join_btn)
        ll.addLayout(join_row)
        root.addWidget(self.lobby_box)

        self.status_lbl = QLabel("")
        self.status_lbl.setWordWrap(True)
        self.status_lbl.setObjectName("Muted")
        root.addWidget(self.status_lbl)

        # --- Aktif oda bölümü ---
        self.room_box = QWidget()
        rl = QVBoxLayout(self.room_box)
        rl.setContentsMargins(0, 4, 0, 0)
        rl.setSpacing(8)

        hdr = QHBoxLayout()
        self.room_code_lbl = QLabel("")
        self.room_code_lbl.setStyleSheet("font-size: 18px; font-weight: 800; color: #a78bfa;")
        hdr.addWidget(self.room_code_lbl, stretch=1)

        copy_btn = QPushButton("📋 Kodu Kopyala")
        copy_btn.setObjectName("Secondary")
        copy_btn.setCursor(Qt.PointingHandCursor)
        copy_btn.clicked.connect(self._copy_code)
        hdr.addWidget(copy_btn)

        leave_btn = QPushButton("🚪 Ayrıl")
        leave_btn.setObjectName("Secondary")
        leave_btn.setCursor(Qt.PointingHandCursor)
        leave_btn.clicked.connect(self._leave_room)
        hdr.addWidget(leave_btn)
        rl.addLayout(hdr)

        self.members_lbl = QLabel("")
        self.members_lbl.setObjectName("Muted")
        self.members_lbl.setWordWrap(True)
        rl.addWidget(self.members_lbl)

        self.now_lbl = QLabel("")
        self.now_lbl.setStyleSheet("font-weight: 600;")
        self.now_lbl.setWordWrap(True)
        rl.addWidget(self.now_lbl)

        self.chat_list = QListWidget()
        rl.addWidget(self.chat_list, stretch=1)

        msg_row = QHBoxLayout()
        self.msg_edit = QLineEdit()
        self.msg_edit.setPlaceholderText("Odaya mesaj yaz…")
        self.msg_edit.returnPressed.connect(self._send_message)
        msg_row.addWidget(self.msg_edit, stretch=1)

        send_btn = QPushButton("Gönder")
        send_btn.setObjectName("Primary")
        send_btn.setCursor(Qt.PointingHandCursor)
        send_btn.clicked.connect(self._send_message)
        msg_row.addWidget(send_btn)
        rl.addLayout(msg_row)

        self.room_box.hide()
        root.addWidget(self.room_box, stretch=1)

    def _current_playback_snapshot(self) -> tuple[str, str, str, bool, int]:
        song = getattr(self.playback, "current_song", None)
        playing = bool(getattr(self.playback, "is_playing", False))
        pos_ms = 0
        if song and getattr(self.playback, "player", None) is not None:
            try:
                pos_ms = max(0, int(self.playback.player.get_time() or 0))
            except Exception:
                pass
        if isinstance(song, dict):
            return (
                extract_track_id(song) or "",
                (song.get("title") or "")[:300],
                (song.get("uploader") or "")[:300],
                playing,
                pos_ms,
            )
        return "", "", "", False, 0

    def _create_room(self):
        if not self.firebase_sync.is_signed_in:
            self.status_lbl.setText("🔴 Önce Firebase hesabınla giriş yapmalısın.")
            return
        code = _gen_room_code()
        tkey, title, artist, playing, pos_ms = self._current_playback_snapshot()
        me = self._my_name()
        payload = {
            "code": code,
            "hostUid": self.firebase_sync.uid,
            "hostName": me[:60],
            "trackKey": tkey,
            "title": title,
            "artist": artist,
            "playing": playing,
            "positionMs": pos_ms,
            "members": [me],
            "messages": [f"🎵 {me} odayı kurdu!"],
            "updatedAt": int(time.time() * 1000),
        }
        self._joined_as_host = True
        self.status_lbl.setText("⏳ Oda oluşturuluyor…")

        def worker():
            ok = self.firebase_sync.put_room(code, payload)
            try:
                self._roomUpdated.emit(payload if ok else None,
                                       f"🟢 Oda kuruldu: {code}" if ok else "🔴 Oda oluşturulamadı.")
            except RuntimeError:
                pass

        threading.Thread(target=worker, daemon=True, name="fb-room-create").start()

    def _join_room(self):
        if not self.firebase_sync.is_signed_in:
            self.status_lbl.setText("🔴 Önce Firebase hesabınla giriş yapmalısın.")
            return
        code = self.code_edit.text().strip().upper()
        if len(code) != 6:
            self.status_lbl.setText("🔴 6 haneli oda kodunu gir (ör. AF82K1).")
            return
        me = self._my_name()
        self._joined_as_host = False
        self.status_lbl.setText(f"⏳ '{code}' odasına bağlanılıyor…")

        def worker():
            existing = self.firebase_sync.get_room(code)
            if not isinstance(existing, dict):
                try:
                    self._roomUpdated.emit(None, f"🔴 '{code}' kodlu oda bulunamadı.")
                except RuntimeError:
                    pass
                return
            members = list(existing.get("members") or [])
            if me not in members:
                members.append(me)
            msgs = list(existing.get("messages") or [])
            msgs.append(f"👋 {me} (PC) odaya katıldı!")
            updated = {
                "code": code,
                "hostUid": str(existing.get("hostUid") or ""),
                "hostName": str(existing.get("hostName") or "Ev Sahibi")[:60],
                "trackKey": str(existing.get("trackKey") or "")[:500],
                "title": str(existing.get("title") or "")[:300],
                "artist": str(existing.get("artist") or "")[:300],
                "playing": bool(existing.get("playing")),
                "positionMs": max(0, min(86400000, int(existing.get("positionMs") or 0))),
                "members": members[:50],
                "messages": msgs[-50:],
                "updatedAt": int(time.time() * 1000),
            }
            self.firebase_sync.put_room(code, updated)
            try:
                self._roomUpdated.emit(updated, f"🟢 Odaya katıldın: {code}")
            except RuntimeError:
                pass

        threading.Thread(target=worker, daemon=True, name="fb-room-join").start()

    def _poll_bg(self):
        r = self._room
        if not isinstance(r, dict):
            return
        code = str(r.get("code") or "")
        if len(code) != 6:
            return
        is_host = self._is_host()
        snap = self._current_playback_snapshot() if is_host else None

        def worker():
            latest = self.firebase_sync.get_room(code)
            if not isinstance(latest, dict):
                return
            if is_host and snap is not None:
                tkey, title, artist, playing, pos_ms = snap
                updated = {
                    "code": code,
                    "hostUid": str(r.get("hostUid") or ""),
                    "hostName": str(r.get("hostName") or "")[:60],
                    "trackKey": tkey,
                    "title": title,
                    "artist": artist,
                    "playing": playing,
                    "positionMs": pos_ms,
                    "members": list(latest.get("members") or [])[:50],
                    "messages": list(latest.get("messages") or [])[-50:],
                    "updatedAt": int(time.time() * 1000),
                }
                self.firebase_sync.put_room(code, updated)
                try:
                    self._roomUpdated.emit(updated, "")
                except RuntimeError:
                    pass
            else:
                try:
                    self._roomUpdated.emit(latest, "")
                except RuntimeError:
                    pass

        threading.Thread(target=worker, daemon=True, name="fb-room-poll").start()

    def _on_room_updated(self, room, status_text: str):
        if status_text:
            self.status_lbl.setText(status_text)
        if not isinstance(room, dict):
            return
        # Kullanıcı odadan ayrıldıysa gecikmiş poll yanıtını yoksay
        if self._room is None and not status_text.startswith("🟢"):
            return
        self._room = room
        self.lobby_box.hide()
        self.room_box.show()
        if not self._poll_timer.isActive():
            self._poll_timer.start()

        code = room.get("code", "")
        members = room.get("members") or []
        msgs = room.get("messages") or []
        role = "👑 Ev Sahibisin" if self._is_host() else "🎧 Misafir"
        self.room_code_lbl.setText(f"Oda: {code}")
        self.members_lbl.setText(f"{role} • {len(members)} kişi: {', '.join(str(m) for m in members)}")
        title = room.get("title") or ""
        artist = room.get("artist") or ""
        self.now_lbl.setText(
            f"🎵 Çalan: {title}{' — ' + artist if artist else ''}" if title else "Henüz şarkı başlatılmadı"
        )

        self.chat_list.clear()
        for m in msgs:
            self.chat_list.addItem(str(m))
        self.chat_list.scrollToBottom()

        if not self._is_host():
            self._sync_guest_playback(room)

    def _sync_guest_playback(self, room: dict):
        tkey = str(room.get("trackKey") or "")
        title_low = str(room.get("title") or "").strip().lower()
        pos_ms = int(room.get("positionMs") or 0)
        want_playing = bool(room.get("playing"))
        if not tkey and not title_low:
            return
        sync_id = tkey or f"title:{title_low}"
        if sync_id != self._last_synced_track_key:
            match_pl, match_idx = None, -1
            for pl_name, songs in self.store.playlists.items():
                for idx, s in enumerate(songs):
                    if tkey and extract_track_id(s) == tkey:
                        match_pl, match_idx = pl_name, idx
                        break
                if match_pl is not None:
                    break
            if match_pl is None and title_low:
                for pl_name, songs in self.store.playlists.items():
                    for idx, s in enumerate(songs):
                        if str(s.get("title") or "").strip().lower() == title_low:
                            match_pl, match_idx = pl_name, idx
                            break
                    if match_pl is not None:
                        break
            if match_pl is None and len(tkey) == 11 and all(c.isalnum() or c in "-_" for c in tkey):
                room_pl = "👥 Birlikte Dinle"
                songs = self.store.playlists.setdefault(room_pl, [])
                yt_url = f"https://www.youtube.com/watch?v={tkey}"
                songs.append({
                    "title": str(room.get("title") or "Oda Şarkısı"),
                    "uploader": str(room.get("artist") or "Audifly Oda"),
                    "url": yt_url,
                    "webpage_url": yt_url,
                    "thumbnail": f"https://i.ytimg.com/vi/{tkey}/hqdefault.jpg",
                })
                match_pl, match_idx = room_pl, len(songs) - 1
            if match_pl is not None:
                self._last_synced_track_key = sync_id
                self.playback.play_song_at_index(match_pl, match_idx)
                if pos_ms > 3000:
                    QTimer.singleShot(
                        1400,
                        lambda ms=pos_ms: self.playback.player.set_time(ms)
                        if getattr(self.playback, "player", None) is not None else None,
                    )
                if not want_playing:
                    QTimer.singleShot(
                        1600,
                        lambda: self.playback.toggle_play_pause()
                        if getattr(self.playback, "is_playing", False) else None,
                    )
                return
            self.status_lbl.setText(
                f"⚠️ '{room.get('title') or tkey}' PC kütüphanende bulunamadı."
            )
            return
        is_now = bool(getattr(self.playback, "is_playing", False))
        if want_playing != is_now and self._last_synced_track_key == sync_id:
            self.playback.toggle_play_pause()

    def _send_message(self):
        r = self._room
        txt = self.msg_edit.text().strip()
        if not isinstance(r, dict) or not txt:
            return
        self.msg_edit.clear()
        code = str(r.get("code") or "")
        me = self._my_name()
        msgs = list(r.get("messages") or [])
        msgs.append(f"{me}: {txt}")
        updated = dict(r)
        updated["messages"] = msgs[-50:]
        updated["updatedAt"] = int(time.time() * 1000)
        self._room = updated
        self.chat_list.addItem(f"{me}: {txt}")
        self.chat_list.scrollToBottom()

        def worker():
            self.firebase_sync.put_room(code, updated)

        threading.Thread(target=worker, daemon=True, name="fb-room-msg").start()

    def _copy_code(self):
        if self._room and self._room.get("code"):
            QApplication.clipboard().setText(str(self._room["code"]))
            self.status_lbl.setText(f"📋 Oda kodu kopyalandı: {self._room['code']}")

    def _leave_room(self):
        self._poll_timer.stop()
        self._room = None
        self._joined_as_host = False
        self._last_synced_track_key = ""
        self.room_box.hide()
        self.lobby_box.show()
        self.status_lbl.setText("⚪ Odadan ayrıldın.")

    def closeEvent(self, event):
        self._poll_timer.stop()
        super().closeEvent(event)
