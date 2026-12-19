from __future__ import annotations

import json
import time
from unittest.mock import MagicMock, patch

from mustiefly_qt.helpers.backup import export_library
from mustiefly_qt.helpers.constants import AppPaths, DEFAULT_SETTINGS
from mustiefly_qt.helpers.secrets_store import SECRET_SETTING_KEYS
from mustiefly_qt.services.playlist_store import PlaylistStore
from mustiefly_qt.services.telegram_cache import (
    MIN_UPLOAD_BYTES,
    TelegramCacheService,
    check_telegram_connection,
    extract_track_id,
)


def _tg_settings(**overrides) -> dict:
    s = dict(DEFAULT_SETTINGS)
    s.update({
        "telegram_cache_enabled": True,
        "telegram_cache_bot_token": "123456:TEST_TOKEN_SECRET",
        "telegram_cache_chat_id": "-1001234567890",
        "telegram_cache_auto_upload": True,
        "telegram_cache_min_seconds": 30,
    })
    s.update(overrides)
    return s


class _FakeResp:
    def __init__(self, status_code: int, json_data=None, headers=None, content: bytes = b""):
        self.status_code = status_code
        self._json = json_data
        self.headers = headers or {}
        self._content = content
        self.content = content or (json.dumps(json_data).encode("utf-8") if json_data is not None else b"")

    def json(self):
        return self._json

    def __enter__(self):
        return self

    def __exit__(self, *args):
        return False

    def iter_content(self, chunk_size=1024):
        for i in range(0, len(self._content), chunk_size):
            yield self._content[i:i + chunk_size]


def test_extract_track_id_variants():
    assert extract_track_id({"webpage_url": "https://www.youtube.com/watch?v=5NV6Rdv1a3I"}) == "5NV6Rdv1a3I"
    assert extract_track_id({"webpage_url": "https://youtu.be/5NV6Rdv1a3I?t=10"}) == "5NV6Rdv1a3I"
    assert extract_track_id({"local_path": "C:/music/a.mp3", "webpage_url": "local://abc"}) is None
    assert extract_track_id({"webpage_url": "https://example.com/a.mp3"}).startswith("u_")


def test_upload_persists_index_and_resolve_returns_telegram_file_url(tmp_path):
    payload = b"OggS" + (b"\x01\x02\x03\x04" * 8000)   # > MIN_UPLOAD_BYTES
    fake_session = MagicMock()
    fake_session.get.side_effect = [
        _FakeResp(200, headers={"Content-Type": "audio/webm"}, content=payload),
        _FakeResp(200, json_data={"ok": True, "result": {"file_path": "music/file_42.webm"}}),
    ]
    fake_session.post.return_value = _FakeResp(
        200,
        json_data={"ok": True, "result": {"audio": {"file_id": "CQACAgIAAxkBA_TEST_ID"}}},
    )

    uploaded = []
    svc = TelegramCacheService(str(tmp_path), _tg_settings(), session=fake_session)
    try:
        song = {
            "title": "Get Lucky",
            "artist": "Daft Punk",
            "webpage_url": "https://youtu.be/5NV6Rdv1a3I",
            "stream_url": "https://rr1.googlevideo.com/videoplayback?id=1",
            "resolved_at": time.time(),
        }
        # Henüz yüklenmemişken ağ isteği atmadan None dönmeli
        assert svc.resolve_url(song) is None
        assert fake_session.get.call_count == 0

        # Yükle
        svc._upload_worker("5NV6Rdv1a3I", song, on_uploaded=lambda s, tid, sz: uploaded.append((tid, sz)))
        assert svc.uploaded_count == 1
        assert svc.cached_count() == 1
        assert uploaded == [("5NV6Rdv1a3I", len(payload))]

        # Çözümle → getFile ile Telegram dosya URL'si dönmeli
        url = svc.resolve_url(song)
        assert url == "https://api.telegram.org/file/bot123456:TEST_TOKEN_SECRET/music/file_42.webm"
    finally:
        svc.close()

    # Yeni servis örneği diske kaydedilen indeksi okuyabilmeli
    svc2 = TelegramCacheService(str(tmp_path), _tg_settings(), session=MagicMock())
    try:
        assert svc2.cached_count() == 1
    finally:
        svc2.close()


def test_upload_skips_tiny_payload(tmp_path):
    fake_session = MagicMock()
    fake_session.get.return_value = _FakeResp(200, headers={"Content-Type": "audio/webm"}, content=b"tiny")

    svc = TelegramCacheService(str(tmp_path), _tg_settings(), session=fake_session)
    try:
        song = {
            "webpage_url": "https://youtu.be/5NV6Rdv1a3I",
            "stream_url": "https://rr1.googlevideo.com/videoplayback?id=1",
            "resolved_at": time.time(),
        }
        svc._upload_worker("5NV6Rdv1a3I", song)
        assert fake_session.post.call_count == 0
        assert svc.cached_count() == 0
    finally:
        svc.close()


