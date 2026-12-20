from __future__ import annotations

import os
import threading
from dataclasses import replace

from PySide6.QtCore import Qt, QPropertyAnimation, QTimer, QUrl, Signal
from PySide6.QtGui import QDesktopServices
from PySide6.QtWidgets import (
    QApplication, QComboBox, QGraphicsOpacityEffect, QHBoxLayout, QLabel, QLineEdit,
    QMainWindow, QMenuBar, QMessageBox, QPlainTextEdit, QPushButton, QSpinBox,
    QStackedWidget, QTextEdit, QVBoxLayout, QWidget, QSystemTrayIcon, QMenu,
)
from PySide6.QtCore import QAbstractAnimation

from mustiefly_qt.helpers.brand_icon import build_icon
from mustiefly_qt.helpers.constants import APP_DISPLAY_NAME, APP_VERSION
from mustiefly_qt.helpers import app_update
from mustiefly_qt.helpers.i18n import apply_language, translate_widget
from mustiefly_qt.services.app_updater import AppUpdater
from mustiefly_qt.helpers.constants import (
    AppPaths, DEFAULT_THEME_KEY, DISCORD_CLIENT_ID_DEFAULT, THEMES, shade_color,
)
from mustiefly_qt.helpers.backup import export_library_dialog, import_library_dialog
from mustiefly_qt.helpers.dynamic_theme import dominant_accent_color
from mustiefly_qt.helpers.win_theme import apply_dark_titlebar, is_dark_theme
from mustiefly_qt.helpers.local_files import pick_and_add_local_files
from mustiefly_qt.services.discord_rpc import DiscordRPCService
from mustiefly_qt.services.listen_together import ListenTogether
from mustiefly_qt.services.download_manager import DownloadManager
from mustiefly_qt.services.media_keys import GlobalMediaKeys
from mustiefly_qt.services.playback import PlaybackEngine
from mustiefly_qt.services.playlist_store import PlaylistStore
from mustiefly_qt.services.song_radio import SongRadioService
from mustiefly_qt.services.smtc import SMTC_AVAILABLE, SMTCService
from mustiefly_qt.services.thumbnails import ThumbnailService
from mustiefly_qt.theme import build_qss
from mustiefly_qt.views.artist_view import ArtistDetailView
from mustiefly_qt.views.bulk_add_dialog import BulkAddDialog
from mustiefly_qt.views.downloads_view import DownloadsView
from mustiefly_qt.views.duplicate_finder_dialog import DuplicateFinderDialog
from mustiefly_qt.views.equalizer_window import EqualizerWindow
from mustiefly_qt.views.explore_view import ExploreView
from mustiefly_qt.views.karaoke_view import KaraokeView
from mustiefly_qt.views.home_view import HomeView
from mustiefly_qt.views.import_dialogs import (
    SpotifyImportDialog, export_playlist_m3u_dialog, import_playlist_m3u,
    import_youtube_playlist,
)
from mustiefly_qt.views.library_view import LibraryView
from mustiefly_qt.views.library_search_dialog import LibrarySearchDialog
from mustiefly_qt.views.listen_together_dialog import ListenTogetherDialog
from mustiefly_qt.views.lyrics_window import LyricsWindow
from mustiefly_qt.views.now_playing_panel import NowPlayingPanel
from mustiefly_qt.views.player_bar import PlayerBar
from mustiefly_qt.views.radio_view import RadioView
from mustiefly_qt.views.search_dialog import SearchDialog
from mustiefly_qt.views.settings_dialog import SettingsView
from mustiefly_qt.views.sidebar import SidebarWidget
from mustiefly_qt.views.mixes_view import MixesView
from mustiefly_qt.views.smart_rules_dialog import SmartRulesDialog
from mustiefly_qt.views.stats_view import StatsView
from mustiefly_qt.views.wrapped_view import WrappedView
from mustiefly_qt.widgets.snackbar import UndoSnackbar
from mustiefly_qt.widgets.song_row import SongRow
from mustiefly_qt.widgets.hud_overlay import HudOverlay
from mustiefly_qt.helpers.logging_setup import get_logger



