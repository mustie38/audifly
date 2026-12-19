"""Audifly PC Giriş Ekranı — Saf Firebase Hesap Sistemi (Google + E-posta/Şifre).

Eski yerel kullanıcı adı/şifre ve misafir girişi kaldırıldı.
Tüm girişler Firebase Auth üzerinden yapılır; ilk kez giriş yapan kullanıcıdan
bir Audifly kullanıcı adı oluşturması istenir ve profil buluta (/sync/profile)
kaydedilir.
"""
from __future__ import annotations

import threading

from PySide6.QtCore import Qt, Signal
from PySide6.QtWidgets import (
    QCheckBox, QDialog, QHBoxLayout, QLabel, QLineEdit,
    QPushButton, QStackedWidget, QVBoxLayout, QWidget,
)

from mustiefly_qt.auth import service
from mustiefly_qt.helpers.constants import THEMES, DEFAULT_THEME_KEY, APP_DISPLAY_NAME


class LoginDialog(QDialog):
    """Kapandığında .username (başarılıysa) ya da None (iptal) taşır."""

    _authDone = Signal(bool, str, dict, str)  # (ok, msg, info, existing_username)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.username: str | None = None
        self._mode = "login"  # "login" | "register"
        self._pending_auth_info: dict = {}

        self.setWindowTitle(f"{APP_DISPLAY_NAME} - Giriş")
        self.setFixedSize(410, 500)
        theme = THEMES[DEFAULT_THEME_KEY]
        self._theme = theme
        self.setStyleSheet(f"""
            QDialog {{ background: {theme.bg_main}; }}
            QLabel {{ color: {theme.text}; }}
            QLineEdit {{
                background: {theme.bg_main}; color: {theme.text};
                border: 1px solid {theme.bg_row_hover};
                border-radius: 9px; padding: 10px 12px; font-size: 13px;
            }}
            QLineEdit:focus {{ border-color: {theme.accent}; }}
            QCheckBox {{ color: {theme.text}; }}
            QPushButton#googleBtn {{
                background: #ffffff; color: #111111; border: none;
                border-radius: 10px; padding: 12px 14px;
                font-weight: 700; font-size: 13.5px;
            }}
            QPushButton#googleBtn:hover {{ background: #ececec; }}
            QPushButton#googleBtn:disabled {{ background: #999999; color: #333333; }}
            QPushButton#primary {{
                background: {theme.accent}; color: black; border: none; border-radius: 10px;
                padding: 10px; font-weight: bold; font-size: 13px;
            }}
            QPushButton#primary:hover {{ background: {theme.accent_dark}; }}
            QPushButton#primary:disabled {{ background: #555555; color: #aaaaaa; }}
            QPushButton#link {{ background: transparent; color: {theme.text_dim}; border: none; }}
            QPushButton#link:hover {{ color: {theme.text}; }}
        """)

        root = QVBoxLayout(self)
        root.setContentsMargins(28, 26, 28, 18)
        root.setSpacing(6)

        title = QLabel(f"🎵 {APP_DISPLAY_NAME}")
        title.setAlignment(Qt.AlignCenter)
        title.setStyleSheet(f"font-size: 25px; font-weight: bold; color: {theme.accent};")
        root.addWidget(title)

        self.subtitle = QLabel("PC ve telefonunla senkronize hesabına giriş yap")
        self.subtitle.setAlignment(Qt.AlignCenter)
        self.subtitle.setStyleSheet(f"color: {theme.text_dim}; font-size: 12.5px;")
        root.addWidget(self.subtitle)
        root.addSpacing(12)

        self.stack = QStackedWidget()
        self.stack.addWidget(self._build_login_page())
        self.stack.addWidget(self._build_username_setup_page())
        root.addWidget(self.stack, stretch=1)

        self.toggle_btn = QPushButton("Hesabın yok mu? E-posta ile kayıt ol")
        self.toggle_btn.setObjectName("link")
        self.toggle_btn.setCursor(Qt.PointingHandCursor)
        self.toggle_btn.clicked.connect(self._toggle_mode)
        root.addWidget(self.toggle_btn, alignment=Qt.AlignCenter)

        self._authDone.connect(self._on_auth_done)
        self.email_edit.setFocus()

    def _build_login_page(self) -> QWidget:
        theme = self._theme
        card = QWidget()
        card.setStyleSheet(f"background: {theme.bg_card}; border-radius: 16px;")
        lay = QVBoxLayout(card)
        lay.setContentsMargins(22, 22, 22, 20)
        lay.setSpacing(11)

        self.google_btn = QPushButton("🌐  Google ile Giriş Yap")
        self.google_btn.setObjectName("googleBtn")
        self.google_btn.setCursor(Qt.PointingHandCursor)
        self.google_btn.clicked.connect(self._start_google_login)
        lay.addWidget(self.google_btn)

        # Ayırıcı
        div_row = QHBoxLayout()
        div_row.setSpacing(8)
        line1 = QWidget()
        line1.setFixedHeight(1)
        line1.setStyleSheet(f"background: {theme.bg_row_hover};")
        line2 = QWidget()
        line2.setFixedHeight(1)
        line2.setStyleSheet(f"background: {theme.bg_row_hover};")
        div_lbl = QLabel("veya e-posta ile")
        div_lbl.setStyleSheet(f"color: {theme.text_dim}; font-size: 11px;")
        div_row.addWidget(line1, stretch=1)
        div_row.addWidget(div_lbl)
        div_row.addWidget(line2, stretch=1)
        lay.addLayout(div_row)

        self.email_edit = QLineEdit()
        self.email_edit.setPlaceholderText("E-posta adresi (ornek@gmail.com)")
        lay.addWidget(self.email_edit)

        self.password_edit = QLineEdit()
        self.password_edit.setPlaceholderText("Şifre (en az 6 karakter)")
        self.password_edit.setEchoMode(QLineEdit.Password)
        self.password_edit.returnPressed.connect(self._submit_email)
        lay.addWidget(self.password_edit)

        self.remember_check = QCheckBox("Oturumu açık tut")
        self.remember_check.setChecked(True)
        lay.addWidget(self.remember_check)

        self.error_label = QLabel("")
        self.error_label.setWordWrap(True)
        self.error_label.setStyleSheet("color: #ff6b6b; font-size: 12px;")
        lay.addWidget(self.error_label)

        self.submit_btn = QPushButton("E-posta ile Giriş Yap")
        self.submit_btn.setObjectName("primary")
        self.submit_btn.setCursor(Qt.PointingHandCursor)
        self.submit_btn.clicked.connect(self._submit_email)
        lay.addWidget(self.submit_btn)

        lay.addStretch(1)
        return card

    def _build_username_setup_page(self) -> QWidget:
        theme = self._theme
        card = QWidget()
        card.setStyleSheet(f"background: {theme.bg_card}; border-radius: 16px;")
        lay = QVBoxLayout(card)
        lay.setContentsMargins(22, 24, 22, 20)
        lay.setSpacing(12)

        self.setup_email_badge = QLabel("🟢 Hesap doğrulandı")
        self.setup_email_badge.setStyleSheet(
            "color: #34D399; font-weight: 600; font-size: 12.5px;"
        )
        lay.addWidget(self.setup_email_badge)

        heading = QLabel("✨ Kullanıcı Adını Oluştur")
        heading.setStyleSheet("font-size: 18px; font-weight: bold;")
        lay.addWidget(heading)

        desc = QLabel(
            "Hem PC'de hem mobilde görünecek Audifly kullanıcı adını seç.\n"
            "Eski kütüphaneni taşımak istersen önceki kullanıcı adını yazabilirsin."
        )
        desc.setWordWrap(True)
        desc.setStyleSheet(f"color: {theme.text_dim}; font-size: 12px;")
        lay.addWidget(desc)

        self.setup_username_edit = QLineEdit()
        self.setup_username_edit.setPlaceholderText("ör. mustiefly (3-32 karakter)")
        self.setup_username_edit.returnPressed.connect(self._complete_username_setup)
        lay.addWidget(self.setup_username_edit)

        self.setup_error_label = QLabel("")
        self.setup_error_label.setWordWrap(True)
        self.setup_error_label.setStyleSheet("color: #ff6b6b; font-size: 12px;")
        lay.addWidget(self.setup_error_label)

        self.setup_done_btn = QPushButton("Audifly'ı Başlat  →")
        self.setup_done_btn.setObjectName("primary")
        self.setup_done_btn.setCursor(Qt.PointingHandCursor)
        self.setup_done_btn.clicked.connect(self._complete_username_setup)
        lay.addWidget(self.setup_done_btn)

        back_btn = QPushButton("← Farklı hesapla giriş yap")
        back_btn.setObjectName("link")
        back_btn.setCursor(Qt.PointingHandCursor)
        back_btn.clicked.connect(self._back_to_login)
        lay.addWidget(back_btn, alignment=Qt.AlignCenter)
        lay.addStretch(1)
        return card

    def _set_busy(self, busy: bool, status: str = ""):
        self.google_btn.setEnabled(not busy)
        self.submit_btn.setEnabled(not busy)
        self.email_edit.setEnabled(not busy)
        self.password_edit.setEnabled(not busy)
        if status:
            self.error_label.setStyleSheet("color: #a78bfa; font-size: 12px;")
            self.error_label.setText(status)

    def _back_to_login(self):
        self._pending_auth_info = {}
        self.stack.setCurrentIndex(0)
        self.toggle_btn.setVisible(True)
        self.subtitle.setText("PC ve telefonunla senkronize hesabına giriş yap")

    def _start_google_login(self):
        self._set_busy(True, "🌐 Tarayıcı açılıyor — Google hesabını seç…")

        def worker():
            from mustiefly_qt.services.firebase_sync import FirebaseSyncService
            svc = FirebaseSyncService()
            ok, msg, info = svc.sign_in_with_google()
            existing = self._resolve_existing_username(svc, info) if (ok and info) else ""
            self._authDone.emit(ok, msg, info, existing)

        threading.Thread(target=worker, daemon=True, name="login-google").start()

    def _submit_email(self):
        email = self.email_edit.text().strip()
        password = self.password_edit.text()
        if not email or not password:
            self.error_label.setStyleSheet("color: #ff6b6b; font-size: 12px;")
            self.error_label.setText("E-posta ve şifre gerekli.")
            return

        is_signup = self._mode == "register"
        self._set_busy(
            True,
            "⏳ Hesap oluşturuluyor…" if is_signup else "⏳ Giriş yapılıyor…",
        )

        def worker():
            from mustiefly_qt.services.firebase_sync import FirebaseSyncService
            svc = FirebaseSyncService()
            ok, msg, info = (
                svc.sign_up(email, password)
                if is_signup
                else svc.sign_in(email, password)
            )
            existing = self._resolve_existing_username(svc, info) if (ok and info) else ""
            self._authDone.emit(ok, msg, info, existing)

        threading.Thread(target=worker, daemon=True, name="login-email").start()

    @staticmethod
    def _resolve_existing_username(svc, info: dict) -> str:
        uid = info.get("uid", "")
        remote_profile = svc.pull_profile()
        if isinstance(remote_profile, dict):
            cand = str(remote_profile.get("username") or "").strip()
            if service.is_valid_username(cand):
                return cand
        local_u = service.find_user_by_firebase_uid(uid)
        return local_u or ""

    def _on_auth_done(self, ok: bool, msg: str, info: dict, existing_username: str):
        self._set_busy(False)
        self.error_label.setStyleSheet("color: #ff6b6b; font-size: 12px;")

        if not ok or not info:
            self.error_label.setText(msg or "Giriş başarısız.")
            return

        # Bulutta veya bu PC'de kullanıcı adı zaten tanımlıysa doğrudan aç
        if existing_username:
            ok_u, res_u = service.login_or_create_google_user(
                existing_username,
                uid=info.get("uid", ""),
                email=info.get("email", ""),
                refresh_token=info.get("refresh_token", ""),
                remember=self.remember_check.isChecked(),
            )
            if ok_u:
                self.username = res_u
                self.accept()
                return

        # İlk kez giriş → Kullanıcı Adı Oluşturma ekranı
        self._pending_auth_info = dict(info)
        email = info.get("email", "")
        self.setup_email_badge.setText(f"🟢 {email}")
        self.setup_username_edit.setText(service.suggest_username_from_email(email))
        self.setup_error_label.setText("")
        self.subtitle.setText("Hesabını tamamlamak için bir kullanıcı adı seç")
        self.toggle_btn.setVisible(False)
        self.stack.setCurrentIndex(1)
        self.setup_username_edit.setFocus()
        self.setup_username_edit.selectAll()

    def _complete_username_setup(self):
        chosen = self.setup_username_edit.text().strip()
        info = self._pending_auth_info
        if not info:
            self._back_to_login()
            return
        ok, res = service.login_or_create_google_user(
            chosen,
            uid=info.get("uid", ""),
            email=info.get("email", ""),
            refresh_token=info.get("refresh_token", ""),
            remember=self.remember_check.isChecked(),
        )
        if not ok:
            self.setup_error_label.setText(res)
            return

        def _save_remote():
            try:
                from mustiefly_qt.services.firebase_sync import FirebaseSyncService
                svc = FirebaseSyncService()
                svc.configure(
                    enabled=True,
                    email=info.get("email", ""),
                    uid=info.get("uid", ""),
                    refresh_token=info.get("refresh_token", ""),
                )
                svc.push_profile(res, info.get("email", ""))
            except Exception:
                pass

        threading.Thread(target=_save_remote, daemon=True, name="fb-profile-push").start()
        self.username = res
        self.accept()

    def _toggle_mode(self):
        self._mode = "register" if self._mode == "login" else "login"
        self.error_label.setText("")
        if self._mode == "register":
            self.subtitle.setText("Yeni bir Audifly bulut hesabı oluştur")
            self.submit_btn.setText("E-posta ile Kayıt Ol")
            self.toggle_btn.setText("Zaten hesabın var mı? Giriş yap")
        else:
            self.subtitle.setText("PC ve telefonunla senkronize hesabına giriş yap")
            self.submit_btn.setText("E-posta ile Giriş Yap")
            self.toggle_btn.setText("Hesabın yok mu? E-posta ile kayıt ol")


def run_login_flow(parent=None) -> str | None:
    """Firebase ile bağlanmış kayıtlı bir oturum varsa onu döner;
    eski yerel-only oturumlarda veya ilk açılışta giriş ekranını gösterir."""
    remembered = service.get_remembered_username()
    if remembered:
        users = service._load_users()
        entry = users.get(remembered)
        if isinstance(entry, dict) and entry.get("firebase_uid"):
            return remembered
    dialog = LoginDialog(parent)
    dialog.exec()
    return dialog.username