def test_check_telegram_connection_ok_and_invalid():
    with patch(
        "mustiefly_qt.services.telegram_cache.requests.get",
        side_effect=[
            _FakeResp(200, json_data={"ok": True, "result": {"username": "audifly_test_bot"}}),
            _FakeResp(200, json_data={"ok": True, "result": {"title": "Audifly Arşiv"}}),
        ],
    ):
        ok, msg = check_telegram_connection("123:TOK", "-100123")
        assert ok is True
        assert "@audifly_test_bot" in msg
        assert "Audifly Arşiv" in msg

    with patch(
        "mustiefly_qt.services.telegram_cache.requests.get",
        return_value=_FakeResp(401, json_data={"ok": False, "description": "Unauthorized"}),
    ):
        ok, msg = check_telegram_connection("bad", "-100123")
        assert ok is False
        assert "geçersiz" in msg.lower()


def test_telegram_token_in_keyring_and_excluded_from_backup(tmp_path):
    assert "telegram_cache_bot_token" in SECRET_SETTING_KEYS

    paths = AppPaths(
        base_dir=str(tmp_path),
        dir=str(tmp_path),
        playlist_file=str(tmp_path / "pl.json"),
        settings_file=str(tmp_path / "settings.json"),
        cache_dir=str(tmp_path / "cache"),
        covers_dir=str(tmp_path / "covers"),
    )
    paths.ensure_dirs()
    store = PlaylistStore(paths)
    backup_file = str(tmp_path / "out.json")
    err = export_library(store, backup_file, settings=_tg_settings())
    assert err is None
    with open(backup_file, "r", encoding="utf-8") as f:
        data = json.load(f)
    exported_settings = data.get("settings") or {}
    assert "telegram_cache_bot_token" not in exported_settings
    assert exported_settings.get("telegram_cache_chat_id") == "-1001234567890"


def test_stats_has_song_and_pinned_sync_roundtrip(tmp_path):
    fake_session = MagicMock()
    # backup_index_to_telegram -> sendDocument (msg 99), pinChatMessage
    fake_session.post.side_effect = [
        _FakeResp(200, json_data={"ok": True, "result": {"message_id": 99}}),
        _FakeResp(200, json_data={"ok": True}),
    ]
    svc = TelegramCacheService(str(tmp_path / "pc1"), _tg_settings(), session=fake_session)
    try:
        song = {"webpage_url": "https://youtu.be/5NV6Rdv1a3I", "title": "Get Lucky"}
        assert svc.has_song(song) is False
        svc._index["5NV6Rdv1a3I"] = {"file_id": "FILE_ABC", "title": "Get Lucky", "size": 4096}
        assert svc.has_song(song) is True
        assert svc.stats() == (1, 4096)

        ok, _ = svc.backup_index_to_telegram()
        assert ok is True
        assert svc._meta.get("pinned_index_message_id") == 99
    finally:
        svc.close()

    # Yeni PC: sync_index_from_telegram sabitlenmiş mesajdan geri yüklemeli
    remote_payload = {"5NV6Rdv1a3I": {"file_id": "FILE_ABC", "title": "Get Lucky", "size": 4096}}
    sync_session = MagicMock()
    sync_session.get.side_effect = [
        _FakeResp(200, json_data={
            "ok": True,
            "result": {"pinned_message": {"message_id": 99, "document": {"file_id": "IDX_DOC"}}},
        }),
        _FakeResp(200, json_data={"ok": True, "result": {"file_path": "docs/index.json"}}),
        _FakeResp(200, json_data=remote_payload),
    ]
    svc_pc2 = TelegramCacheService(str(tmp_path / "pc2"), _tg_settings(), session=sync_session)
    try:
        assert svc_pc2.cached_count() == 0
        ok, msg = svc_pc2.sync_index_from_telegram()
        assert ok is True
        assert "1 yeni" in msg
        assert svc_pc2.stats() == (1, 4096)
        assert svc_pc2.has_song({"webpage_url": "https://youtu.be/5NV6Rdv1a3I"}) is True
    finally:
        svc_pc2.close()


def test_song_row_telegram_badge_visibility(qapp):
    from mustiefly_qt.widgets.song_row import SongRow
    song = {"title": "Get Lucky", "uploader": "Daft Punk", "duration": 248}
    r1 = SongRow(0, song, telegram_cached=False)
    r2 = SongRow(1, song, telegram_cached=True)
    assert r1.telegram_badge.isHidden() is True
    assert r2.telegram_badge.isHidden() is False


