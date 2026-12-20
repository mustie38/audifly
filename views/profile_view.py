"""Audifly PC Profil Sayfası — Spotify tarzı senkronize kullanıcı profili."""
from __future__ import annotations

import base64
import io
import threading

from PySide6.QtCore import Qt, Signal
from PySide6.QtGui import QPainter, QPainterPath, QPixmap
from PySide6.QtWidgets import (
    QFileDialog, QFrame, QHBoxLayout, QLabel, QLineEdit, QPushButton,
    QScrollArea, QVBoxLayout, QWidget,
)

from mustiefly_qt.helpers.constants import DEFAULT_THEME_KEY, THEMES
from mustiefly_qt.services.playlist_store import PlaylistStore

AVATAR_EMOJIS = ("🎧", "🚀", "🔥", "🪐", "🎵", "🐺", "👑", "⚡")
AVATAR_COLORS = ("#FF7A3D", "#7C3AED", "#1DB954", "#38BDF8", "#F43F5E", "#F59E0B")


def circular_pixmap_from_b64(data_uri: str, size: int) -> QPixmap | None:
    """'data:image/jpeg;base64,...' verisinden yuvarlak kırpılmış QPixmap üretir."""
    raw = (data_uri or "").strip()
    if not raw:
        return None
    if "," in raw:
        raw = raw.split(",", 1)[1]
    try:
        img_bytes = base64.b64decode(raw)
    except Exception:
        return None
    src = QPixmap()
    if not src.loadFromData(img_bytes):
        return None
    scaled = src.scaled(size, size, Qt.KeepAspectRatioByExpanding, Qt.SmoothTransformation)
    out = QPixmap(size, size)
    out.fill(Qt.transparent)
    p = QPainter(out)
    p.setRenderHint(QPainter.Antialiasing)
    path = QPainterPath()
    path.addEllipse(0, 0, size, size)
    p.setClipPath(path)
    x = (size - scaled.width()) // 2
    y = (size - scaled.height()) // 2
    p.drawPixmap(x, y, scaled)
    p.end()
    return out


