from __future__ import annotations

import os
from unittest.mock import MagicMock

from PySide6.QtCore import QObject, Signal

from mustiefly_qt.services.discord_rpc import DiscordRPCService
from mustiefly_qt.services.telegram_cache import (
    LOCAL_STREAM_CACHE_DIRNAME,
    TelegramCacheService,
)


class _StubPlayback(QObject):
    songStarted = Signal(str, int, dict, bool)
    playStateChanged = Signal(bool)
    radioStarted = Signal(dict)


def test_discord_rpc_disconnects_cleanly_on_broken_pipe(qapp):
    pb = _StubPlayback()
    svc = DiscordRPCService("", pb)  # boş client_id → arka plan bağlantısı başlatmaz
    dead_rpc = MagicMock()
    dead_rpc.update.side_effect = OSError("[WinError 995] Pipe closed")
    svc.rpc = dead_rpc
    svc.is_connected = True
    svc._presence_pending = {"state": "test", "details": "song"}
    svc._presence_worker_running = True

    svc._presence_worker()

    assert svc.is_connected is False
    assert svc.rpc is None
    assert dead_rpc.close.call_count == 1
    svc.close()


def test_telegram_invalidate_local_file_removes_corrupt_cache(tmp_path):
    svc = TelegramCacheService(str(tmp_path), {"telegram_cache_enabled": False})
    try:
        cache_dir = tmp_path / LOCAL_STREAM_CACHE_DIRNAME
        cache_dir.mkdir(parents=True)
        bad_file = cache_dir / "5NV6Rdv1a3I.webm"
        bad_file.write_bytes(b"corrupt")
        assert bad_file.exists()

        svc.invalidate_local_file({"webpage_url": "https://youtu.be/5NV6Rdv1a3I"})
        assert not bad_file.exists()
    finally:
        svc.close()