def test_local_stream_cache_stats_and_clear(tmp_path):
    from mustiefly_qt.services.telegram_cache import LOCAL_STREAM_CACHE_DIRNAME
    svc = TelegramCacheService(str(tmp_path), _tg_settings(), session=MagicMock())
    try:
        assert svc.local_stream_cache_stats() == (0, 0)
        d = tmp_path / LOCAL_STREAM_CACHE_DIRNAME
        d.mkdir(parents=True)
        (d / "abc12345678.webm").write_bytes(b"x" * 2048)
        (d / "def12345678.webm").write_bytes(b"y" * 1024)
        assert svc.local_stream_cache_stats() == (2, 3072)
        cleared_cnt, cleared_sz = svc.clear_local_stream_cache()
        assert (cleared_cnt, cleared_sz) == (2, 3072)
        assert svc.local_stream_cache_stats() == (0, 0)
    finally:
        svc.close()


def test_poll_incoming_youtube_urls_filters_chat_and_bots(tmp_path):
    fake_session = MagicMock()
    fake_session.get.return_value = _FakeResp(
        200,
        json_data={
            "ok": True,
            "result": [
                # Başka sohbet → atlanmalı
                {
                    "update_id": 10,
                    "message": {
                        "chat": {"id": -999999},
                        "from": {"is_bot": False},
                        "text": "https://youtu.be/aaaaaaaaaaa",
                    },
                },
                # Botun kendi mesajı → atlanmalı
                {
                    "update_id": 11,
                    "message": {
                        "chat": {"id": -1001234567890},
                        "from": {"is_bot": True},
                        "text": "https://youtu.be/bbbbbbbbbbb",
                    },
                },
                # Kullanıcının gerçek mesajı → alınmalı
                {
                    "update_id": 12,
                    "message": {
                        "chat": {"id": -1001234567890},
                        "from": {"is_bot": False},
                        "text": "dinle bunu https://youtu.be/5NV6Rdv1a3I?si=1 harika!",
                    },
                },
            ],
        },
    )
    svc = TelegramCacheService(str(tmp_path), _tg_settings(), session=fake_session)
    try:
        urls = svc.poll_incoming_youtube_urls()
        assert urls == ["https://youtu.be/5NV6Rdv1a3I?si=1"]
        assert svc._meta.get("last_update_id") == 12
    finally:
        svc.close()


def test_library_backup_and_download_roundtrip(tmp_path):
    paths = AppPaths(
        base_dir=str(tmp_path),
        dir=str(tmp_path),
        playlist_file=str(tmp_path / "pl.json"),
        settings_file=str(tmp_path / "settings.json"),
        cache_dir=str(tmp_path / "cache"),
        covers_dir=str(tmp_path / "covers"),
    )
    paths.ensure_dirs()
    store = PlaylistStore(paths)
    store.add_song(store.active_playlist, {
        "title": "Get Lucky", "webpage_url": "https://youtu.be/5NV6Rdv1a3I", "duration": 248,
    })

    captured_backup = {}

    def fake_post(url, data=None, files=None, timeout=None):
        if "sendDocument" in url and files and "document" in files:
            fname, fobj, _ = files["document"]
            if fname == "audifly_library_backup.json":
                captured_backup["bytes"] = fobj.read()
                return _FakeResp(200, json_data={"ok": True, "result": {"message_id": 50, "document": {"file_id": "LIB_BKP_ID"}}})
            return _FakeResp(200, json_data={"ok": True, "result": {"message_id": 51}})
        return _FakeResp(200, json_data={"ok": True})

    fake_session = MagicMock()
    fake_session.post.side_effect = fake_post
    svc = TelegramCacheService(str(tmp_path), _tg_settings(), session=fake_session)
    try:
        ok, msg = svc.backup_library_to_telegram(store, _tg_settings())
        assert ok is True
        assert "yedeklendi" in msg.lower()
        assert svc._meta.get("library_backup_file_id") == "LIB_BKP_ID"
        assert b"Get Lucky" in captured_backup["bytes"]
    finally:
        svc.close()


def test_youtube_playlist_url_detection_and_finder():
    from mustiefly_qt.services.telegram_cache import _YT_URL_FINDER, is_youtube_playlist_url
    pl_url = "https://www.youtube.com/playlist?list=PL1234567890abcdef"
    music_pl = "https://music.youtube.com/playlist?list=OLAK5uy_abc123"
    single_url = "https://youtu.be/qgSVE71wNec?si=123"
    assert _YT_URL_FINDER.findall(f"liste {pl_url} ve {music_pl}") == [pl_url, music_pl]
    assert is_youtube_playlist_url(pl_url) is True
    assert is_youtube_playlist_url(music_pl) is True
    assert is_youtube_playlist_url(single_url) is False