log = get_logger(__name__)
class MainWindow(QMainWindow):
    updateNotice = Signal(str)  # arka plandaki yt-dlp güncelleme kontrolünden
    _tgIncomingSong = Signal(dict)  # Telegram grubuna atılan YouTube linkinden gelen şarkı
    _tgIncomingPlaylist = Signal(str, list)  # Telegram grubuna atılan YouTube çalma listesi
    _fbRemoteLibrary = Signal(dict)  # Firebase Firestore'dan gelen uzak kütüphane güncellemesi
    _fbRemoteCommand = Signal(dict)  # Mobilden Firebase üzerinden gelen uzaktan kumanda komutu
    _fbRemotePlayback = Signal(object)  # Mobilde şu an çalan şarkı bilgisi (dict | None)

    def __init__(self, username: str, paths: AppPaths, settings: dict):
        super().__init__()
        self.username = username
        self.paths = paths
        self.settings = settings

        self.setWindowTitle(f"{APP_DISPLAY_NAME} {APP_VERSION} - {username}")
        self.resize(1250, 780)
        self.setMinimumSize(980, 760)

        # --- Servisler ---
        self.store = PlaylistStore(paths)
        self.store.load()
        self.store.backup_enabled = bool(settings.get("backup_enabled", True))
        self.playback = PlaybackEngine(self.store, paths, settings)
        self.song_radio = SongRadioService(self.store, self.playback, parent=self)
        self.listen = ListenTogether(self.store, self.playback, parent=self)
        self._listen_dialog = None
        self._listen_unread = 0
        self.listen.notice.connect(self._on_status_message)
        self.thumbnails = ThumbnailService(
            settings.get("thumbnail_max_workers"), parent=self,
            disk_cache_dir=paths.cache_dir)
        self.app_updater = AppUpdater(self)
        self._update_manual = False
        self._update_progress = None
        self.app_updater.checkFinished.connect(self._on_app_update_checked)
        self.app_updater.downloadFinished.connect(self._on_app_update_downloaded)
        self.app_updater.downloadFailed.connect(self._on_app_update_failed)
        self.downloads = DownloadManager(self.store, paths, self)
        self.playback.download_manager = self.downloads
        self.downloads.downloadFinished.connect(self._on_download_finished)
        self.downloads.downloadFailed.connect(self._on_download_failed)

        # Özel çevrimdışı indirme klasörü ayarlandıysa uygula
        self._default_cache_dir = paths.cache_dir
        custom_dir = (self.settings.get("custom_cache_dir") or "").strip()
        if custom_dir:
            try:
                os.makedirs(custom_dir, exist_ok=True)
                self.paths.cache_dir = custom_dir
            except OSError as e:
                log.warning("Özel önbellek klasörü kullanılamadı (%s): %s", custom_dir, e)

        # Discord RPC
        client_id = self.settings.get("discord_client_id", DISCORD_CLIENT_ID_DEFAULT)
        self.discord_rpc = DiscordRPCService(
            client_id if self.settings.get("discord_rpc_enabled", True) else "",
            self.playback,
            self,
        )

        # Ekolayzer + Sözler + Karaoke + Masaüstü Widget pencereleri (tek örnek)
        self._eq_window: EqualizerWindow | None = None
        self._lyrics_window: LyricsWindow | None = None
        self._karaoke_view: KaraokeView | None = None
        self._desktop_widget = None

        # Global medya tuşları (ayar açıkken)
        self._media_keys = GlobalMediaKeys(
            lambda: self.playback.toggle_play_pause(),
            self.playback.play_next,
            self.playback.play_previous,
        )
        if settings.get("global_media_keys"):
            self._media_keys.start()

        # Windows medya denetimleri (SMTC): ses açılır penceresi + medya tuşları
        self.smtc: SMTCService | None = None
        if settings.get("smtc_enabled", True) and SMTC_AVAILABLE:
            self._setup_smtc()

        # Ekran Üstü Mini Bildirim / HUD (Gaming Overlay)
        self.hud_overlay = HudOverlay(self.playback, self.thumbnails, self.settings, parent=self)

        # Audifly Connect (QR kodlu yerel telefon web kumandası)
        from mustiefly_qt.services.connect_server import AudiflyConnectService
        self.connect_server = AudiflyConnectService(self.store, self.playback, self.thumbnails, parent=self)

        # Firebase Bulut Senkronizasyonu (PC ↔ Mobil: listeler, beğeniler, çalan durumu)
        from mustiefly_qt.services.firebase_sync import FirebaseSyncService
        self.firebase_sync = FirebaseSyncService()
        self.firebase_sync.configure(
            enabled=bool(settings.get("firebase_sync_enabled", False)),
            email=settings.get("firebase_email", ""),
            uid=settings.get("firebase_uid", ""),
            refresh_token=settings.get("firebase_refresh_token", ""),
        )
        self._fb_last_remote_ts = 0
        self._fb_push_timer = QTimer(self)
        self._fb_push_timer.setSingleShot(True)
        self._fb_push_timer.setInterval(5000)
        self._fb_push_timer.timeout.connect(self._fb_push_library_bg)
        self._fb_pb_timer = QTimer(self)
        self._fb_pb_timer.setSingleShot(True)
        self._fb_pb_timer.setInterval(1500)
        self._fb_pb_timer.timeout.connect(self._fb_push_playback_now_bg)
        self._fb_poll_timer = QTimer(self)
        self._fb_poll_timer.setInterval(25_000)
        self._fb_poll_timer.timeout.connect(self._fb_periodic_sync_bg)
        self._fb_cmd_timer = QTimer(self)
        self._fb_cmd_timer.setInterval(5_000)
        self._fb_cmd_timer.timeout.connect(self._fb_poll_command_bg)
        self._fb_last_cmd_id = ""
        self._fbRemoteLibrary.connect(self._apply_fb_remote_library)
        self._fbRemoteCommand.connect(self._execute_fb_remote_command)
        self._fbRemotePlayback.connect(self._update_mobile_handoff_bar)
        self._mobile_handoff_state: dict | None = None
        self.store.playlistsChanged.connect(self._schedule_fb_push)
        self.playback.telegramCacheChanged.connect(self._schedule_fb_push)
        self.playback.songStarted.connect(lambda *_a: self._schedule_fb_playback_push())
        self.playback.playStateChanged.connect(lambda *_a: self._schedule_fb_playback_push())
        if self.firebase_sync.is_active:
            QTimer.singleShot(3500, self._fb_periodic_sync_bg)
            QTimer.singleShot(4500, lambda: threading.Thread(
                target=self._fb_sync_profile_telegram_bg, daemon=True, name="fb-tg-sync"
            ).start())
            self._fb_poll_timer.start()
            self._fb_cmd_timer.start()

        # --- Merkezi düzen ---
        central = QWidget()
        self.setCentralWidget(central)
        outer = QVBoxLayout(central)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)

        body = QHBoxLayout()
        body.setContentsMargins(0, 0, 0, 0)
        body.setSpacing(0)

        self.sidebar = SidebarWidget(self.store, self.thumbnails, paths)
        body.addWidget(self.sidebar)

        # Sağ kolon: üst çubuk + (görünüm yığını | şu an çalıyor paneli)
        right = QVBoxLayout()
        right.setContentsMargins(0, 0, 0, 0)
        right.setSpacing(0)

        from mustiefly_qt.views.top_bar import TopBar
        self.top_bar = TopBar(username)
        self.top_bar.set_profile_appearance(
            settings.get("profile_avatar_emoji") or "🎧",
            settings.get("profile_avatar_color") or "#FF7A3D",
            settings.get("profile_display_name") or username,
            settings.get("profile_avatar_photo") or "",
        )
        right.addWidget(self.top_bar)

        # Mobilde çalan şarkıyı PC'ye devralma çubuğu (Spotify Connect Handoff)
        self._mobile_handoff_bar = QWidget()
        self._mobile_handoff_bar.setStyleSheet(
            "background: rgba(124, 58, 237, 0.18); "
            "border-bottom: 1px solid rgba(167, 139, 250, 0.3);"
        )
        hb_lay = QHBoxLayout(self._mobile_handoff_bar)
        hb_lay.setContentsMargins(16, 6, 16, 6)
        hb_lay.setSpacing(10)
        self._mobile_handoff_lbl = QLabel("")
        self._mobile_handoff_lbl.setStyleSheet("font-size: 12.5px; font-weight: 600;")
        hb_lay.addWidget(self._mobile_handoff_lbl, stretch=1)
        hb_btn = QPushButton("🖥️  PC'de Devam Et ▶")
        hb_btn.setObjectName("Primary")
        hb_btn.setCursor(Qt.PointingHandCursor)
        hb_btn.setStyleSheet("padding: 4px 12px; font-size: 12px; border-radius: 8px;")
        hb_btn.clicked.connect(self._continue_from_mobile_playback)
        hb_lay.addWidget(hb_btn)
        self._mobile_handoff_bar.hide()
        right.addWidget(self._mobile_handoff_bar)

        content = QHBoxLayout()
        content.setContentsMargins(0, 0, 0, 0)
        content.setSpacing(0)

        # Görünüm yığını: ana sayfa / kütüphane / radyo / keşfet / istatistik / liste grid'i / indirmeler
        self.library_view = LibraryView(self.store, self.playback, self.thumbnails, paths)
        self.home_view = HomeView(self.store, self.playback, self.thumbnails, username)
        self.radio_view = RadioView(self.store, self.playback, settings, self.save_settings)
        self.explore_view = ExploreView(
            self.store, self.playback, self.thumbnails, paths,
            self.settings, self.save_settings)
        self.library_view.smart_rules_provider = lambda: self.settings.get("smart_rules", [])
        self.wrapped_view = WrappedView(self.playback)
        self.mixes_view = MixesView(self.store, self.playback)
        self.mixes_view.openRequested.connect(lambda mid: self.show_smart_list("mix:" + mid))
        self.stats_view = StatsView(self.store, self.playback, self.thumbnails)
        from mustiefly_qt.views.library_grid import LibraryGridView
        self.library_grid = LibraryGridView(self.store, self.playback, self.thumbnails)
        self.downloads_view = DownloadsView(self.downloads, self.store)
        # Ayarlar artık ayrı bir pencere değil — içerik yığınına eklenen
        # bir sayfa. Geri/İptal ve Kaydet önceki sayfaya döner.
        self.settings_view = SettingsView(self.paths, self.settings, self,
                                          store=self.store, thumbnails=self.thumbnails,
                                          telegram_cache=self.playback.telegram_cache)
        self.settings_view.backRequested.connect(self._close_settings_view)
        self.settings_view.saved.connect(self._on_settings_saved)
        self.settings_view.tgSyncDone.connect(
            lambda ok, _m: self.playback.telegramCacheChanged.emit() if ok else None)
        self._tgIncomingSong.connect(self._on_tg_incoming_song)
        self._tgIncomingPlaylist.connect(self._on_tg_incoming_playlist)
        self._tg_poll_busy = False
        self._tg_poll_timer = QTimer(self)
        self._tg_poll_timer.setInterval(20_000)
        self._tg_poll_timer.timeout.connect(self._poll_telegram_incoming_links)
        self._tg_poll_timer.start()
        if self.playback.telegram_cache.is_configured():
            threading.Thread(target=self._startup_telegram_sync, daemon=True).start()
        if self.playback.telegram_cache.is_configured() or self.firebase_sync.is_active:
            # Uygulama kapalıyken dışarıdan atılan Telegram/Firebase isteklerini açılışta hemen (1.5 sn) aktar
            QTimer.singleShot(1500, self._poll_telegram_incoming_links)
        self._pre_settings_index = 0

        self.artist_view = ArtistDetailView(self.store, self.playback, self.thumbnails, parent=self)
        self._pre_artist_index = 0

        from mustiefly_qt.views.profile_view import ProfileView
        self.profile_view = ProfileView(
            username=username,
            store=self.store,
            settings=self.settings,
            firebase_sync=self.firebase_sync,
            save_settings_cb=self.save_settings,
            parent=self,
        )
        self.profile_view.playSongRequested.connect(self._play_single_track)
        self.profile_view.logoutRequested.connect(self._logout_account)
        self.profile_view.profileAppearanceChanged.connect(self.top_bar.set_profile_appearance)
        self.top_bar.profileRequested.connect(self.show_profile_view)
        self.top_bar.roomRequested.connect(self._open_firebase_room)
        self._fb_room_dialog = None

        self.view_stack = QStackedWidget()
        self.view_stack.addWidget(self.home_view)      # index 0
        self.view_stack.addWidget(self.library_view)   # index 1
        self.view_stack.addWidget(self.radio_view)     # index 2
        self.view_stack.addWidget(self.explore_view)   # index 3
        self.view_stack.addWidget(self.stats_view)     # index 4
        self.view_stack.addWidget(self.library_grid)   # index 5
        self.view_stack.addWidget(self.downloads_view)  # index 6
        self.view_stack.addWidget(self.settings_view)   # index 7
        self.view_stack.addWidget(self.mixes_view)      # index 8
        self.view_stack.addWidget(self.wrapped_view)    # index 9
        self.view_stack.addWidget(self.artist_view)     # index 10
        self.view_stack.addWidget(self.profile_view)    # index 11
        content.addWidget(self.view_stack, stretch=1)

        self.now_playing_panel = NowPlayingPanel(self.store, self.playback, self.thumbnails)
        content.addWidget(self.now_playing_panel)

        right.addLayout(content, stretch=1)
        body.addLayout(right, stretch=1)

        outer.addLayout(body, stretch=1)

        _pb_theme = THEMES.get(settings.get("theme"), THEMES[DEFAULT_THEME_KEY])
        self.player_bar = PlayerBar(self.playback, self.thumbnails, accent=_pb_theme.accent)
        outer.addWidget(self.player_bar)

        # Geri Al snackbar'ı — pencerenin altına sabitlenmiş katman
        self.snackbar = UndoSnackbar(self)
        self.snackbar.hide()
        self._undo_menu_action = None  # _build_menu içinde gerçek değere bağlanır
        self._really_quit = False  # tepsiye küçültme açıkken pencere ✕'i tepsiye indirir
        self._recent_errors: list[str] = []
        self._last_error_text = ""
        self._ytdlp_auto_attempted = False

        self._build_menu()
        self._setup_room_indicator()
        self.library_view.roomQueueRequested.connect(self.listen.add_to_room_queue)

        # --- Sistem Tepsisi ---
        self._setup_system_tray()

        # --- Sinyal bağlantıları ---
        self.sidebar.navSelected.connect(self._on_nav_selected)
        self.sidebar.playlistSelected.connect(self.show_playlist_view)
        self.sidebar.menuRequested.connect(self._show_main_menu)
        self.sidebar.settingsRequested.connect(self._open_settings_dialog)
        self.sidebar.equalizerRequested.connect(self._toggle_equalizer_window)
        self.sidebar.lyricsRequested.connect(self._toggle_lyrics_window)
        self.sidebar.miniPlayerRequested.connect(self._toggle_desktop_widget)
        self.sidebar.reportRequested.connect(self.open_diagnostics_dialog)
        self.sidebar.telegramBackupRequested.connect(self._backup_playlist_to_telegram)

        self.top_bar.settingsRequested.connect(self._open_settings_dialog)
        self.top_bar.equalizerRequested.connect(self._toggle_equalizer_window)
        self.top_bar.lyricsRequested.connect(self._toggle_lyrics_window)
        self.top_bar.miniPlayerRequested.connect(self._toggle_desktop_widget)
        self.top_bar.reportRequested.connect(self.open_diagnostics_dialog)
        self.top_bar.statsRequested.connect(self.show_stats_view)
        self.top_bar.wrappedRequested.connect(self.show_wrapped_view)
        self.top_bar.paletteRequested.connect(self.open_command_palette)
        self.top_bar.connectRequested.connect(self.open_connect_dialog)
        self.settings_view.diagnosticsRequested.connect(self.open_diagnostics_dialog)
        self.library_view.addSongRequested.connect(self._open_search_dialog)
        self.store.statusMessage.connect(self._on_status_message)
        self.playback.statusMessage.connect(self._on_status_message)
        self.playback.playError.connect(self.playback.on_play_error)
        self.playback.extractionFailed.connect(self._on_extraction_failed)
        self.playback.songStarted.connect(lambda *_: self.library_view.refresh_current_row_highlight())
        # Şarkı silinince/taşınınca çalan şarkının index'i yeniden çözümlensin
        self.store.playlistsChanged.connect(self.playback.resync_current_index)
        self.playback.playStateChanged.connect(self.now_playing_panel.set_playing_state)
        self.playback.playStateChanged.connect(self.library_view.set_playing_state)

        # Üst çubuk
        self.top_bar.searchSubmitted.connect(
            lambda q: self.open_command_palette(initial_query=q))
        self.top_bar.addSongRequested.connect(self._open_search_dialog)
        self.top_bar.bulkAddRequested.connect(self._open_bulk_add)
        self.top_bar.importYouTubeRequested.connect(
            lambda: import_youtube_playlist(self.store, self))
        self.top_bar.importSpotifyRequested.connect(
            lambda: SpotifyImportDialog.prompt_and_run(
                self.store, self.settings, self.save_settings, self))
        self.top_bar.importM3URequested.connect(
            lambda: import_playlist_m3u(self.store, self))
        self.top_bar.localFilesRequested.connect(
            lambda: pick_and_add_local_files(self.store, self))
        self.top_bar.notificationsClicked.connect(self._open_settings_dialog)

        # Player bar kısayolları + kütüphane grid'i
        self.player_bar.queueRequested.connect(self.show_queue_view)
        self.player_bar.lyricsRequested.connect(self._toggle_lyrics_window)
        self.player_bar.karaokeRequested.connect(self._toggle_karaoke_view)
        self.player_bar.jumpToPlayingRequested.connect(self._jump_to_playing)
        self.player_bar.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.library_grid.openPlaylistRequested.connect(self.show_playlist_view)

        # Şarkı Radyosu bağlantıları
        self.library_view.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.home_view.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.stats_view.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.now_playing_panel.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.explore_view.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.song_radio.radioStarted.connect(lambda pl, _: self.show_playlist_view(pl))
        self.song_radio.autoplayTriggered.connect(lambda pl, _: self.show_playlist_view(pl))

        # "Şu An Çalıyor" panelini kapat/aç (ayarda kalıcı)
        self.now_playing_panel.collapseRequested.connect(self._hide_now_playing_panel)
        self.now_playing_panel.lyrics_btn.clicked.connect(self._toggle_lyrics_window)
        self.now_playing_panel.karaokeRequested.connect(self._toggle_karaoke_view)
        self.now_playing_panel.visualizerModeChanged.connect(self._on_visualizer_mode_changed)
        self.now_playing_panel.visualizerPaletteChanged.connect(self._on_visualizer_palette_changed)
        self.top_bar.panelToggleClicked.connect(self._show_now_playing_panel)
        self._apply_visualizer_settings()

        # Sanatçı ve Albüm Detay Görünümü
        self.artist_view.backRequested.connect(self._close_artist_view)
        self.artist_view.playSongRequested.connect(self._play_single_track)
        self.artist_view.startRadioRequested.connect(self.song_radio.start_radio_for_song)
        self.player_bar.artistClicked.connect(self.open_artist_page)
        self.now_playing_panel.artistClicked.connect(self.open_artist_page)
        self.library_view.artistRequested.connect(self.open_artist_page)
        self.explore_view.artistRequested.connect(self.open_artist_page)
        self.home_view.artistRequested.connect(self.open_artist_page)
        self.home_view.roomQueueRequested.connect(self.listen.add_to_room_queue)
        self.home_view.searchRequested.connect(self._open_search_dialog)
        self.home_view.importSpotifyRequested.connect(
            lambda: SpotifyImportDialog.prompt_and_run(
                self.store, self.settings, self.save_settings, self))
        self.home_view.exploreRequested.connect(self.show_explore_view)
        self.stats_view.artistRequested.connect(self.open_artist_page)
        if not settings.get("now_playing_panel_visible", True):
            self.now_playing_panel.hide()
            self.top_bar.set_panel_toggle_visible(True)

        # Ana Sayfa yönlendirmeleri
        self.home_view.openPlaylistRequested.connect(self.show_playlist_view)
        self.home_view.openLikedRequested.connect(self.show_liked_view)
        self.home_view.playShuffledRequested.connect(self._play_shuffled_from_home)

        # Dinamik tema: çalan şarkının kapağından vurgu rengi
        base_theme = THEMES.get(settings.get("theme"), THEMES[DEFAULT_THEME_KEY])
        self._current_accent = base_theme.accent
        apply_dark_titlebar(self, dark=is_dark_theme(settings.get("theme")))
        # Tüm uygulamanın QSS'ini yeniden kurmak pahalıdır: şarkı değişimini
        # bloklamasın diye ertelenir ve art arda tetiklenmeler tek işe iner.
        self._accent_timer = QTimer(self)
        self._accent_timer.setSingleShot(True)
        self._accent_timer.setInterval(400)
        self._accent_timer.timeout.connect(self._apply_dynamic_accent)
        self.playback.songStarted.connect(lambda *_: self._accent_timer.start())
        if self.thumbnails is not None:
            # Yalnız ÇALAN şarkının kapağı indiyse rengi tazele (eskiden her
            # thumbnail için görüntü analizi + QSS yenilemesi yapılıyordu)
            self.thumbnails.thumbnailReady.connect(self._on_thumb_for_accent)

        # Arka plan güncelleme kontrolü bildirimi (thread → GUI)
        self.updateNotice.connect(self._on_status_message)
        self.updateNotice.connect(self.top_bar.set_notification)

        # Snackbar geri alma ve hata raporlama
        self.snackbar.undoClicked.connect(self._perform_undo)
        self.snackbar.reportClicked.connect(self.open_diagnostics_dialog)
        self.store.undoAvailable.connect(self._on_undo_available)

        if self.settings.get("language", "tr") != "tr":
            apply_language(self.settings["language"])
            translate_widget(self)

        self.show_home_view()
        self._select_nav_silent("home")
        self.statusBar().showMessage(f"Hoş geldin, {username}!", 4000)

        # --- Oturum geri yükleme (kaldığın liste/şarkı açılışta yüklü gelir) ---
        self._restore_last_session()

    # --- Ayar kaydı (radyo favorileri, Spotify refresh token vb. için ortak yol) ---
    def save_settings(self):
        from mustiefly_qt.auth.service import save_settings_for
        return save_settings_for(self.paths, self.settings)

    # --- Oturum geri yükleme ---
    def _restore_last_session(self):
        if not self.settings.get("restore_session", True):
            return
        session = self.settings.get("last_session")
        if not isinstance(session, dict) or not session.get("playlist"):
            return
        if not self.playback.restore_session(session):
            return
        playlist = session["playlist"]
        if playlist in self.store.playlists and playlist != self.store.active_playlist:
            self.store.switch_playlist(playlist)
        self.show_playlist_view(playlist)
        # Nav vurgusu "home"da kaldı; hepsini temizle (liste görünümü aktif)
        for btn in self.sidebar._nav_buttons.values():
            btn.setProperty("active", "false")
            btn.style().unpolish(btn)
            btn.style().polish(btn)
        pos_ms = int(session.get("position_ms") or 0)
        from mustiefly_qt.helpers.constants import format_time
        extra = f" Kaldığın yerden ({format_time(pos_ms)}) sürer." if pos_ms > 5000 else ""
        self.statusBar().showMessage(
            f"Son dinlediğin şarkı yüklendi — ▶ ile devam et.{extra}", 8000)

    # --- İndirme yöneticisi bildirimleri ---
    def _on_download_finished(self, song: dict, _path: str, already_cached: bool):
        if not already_cached:
            self._on_status_message(
                f"⬇ '{song.get('title', '?')}' çevrimdışı indirildi.", "success")

    def _on_download_failed(self, song: dict, error: str):
        if "İptal" in error:
            self._on_status_message(
                f"⛔ '{song.get('title', '?')}' indirmesi iptal edildi.", "info")
        else:
            self._on_status_message(
                f"❌ İndirme başarısız: {song.get('title', '?')} — İndirmeler "
                "sayfasından tekrar deneyebilirsin.", "error")

    # --- SMTC (Windows medya denetimleri) olayları ---
    def _setup_smtc(self):
        """SMTC servisini kurar ve sinyalleri bağlar. Kurulum başarısızsa None.
        Sinyaller tek sefer bağlanır; lambdalar çağrı anında self.smtc'ye
        baktığı için kapat-aç döngüsünde çift bağlantı/çalışma olmaz."""
        first_setup = not getattr(self, "_smtc_signals_bound", False)
        try:
            self.smtc = SMTCService(self)
            self.smtc.buttonPressed.connect(self._on_smtc_button)
            self.smtc.start(int(self.winId()))
            if first_setup:
                self._smtc_signals_bound = True
                self.playback.songStarted.connect(self._on_smtc_song_started)
                self.playback.radioStarted.connect(self._on_smtc_radio_started)
                self.playback.playStateChanged.connect(
                    lambda playing: self.smtc.update_status(playing)
                    if self.smtc else None)
                self.playback.positionChanged.connect(
                    lambda cur, tot: self.smtc.update_position(cur, tot)
                    if self.smtc else None)
        except Exception as e:
            log.error("%s %s", "SMTC kurulamadı:", e)
            self.smtc = None

    def _on_smtc_button(self, name: str):
        if name == "play":
            self.playback.toggle_play_pause()
        elif name == "pause":
            self.playback.pause()
        elif name == "next":
            self.playback.play_next()
        elif name == "previous":
            self.playback.play_previous()
        elif name == "stop":
            self.playback.pause()

    def _on_smtc_song_started(self, _playlist_name, _index, song, _is_offline):
        if self.smtc is None:
            return
        pil = self.thumbnails.pil_for(song) if self.thumbnails else None
        thumb_url = None if pil is not None else song.get("thumbnail")
        self.smtc.update_metadata(song.get("title", ""), song.get("uploader", ""),
                                  thumb_url=thumb_url, thumb_pil=pil)
        self.smtc.update_status(True)

    def _on_smtc_radio_started(self, station: dict):
        if self.smtc is None:
            return
        self.smtc.update_metadata(station.get("name", "Radyo"),
                                  station.get("country") or "Canlı Yayın")
        self.smtc.update_status(True)

    # --- Sistem Tepsisi ---
    def _setup_system_tray(self):
        self.tray_icon = QSystemTrayIcon(build_icon(), self)   # ikonsuz tepsi simgesi gösterilmez
        self.tray_icon.setToolTip(APP_DISPLAY_NAME)
        tray_menu = QMenu()

        play_action = tray_menu.addAction("▶ Oynat / Duraklat")
        play_action.triggered.connect(self.playback.toggle_play_pause)

        next_action = tray_menu.addAction("⏭ Sonraki Şarkı")
        next_action.triggered.connect(self.playback.play_next)

        tray_menu.addSeparator()

        show_action = tray_menu.addAction("Göster")
        show_action.triggered.connect(self._restore_from_tray)

        quit_action = tray_menu.addAction("Çıkış")
        quit_action.triggered.connect(self._quit_app)

        self.tray_icon.setContextMenu(tray_menu)
        self.tray_icon.show()
        self.tray_icon.activated.connect(self._on_tray_activated)

    def _restore_from_tray(self):
        if self._desktop_widget is not None and self._desktop_widget.isVisible():
            self._desktop_widget.close()
        self.showNormal()
        self.activateWindow()

    def _on_tray_activated(self, reason):
        if reason == QSystemTrayIcon.DoubleClick:
            if self.isHidden() or self.isMinimized():
                self._restore_from_tray()
            else:
                self.hide()

    def changeEvent(self, event):
        if event.type() == event.Type.WindowStateChange:
            is_min = bool(self.windowState() & Qt.WindowMinimized)
            # Ayar açıksa küçültünce tepsiye iner (pencere listeden kaybolur,
            # müzik tepsi ikonu üzerinden çalmaya devam eder).
            if is_min and self.settings.get("minimize_to_tray"):
                self.hide()
            # Görev çubuğuna küçültüldüğünde görünmeyen animasyonları (plak, spektrum, dalga)
            # duraklat; geri büyütüldüğünde devam ettir (arka planda %0 GUI CPU kullanımı).
            active_anim = not is_min and bool(getattr(self.playback, "is_playing", False))
            if hasattr(self, "now_playing_panel"):
                self.now_playing_panel.set_playing_state(active_anim)
            if hasattr(self, "player_bar") and hasattr(self.player_bar, "waveform_strip"):
                self.player_bar.waveform_strip.set_playing(active_anim)
        super().changeEvent(event)

    def _quit_app(self):
        """Tepsi menüsündeki 'Çıkış' — minimize_to_tray açıkken bile gerçekten kapatır."""
        self._really_quit = True
        if hasattr(self, "_fb_push_timer"):
            self._fb_push_timer.stop()
        if hasattr(self, "_fb_pb_timer"):
            self._fb_pb_timer.stop()
        if hasattr(self, "_fb_poll_timer"):
            self._fb_poll_timer.stop()
        if hasattr(self, "_fb_cmd_timer"):
            self._fb_cmd_timer.stop()
        if hasattr(self, "firebase_sync") and self.firebase_sync is not None:
            self.firebase_sync.close()
        if hasattr(self, "_tg_poll_timer"):
            self._tg_poll_timer.stop()
        self.close()

    # --- Masaüstü Şeffaf Widget Modu: açıkken ana pencere gizlenir ---
    def _toggle_desktop_widget(self):
        """Rainmeter tarzı şeffaf masaüstü müzik widget'ını açar/kapatır."""
        if self._desktop_widget is not None and self._desktop_widget.isVisible():
            self._desktop_widget.close()
            return
        if self._desktop_widget is None:
            from mustiefly_qt.views.desktop_widget import DesktopWidget
            self._desktop_widget = DesktopWidget(
                self.playback, self.thumbnails, self.settings, self.save_settings,
            )
            self._desktop_widget.closed.connect(self._on_desktop_widget_closed)
        self.hide()
        self._desktop_widget.show()
        self._desktop_widget.raise_()

    def _on_desktop_widget_closed(self):
        if self.isHidden() and not self._really_quit:
            self.showNormal()
            self.activateWindow()

    # --- "Şu An Çalıyor" panelini kapat/aç ---
    def _hide_now_playing_panel(self):
        self.now_playing_panel.hide()
        self.settings["now_playing_panel_visible"] = False
        self.top_bar.set_panel_toggle_visible(True)
        self.save_settings()

    def _show_now_playing_panel(self):
        self.now_playing_panel.show()
        self.settings["now_playing_panel_visible"] = True
        self.top_bar.set_panel_toggle_visible(False)
        self.save_settings()

    def _jump_to_playing(self):
        """Çalan şarkının listesini açıp satırına kaydırır."""
        pp = self.playback.playing_playlist
        if pp is None:
            self._on_status_message("Henüz bir şarkı çalmıyor.", "info")
            return
        self.show_playlist_view(pp)
        if not self.library_view.scroll_to_playing():
            self._on_status_message(
                "Çalan şarkı bu listede artık görünmüyor (silinmiş olabilir).", "warning")

    # --- Klavye kısayolları (metin kutusuna yazarken tetiklenmez) ---
    def keyPressEvent(self, event):  # noqa: N802
        # Ctrl+F ve Ctrl+K kısayolları her koşulda çalışır
        if event.modifiers() & Qt.ControlModifier:
            if event.key() == Qt.Key_F:
                self.top_bar.search_edit.setFocus()
                self.top_bar.search_edit.selectAll()
                event.accept()
                return
            elif event.key() == Qt.Key_K:
                self.open_command_palette()
                event.accept()
                return
        fw = self.focusWidget()
        if isinstance(fw, (QLineEdit, QTextEdit, QPlainTextEdit, QComboBox, QSpinBox)):
            super().keyPressEvent(event)
            return
        key = event.key()
        if key == Qt.Key_Space:
            self.playback.toggle_play_pause()
        elif key == Qt.Key_N:
            self.playback.play_next()
        elif key == Qt.Key_P:
            self.playback.play_previous()
        elif key == Qt.Key_Right:
            cur_t = max(0, int(self.playback.player.get_time() or 0)) if self.playback.player else 0
            self.playback.seek(cur_t + 10000)
        elif key == Qt.Key_Left:
            cur_t = max(0, int(self.playback.player.get_time() or 0)) if self.playback.player else 0
            self.playback.seek(max(0, cur_t - 10000))
        elif key == Qt.Key_Up:
            self.playback.change_volume(min(100, int(self.settings.get("_volume", 80)) + 5))
        elif key == Qt.Key_Down:
            self.playback.change_volume(max(0, int(self.settings.get("_volume", 80)) - 5))
        elif key == Qt.Key_F11:
            self._toggle_karaoke_view()
        elif key == Qt.Key_V:
            self.playback.toggle_vocal_remover()
        elif key == Qt.Key_G:
            self._cycle_visualizer_mode()
        else:
            super().keyPressEvent(event)

    # --- Menü (Hamburger / Açılır Menü — klasik Windows menü çubuğu gizlenir) ---
    def _show_main_menu(self):
        if hasattr(self, "_main_popup_menu") and hasattr(self.sidebar, "menu_btn"):
            pos = self.sidebar.menu_btn.mapToGlobal(self.sidebar.menu_btn.rect().bottomLeft())
            self._main_popup_menu.exec(pos)

    def _build_menu(self):
        menu_bar: QMenuBar = self.menuBar()
        menu_bar.setVisible(False)

        self._main_popup_menu = QMenu(self)

        app_menu = self._main_popup_menu.addMenu(APP_DISPLAY_NAME)
        karaoke_action = app_menu.addAction("🎤 Canlı Karaoke / Tam Ekran")
        karaoke_action.setShortcut("F11")
        karaoke_action.triggered.connect(self._toggle_karaoke_view)
        self.addAction(karaoke_action)
        widget_action = app_menu.addAction("🖥️ Masaüstü Şeffaf Widget'ı")
        widget_action.setShortcut("Ctrl+M")
        widget_action.triggered.connect(self._toggle_desktop_widget)
        self.addAction(widget_action)
        palette_action = app_menu.addAction("⚡ Spotlight & Komut Paleti…")
        palette_action.setShortcut("Ctrl+K")
        palette_action.triggered.connect(self.open_command_palette)
        self.addAction(palette_action)
        settings_action = app_menu.addAction("⚙ Ayarlar")
        settings_action.triggered.connect(self._open_settings_dialog)
        app_menu.addSeparator()
        exit_action = app_menu.addAction("Çıkış")
        exit_action.triggered.connect(self._quit_app)   # tepsiye küçült açıkken de gerçekten kapatır

        tools_menu = self._main_popup_menu.addMenu("Araçlar")

        listen_action = tools_menu.addAction("👥 Birlikte Dinle…")
        listen_action.triggered.connect(self._open_listen_together)
        self.listen.stateChanged.connect(lambda st: listen_action.setText(
            "👥 Birlikte Dinle (odadasın)…" if st == "connected" else "👥 Birlikte Dinle…"))
        update_action = tools_menu.addAction("🔄 Güncellemeleri Denetle…")
        update_action.triggered.connect(lambda: self.check_for_app_update(manual=True))
        data_dir_action = tools_menu.addAction("📁 Veri Klasörünü Aç")
        data_dir_action.triggered.connect(self._open_data_dir)
        tools_menu.addSeparator()

        bulk_action = tools_menu.addAction("📥 Toplu Şarkı Ekle…")
        bulk_action.triggered.connect(self._open_bulk_add)

        spotify_action = tools_menu.addAction("🎧 Spotify Playlist İçe Aktar…")
        spotify_action.triggered.connect(
            lambda: SpotifyImportDialog.prompt_and_run(
                self.store, self.settings, self.save_settings, self))

        youtube_action = tools_menu.addAction("▶ YouTube Playlist İçe Aktar…")
        youtube_action.triggered.connect(
            lambda: import_youtube_playlist(self.store, self))

        m3u_import_action = tools_menu.addAction("📂 M3U İçe Aktar…")
        m3u_import_action.triggered.connect(
            lambda: import_playlist_m3u(self.store, self))

        m3u_export_action = tools_menu.addAction("📤 Aktif Listeyi M3U Olarak Dışa Aktar…")
        m3u_export_action.triggered.connect(
            lambda: export_playlist_m3u_dialog(self.store, self.store.active_playlist, self))

        local_files_action = tools_menu.addAction("💽 Bilgisayardan Ses Dosyası Ekle…")
        local_files_action.triggered.connect(
            lambda: pick_and_add_local_files(self.store, self))

        tools_menu.addSeparator()

        backup_action = tools_menu.addAction("💾 Tüm Kütüphaneyi Yedekle…")
        backup_action.triggered.connect(
            lambda: export_library_dialog(self.store, self, self.settings))

        restore_backup_action = tools_menu.addAction("📂 Yedekten Geri Yükle…")
        restore_backup_action.triggered.connect(self._restore_from_backup)

        duplicates_action = tools_menu.addAction("🧹 Yinelenen Şarkı Bulucu…")
        duplicates_action.triggered.connect(self._open_duplicate_finder)

        connect_action = tools_menu.addAction("📱 Audifly Connect (Telefon Kumandası)…")
        connect_action.triggered.connect(self.open_connect_dialog)

        polisher_action = tools_menu.addAction("✨ Kütüphane Parlatıcı (Başlık & Etiket Temizle)…")
        polisher_action.triggered.connect(self.open_library_polisher)

        card_action = tools_menu.addAction("🖼️ Şarkı Sözü Kartı Oluştur (PNG)…")
        card_action.triggered.connect(self.open_lyric_card_dialog)

        undo_action = tools_menu.addAction("↩ Geri Al")
        undo_action.setShortcut("Ctrl+Z")
        undo_action.triggered.connect(self._perform_undo)
        self.addAction(undo_action)
        self._undo_menu_action = undo_action

        eq_menu_item = self._main_popup_menu.addMenu("Ses")
        equalizer_action = eq_menu_item.addAction("🎚 Ekolayzer…")
        equalizer_action.triggered.connect(self._toggle_equalizer_window)

        from mustiefly_qt.services.sound_modes import SOUND_MODE_ORDER, SOUND_MODES, apply_sound_mode
        sm_submenu = eq_menu_item.addMenu("🎧 Ses Efekt Modları")
        for sm_key in SOUND_MODE_ORDER:
            m = SOUND_MODES[sm_key]
            sm_act = sm_submenu.addAction(f"{m.icon} {m.label} ({m.rate:.2f}x)")
            sm_act.triggered.connect(
                lambda _c=False, k=sm_key: (apply_sound_mode(self.playback, k), self.save_settings())
            )

        vocal_action = eq_menu_item.addAction("🎙️ Vokal Ayırma / Enstrümantal Mod")
        vocal_action.setShortcut("V")
        vocal_action.setCheckable(True)
        vocal_action.setChecked(self.playback.vocal_remover_enabled)
        vocal_action.triggered.connect(self.playback.toggle_vocal_remover)
        self.playback.vocalRemoverChanged.connect(vocal_action.setChecked)
        self.addAction(vocal_action)

        viz_action = eq_menu_item.addAction("🌊 Görselleştirici Modunu Değiştir")
        viz_action.setShortcut("G")
        viz_action.triggered.connect(self._cycle_visualizer_mode)
        self.addAction(viz_action)

        lyrics_action = eq_menu_item.addAction("🎤 Sözler Paneli…")
        lyrics_action.triggered.connect(self._toggle_lyrics_window)

        help_menu = self._main_popup_menu.addMenu("Yardım")
        report_action = help_menu.addAction("🩺 Sorun Bildir / Tanılama Raporu…")
        report_action.triggered.connect(self.open_diagnostics_dialog)
        logs_action = help_menu.addAction("📁 Kayıt Klasörünü Aç")
        logs_action.triggered.connect(self._open_logs_dir)
        help_menu.addSeparator()
        help_update_action = help_menu.addAction("🔄 Güncellemeleri Denetle…")
        help_update_action.triggered.connect(lambda: self.check_for_app_update(manual=True))

    # --- Navigasyon / görünüm yönetimi ---
    def _select_nav_silent(self, key: str):
        """Sidebar buton görselini kod tarafından senkronlar (sinyal tetiklemeden)."""
        if hasattr(self.sidebar, "set_active_nav"):
            self.sidebar.set_active_nav(key)
        else:
            for k, btn in self.sidebar._nav_buttons.items():
                btn.setProperty("active", "true" if k == key else "false")
                btn.style().unpolish(btn)
                btn.style().polish(btn)

    def _revert_unsaved_settings_preview(self):
        old_theme = getattr(self, "_settings_was_theme", None)
        if old_theme and self.settings.get("theme") != old_theme:
            self.settings["theme"] = old_theme
            self._reset_accent()
            if self.settings.get("dynamic_theme", True):
                self._apply_dynamic_accent()
        old_lang = getattr(self, "_settings_was_lang", None)
        if old_lang and self.settings.get("language") != old_lang:
            self.settings["language"] = old_lang
            apply_language(old_lang)

    def _switch_view(self, index: int):
        widget = self.view_stack.widget(index)
        if (self.view_stack.currentWidget() is getattr(self, "settings_view", None)
                and widget is not self.settings_view):
            self._revert_unsaved_settings_preview()
        self.view_stack.setCurrentIndex(index)
        if widget is None:
            return
        prev_anim = getattr(self, "_fade_anim", None)
        if prev_anim is not None:
            self._fade_anim = None
            try:
                prev_anim.stop()
            except RuntimeError:
                pass
        old = getattr(self, "_fade_widget", None)
        if old is not None:
            self._fade_widget = None
            try:
                old.setGraphicsEffect(None)
            except RuntimeError:
                pass  # widget bu arada yok edildi
        # Yumuşak geçiş: 150ms fade. Ağır kaydırılabilir görünümlerde (şarkı listesi,
        # keşfet, ana sayfa, sanatçı, ayarlar) tam ekran CPU compositing takılma yaptığı
        # için anında geçiş yapılır.
        heavy_views = {
            getattr(self, "library_view", None),
            getattr(self, "explore_view", None),
            getattr(self, "home_view", None),
            getattr(self, "artist_view", None),
            getattr(self, "settings_view", None),
        }
        if widget in heavy_views:
            return
        self._fade_widget = widget
        effect = QGraphicsOpacityEffect(widget)
        widget.setGraphicsEffect(effect)
        anim = QPropertyAnimation(effect, b"opacity", self)
        anim.setDuration(150)
        anim.setStartValue(0.0)
        anim.setEndValue(1.0)

        def _cleanup_fade():
            if getattr(self, "_fade_anim", None) is anim:
                self._fade_anim = None
                self._fade_widget = None
                try:
                    widget.setGraphicsEffect(None)
                except RuntimeError:
                    pass

        anim.finished.connect(_cleanup_fade)
        self._fade_anim = anim  # GC'ye yenilmesin
        anim.start(QAbstractAnimation.DeletionPolicy.DeleteWhenStopped)

    def show_home_view(self):
        self._refresh_home_recent()
        self._switch_view(0)

    def show_playlist_view(self, name: str):
        self.library_view.show_playlist(name)
        self._switch_view(1)

    def show_liked_view(self):
        self.library_view.show_liked()
        self._switch_view(1)

    def show_queue_view(self):
        self.library_view.show_queue()
        self._switch_view(1)

    def show_radio_view(self):
        self._switch_view(2)

    def show_explore_view(self):
        self._switch_view(3)

    def show_stats_view(self):
        if getattr(self.stats_view, "_dirty", True):
            self.stats_view.refresh()
        self._switch_view(4)

    def show_library_grid(self):
        if getattr(self.library_grid, "_dirty", True):
            self.library_grid.refresh()
        self._switch_view(5)

    def show_downloads_view(self):
        self.downloads_view.refresh()
        self._switch_view(6)

    def show_wrapped_view(self):
        self.wrapped_view.refresh()
        self._switch_view(9)

    def show_mixes_view(self):
        self.mixes_view.refresh()
        self._switch_view(8)

    def show_smart_rules_dialog(self):
        dlg = SmartRulesDialog(self.settings, self.save_settings, self)
        dlg.openRequested.connect(lambda name: self.show_smart_list("rule:" + name))
        dlg.exec()
        dlg.deleteLater()

    def show_smart_list(self, mode: str):
        self.library_view.show_smart(mode)
        self._switch_view(1)

    def open_artist_page(self, artist_name: str, browse_id: str = ""):
        clean = artist_name.strip() if artist_name else ""
        if not clean:
            return
        if self.view_stack.currentWidget() is not self.artist_view:
            self._pre_artist_index = self.view_stack.currentIndex()
            self._pre_artist_playlist = getattr(self.library_view, "_last_playlist_name", None) or self.store.active_playlist
        self.artist_view.show_artist(clean, browse_id)
        self._switch_view(10)

    def open_album_page(self, browse_id: str, title: str = "", artist: str = ""):
        if not browse_id:
            return
        if self.view_stack.currentWidget() is not self.artist_view:
            self._pre_artist_index = self.view_stack.currentIndex()
            self._pre_artist_playlist = getattr(self.library_view, "_last_playlist_name", None) or self.store.active_playlist
        self.artist_view.show_album(browse_id, title, artist)
        self._switch_view(10)

    def _close_artist_view(self):
        prev = getattr(self, "_pre_artist_index", 0)
        self._switch_view(prev)
        index_to_nav = {
            0: "home",
            1: "library" if getattr(self.library_view, "_mode", "playlist") == "playlist" else getattr(self.library_view, "_mode", "liked"),
            2: "radio",
            3: "explore",
            4: "stats",
            5: "library",
            6: "downloads",
            8: "mixes",
            9: "wrapped",
        }
        self._select_nav_silent(index_to_nav.get(prev, "home"))
        if prev == 1 and hasattr(self, "library_view"):
            if getattr(self.library_view, "_mode", "playlist") == "playlist":
                pl = getattr(self, "_pre_artist_playlist", None) or self.store.active_playlist
                if pl and pl in self.store.playlists:
                    self.library_view.show_playlist(pl)

    def _play_single_track(self, song: dict):
        if not song:
            return
        url = song.get("webpage_url")
        target = self.store.active_playlist or (list(self.store.playlists.keys())[0] if self.store.playlists else "Varsayılan")
        if target not in self.store.playlists:
            self.store.playlists[target] = []
        existing_idx = next(
            (i for i, s in enumerate(self.store.playlists.get(target, [])) if s.get("webpage_url") == url),
            -1,
        )
        if existing_idx >= 0:
            self.playback.play_song_at_index(target, existing_idx)
        else:
            self.store.add_song(target, song)
            new_idx = len(self.store.playlists[target]) - 1
            self.playback.play_song_at_index(target, new_idx)

    def _refresh_home_recent(self):
        try:
            self.home_view.refresh()
        except Exception:
            pass  # ana sayfa yenilemesi kritik değil

    def _play_shuffled_from_home(self):
        import random
        candidates = [(name, songs) for name, songs in self.store.playlists.items() if songs]
        if not candidates:
            self._on_status_message("Karışık çalmak için önce bir şarkı eklemelisin.", "warning")
            return
        self.playback.enable_shuffle()
        name, songs = random.choice(candidates)
        index = random.randrange(len(songs))
        self.store.switch_playlist(name)
        self.playback.play_song_at_index(name, index)

    def _on_nav_selected(self, key: str):
        routes = {
            "home": self.show_home_view,
            "liked": self.show_liked_view,
            "queue": self.show_queue_view,
            "downloads": self.show_downloads_view,
            "radio": self.show_radio_view,
            "explore": self.show_explore_view,
            "library": self.show_library_grid,
            "most_played": lambda: self.show_smart_list("most_played"),
            "recent": lambda: self.show_smart_list("recent"),
            "new_added": lambda: self.show_smart_list("new_added"),
            "mixes": self.show_mixes_view,
            "wrapped": self.show_wrapped_view,
            "fav_artists": lambda: self.show_smart_list("fav_artists"),
            "forgotten": lambda: self.show_smart_list("forgotten"),
            "smart_rules": self.show_smart_rules_dialog,
            "stats": self.show_stats_view,
            "profile": self.show_profile_view,
        }
        handler = routes.get(key)
        if handler:
            handler()

    def show_profile_view(self):
        self.profile_view.refresh()
        self.profile_view.pull_from_cloud()
        self.view_stack.setCurrentWidget(self.profile_view)

    def _logout_account(self):
        from mustiefly_qt.auth.service import logout_current_user
        logout_current_user()
        self._really_quit = True
        self.close()

    # --- Dinamik tema (kapak → vurgu rengi) ---
    def _on_thumb_for_accent(self, key: str):
        pl_name = self.playback.playing_playlist
        songs = self.store.playlists.get(pl_name) if pl_name else None
        idx = self.playback.current_index
        if songs and 0 <= idx < len(songs) and songs[idx].get("webpage_url") == key:
            self._accent_timer.start()

    def _apply_dynamic_accent(self):
        if not self.settings.get("dynamic_theme", True):
            return
        pl_name = self.playback.playing_playlist
        songs = self.store.playlists.get(pl_name) if pl_name else None
        idx = self.playback.current_index
        if not songs or not (0 <= idx < len(songs)) or self.thumbnails is None:
            return
        img = self.thumbnails.pil_for(songs[idx])
        if img is None:  # thumbnail henüz inmedi; thumbnailReady tekrar tetikler
            return
        color = dominant_accent_color(img)
        if not color or color == self._current_accent:
            return
        self._set_accent(color)

    def _set_accent(self, color: str):
        self._current_accent = color
        base = THEMES.get(self.settings.get("theme"), THEMES[DEFAULT_THEME_KEY])
        t = replace(base, accent=color, accent_dark=shade_color(color, 0.18))
        QApplication.instance().setStyleSheet(build_qss(t))
        apply_dark_titlebar(self, dark=is_dark_theme(self.settings.get("theme")))
        if hasattr(self, "player_bar"):
            self.player_bar.waveform_strip.set_accent(color)
            self.player_bar.set_accent(color)  # YENİ: time_slider / volume_slider
        if hasattr(self, "now_playing_panel"):
            self.now_playing_panel.set_accent(color)

    def _cycle_visualizer_mode(self):
        from mustiefly_qt.widgets.audio_visualizer import MODE_LABELS
        if hasattr(self, "now_playing_panel") and hasattr(self.now_playing_panel, "visualizer"):
            new_mode = self.now_playing_panel.visualizer.cycle_mode(include_off=False)
        else:
            new_mode = "bars"
        self._on_visualizer_mode_changed(new_mode)
        label = MODE_LABELS.get(new_mode, new_mode)
        self._on_status_message(f"🌊 Görselleştirici: {label}", "info")

    def _on_visualizer_mode_changed(self, mode: str):
        self.settings["visualizer_mode"] = mode
        if hasattr(self, "now_playing_panel"):
            self.now_playing_panel.set_visualizer_mode(mode)
        if self._karaoke_view is not None and hasattr(self._karaoke_view, "visualizer"):
            self._karaoke_view.visualizer.set_mode(mode)
            self._karaoke_view._update_viz_btn_ui()
        if self._desktop_widget is not None and hasattr(self._desktop_widget, "visualizer"):
            self._desktop_widget.visualizer.set_mode(mode)
        self.save_settings()

    def _on_visualizer_palette_changed(self, palette: str):
        self.settings["visualizer_palette"] = palette
        if hasattr(self, "player_bar") and hasattr(self.player_bar, "waveform_strip"):
            self.player_bar.waveform_strip.set_palette(palette)
        if self._karaoke_view is not None and hasattr(self._karaoke_view, "visualizer"):
            self._karaoke_view.visualizer.set_palette(palette)
        if self._desktop_widget is not None and hasattr(self._desktop_widget, "visualizer"):
            self._desktop_widget.visualizer.set_palette(palette)
        self.save_settings()

    def _apply_visualizer_settings(self):
        enabled = bool(self.settings.get("visualizer_enabled", True))
        mode = self.settings.get("visualizer_mode", "bars")
        palette = self.settings.get("visualizer_palette", "dynamic")
        if hasattr(self, "now_playing_panel"):
            self.now_playing_panel.set_visualizer_enabled(enabled)
            self.now_playing_panel.set_visualizer_mode(mode)
            self.now_playing_panel.set_visualizer_palette(palette)
        if hasattr(self, "player_bar") and hasattr(self.player_bar, "waveform_strip"):
            self.player_bar.waveform_strip.set_enabled_state(enabled)
            self.player_bar.waveform_strip.set_palette(palette)
        if self._karaoke_view is not None and hasattr(self._karaoke_view, "visualizer"):
            self._karaoke_view.visualizer.set_mode(mode if enabled else "off")
            self._karaoke_view.visualizer.set_palette(palette)
            self._karaoke_view._update_viz_btn_ui()
        if self._desktop_widget is not None and hasattr(self._desktop_widget, "visualizer"):
            self._desktop_widget.visualizer.set_mode(mode if enabled else "off")
            self._desktop_widget.visualizer.set_palette(palette)

    def _reset_accent(self):
        """Dinamik tema kapatıldığında / tema değiştiğinde temel renge döner."""
        base = THEMES.get(self.settings.get("theme"), THEMES[DEFAULT_THEME_KEY])
        self._set_accent(base.accent)

    # --- Diyaloglar ---
    def _open_search_dialog(self, initial_query: str = ""):
        dialog = SearchDialog(self.store, self.playback, self,
                              initial_query=initial_query, thumbnails=self.thumbnails)
        dialog.exec()
        dialog.deleteLater()  # parent'lı diyalog kapanınca da yaşar; sinyal bağlantıları birikmesin

    def _open_data_dir(self):
        """Hesap, ayar ve kütüphane dosyalarının bulunduğu klasörü gösterir."""
        QDesktopServices.openUrl(QUrl.fromLocalFile(self.paths.dir))

    def _open_logs_dir(self):
        QDesktopServices.openUrl(QUrl.fromLocalFile(self.paths.logs_dir))

    def open_diagnostics_dialog(self):
        """Sorun Bildir / Tanılama Raporu penceresini açar."""
        from mustiefly_qt.views.diagnostics_dialog import DiagnosticsDialog
        dlg = DiagnosticsDialog(
            self.paths.logs_dir,
            error_text=self._last_error_text,
            recent_errors=self._recent_errors,
            parent=self,
        )
        dlg.exec()
        dlg.deleteLater()

    def _on_extraction_failed(self, error_text: str):
        """YouTube çıkarımı hata verdiğinde (yt-dlp eski olabilir) bir kez arka planda
        güncelleme dener; böylece yeni kurulum beklemeden sorun kendi kendine çözülür."""
        self._last_error_text = error_text
        if self._ytdlp_auto_attempted or not self.settings.get("auto_ytdlp_update", True):
            return
        self._ytdlp_auto_attempted = True
        import threading

        def worker():
            try:
                from mustiefly_qt.helpers.updates import installed_version, run_update, update_available
                has_new, inst, latest = update_available()
                if not has_new:
                    return
                ok, _ = run_update()
                if ok:
                    self.updateNotice.emit(
                        f"⬆ yt-dlp otomatik güncellendi ({inst} → {installed_version() or latest}). "
                        "Etkinleşmesi için uygulamayı yeniden başlat.")
            except Exception as e:
                log.warning("Otomatik yt-dlp güncellemesi başarısız: %s", e)

        threading.Thread(target=worker, daemon=True).start()

    def _setup_room_indicator(self):
        """Durum çubuğunda tıklanabilir oda göstergesi (yalnız odadayken görünür)."""
        self._room_btn = QPushButton("")
        self._room_btn.setFlat(True)
        self._room_btn.setCursor(Qt.PointingHandCursor)
        self._room_btn.clicked.connect(self._open_listen_together)
        self._room_btn.hide()
        self.statusBar().addPermanentWidget(self._room_btn)
        for sig in (self.listen.stateChanged, self.listen.membersChanged):
            sig.connect(lambda *_: self._update_room_indicator())
        self.listen.chatReceived.connect(self._on_room_chat)
        self.listen.emojiReceived.connect(self._on_room_emoji)
        self.listen.stateChanged.connect(self._on_room_state)

    def _on_room_state(self, state: str):
        SongRow.room_queue_enabled = state == "connected"
        if state != "connected":
            self._listen_unread = 0
        self._update_room_indicator()

    def _update_room_indicator(self):
        if self.listen.state != "connected":
            self._room_btn.hide()
            return
        n = len(self.listen.members)
        unread = f"  💬{self._listen_unread}" if self._listen_unread else ""
        self._room_btn.setText(f"👥 {self.listen.room} · {n} kişi{unread}")
        self._room_btn.show()

    def _on_room_chat(self, name: str, text: str, mine: bool):
        if mine:
            return
        dialog = self._listen_dialog
        if dialog is None or not dialog.isVisible():
            self._listen_unread += 1
            self._update_room_indicator()
            self.statusBar().showMessage(f"💬 {name}: {text}", 8000)

    def _on_room_emoji(self, name: str, emoji: str):
        if name != self.listen.name:
            self.statusBar().showMessage(f"{emoji}  {name}", 4000)

    def _open_listen_together(self):
        self._open_firebase_room()

    def _open_firebase_room(self):
        from mustiefly_qt.views.firebase_room_dialog import FirebaseRoomDialog
        if self._fb_room_dialog is None:
            self._fb_room_dialog = FirebaseRoomDialog(
                self.firebase_sync,
                self.store,
                self.playback,
                self.username,
                self.settings,
                parent=self,
            )
        self._fb_room_dialog.show()
        self._fb_room_dialog.raise_()
        self._fb_room_dialog.activateWindow()

    def _open_legacy_listen_together(self):
        self._listen_unread = 0
        self._update_room_indicator()
        if self._listen_dialog is None:
            self._listen_dialog = ListenTogetherDialog(
                self.listen, self.settings, self.save_settings, parent=self)
        self._listen_dialog.show()
        self._listen_dialog.raise_()
        self._listen_dialog.activateWindow()

    def open_connect_dialog(self):
        """Audifly Connect: QR kodlu telefon web kumanda diyaloğunu açar."""
        from mustiefly_qt.views.connect_dialog import AudiflyConnectDialog
        dialog = AudiflyConnectDialog(self.connect_server, parent=self)
        dialog.exec()
        dialog.deleteLater()

    def open_library_polisher(self):
        """✨ Kütüphane Parlatıcı: kirli YouTube başlık & sanatçı etiketlerini temizler."""
        from mustiefly_qt.views.library_polisher_dialog import LibraryPolisherDialog
        dialog = LibraryPolisherDialog(self.store, parent=self)
        dialog.exec()
        dialog.deleteLater()

    def open_lyric_card_dialog(self, initial_lines: list[str] | None = None):
        """🖼️ Paylaşılabilir Şarkı Sözü Kartı (PNG) oluşturma diyaloğunu açar."""
        song = self.playback.current_song
        if not song:
            self._on_status_message("Önce bir şarkı çal — söz kartı çalan şarkı için oluşturulur.", "info")
            return
        if initial_lines is None and self._lyrics_window is not None:
            if getattr(self._lyrics_window, "_lines", None):
                initial_lines = [txt for _, txt in self._lyrics_window._lines if txt.strip()]
            elif hasattr(self._lyrics_window, "plain_label"):
                plain = self._lyrics_window.plain_label.text().strip()
                if plain:
                    initial_lines = [ln.strip() for ln in plain.splitlines() if ln.strip()]
        from mustiefly_qt.views.lyric_card_dialog import LyricCardDialog
        dialog = LyricCardDialog(song, thumbnails=self.thumbnails, initial_lines=initial_lines, parent=self)
        dialog.exec()
        dialog.deleteLater()

    def open_command_palette(self, initial_query: str = ""):
        """Spotlight & Hızlı Komut Paleti (Ctrl + K)."""
        from mustiefly_qt.views.command_palette import CommandPaletteDialog
        dialog = CommandPaletteDialog(
            self.store,
            self.playback,
            self.thumbnails,
            app_window=self,
            parent=self,
            initial_query=initial_query,
        )
        dialog.exec()
        dialog.run_selected_callback()
        dialog.deleteLater()

    def _open_library_search_dialog(self):
        """Genel kütüphane arama: TÜM playlistlerde aynı anda arar."""
        dialog = LibrarySearchDialog(self.store, self.playback,
                                     self.thumbnails, parent=self)
        dialog.openPlaylistRequested.connect(self._open_song_from_library_search)
        dialog.exec()
        dialog.deleteLater()

    def _open_song_from_library_search(self, playlist_name: str, index: int):
        self.show_playlist_view(playlist_name)
        self.library_view.scroll_to_song(playlist_name, index)

    def _restore_from_backup(self):
        import_library_dialog(
            self.store, self, settings=self.settings,
            on_settings_restored=self._on_backup_settings_restored)

    def _on_backup_settings_restored(self):
        """Yedekteki ayarlar bu oturuma alındı: temayı canlı uygula, kalanlar
        için yeniden başlatma öner."""
        self.save_settings()
        self._reset_accent()
        if self.settings.get("dynamic_theme", True):
            self._apply_dynamic_accent()
        QMessageBox.information(
            self, "Ayarlar Geri Yüklendi",
            "Yedekteki ayarlar uygulandı. Bazı ayarların (medya tuşları vb.) "
            "tam etkinleşmesi için uygulamayı yeniden başlatabilirsin.")

    def _open_settings_dialog(self):
        """Ayarlar sayfasını ana pencerenin içeriğinde açar (ayrı pencere YOK).
        Geri dönüşte hangi sayfada olunacağını hatırlamak için mevcut
        sayfayı kaydeder, ardından ayarları güncel verilerle tazeleyip
        view_stack'i ayarlar sayfasına çevirir."""
        if self.view_stack.currentWidget() is not self.settings_view:
            self._pre_settings_index = self.view_stack.currentIndex()
            self._settings_was_media_keys = bool(self.settings.get("global_media_keys"))
            self._settings_was_smtc = self.smtc is not None
            self._settings_was_theme = self.settings.get("theme", DEFAULT_THEME_KEY)
            self._settings_was_lang = self.settings.get("language", "tr")
        self.settings_view.refresh_dynamic()
        self.view_stack.setCurrentWidget(self.settings_view)

    def _close_settings_view(self, revert: bool = True):
        """'Geri' ya da 'İptal' — kaydedilmemiş canlı tema/dil önizlemesini geri alır
        ve önceki sayfaya döner."""
        if revert:
            self._revert_unsaved_settings_preview()
        self.view_stack.setCurrentIndex(self._pre_settings_index)

    def _startup_telegram_sync(self):
        """Açılışta başka PC'den yüklenmiş yeni şarkıları sessizce senkronize eder."""
        try:
            before = self.playback.telegram_cache.cached_count()
            ok, _ = self.playback.telegram_cache.sync_index_from_telegram()
            if ok and self.playback.telegram_cache.cached_count() > before:
                self.playback.telegramCacheChanged.emit()
        except Exception:
            pass

    def _poll_telegram_incoming_links(self):
        """Telegram grubundan ve Firebase çevrimdışı inbox'tan gelen YouTube şarkı/playlist linklerini tarar."""
        tg = self.playback.telegram_cache
        tg_ready = tg.is_configured()
        fb_ready = bool(getattr(self, "firebase_sync", None) and self.firebase_sync.is_active)
        if self._tg_poll_busy or (not tg_ready and not fb_ready):
            return
        self._tg_poll_busy = True

        def worker():
            try:
                urls: list[str] = []
                if tg_ready:
                    urls.extend(tg.poll_incoming_youtube_urls())
                if fb_ready:
                    fb_urls = self.firebase_sync.pull_inbox_urls()
                    if fb_urls:
                        self.firebase_sync.clear_inbox_urls()
                        for u in fb_urls:
                            if u not in urls:
                                urls.append(u)
                if not urls:
                    return
                if len(urls) > 1:
                    self.playback.statusMessage.emit(
                        f"📲 Telegram'dan bekleyen {len(urls)} istek alındı, aktarılıyor…", "info")
                import yt_dlp
                from mustiefly_qt.helpers.constants import yt_dlp_base_opts
                from mustiefly_qt.services.firebase_sync import parse_inbox_entry
                from mustiefly_qt.services.telegram_cache import is_youtube_playlist_url
                single_opts = yt_dlp_base_opts(quiet=True, noplaylist=True)
                pl_opts = yt_dlp_base_opts(quiet=True, noplaylist=False, extract_flat="in_playlist")
                for raw_entry in urls:
                    target_pl, url = parse_inbox_entry(raw_entry)
                    if not url:
                        continue
                    try:
                        if is_youtube_playlist_url(url):
                            with yt_dlp.YoutubeDL(pl_opts) as ydl:
                                info = ydl.extract_info(url, download=False)
                            if not isinstance(info, dict):
                                continue
                            pl_title = target_pl or (info.get("title") or "Telegram Listesi").strip()[:60]
                            raw_entries = info.get("entries") or []
                            songs = []
                            for e in raw_entries:
                                if not isinstance(e, dict):
                                    continue
                                vid = e.get("id")
                                e_url = e.get("webpage_url") or e.get("url")
                                if e_url and not str(e_url).startswith("http"):
                                    e_url = f"https://www.youtube.com/watch?v={e_url}"
                                elif not e_url and vid:
                                    e_url = f"https://www.youtube.com/watch?v={vid}"
                                if not e_url:
                                    continue
                                thumb = e.get("thumbnail")
                                if not thumb and isinstance(e.get("thumbnails"), list) and e["thumbnails"]:
                                    thumb = e["thumbnails"][-1].get("url")
                                songs.append({
                                    "title": e.get("title") or "Bilinmeyen Şarkı",
                                    "webpage_url": e_url,
                                    "duration": int(e.get("duration") or 0),
                                    "uploader": e.get("uploader") or e.get("channel") or "Bilinmeyen Sanatçı",
                                    "thumbnail": thumb,
                                })
                            if songs:
                                self._tgIncomingPlaylist.emit(pl_title, songs)
                        else:
                            with yt_dlp.YoutubeDL(single_opts) as ydl:
                                info = ydl.extract_info(url, download=False)
                            if not isinstance(info, dict):
                                continue
                            song = {
                                "title": info.get("title") or "Bilinmeyen Şarkı",
                                "webpage_url": info.get("webpage_url") or url,
                                "duration": int(info.get("duration") or 0),
                                "uploader": info.get("uploader") or info.get("channel") or "Bilinmeyen Sanatçı",
                                "thumbnail": info.get("thumbnail"),
                            }
                            if target_pl:
                                song["_target_playlist"] = target_pl
                            self._tgIncomingSong.emit(song)
                    except Exception as e:
                        log.warning("Telegram'dan gelen YouTube linki çözülemedi (%s): %s", url, e)
            finally:
                self._tg_poll_busy = False

        threading.Thread(target=worker, daemon=True).start()

    def _on_tg_incoming_song(self, song: dict):
        target_pl = song.pop("_target_playlist", None)
        if isinstance(target_pl, str) and target_pl.strip():
            pl = target_pl.strip()[:60]
            if pl not in self.store.playlists:
                self.store.playlists[pl] = []
        else:
            pl = self.store.active_playlist
        existing = self.store.playlists.get(pl) or []
        url = song.get("webpage_url")
        title = song.get("title") or "Şarkı"
        already = any(s.get("webpage_url") == url for s in existing)
        if not already:
            self.store.add_song(pl, song)
        tg = self.playback.telegram_cache
        queued = tg.enqueue_upload(song, on_uploaded=self.playback._on_cloud_uploaded, force=True)
        if already and not queued:
            self._on_status_message(f"📲 Telegram linki zaten '{pl}' listesinde ve bulutta var: {title}", "info")
            return
        if already:
            self._on_status_message(f"✈️ '{title}' zaten listede — Telegram'a yükleniyor…", "info")
        else:
            self._on_status_message(f"📲 Telegram'dan '{pl}' listesine eklendi ve yükleniyor: {title}", "success")
        threading.Thread(
            target=tg.notify_chat,
            args=(f"✅ Audifly '{pl}' listesine eklendi, ses dosyası hazırlanıyor: {title}",),
            daemon=True,
        ).start()

    def _on_tg_incoming_playlist(self, playlist_title: str, songs: list):
        pl_name = playlist_title or "Telegram Listesi"
        if pl_name not in self.store.playlists:
            ok, _err = self.store.create_playlist(pl_name)
            if not ok:
                pl_name = self.store.active_playlist
        existing_urls = {s.get("webpage_url") for s in (self.store.playlists.get(pl_name) or [])}
        added = 0
        for s in songs:
            if s.get("webpage_url") not in existing_urls:
                self.store.add_song(pl_name, s)
                existing_urls.add(s.get("webpage_url"))
                added += 1
        tg = self.playback.telegram_cache
        target_songs = list(self.store.playlists.get(pl_name) or [])
        queued = tg.enqueue_playlist(
            target_songs,
            on_uploaded=self.playback._on_cloud_uploaded,
            on_progress=lambda i, tot, _ok, s: self.playback.statusMessage.emit(
                f"✈️ '{pl_name}' Telegram'a yükleniyor ({i}/{tot}): {s.get('title', '')}", "info"),
            on_done=lambda ok_cnt, tot: (
                self.playback.statusMessage.emit(
                    f"✈️ '{pl_name}' tamamlandı ({ok_cnt}/{tot} şarkı Telegram'a yüklendi).", "success"),
                threading.Thread(
                    target=tg.notify_chat,
                    args=(f"🎉 '{pl_name}' tamamlandı ({ok_cnt}/{tot} şarkı Telegram'a yüklendi).",),
                    daemon=True,
                ).start(),
            ),
        )
        self._on_status_message(
            f"📲 '{pl_name}' listesi eklendi ({added} yeni şarkı, {queued} şarkı Telegram'a yükleniyor…)",
            "success",
        )
        threading.Thread(
            target=tg.notify_chat,
            args=(f"📋 '{pl_name}' Audifly'a eklendi ({len(songs)} şarkı) — {queued} şarkı Telegram'a yükleniyor…",),
            daemon=True,
        ).start()

    def _backup_playlist_to_telegram(self, playlist_name: str):
        tg = self.playback.telegram_cache
        if not tg.is_configured():
            QMessageBox.information(
                self, "Telegram Önbelleği",
                "Önce Ayarlar → Depolama → ✈️ Telegram Bulut Ses Önbelleği bölümünden "
                "Bot Token ve Kanal / Chat ID bilgilerini kaydedip etkinleştir.")
            return
        songs = list(self.store.playlists.get(playlist_name) or [])
        if not songs:
            self._on_status_message(f"'{playlist_name}' listesi boş.", "info")
            return
        queued = tg.enqueue_playlist(
            songs,
            on_uploaded=self.playback._on_cloud_uploaded,
            on_progress=lambda i, tot, _ok, s: self.playback.statusMessage.emit(
                f"✈️ Telegram'a yedekleniyor ({i}/{tot}): {s.get('title', '')}", "info"),
            on_done=lambda ok, tot: self.playback.statusMessage.emit(
                f"✈️ '{playlist_name}' yedeklemesi bitti ({ok}/{tot} şarkı yüklendi).", "info"),
        )
        if queued == 0:
            self._on_status_message(
                f"✈️ '{playlist_name}' listesindeki tüm şarkılar zaten Telegram'da kayıtlı.", "info")
        else:
            self._on_status_message(
                f"✈️ '{playlist_name}' için {queued} şarkı Telegram'a yüklenmek üzere sıraya alındı.", "info")

    def _on_settings_saved(self):
        """'Kaydet' — eski modal diyalogda exec() sonrası yapılan aynı
        canlı-uygulama mantığı, artık kaydetme sinyaline bağlı."""
        was_media_keys = self._settings_was_media_keys
        was_smtc = self._settings_was_smtc
        now_media_keys = bool(self.settings.get("global_media_keys"))
        if was_media_keys and not now_media_keys:
            self._media_keys.stop()
        elif not was_media_keys and now_media_keys:
            self._media_keys.start()
        # SMTC aç/kapat canlı uygulanır
        now_smtc = (bool(self.settings.get("smtc_enabled", True))
                    and SMTC_AVAILABLE)
        if was_smtc and not now_smtc and self.smtc is not None:
            self.smtc.stop()
            self.smtc = None
        elif not was_smtc and now_smtc:
            self._setup_smtc()
            if self.smtc is not None:
                pp = self.playback.playing_playlist
                if pp is not None:
                    idx = self.playback.current_index
                    songs = self.store.playlists.get(pp, [])
                    if 0 <= idx < len(songs):
                        self._on_smtc_song_started(pp, idx, songs[idx], False)
        self.store.backup_enabled = bool(self.settings.get("backup_enabled", True))
        # Özel çevrimdışı indirme klasörünü canlı güncelle
        custom_dir = (self.settings.get("custom_cache_dir") or "").strip()
        if custom_dir:
            try:
                os.makedirs(custom_dir, exist_ok=True)
                self.paths.cache_dir = custom_dir
            except OSError as e:
                log.warning("Özel önbellek klasörü oluşturulamadı: %s", e)
        else:
            self.paths.cache_dir = getattr(self, "_default_cache_dir", self.paths.cache_dir)

        # Discord RPC aç/kapat canlı uygulanır
        want_discord = bool(self.settings.get("discord_rpc_enabled", True))
        if not want_discord and self.discord_rpc is not None:
            self.discord_rpc.close()
        elif want_discord and (self.discord_rpc is None or self.discord_rpc._closed):
            cid = self.settings.get("discord_client_id", DISCORD_CLIENT_ID_DEFAULT)
            self.discord_rpc = DiscordRPCService(cid, self.playback, self)
        # Crossfade ve ses normalizasyonu canlı uygulanır
        self.playback.apply_crossfade_settings(
            self.settings.get("crossfade_enabled", False),
            self.settings.get("crossfade_seconds", 3),
        )
        self.playback.apply_normalization(self.settings.get("audio_normalization", False))
        self.playback.set_vocal_remover(self.settings.get("vocal_remover_enabled", False))
        self._apply_visualizer_settings()
        # Tema + vurgu rengi artık canlı uygulanır (yeniden başlatma gerekmez)
        self._reset_accent()
        if self.settings.get("dynamic_theme", True):
            self._apply_dynamic_accent()
        self._close_settings_view(revert=False)

    def _open_bulk_add(self):
        dialog = BulkAddDialog(self.store, self)
        dialog.exec()
        dialog.deleteLater()

    def _open_duplicate_finder(self):
        dialog = DuplicateFinderDialog(self.store, self)
        dialog.exec()
        dialog.deleteLater()

    # --- Ekolayzer & Sözler pencereleri ---
    def _toggle_equalizer_window(self):
        if self._eq_window is not None:
            was_visible = self._eq_window.isVisible()
            self._eq_window.close()
            self._eq_window.deleteLater()
            self._eq_window = None
            if was_visible:
                return
        self._eq_window = EqualizerWindow(
            self.playback, self.settings, self.save_settings, self)
        self._eq_window.show()

    def _toggle_lyrics_window(self):
        if self._lyrics_window is not None:
            was_visible = self._lyrics_window.isVisible()
            self._lyrics_window.close()
            self._lyrics_window.deleteLater()
            self._lyrics_window = None
            if was_visible:
                return
        self._lyrics_window = LyricsWindow(self.playback, self)
        self._lyrics_window.show()
        self._lyrics_window.refresh()

    def _toggle_karaoke_view(self):
        if self._karaoke_view is not None and self._karaoke_view.isVisible():
            self._karaoke_view.close()
            return
        if self._karaoke_view is None:
            self._karaoke_view = KaraokeView(self.playback, self.thumbnails, self)
        self._karaoke_view.showFullScreen()

    # --- Uygulama güncellemesi (GitHub Releases) ---
    def check_for_app_update(self, manual: bool = True):
        self._update_manual = manual
        if manual:
            self._on_status_message("Güncellemeler denetleniyor…", "info")
        if not self.app_updater.check() and manual:
            self._on_status_message("Güncelleme denetimi zaten sürüyor.", "info")

    def _on_app_update_checked(self, status: str, info, message: str):
        manual = self._update_manual
        self._update_manual = False
        if status == "error":
            if manual:
                QMessageBox.warning(self, "Güncelleme", message or "Güncelleme denetlenemedi.")
            return
        if status == app_update.UP_TO_DATE:
            if manual:
                QMessageBox.information(
                    self, "Güncelleme", f"{APP_DISPLAY_NAME} güncel (sürüm {APP_VERSION}).")
            return
        if status == app_update.NO_RELEASE:
            if manual:
                QMessageBox.information(self, "Güncelleme", "Henüz yayınlanmış bir sürüm bulunamadı.")
            return
        if info is None:
            return
        if not manual and self.settings.get("skipped_update_version") == info.version:
            return
        self._show_update_dialog(info)

    def _show_update_dialog(self, info):
        box = QMessageBox(self)
        box.setIcon(QMessageBox.Information)
        box.setWindowTitle("Yeni sürüm var")
        notes = f"\n\nDeğişiklikler:\n{info.notes}" if info.notes else ""
        box.setText(f"{APP_DISPLAY_NAME} {info.version} yayınlandı (şu an {APP_VERSION}).{notes}")
        install = app_update.can_install_here() and info.can_auto_install
        update_btn = box.addButton("Şimdi güncelle" if install else "İndirme sayfasını aç",
                                   QMessageBox.AcceptRole)
        box.addButton("Sonra", QMessageBox.RejectRole)
        skip_btn = box.addButton("Bu sürümü atla", QMessageBox.DestructiveRole)
        box.exec()
        clicked = box.clickedButton()
        if clicked is skip_btn:
            self.settings["skipped_update_version"] = info.version
            self.save_settings()
        elif clicked is update_btn:
            if install:
                self._start_update_download(info)
            else:
                QDesktopServices.openUrl(QUrl(info.page_url))

    def _start_update_download(self, info):
        from PySide6.QtWidgets import QProgressDialog
        dialog = QProgressDialog(f"{APP_DISPLAY_NAME} {info.version} indiriliyor…", "İptal", 0, 100, self)
        dialog.setWindowTitle("Güncelleme")
        dialog.setWindowModality(Qt.WindowModal)
        dialog.setAutoClose(False)
        dialog.setAutoReset(False)
        dialog.setMinimumDuration(0)
        dialog.setValue(0)
        dialog.canceled.connect(self.app_updater.cancel)
        self.app_updater.progress.connect(dialog.setValue)
        self._update_progress = dialog
        if not self.app_updater.download(info):
            self._close_update_progress()
            return
        dialog.show()

    def _close_update_progress(self):
        dialog, self._update_progress = self._update_progress, None
        if dialog is not None:
            try:
                self.app_updater.progress.disconnect(dialog.setValue)
            except (RuntimeError, TypeError):
                pass
            dialog.close()
            dialog.deleteLater()

    def _on_app_update_failed(self, message: str):
        self._close_update_progress()
        if "iptal" in message.lower():
            self._on_status_message("Güncelleme indirmesi iptal edildi.", "info")
            return
        QMessageBox.warning(
            self, "Güncelleme",
            f"{message}\n\nİstersen yeni sürümü elle indirebilirsin:\n{app_update.RELEASES_PAGE}")

    def _on_app_update_downloaded(self, path: str):
        self._close_update_progress()
        answer = QMessageBox.question(
            self, "Güncellemeyi kur",
            f"İndirme tamamlandı ve doğrulandı.\n\n{APP_DISPLAY_NAME} şimdi kapanıp kurulum başlayacak "
            "(verilerin korunur). Devam edilsin mi?",
            QMessageBox.Yes | QMessageBox.No)
        if answer != QMessageBox.Yes:
            self._on_status_message(f"Kurulum dosyası hazır: {path}", "info")
            return
        if not app_update.launch_installer(path):
            QMessageBox.warning(self, "Güncelleme",
                                f"Kurulum başlatılamadı. Dosyayı elle çalıştırabilirsin:\n{path}")
            return
        self._quit_app()

    # --- Geri al (snackbar) akışı ---
    def _on_undo_available(self, available: bool):
        """Yeni bir geri alınabilir işlem oluştuğunda snackbar gösterilir;
        geri alındığında (False) gizlenir."""
        if self._undo_menu_action is not None:
            self._undo_menu_action.setEnabled(bool(available))
        if available:
            self.snackbar.show_message("↩ Son işlemi geri alabilirsin.", undoable=True)
        else:
            self.snackbar.hide()

    def _perform_undo(self):
        message = self.store.perform_undo()
        if message:
            self._on_status_message(message, "success")

    # --- Durum mesajları ---
    def _on_status_message(self, message: str, level: str = "info"):
        first_line = (message or "").splitlines()[0] if message else ""
        self.statusBar().showMessage(first_line, 6000)
        if level == "error" and message:
            self._last_error_text = message
            self._recent_errors.append(message)
            del self._recent_errors[:-20]
            if not self.store.can_undo():
                self.snackbar.show_message(
                    f"⚠️ {first_line}", undoable=False, reportable=True, duration_ms=9000)
        elif level == "success" and message:
            # Geri alınabilir bir işlem snackbar'da bekliyorsa üzerine yazma;
            # değilse başarı mesajını 3 sn'lik tost olarak göster
            if not self.store.can_undo():
                self.show_success_message(message)

    def show_success_message(self, text: str):
        """'Geri Al'sız kısa süreli başarı bildirimi (içe aktarma, indirme vb.)."""
        self.snackbar.show_message(f"✅ {text}", undoable=False, duration_ms=3000)

    def resizeEvent(self, event):  # noqa: N802
        """Snackbar'ı pencere altına hizalar."""
        super().resizeEvent(event)
        if hasattr(self, "snackbar") and self.snackbar.isVisible():
            w = min(520, self.width() - 40)
            self.snackbar.setGeometry(
                (self.width() - w) // 2, self.height() - self.snackbar.sizeHint().height() - 110,
                w, self.snackbar.sizeHint().height())

    # --- Firebase Bulut Senkronizasyonu (PC ↔ Mobil) ---
    def refresh_firebase_sync_config(self):
        self.firebase_sync.configure(
            enabled=bool(self.settings.get("firebase_sync_enabled", False)),
            email=self.settings.get("firebase_email", ""),
            uid=self.settings.get("firebase_uid", ""),
            refresh_token=self.settings.get("firebase_refresh_token", ""),
        )
        if self.firebase_sync.is_active:
            if not self._fb_poll_timer.isActive():
                self._fb_poll_timer.start()
            if not self._fb_cmd_timer.isActive():
                self._fb_cmd_timer.start()
            self.trigger_firebase_sync_now()
        else:
            self._fb_poll_timer.stop()
            self._fb_cmd_timer.stop()
            self._fb_push_timer.stop()

    def _schedule_fb_push(self):
        if getattr(self, "firebase_sync", None) and self.firebase_sync.is_active:
            self._fb_push_timer.start()

    def _schedule_fb_playback_push(self):
        if getattr(self, "firebase_sync", None) and self.firebase_sync.is_active:
            self._fb_pb_timer.start()

    def _fb_push_playback_now_bg(self):
        if not self.firebase_sync.is_active:
            return
        song = getattr(self.playback, "current_song", None)
        if not isinstance(song, dict):
            return
        playing = bool(getattr(self.playback, "is_playing", False))
        pos_ms = 0
        dur_ms = 0
        if getattr(self.playback, "player", None) is not None:
            try:
                pos_ms = max(0, int(self.playback.player.get_time() or 0))
                dur_ms = max(0, int(self.playback.player.get_length() or 0))
            except Exception:
                pass
        song_snap = dict(song)

        def worker():
            try:
                from mustiefly_qt.services.telegram_cache import extract_track_id
                tkey = extract_track_id(song_snap) or ""
                self.firebase_sync.push_playback(
                    title=song_snap.get("title") or "",
                    artist=song_snap.get("uploader") or "",
                    track_key=tkey,
                    playing=playing,
                    position_ms=pos_ms,
                    duration_ms=dur_ms,
                )
            except Exception as e:
                log.warning("Firebase anlık çalan durumu gönderilemedi: %s", e)

        threading.Thread(target=worker, daemon=True, name="fb-pb-push").start()

    def _fb_snapshot_playlists(self) -> dict[str, list[dict]]:
        return {
            name: [dict(s) for s in songs]
            for name, songs in self.store.playlists.items()
        }

    def _fb_push_library_bg(self):
        if not self.firebase_sync.is_active:
            return
        snap = self._fb_snapshot_playlists()

        def worker():
            try:
                self.firebase_sync.push_library(snap)
            except Exception as e:
                log.warning("Firebase kütüphane gönderimi başarısız: %s", e)

        threading.Thread(target=worker, daemon=True, name="fb-push").start()

    def _fb_periodic_sync_bg(self):
        if not self.firebase_sync.is_active:
            return
        # Şu an çalan şarkı bilgisini ana iş parçacığında anlık kopyala
        song = getattr(self.playback, "current_song", None)
        playing = bool(getattr(self.playback, "is_playing", False))
        pos_ms = 0
        dur_ms = 0
        if song and getattr(self.playback, "player", None) is not None:
            try:
                pos_ms = max(0, int(self.playback.player.get_time() or 0))
                dur_ms = max(0, int(self.playback.player.get_length() or 0))
            except Exception:
                pass
        song_snap = dict(song) if isinstance(song, dict) else None

        def worker():
            try:
                remote = self.firebase_sync.pull_library()
                if isinstance(remote, dict):
                    ts = int(remote.get("updatedAt") or 0)
                    if remote.get("updatedBy") == "mobile" and ts > self._fb_last_remote_ts:
                        self._fb_last_remote_ts = ts
                        self._fbRemoteLibrary.emit(remote)
                if song_snap and playing:
                    from mustiefly_qt.services.telegram_cache import extract_track_id
                    tkey = extract_track_id(song_snap) or ""
                    self.firebase_sync.push_playback(
                        title=song_snap.get("title") or "",
                        artist=song_snap.get("uploader") or "",
                        track_key=tkey,
                        playing=playing,
                        position_ms=pos_ms,
                        duration_ms=dur_ms,
                    )
                else:
                    # PC çalmıyorken mobilde çalan şarkı var mı kontrol et (Handoff)
                    remote_pb = self.firebase_sync.pull_playback()
                    if isinstance(remote_pb, dict) and remote_pb.get("device") == "mobile":
                        import time as _t
                        age_ms = int(_t.time() * 1000) - int(remote_pb.get("updatedAt") or 0)
                        if remote_pb.get("playing") and age_ms < 90_000:
                            self._fbRemotePlayback.emit(remote_pb)
                        else:
                            self._fbRemotePlayback.emit(None)
                    else:
                        self._fbRemotePlayback.emit(None)
            except Exception as e:
                log.warning("Firebase periyodik senkron hatası: %s", e)

        threading.Thread(target=worker, daemon=True, name="fb-poll").start()

    def _fb_sync_profile_telegram_bg(self):
        """PC'deki Telegram Bot Token & Chat ID bilgisini kullanıcının kendi
        Firebase profiline yazar (mobilde tek tık Google girişte otomatik gelsin)."""
        if not self.firebase_sync.is_active:
            return
        tg_tok = (self.settings.get("telegram_cache_bot_token") or "").strip()
        tg_cid = (self.settings.get("telegram_cache_chat_id") or "").strip()
        if not tg_tok or not tg_cid:
            return
        self.firebase_sync.push_profile(
            self.username,
            self.settings.get("firebase_email", ""),
            display_name=self.settings.get("profile_display_name", ""),
            bio=self.settings.get("profile_bio", ""),
            avatar_emoji=self.settings.get("profile_avatar_emoji", ""),
            avatar_color=self.settings.get("profile_avatar_color", ""),
            avatar_photo=self.settings.get("profile_avatar_photo", ""),
            telegram_bot_token=tg_tok,
            telegram_chat_id=tg_cid,
        )

    def trigger_firebase_sync_now(self, on_done=None):
        """Elle veya giriş sonrası çift yönlü senkron (çek → birleştir → gönder)."""
        if not self.firebase_sync.is_active:
            if on_done:
                on_done(False, "Firebase hesabı bağlı değil.")
            return
        snap = self._fb_snapshot_playlists()

        def worker():
            try:
                remote = self.firebase_sync.pull_library()
                if isinstance(remote, dict):
                    ts = int(remote.get("updatedAt") or 0)
                    self._fb_last_remote_ts = max(self._fb_last_remote_ts, ts)
                    self._fbRemoteLibrary.emit(remote)
                ok = self.firebase_sync.push_library(snap)
                self._fb_sync_profile_telegram_bg()
                if on_done:
                    on_done(ok, "Firebase ile senkronize edildi." if ok else "Firebase yazma hatası.")
            except Exception as e:
                if on_done:
                    on_done(False, f"Senkron hatası: {e}")

        threading.Thread(target=worker, daemon=True, name="fb-sync-now").start()

    def _update_mobile_handoff_bar(self, state):
        self._mobile_handoff_state = state if isinstance(state, dict) else None
        if not self._mobile_handoff_state or getattr(self.playback, "is_playing", False):
            self._mobile_handoff_bar.hide()
            return
        title = self._mobile_handoff_state.get("title") or "Bilinmeyen Şarkı"
        artist = self._mobile_handoff_state.get("artist") or ""
        suffix = f" — {artist}" if artist else ""
        self._mobile_handoff_lbl.setText(f"📱 Telefonda çalıyor: {title}{suffix}")
        self._mobile_handoff_bar.show()

    def _continue_from_mobile_playback(self):
        state = self._mobile_handoff_state
        if not isinstance(state, dict):
            return
        tkey = str(state.get("trackKey") or "")
        pos_ms = int(state.get("positionMs") or 0)
        if not tkey:
            return
        from mustiefly_qt.services.telegram_cache import extract_track_id
        for pl_name, songs in self.store.playlists.items():
            for idx, s in enumerate(songs):
                if extract_track_id(s) == tkey:
                    self._mobile_handoff_bar.hide()
                    self.playback.play_song_at_index(pl_name, idx)
                    if pos_ms > 3000:
                        QTimer.singleShot(
                            1400,
                            lambda ms=pos_ms: self.playback.player.set_time(ms)
                            if getattr(self.playback, "player", None) is not None else None,
                        )
                    # Telefonun eş zamanlı çalmaya devam etmemesi için duraklatma komutu gönder
                    threading.Thread(
                        target=lambda: self.firebase_sync.send_command(
                            target="mobile", action="toggle"
                        ),
                        daemon=True,
                        name="fb-pause-mobile",
                    ).start()
                    self.statusBar().showMessage(
                        f"📱 Telefondan devralındı: {s.get('title', '')}", 3500)
                    return
        self.statusBar().showMessage("Bu şarkı PC kütüphanesinde henüz bulunamadı.", 3000)

    def _apply_fb_remote_library(self, remote: dict):
        from mustiefly_qt.services.firebase_sync import merge_remote_library_into_pc
        ts = int(remote.get("updatedAt") or 0)
        authoritative = ts > self.firebase_sync._last_pushed_library_ts
        changed, touched = merge_remote_library_into_pc(
            self.store.playlists, remote, authoritative_likes=authoritative
        )
        if changed:
            self.store.save()
            self.store.playlistsChanged.emit()
            self.statusBar().showMessage(
                f"🔥 Firebase senkronu: {touched} değişiklik mobilden alındı.", 4000)

    def _fb_poll_command_bg(self):
        if not self.firebase_sync.is_active:
            return

        def worker():
            try:
                cmd = self.firebase_sync.pull_command()
                if not isinstance(cmd, dict):
                    return
                if cmd.get("target") != "pc" or cmd.get("consumed") is True:
                    return
                cid = str(cmd.get("id") or "")
                if not cid or cid == self._fb_last_cmd_id:
                    return
                import time as _t
                age_ms = int(_t.time() * 1000) - int(cmd.get("createdAt") or 0)
                if age_ms > 60_000:
                    return
                self._fb_last_cmd_id = cid
                self.firebase_sync.mark_command_consumed(cmd)
                self._fbRemoteCommand.emit(cmd)
            except Exception as e:
                log.warning("Firebase komut kontrol hatası: %s", e)

        threading.Thread(target=worker, daemon=True, name="fb-cmd-poll").start()

    def _execute_fb_remote_command(self, cmd: dict):
        action = str(cmd.get("action") or "")
        if action == "toggle":
            self.playback.toggle_play_pause()
            self.statusBar().showMessage("📱 Mobil kumanda: Oynat / Duraklat", 2500)
        elif action == "next":
            self.playback.play_next()
            self.statusBar().showMessage("📱 Mobil kumanda: Sonraki şarkı", 2500)
        elif action == "prev":
            self.playback.play_previous()
            self.statusBar().showMessage("📱 Mobil kumanda: Önceki şarkı", 2500)
        elif action == "seek":
            pos_ms = int(cmd.get("positionMs") or 0)
            if getattr(self.playback, "player", None) is not None:
                try:
                    self.playback.player.set_time(max(0, pos_ms))
                except Exception:
                    pass
        elif action == "volume":
            raw_v = cmd.get("volume")
            vol = max(0, min(100, int(raw_v) if raw_v is not None else 80))
            self.playback.change_volume(vol)
            self.statusBar().showMessage(f"📱 Mobil kumanda: Ses %{vol}", 2500)
        elif action == "play_track":
            tkey = str(cmd.get("trackKey") or "")
            pos_ms = int(cmd.get("positionMs") or 0)
            if tkey:
                from mustiefly_qt.services.telegram_cache import extract_track_id
                for pl_name, songs in self.store.playlists.items():
                    for idx, s in enumerate(songs):
                        if extract_track_id(s) == tkey:
                            self.playback.play_song_at_index(pl_name, idx)
                            if pos_ms > 3000:
                                QTimer.singleShot(
                                    1400,
                                    lambda ms=pos_ms: self.playback.player.set_time(ms)
                                    if getattr(self.playback, "player", None) is not None else None,
                                )
                            self.statusBar().showMessage(
                                f"📱 Mobil kumanda: '{s.get('title', '')}' PC'de başlatıldı!", 3500)
                            QTimer.singleShot(1200, self._fb_periodic_sync_bg)
                            return
                self.statusBar().showMessage("📱 Mobil kumanda: Şarkı PC kütüphanesinde bulunamadı.", 3000)
                return
        QTimer.singleShot(800, self._fb_periodic_sync_bg)

    def closeEvent(self, event):
        # "Tepsiye küçült" açıksa ✕ uygulamayı kapatmaz, tepsiye indirir
        if (self.settings.get("minimize_to_tray") and not self._really_quit
                and QSystemTrayIcon.isSystemTrayAvailable()):
            event.ignore()
            self.hide()
            self.tray_icon.showMessage(
                APP_DISPLAY_NAME, "Uygulama tepsiye küçüldü; müzik çalmaya devam ediyor.",
                QSystemTrayIcon.Information, 2000)
            return
        self._really_quit = True
        if hasattr(self, "_fb_push_timer"):
            self._fb_push_timer.stop()
        if hasattr(self, "_fb_pb_timer"):
            self._fb_pb_timer.stop()
        if hasattr(self, "_fb_poll_timer"):
            self._fb_poll_timer.stop()
        if hasattr(self, "_fb_cmd_timer"):
            self._fb_cmd_timer.stop()
        if hasattr(self, "firebase_sync") and self.firebase_sync is not None:
            self.firebase_sync.close()
        if hasattr(self, "_tg_poll_timer"):
            self._tg_poll_timer.stop()
        if hasattr(self, "connect_server") and self.connect_server is not None:
            self.connect_server.stop()
        self.listen.shutdown()
        self.discord_rpc.close()
        if self._desktop_widget is not None:
            self._desktop_widget.close()
        if self._eq_window is not None:
            self._eq_window.close()
        if self._lyrics_window is not None:
            self._lyrics_window.close()
        if self._karaoke_view is not None:
            self._karaoke_view.close()
        if getattr(self, "_fb_room_dialog", None) is not None:
            self._fb_room_dialog.close()
        if hasattr(self, "hud_overlay") and self.hud_overlay is not None:
            self.hud_overlay.close()
        self._media_keys.stop()
        # Son dinleme durumu: açılışta kaldığın yerden devam etmek için
        try:
            self.settings["last_session"] = (
                self.playback.save_session_state()
                if self.settings.get("restore_session", True) else None)
            self.save_settings()
        except Exception as e:
            log.error("%s %s", "Oturum kaydedilemedi:", e)
        if self.smtc is not None:
            self.smtc.stop()
        self.downloads.shutdown()
        self.thumbnails.shutdown()
        self.store.flush_now()
        try:
            self.playback.shutdown()
        except Exception as e:
            log.error("%s %s", "VLC kaynakları serbest bırakılamadı:", e)
        if self.tray_icon is not None:
            try:
                self.tray_icon.hide()
            except Exception:
                pass
        super().closeEvent(event)