class ProfileView(QWidget):
    """Kullanıcı profili: avatar, görünen ad, bio, istatistikler ve bulut senkronu."""

    logoutRequested = Signal()
    playSongRequested = Signal(dict)
    profileAppearanceChanged = Signal(str, str, str, str)  # (emoji, color, display_name, photo_b64)
    _remoteProfileLoaded = Signal(dict)

    def __init__(self, username: str, store: PlaylistStore, settings: dict,
                 firebase_sync=None, save_settings_cb=None, parent=None):
        super().__init__(parent)
        self.username = username
        self.store = store
        self.settings = settings
        self.firebase_sync = firebase_sync
        self._save_settings_cb = save_settings_cb
        self._editing = False
        self._selected_emoji = (settings.get("profile_avatar_emoji") or "🎧")
        self._selected_color = (settings.get("profile_avatar_color") or "#FF7A3D")
        self._selected_photo = (settings.get("profile_avatar_photo") or "")

        self._remoteProfileLoaded.connect(self._on_remote_profile_loaded)
        self._build_ui()
        self.refresh()

    def _theme(self):
        return THEMES.get(self.settings.get("theme", DEFAULT_THEME_KEY), THEMES[DEFAULT_THEME_KEY])

    def _build_ui(self):
        outer = QVBoxLayout(self)
        outer.setContentsMargins(0, 0, 0, 0)

        scroll = QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setFrameShape(QFrame.NoFrame)
        scroll.setStyleSheet("QScrollArea { background: transparent; border: none; }")
        outer.addWidget(scroll)

        body = QWidget()
        body.setStyleSheet("background: transparent;")
        self._body_lay = QVBoxLayout(body)
        self._body_lay.setContentsMargins(32, 26, 32, 32)
        self._body_lay.setSpacing(18)
        scroll.setWidget(body)

        # --- Üst Profil Kartı ---
        header_card = QFrame()
        header_card.setObjectName("Card")
        header_card.setMaximumWidth(860)
        h_lay = QHBoxLayout(header_card)
        h_lay.setContentsMargins(24, 22, 24, 22)
        h_lay.setSpacing(20)

        self.avatar_lbl = QLabel(self._selected_emoji)
        self.avatar_lbl.setFixedSize(92, 92)
        self.avatar_lbl.setAlignment(Qt.AlignCenter)
        h_lay.addWidget(self.avatar_lbl)

        info_col = QVBoxLayout()
        info_col.setSpacing(4)

        name_row = QHBoxLayout()
        name_row.setSpacing(10)
        self.display_name_lbl = QLabel(self.username)
        self.display_name_lbl.setStyleSheet("font-size: 24px; font-weight: 800;")
        name_row.addWidget(self.display_name_lbl)

        self.handle_lbl = QLabel(f"@{self.username}")
        self.handle_lbl.setObjectName("Muted")
        self.handle_lbl.setStyleSheet("font-size: 13px; font-weight: 600;")
        name_row.addWidget(self.handle_lbl)
        name_row.addStretch(1)
        info_col.addLayout(name_row)

        self.email_badge = QLabel("")
        self.email_badge.setStyleSheet("color: #34D399; font-size: 12px; font-weight: 600;")
        info_col.addWidget(self.email_badge)

        self.bio_lbl = QLabel("")
        self.bio_lbl.setObjectName("Muted")
        self.bio_lbl.setWordWrap(True)
        self.bio_lbl.setStyleSheet("font-size: 13px;")
        info_col.addWidget(self.bio_lbl)

        btn_row = QHBoxLayout()
        btn_row.setSpacing(8)
        self.edit_btn = QPushButton("✏️  Profili Düzenle")
        self.edit_btn.setObjectName("Secondary")
        self.edit_btn.setCursor(Qt.PointingHandCursor)
        self.edit_btn.clicked.connect(self._toggle_edit)
        btn_row.addWidget(self.edit_btn)

        self.sync_btn = QPushButton("🔄  Buluttan Yenile")
        self.sync_btn.setObjectName("Secondary")
        self.sync_btn.setCursor(Qt.PointingHandCursor)
        self.sync_btn.clicked.connect(self.pull_from_cloud)
        btn_row.addWidget(self.sync_btn)

        self.logout_btn = QPushButton("🚪  Çıkış Yap")
        self.logout_btn.setObjectName("Secondary")
        self.logout_btn.setCursor(Qt.PointingHandCursor)
        self.logout_btn.clicked.connect(self.logoutRequested.emit)
        btn_row.addWidget(self.logout_btn)
        btn_row.addStretch(1)
        info_col.addSpacing(6)
        info_col.addLayout(btn_row)

        h_lay.addLayout(info_col, stretch=1)
        self._body_lay.addWidget(header_card)

        # --- Profil Düzenleme Kartı (gizli/açılır) ---
        self.edit_card = QFrame()
        self.edit_card.setObjectName("Card")
        self.edit_card.setMaximumWidth(860)
        e_lay = QVBoxLayout(self.edit_card)
        e_lay.setContentsMargins(22, 18, 22, 18)
        e_lay.setSpacing(10)

        e_title = QLabel("PROFİLİ DÜZENLE")
        e_title.setStyleSheet("font-size: 11px; font-weight: bold; letter-spacing: 0.8px;")
        e_lay.addWidget(e_title)

        self.name_input = QLineEdit()
        self.name_input.setPlaceholderText("Görünen ad (ör. Mustafa)")
        self.name_input.setMaxLength(60)
        e_lay.addWidget(self.name_input)

        self.bio_input = QLineEdit()
        self.bio_input.setPlaceholderText("Hakkında / müzik zevkin (ör. Gece sürüşü & Lo-Fi 🌙)")
        self.bio_input.setMaxLength(200)
        e_lay.addWidget(self.bio_input)

        # Fotoğraf seç / kaldır satırı
        photo_row = QHBoxLayout()
        photo_row.setSpacing(8)
        self.pick_photo_btn = QPushButton("🖼️  Profil Fotoğrafı Seç")
        self.pick_photo_btn.setObjectName("Secondary")
        self.pick_photo_btn.setCursor(Qt.PointingHandCursor)
        self.pick_photo_btn.clicked.connect(self._pick_photo)
        photo_row.addWidget(self.pick_photo_btn)
        self.clear_photo_btn = QPushButton("🗑️  Fotoğrafı Kaldır")
        self.clear_photo_btn.setObjectName("Secondary")
        self.clear_photo_btn.setCursor(Qt.PointingHandCursor)
        self.clear_photo_btn.clicked.connect(self._clear_photo)
        photo_row.addWidget(self.clear_photo_btn)
        photo_row.addStretch(1)
        e_lay.addLayout(photo_row)

        # Emoji seçici
        emoji_row = QHBoxLayout()
        emoji_row.setSpacing(6)
        emoji_row.addWidget(QLabel("Avatar:"))
        self._emoji_btns: list[QPushButton] = []
        for em in AVATAR_EMOJIS:
            b = QPushButton(em)
            b.setFixedSize(36, 36)
            b.setCursor(Qt.PointingHandCursor)
            b.clicked.connect(lambda _=False, x=em: self._pick_emoji(x))
            emoji_row.addWidget(b)
            self._emoji_btns.append(b)
        emoji_row.addStretch(1)
        e_lay.addLayout(emoji_row)

        # Renk seçici
        color_row = QHBoxLayout()
        color_row.setSpacing(8)
        color_row.addWidget(QLabel("Renk:"))
        self._color_btns: list[QPushButton] = []
        for col in AVATAR_COLORS:
            b = QPushButton("")
            b.setFixedSize(28, 28)
            b.setCursor(Qt.PointingHandCursor)
            b.clicked.connect(lambda _=False, c=col: self._pick_color(c))
            color_row.addWidget(b)
            self._color_btns.append(b)
        color_row.addStretch(1)
        e_lay.addLayout(color_row)

        save_row = QHBoxLayout()
        self.save_profile_btn = QPushButton("💾  Kaydet ve Buluta Eşitle")
        self.save_profile_btn.setObjectName("Primary")
        self.save_profile_btn.setCursor(Qt.PointingHandCursor)
        self.save_profile_btn.clicked.connect(self._save_profile)
        save_row.addWidget(self.save_profile_btn)
        self.edit_status_lbl = QLabel("")
        self.edit_status_lbl.setObjectName("Muted")
        save_row.addWidget(self.edit_status_lbl)
        save_row.addStretch(1)
        e_lay.addLayout(save_row)

        self.edit_card.setVisible(False)
        self._body_lay.addWidget(self.edit_card)

        # --- İstatistik Kartları ---
        stats_wrap = QWidget()
        stats_wrap.setMaximumWidth(860)
        s_lay = QHBoxLayout(stats_wrap)
        s_lay.setContentsMargins(0, 0, 0, 0)
        s_lay.setSpacing(12)
        self._stat_labels: dict[str, QLabel] = {}
        for key, label in (
            ("songs", "🎵 Şarkı"),
            ("liked", "❤️ Beğeni"),
            ("playlists", "📂 Liste"),
            ("plays", "🔥 Dinlenme"),
        ):
            box = QFrame()
            box.setObjectName("Card")
            bl = QVBoxLayout(box)
            bl.setContentsMargins(16, 14, 16, 14)
            val = QLabel("0")
            val.setStyleSheet("font-size: 22px; font-weight: 800;")
            cap = QLabel(label)
            cap.setObjectName("Muted")
            cap.setStyleSheet("font-size: 12px;")
            bl.addWidget(val)
            bl.addWidget(cap)
            s_lay.addWidget(box, stretch=1)
            self._stat_labels[key] = val
        self._body_lay.addWidget(stats_wrap)

        # --- En Çok Dinlenen 5 Şarkı ---
        top_card = QFrame()
        top_card.setObjectName("Card")
        top_card.setMaximumWidth(860)
        self._top_lay = QVBoxLayout(top_card)
        self._top_lay.setContentsMargins(20, 16, 20, 16)
        self._top_lay.setSpacing(8)
        top_hdr = QLabel("🔥 EN ÇOK DİNLEDİKLERİN")
        top_hdr.setStyleSheet("font-size: 11px; font-weight: bold; letter-spacing: 0.8px;")
        self._top_lay.addWidget(top_hdr)
        self._top_list_container = QVBoxLayout()
        self._top_list_container.setSpacing(6)
        self._top_lay.addLayout(self._top_list_container)
        self._body_lay.addWidget(top_card)
        self._body_lay.addStretch(1)

    def _apply_avatar_style(self):
        pm = circular_pixmap_from_b64(self._selected_photo, 92) if self._selected_photo else None
        if pm is not None:
            self.avatar_lbl.setText("")
            self.avatar_lbl.setPixmap(pm)
            self.avatar_lbl.setStyleSheet(
                f"background: {self._selected_color}; border-radius: 46px;"
            )
        else:
            self.avatar_lbl.setPixmap(QPixmap())
            self.avatar_lbl.setText(self._selected_emoji)
            self.avatar_lbl.setStyleSheet(
                f"background: {self._selected_color}; color: #ffffff; "
                "border-radius: 46px; font-size: 42px; font-weight: bold;"
            )
        for em, b in zip(AVATAR_EMOJIS, self._emoji_btns):
            sel = em == self._selected_emoji
            b.setStyleSheet(
                f"border-radius: 10px; font-size: 18px; "
                f"background: {'rgba(255,255,255,0.18)' if sel else 'rgba(255,255,255,0.05)'}; "
                f"border: {'2px solid #ffffff' if sel else '1px solid transparent'};"
            )
        for col, b in zip(AVATAR_COLORS, self._color_btns):
            sel = col.lower() == self._selected_color.lower()
            b.setStyleSheet(
                f"background: {col}; border-radius: 14px; "
                f"border: {'3px solid #ffffff' if sel else '1px solid rgba(255,255,255,0.2)'};"
            )

    def _pick_photo(self):
        path, _ = QFileDialog.getOpenFileName(
            self, "Profil Fotoğrafı Seç", "", "Görseller (*.png *.jpg *.jpeg *.webp)"
        )
        if not path:
            return
        try:
            from PIL import Image
            with Image.open(path) as img:
                img = img.convert("RGB")
                w, h = img.size
                side = min(w, h)
                left = (w - side) // 2
                top = (h - side) // 2
                img = img.crop((left, top, left + side, top + side)).resize(
                    (128, 128), Image.Resampling.LANCZOS
                )
                data_uri = ""
                for q in (75, 60, 45):
                    buf = io.BytesIO()
                    img.save(buf, format="JPEG", quality=q, optimize=True)
                    b64 = base64.b64encode(buf.getvalue()).decode("ascii")
                    data_uri = f"data:image/jpeg;base64,{b64}"
                    if len(data_uri) <= 34500:
                        break
                self._selected_photo = data_uri
                self._apply_avatar_style()
                self.edit_status_lbl.setText("🟢 Fotoğraf hazır — Kaydet'e bas!")
        except Exception as e:
            self.edit_status_lbl.setText(f"🔴 Fotoğraf yüklenemedi: {e}")

    def _clear_photo(self):
        self._selected_photo = ""
        self._apply_avatar_style()
        self.edit_status_lbl.setText("⚪ Fotoğraf kaldırıldı — Kaydet'e bas.")

    def _pick_emoji(self, em: str):
        self._selected_emoji = em
        self._apply_avatar_style()

    def _pick_color(self, col: str):
        self._selected_color = col
        self._apply_avatar_style()

    def _toggle_edit(self):
        self._editing = not self._editing
        self.edit_card.setVisible(self._editing)
        self.edit_btn.setText("✖  Vazgeç" if self._editing else "✏️  Profili Düzenle")
        if self._editing:
            self.name_input.setText(self.settings.get("profile_display_name") or self.username)
            self.bio_input.setText(self.settings.get("profile_bio") or "")
            self.edit_status_lbl.setText("")
            self._apply_avatar_style()

    def _save_profile(self):
        dn = self.name_input.text().strip() or self.username
        bio = self.bio_input.text().strip()
        self.settings["profile_display_name"] = dn
        self.settings["profile_bio"] = bio
        self.settings["profile_avatar_emoji"] = self._selected_emoji
        self.settings["profile_avatar_color"] = self._selected_color
        self.settings["profile_avatar_photo"] = self._selected_photo
        if self._save_settings_cb:
            self._save_settings_cb()

        self._editing = False
        self.edit_card.setVisible(False)
        self.edit_btn.setText("✏️  Profili Düzenle")
        self.refresh()

        if self.firebase_sync and self.firebase_sync.is_signed_in:
            def worker():
                self.firebase_sync.push_profile(
                    self.username,
                    self.settings.get("firebase_email", ""),
                    display_name=dn,
                    bio=bio,
                    avatar_emoji=self._selected_emoji,
                    avatar_color=self._selected_color,
                    avatar_photo=self._selected_photo,
                    telegram_bot_token=self.settings.get("telegram_cache_bot_token", ""),
                    telegram_chat_id=self.settings.get("telegram_cache_chat_id", ""),
                )

            threading.Thread(target=worker, daemon=True, name="fb-profile-save").start()

    def pull_from_cloud(self):
        if not (self.firebase_sync and self.firebase_sync.is_signed_in):
            return

        def worker():
            try:
                data = self.firebase_sync.pull_profile()
                if isinstance(data, dict):
                    self._remoteProfileLoaded.emit(data)
            except RuntimeError:
                pass

        threading.Thread(target=worker, daemon=True, name="fb-profile-pull").start()

    def _on_remote_profile_loaded(self, data: dict):
        changed = False
        for remote_key, local_key in (
            ("displayName", "profile_display_name"),
            ("bio", "profile_bio"),
            ("avatarEmoji", "profile_avatar_emoji"),
            ("avatarColor", "profile_avatar_color"),
            ("avatarPhoto", "profile_avatar_photo"),
        ):
            val = str(data.get(remote_key) or "").strip()
            if val and self.settings.get(local_key) != val:
                self.settings[local_key] = val
                changed = True
        if changed and self._save_settings_cb:
            self._save_settings_cb()
        self.refresh()

    def refresh(self):
        dn = (self.settings.get("profile_display_name") or "").strip() or self.username
        bio = (self.settings.get("profile_bio") or "").strip() or "Henüz biyografi eklenmedi."
        self._selected_emoji = (self.settings.get("profile_avatar_emoji") or "🎧")
        self._selected_color = (self.settings.get("profile_avatar_color") or "#FF7A3D")
        self._selected_photo = (self.settings.get("profile_avatar_photo") or "")

        self.display_name_lbl.setText(dn)
        self.handle_lbl.setText(f"@{self.username}")
        self.bio_lbl.setText(bio)
        self._apply_avatar_style()
        self.profileAppearanceChanged.emit(
            self._selected_emoji, self._selected_color, dn, self._selected_photo
        )

        fb_email = self.settings.get("firebase_email", "")
        if self.firebase_sync and self.firebase_sync.is_active:
            self.email_badge.setText(f"🟢 Bulut Senkron Aktif • {fb_email}")
        else:
            self.email_badge.setText("⚪ Çevrimdışı Profil")

        # İstatistikleri hesapla
        seen_urls = set()
        liked_count = 0
        total_plays = 0
        all_unique = []
        for songs in self.store.playlists.values():
            for s in songs:
                key = s.get("webpage_url") or s.get("local_path") or s.get("title")
                if key in seen_urls:
                    continue
                seen_urls.add(key)
                all_unique.append(s)
                if s.get("liked"):
                    liked_count += 1
                total_plays += int(s.get("play_count") or 0)

        self._stat_labels["songs"].setText(str(len(all_unique)))
        self._stat_labels["liked"].setText(str(liked_count))
        self._stat_labels["playlists"].setText(str(len(self.store.playlists)))
        self._stat_labels["plays"].setText(str(total_plays))

        # Top 5 listesini tazele
        while self._top_list_container.count():
            item = self._top_list_container.takeAt(0)
            w = item.widget()
            if w is not None:
                w.deleteLater()

        top5 = sorted(
            [s for s in all_unique if int(s.get("play_count") or 0) > 0],
            key=lambda x: int(x.get("play_count") or 0),
            reverse=True,
        )[:5]
        if not top5:
            empty = QLabel("Henüz dinleme geçmişi yok — bir şarkı çaldığında burada görünür.")
            empty.setObjectName("Muted")
            self._top_list_container.addWidget(empty)
        else:
            for rank, song in enumerate(top5, 1):
                btn = QPushButton(
                    f"  {rank}.  {song.get('title', '?')}  —  {song.get('uploader', '')}  "
                    f"({int(song.get('play_count') or 0)} kez)"
                )
                btn.setObjectName("Secondary")
                btn.setCursor(Qt.PointingHandCursor)
                btn.setStyleSheet("text-align: left; padding: 8px 12px;")
                btn.clicked.connect(lambda _=False, s=dict(song): self.playSongRequested.emit(s))
                self._top_list_container.addWidget(btn)
