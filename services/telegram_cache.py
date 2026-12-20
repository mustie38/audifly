"""
Telegram Özel Kanal + Bot API tabanlı ücretsiz bulut ses önbelleği.

Sıfır ek bağımlılıkla (yalnızca stdlib + requests) çalışır:
  - Kullanıcı @BotFather ile kendi botunu oluşturup gizli bir Telegram kanalına
    yönetici (mesaj gönderme yetkili) olarak ekler.
  - Şarkı belirli bir süre (varsayılan 30 sn) dinlenince arka planda ham ses
    dosyası (Opus/WebM, M4A veya MP3) `sendAudio` ile bu gizli kanala yüklenir
    ve dönen `file_id` yerel indekse (`telegram_cache_index.json`) kaydedilir.
  - Sonraki dinleyişlerde `yt-dlp` hiç çalışmadan `getFile` ile Telegram
    sunucusundan doğrudan VLC'ye akıtılır (0 TL, kart yok, depolama sınırı yok).

Önemli sınır:
  - Telegram Bot API `getFile` ile en fazla 20 MB dosya indirilebilir; bu yüzden
    19.5 MB üstündeki çok uzun mix/podcast dosyaları otomatik atlanır.
"""
from __future__ import annotations

import hashlib
import io
import json
import os
import re
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

import requests
import yt_dlp
from PIL import Image

from mustiefly_qt.helpers.constants import stream_url_is_fresh, yt_dlp_base_opts
from mustiefly_qt.helpers.logging_setup import get_logger
from mustiefly_qt.helpers.lyrics import parse_track_and_artist
from mustiefly_qt.helpers.persistence import atomic_write_json


log = get_logger(__name__)

TELEGRAM_API_BASE = "https://api.telegram.org"
INDEX_FILENAME = "telegram_cache_index.json"
REMOTE_INDEX_FILENAME = "audifly_telegram_index.json"
REMOTE_LIBRARY_BACKUP_FILENAME = "audifly_library_backup.json"
LIBRARY_BACKUP_META_KEY = "__audifly_library_backup__"
META_FILENAME = "telegram_cache_meta.json"
LOCAL_STREAM_CACHE_DIRNAME = "telegram_stream_cache"
LOCAL_STREAM_CACHE_MAX_BYTES = 500 * 1024 * 1024   # yerel geçici akış önbelleği üst sınırı (500 MB LRU)
MIN_UPLOAD_BYTES = 16 * 1024                # 16 KB altı bozuk/HTML yanıt sayılır
MAX_UPLOAD_BYTES = int(19.5 * 1024 * 1024)  # Telegram Bot API getFile sınırı 20 MB
HTTP_TIMEOUT = 10
UPLOAD_TIMEOUT = 120

_YT_ID_PATTERNS = (
    re.compile(r"[?&]v=([A-Za-z0-9_-]{11})(?:[&#]|$)"),
    re.compile(r"youtu\.be/([A-Za-z0-9_-]{11})(?:[?&#/]|$)"),
    re.compile(r"youtube\.com/(?:shorts|embed|live)/([A-Za-z0-9_-]{11})(?:[?&#/]|$)"),
)
_YT_URL_FINDER = re.compile(
    r"(?:https?://)?(?:(?:www|m|music)\.)?(?:youtube\.com/(?:watch\?[^\s]+|playlist\?[^\s]+|shorts/[A-Za-z0-9_-]{11}|live/[A-Za-z0-9_-]{11})|youtu\.be/[A-Za-z0-9_-]{11}(?:\?[^\s]*)?)"
)


def is_youtube_playlist_url(url: str) -> bool:
    """Link bir YouTube çalma listesi mi (tek şarkı yerine /playlist?list=...)"""
    low = (url or "").lower()
    return "youtube.com/playlist?" in low and "list=" in low


def extract_track_id(song: dict) -> str | None:
    """Şarkıdan kararlı bir kimlik üretir (tercihen 11 karakterlik YouTube ID)."""
    if not isinstance(song, dict):
        return None
    if song.get("local_path"):
        return None
    url = (song.get("webpage_url") or song.get("url") or "").strip()
    if not url or url.startswith(("local://", "file://")):
        return None
    for pat in _YT_ID_PATTERNS:
        m = pat.search(url)
        if m:
            return m.group(1)
    return "u_" + hashlib.sha256(url.encode("utf-8")).hexdigest()[:16]


def _mask_token(text: str, token: str) -> str:
    if token and token in text:
        return text.replace(token, "***TOKEN***")
    return text


def _safe_filename(title: str, ext: str) -> str:
    cleaned = re.sub(r'[<>:"/\\|?*\x00-\x1f]+', "_", (title or "track")).strip(" .")
    cleaned = cleaned[:80] or "track"
    ext = ext if ext.startswith(".") else f".{ext}"
    return f"{cleaned}{ext}"


def _ext_for_content_type(ctype: str) -> str:
    low = (ctype or "").lower()
    if "mpeg" in low or "mp3" in low:
        return ".mp3"
    if "mp4" in low or "m4a" in low or "aac" in low:
        return ".m4a"
    if "ogg" in low or "opus" in low:
        return ".ogg"
    return ".webm"


class TelegramCacheService:
    """Audifly için Telegram Özel Kanal + Bot API otomatik ses önbelleği."""

    def __init__(self, data_dir: str, settings: dict, *, session: requests.Session | None = None):
        self.data_dir = data_dir
        self.index_path = os.path.join(data_dir, INDEX_FILENAME)
        self.meta_path = os.path.join(data_dir, META_FILENAME)
        self.settings = settings
        self._session = session or requests.Session()
        if session is None:
            try:
                from requests.adapters import HTTPAdapter
                adapter = HTTPAdapter(pool_connections=12, pool_maxsize=12)
                self._session.mount("https://", adapter)
                self._session.mount("http://", adapter)
            except Exception:
                pass
        self._lock = threading.Lock()
        self._index: dict[str, dict] = {}
        self._meta: dict = {}
        self._uploading: set[str] = set()
        self._closed = False
        self._executor = ThreadPoolExecutor(max_workers=3, thread_name_prefix="audifly-tg")
        self.uploaded_count = 0
        self._load_index()
        self._load_meta()

    def _load_meta(self):
        if not os.path.isfile(self.meta_path):
            return
        try:
            with open(self.meta_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                self._meta = data
        except Exception:
            pass

    def _save_meta(self):
        try:
            os.makedirs(os.path.dirname(self.meta_path), exist_ok=True)
            with self._lock:
                snapshot = dict(self._meta)
            atomic_write_json(self.meta_path, snapshot, indent=2)
        except Exception:
            pass

    def _load_index(self):
        if not os.path.isfile(self.index_path):
            return
        try:
            with open(self.index_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                self._index = {
                    k: v for k, v in data.items()
                    if isinstance(k, str) and not k.startswith("__")
                    and isinstance(v, dict) and v.get("file_id")
                }
        except Exception as e:
            log.warning("Telegram önbellek indeksi okunamadı: %s", e)

    def _save_index(self):
        try:
            os.makedirs(os.path.dirname(self.index_path), exist_ok=True)
            with self._lock:
                snapshot = dict(self._index)
            atomic_write_json(self.index_path, snapshot, indent=2)
        except Exception as e:
            log.warning("Telegram önbellek indeksi kaydedilemedi: %s", e)

    def cached_count(self) -> int:
        with self._lock:
            return len(self._index)

    def stats(self) -> tuple[int, int]:
        """(kayıtlı şarkı sayısı, toplam bayt) döner."""
        with self._lock:
            count = len(self._index)
            total_bytes = sum(int(v.get("size") or 0) for v in self._index.values())
            return count, total_bytes

    def has_song(self, song: dict) -> bool:
        """Şarkı Telegram önbellek indeksinde kayıtlı mı? (O(1), ağ isteği yok)."""
        tid = extract_track_id(song)
        if not tid:
            return False
        with self._lock:
            return tid in self._index

    def enqueue_playlist(self, songs: list[dict], *, on_progress=None, on_done=None, on_uploaded=None) -> int:
        """Listedeki henüz Telegram'da olmayan tüm şarkıları sırayla arka planda yükler."""
        if self._closed or not self.is_configured():
            return 0
        pending: list[tuple[str, dict]] = []
        seen: set[str] = set()
        with self._lock:
            for s in songs:
                tid = extract_track_id(s)
                if not tid or tid in seen or tid in self._index or tid in self._uploading:
                    continue
                seen.add(tid)
                self._uploading.add(tid)
                pending.append((tid, dict(s)))
        if not pending:
            return 0

        def _batch_worker():
            total = len(pending)
            ok_count = 0
            done_count = 0
            batch_workers = min(3, total)
            with ThreadPoolExecutor(max_workers=batch_workers, thread_name_prefix="audifly-tg-batch") as pool:
                fut_map = {
                    pool.submit(self._upload_worker, tid, snap, on_uploaded, sync_pin=False): (tid, snap)
                    for tid, snap in pending
                }
                for fut in as_completed(fut_map):
                    tid, snap = fut_map[fut]
                    done_count += 1
                    try:
                        if fut.result():
                            ok_count += 1
                    except Exception:
                        pass
                    if callable(on_progress):
                        try:
                            on_progress(done_count, total, ok_count, snap)
                        except Exception:
                            pass
            if ok_count > 0 and not self._closed:
                self.backup_index_to_telegram()
            if callable(on_done):
                try:
                    on_done(ok_count, total)
                except Exception:
                    pass

        threading.Thread(target=_batch_worker, daemon=True).start()
        return len(pending)

    def backup_index_to_telegram(self) -> tuple[bool, str]:
        """Yerel indeksi `audifly_telegram_index.json` olarak gruba yükleyip sabitler (pin)."""
        token = self._token()
        chat_id = self._chat_id()
        if not token or not chat_id:
            return False, "Bot Token veya Chat ID eksik."
        with self._lock:
            export_obj = dict(self._index)
            lib_bkp = self._meta.get("library_backup_file_id")
            if lib_bkp:
                export_obj[LIBRARY_BACKUP_META_KEY] = {
                    "file_id": lib_bkp,
                    "updated_at": self._meta.get("library_backup_at", 0),
                }
            payload = json.dumps(export_obj, ensure_ascii=False, indent=2).encode("utf-8")
            old_msg_id = self._meta.get("pinned_index_message_id")
            count = len(self._index)
        try:
            resp = self._session.post(
                f"{TELEGRAM_API_BASE}/bot{token}/sendDocument",
                data={
                    "chat_id": chat_id,
                    "caption": f"Audifly Telegram İndeksi ({count} şarkı)",
                    "disable_notification": "true",
                },
                files={"document": (REMOTE_INDEX_FILENAME, payload, "application/json")},
                timeout=HTTP_TIMEOUT * 2,
            )
            data = resp.json() if resp.content else {}
            if resp.status_code != 200 or not data.get("ok"):
                return False, "İndeks dosyası gönderilemedi."
            msg_id = (data.get("result") or {}).get("message_id")
            if msg_id:
                self._session.post(
                    f"{TELEGRAM_API_BASE}/bot{token}/pinChatMessage",
                    data={"chat_id": chat_id, "message_id": msg_id, "disable_notification": "true"},
                    timeout=HTTP_TIMEOUT,
                )
                with self._lock:
                    self._meta["pinned_index_message_id"] = msg_id
                self._save_meta()
                if old_msg_id and old_msg_id != msg_id:
                    try:
                        self._session.post(
                            f"{TELEGRAM_API_BASE}/bot{token}/deleteMessage",
                            data={"chat_id": chat_id, "message_id": old_msg_id},
                            timeout=HTTP_TIMEOUT,
                        )
                    except Exception:
                        pass
            return True, f"İndeks sabitlendi ({count} şarkı)."
        except Exception as e:
            log.warning("Telegram indeks yedekleme hatası: %s", _mask_token(str(e), token))
            return False, _mask_token(str(e), token)

    def sync_index_from_telegram(self) -> tuple[bool, str]:
        """Gruptaki sabitlenmiş `audifly_telegram_index.json` dosyasını indirip yerel indeksle birleştirir."""
        token = self._token()
        chat_id = self._chat_id()
        if not token or not chat_id:
            return False, "Önce Bot Token ve Kanal / Chat ID gir."
        try:
            chat_resp = self._session.get(
                f"{TELEGRAM_API_BASE}/bot{token}/getChat",
                params={"chat_id": chat_id},
                timeout=HTTP_TIMEOUT,
            )
            chat_data = chat_resp.json() if chat_resp.content else {}
            if chat_resp.status_code != 200 or not chat_data.get("ok"):
                return False, "Kanal okunamadı. Bot Token ve Chat ID'yi kontrol et."
            pinned = (chat_data.get("result") or {}).get("pinned_message") or {}
            doc = pinned.get("document") or {}
            file_id = doc.get("file_id")
            if not file_id:
                return False, "Grupta sabitlenmiş Audifly indeks dosyası bulunamadı."

            gf_resp = self._session.get(
                f"{TELEGRAM_API_BASE}/bot{token}/getFile",
                params={"file_id": file_id},
                timeout=HTTP_TIMEOUT,
            )
            gf_data = gf_resp.json() if gf_resp.content else {}
            file_path = (gf_data.get("result") or {}).get("file_path") if gf_data.get("ok") else None
            if not file_path:
                return False, "Sabitlenmiş indeks dosyası indirilemedi."

            dl_resp = self._session.get(
                f"{TELEGRAM_API_BASE}/file/bot{token}/{file_path.lstrip('/')}",
                timeout=HTTP_TIMEOUT * 2,
            )
            if dl_resp.status_code != 200:
                return False, f"İndeks indirilemedi (HTTP {dl_resp.status_code})."
            remote = dl_resp.json()
            if not isinstance(remote, dict):
                return False, "İndeks dosya biçimi geçersiz."

            added = 0
            with self._lock:
                lib_meta = remote.get(LIBRARY_BACKUP_META_KEY)
                if isinstance(lib_meta, dict) and lib_meta.get("file_id"):
                    self._meta["library_backup_file_id"] = lib_meta["file_id"]
                    self._meta["library_backup_at"] = lib_meta.get("updated_at", 0)
                for k, v in remote.items():
                    if k.startswith("__"):
                        continue
                    if isinstance(k, str) and isinstance(v, dict) and v.get("file_id"):
                        if k not in self._index:
                            added += 1
                        self._index[k] = v
                total = len(self._index)
                if pinned.get("message_id"):
                    self._meta["pinned_index_message_id"] = pinned["message_id"]
            self._save_index()
            self._save_meta()
            self.enrich_index_artists()
            return True, f"Senkronize edildi! {added} yeni şarkı eklendi (toplam {total} şarkı)."
        except Exception as e:
            return False, f"Senkronizasyon hatası: {_mask_token(str(e), token)}"

    def enrich_index_artists(self, max_workers: int = 6) -> int:
        """İndekste sanatçısı eksik olan YouTube şarkıları için oEmbed API ile gerçek sanatçı adını doldurur."""
        with self._lock:
            missing = [
                tid
                for tid, meta in self._index.items()
                if isinstance(tid, str)
                and len(tid) == 11
                and not tid.startswith(("__", "u_"))
                and isinstance(meta, dict)
                and not (meta.get("artist") or meta.get("uploader") or "").strip()
            ]
        if not missing:
            return 0

        def _fetch_one(tid: str) -> tuple[str, str]:
            try:
                r = requests.get(
                    "https://www.youtube.com/oembed",
                    params={
                        "url": f"https://www.youtube.com/watch?v={tid}",
                        "format": "json",
                    },
                    timeout=5,
                )
                if r.status_code == 200:
                    author = (r.json().get("author_name") or "").strip()
                    if author.endswith(" - Topic"):
                        author = author[:-8].strip()
                    if author:
                        return tid, author
            except Exception:
                pass
            return tid, ""

        updated = 0
        with ThreadPoolExecutor(max_workers=max_workers) as pool:
            for tid, artist in pool.map(_fetch_one, missing):
                if artist:
                    with self._lock:
                        if tid in self._index and isinstance(self._index[tid], dict):
                            self._index[tid]["artist"] = artist
                            updated += 1
        if updated > 0:
            self._save_index()
            if not self._closed:
                try:
                    self.backup_index_to_telegram()
                except Exception:
                    pass
        return updated

    def export_index_as_songs(self) -> list[dict]:
        """Yerel Telegram indeksindeki tüm şarkıları PlaylistStore uyumlu sözlük listesi olarak döner."""
        songs: list[dict] = []
        with self._lock:
            items = list(self._index.items())
        for tid, meta in items:
            if not isinstance(tid, str) or tid.startswith("__") or not isinstance(meta, dict):
                continue
            if not meta.get("file_id"):
                continue
            url = (meta.get("webpage_url") or "").strip()
            if not url:
                if len(tid) == 11 and not tid.startswith("u_"):
                    url = f"https://www.youtube.com/watch?v={tid}"
                else:
                    url = f"https://t.me/c/{tid}"
            thumb = (meta.get("thumbnail") or "").strip() or None
            if not thumb and len(tid) == 11 and not tid.startswith("u_"):
                thumb = f"https://i.ytimg.com/vi/{tid}/hqdefault.jpg"
            raw_title = (meta.get("title") or "Bilinmeyen Şarkı").strip()
            artist = (meta.get("artist") or meta.get("uploader") or "").strip()
            clean_title = raw_title
            if not artist:
                for sep in (" - ", " – ", " — ", " | "):
                    if sep in raw_title:
                        left, right = raw_title.split(sep, 1)
                        if left.strip() and right.strip():
                            artist = left.strip()
                            clean_title = right.strip()
                            break
            if not artist:
                artist = "Bilinmeyen Sanatçı"
            songs.append({
                "title": clean_title,
                "uploader": artist,
                "webpage_url": url,
                "duration": int(meta.get("duration") or 0),
                "thumbnail": thumb,
                "liked": False,
                "cached_path": None,
                "added_date": "",
                "play_count": 0,
                "last_played": None,
            })
        return songs

    def is_configured(self) -> bool:
        s = self.settings
        return bool(
            s.get("telegram_cache_enabled")
            and (s.get("telegram_cache_bot_token") or "").strip()
            and (s.get("telegram_cache_chat_id") or "").strip()
        )

    def auto_upload_enabled(self) -> bool:
        return self.is_configured() and bool(self.settings.get("telegram_cache_auto_upload", True))

    def min_listen_seconds(self) -> float:
        try:
            return max(5.0, float(self.settings.get("telegram_cache_min_seconds", 30)))
        except (TypeError, ValueError):
            return 30.0

    def _token(self) -> str:
        return (self.settings.get("telegram_cache_bot_token") or "").strip()

    def _chat_id(self) -> str:
        return (self.settings.get("telegram_cache_chat_id") or "").strip()

    def resolve_url(self, song: dict) -> str | None:
        """Şarkı Telegram indeksinde varsa `getFile` ile indirme URL'si döner."""
        if self._closed or not self.is_configured():
            return None
        tid = extract_track_id(song)
        if not tid:
            return None
        with self._lock:
            entry = self._index.get(tid)
        if not entry or not entry.get("file_id"):
            return None

        token = self._token()
        file_id = entry["file_id"]
        try:
            resp = self._session.get(
                f"{TELEGRAM_API_BASE}/bot{token}/getFile",
                params={"file_id": file_id},
                timeout=HTTP_TIMEOUT,
            )
            data = resp.json() if resp.status_code == 200 else {}
            if resp.status_code == 200 and data.get("ok"):
                file_path = (data.get("result") or {}).get("file_path")
                if file_path:
                    return f"{TELEGRAM_API_BASE}/file/bot{token}/{file_path.lstrip('/')}"
            desc = (data.get("description") or f"HTTP {resp.status_code}") if isinstance(data, dict) else f"HTTP {resp.status_code}"
            if resp.status_code == 400 and "wrong file_id" in desc.lower():
                with self._lock:
                    self._index.pop(tid, None)
                self._save_index()
            log.warning("Telegram getFile başarısız (%s): %s", tid, _mask_token(desc, token))
        except Exception as e:
            log.warning("Telegram önbellek okuma hatası (%s): %s", tid, _mask_token(str(e), token))
        return None

    def _stream_cache_dir(self) -> str:
        d = os.path.join(self.data_dir, LOCAL_STREAM_CACHE_DIRNAME)
        os.makedirs(d, exist_ok=True)
        return d

    def _find_local_stream_file(self, tid: str) -> str | None:
        d = os.path.join(self.data_dir, LOCAL_STREAM_CACHE_DIRNAME)
        if not os.path.isdir(d):
            return None
        prefix = f"{tid}."
        for name in os.listdir(d):
            if name.startswith(prefix) and not name.endswith(".part"):
                full = os.path.join(d, name)
                try:
                    if os.path.isfile(full) and os.path.getsize(full) >= MIN_UPLOAD_BYTES:
                        os.utime(full, None)  # LRU zaman damgasını güncelle
                        return full
                except OSError:
                    pass
        return None

    def _trim_local_stream_cache(self):
        d = os.path.join(self.data_dir, LOCAL_STREAM_CACHE_DIRNAME)
        if not os.path.isdir(d):
            return
        files = []
        total = 0
        for name in os.listdir(d):
            if name.endswith(".part"):
                continue
            full = os.path.join(d, name)
            try:
                st = os.stat(full)
                if os.path.isfile(full):
                    total += st.st_size
                    files.append((st.st_mtime, st.st_size, full))
            except OSError:
                pass
        if total <= LOCAL_STREAM_CACHE_MAX_BYTES:
            return
        files.sort()  # en eski erişilen önce silinir
        for _mtime, sz, full in files:
            if total <= LOCAL_STREAM_CACHE_MAX_BYTES:
                break
            try:
                os.remove(full)
                total -= sz
            except OSError:
                pass

    def resolve_local_file(self, song: dict) -> str | None:
        """Şarkıyı Telegram'dan Python TLS (certifi) ile indirip yerel önbellek yolunu döner.

        Neden doğrudan URL değil de yerel dosya?
        libVLC 3.x'in gömülü GnuTLS sertifika deposu `api.telegram.org` kök
        sertifikasını tanımadığı için HTTPS akışını açamıyor. Python `requests`
        ile ~0.5 sn'de yerel önbelleğe çekip VLC'ye dosya yolu vermek hem bu
        hatayı tamamen çözer hem de anında sarma (seek) ve sıfır takılma sağlar.
        """
        if self._closed or not self.is_configured():
            return None
        tid = extract_track_id(song)
        if not tid:
            return None
        with self._lock:
            in_index = tid in self._index
        if not in_index:
            return None

        existing = self._find_local_stream_file(tid)
        if existing:
            return existing

        url = self.resolve_url(song)
        if not url:
            return None

        token = self._token()
        ext = os.path.splitext(url.split("?", 1)[0])[1].lower()
        if ext not in (".webm", ".m4a", ".mp3", ".ogg", ".opus", ".aac", ".flac", ".wav"):
            ext = ".webm"
        cache_dir = self._stream_cache_dir()
        final_path = os.path.join(cache_dir, f"{tid}{ext}")
        part_path = final_path + ".part"
        try:
            total = 0
            with self._session.get(url, stream=True, timeout=30) as resp:
                if resp.status_code != 200:
                    log.warning("Telegram dosya indirme hatası (%s): HTTP %s", tid, resp.status_code)
                    return None
                with open(part_path, "wb") as out:
                    for chunk in resp.iter_content(chunk_size=128 * 1024):
                        if self._closed:
                            out.close()
                            if os.path.exists(part_path):
                                os.remove(part_path)
                            return None
                        if chunk:
                            total += len(chunk)
                            out.write(chunk)
            if total < MIN_UPLOAD_BYTES:
                if os.path.exists(part_path):
                    os.remove(part_path)
                return None
            os.replace(part_path, final_path)
            self._trim_local_stream_cache()
            return final_path
        except Exception as e:
            log.warning("Telegram dosya indirme başarısız (%s): %s", tid, _mask_token(str(e), token))
            if os.path.exists(part_path):
                try:
                    os.remove(part_path)
                except OSError:
                    pass
            return None

    def enqueue_upload(self, song: dict, on_uploaded=None, *, force: bool = False) -> bool:
        """Şarkıyı arka planda Telegram kanalına yüklemek üzere sıraya alır."""
        if self._closed or (not self.is_configured() if force else not self.auto_upload_enabled()):
            return False
        tid = extract_track_id(song)
        if not tid:
            return False
        with self._lock:
            if tid in self._index or tid in self._uploading:
                return False
            self._uploading.add(tid)
        snapshot = dict(song)
        try:
            self._executor.submit(self._upload_worker, tid, snapshot, on_uploaded)
            return True
        except RuntimeError:
            with self._lock:
                self._uploading.discard(tid)
            return False

    def _upload_worker(self, tid: str, song: dict, on_uploaded=None, *, sync_pin: bool = True):
        tmp_path = None
        token = self._token()
        chat_id = self._chat_id()
        try:
            if self._closed or not token or not chat_id:
                return

            tmp_path, content_type = self._fetch_audio_to_temp(song)
            if not tmp_path or self._closed:
                return

            size = os.path.getsize(tmp_path)
            if size < MIN_UPLOAD_BYTES:
                log.warning("Telegram önbellek: dosya çok küçük (%d B), atlandı (%s)", size, tid)
                return
            if size > MAX_UPLOAD_BYTES:
                log.info(
                    "Telegram önbellek: dosya 20 MB Bot API sınırını aşıyor (%.1f MB), atlandı (%s)",
                    size / (1024 * 1024), tid,
                )
                return

            raw_title = (song.get("title") or tid).strip()
            raw_uploader = (song.get("artist") or song.get("uploader") or song.get("channel") or "").strip()
            title, artist = parse_track_and_artist(raw_title, raw_uploader, song)
            title = (title or raw_title or tid).strip()
            ext = _ext_for_content_type(content_type)
            filename = _safe_filename(title, ext)

            form_data = {
                "chat_id": chat_id,
                "title": title[:64],
                "caption": f"{title} [{tid}]"[:1024],
                "disable_notification": "true",
            }
            if artist and artist not in ("Bilinmeyen Sanatçı", "?"):
                form_data["performer"] = artist[:64]
            dur = int(song.get("duration") or 0)
            if dur > 0:
                form_data["duration"] = str(dur)

            thumb_bytes = self._fetch_thumbnail_jpeg(song)

            resp = None
            data = {}
            for _attempt in range(2):
                with open(tmp_path, "rb") as fh:
                    files = {"audio": (filename, fh, content_type)}
                    if thumb_bytes:
                        files["thumbnail"] = ("cover.jpg", thumb_bytes, "image/jpeg")
                    resp = self._session.post(
                        f"{TELEGRAM_API_BASE}/bot{token}/sendAudio",
                        data=form_data,
                        files=files,
                        timeout=UPLOAD_TIMEOUT,
                    )
                data = resp.json() if resp.content else {}
                if resp.status_code == 429:
                    retry_after = int(((data.get("parameters") or {}).get("retry_after") or 3))
                    log.info("Telegram hız sınırı (429), %d sn beklenip tekrar deneniyor (%s)", retry_after, tid)
                    time.sleep(min(max(retry_after, 1), 30) + 0.5)
                    if self._closed:
                        return False
                    continue
                break

            if resp is not None and resp.status_code == 200 and data.get("ok"):
                result = data.get("result") or {}
                media = result.get("audio") or result.get("document") or result.get("voice") or {}
                file_id = media.get("file_id")
                if file_id:
                    with self._lock:
                        self._index[tid] = {
                            "file_id": file_id,
                            "title": title,
                            "artist": (song.get("uploader") or "").strip(),
                            "duration": int(song.get("duration") or 0),
                            "size": size,
                            "uploaded_at": int(time.time()),
                        }
                        self.uploaded_count += 1
                    self._save_index()
                    if sync_pin and not self._closed:
                        self.backup_index_to_telegram()
                    log.info(
                        "Telegram bulut önbelleğine yüklendi: %s (%.1f MB)",
                        title, size / (1024 * 1024),
                    )
                    if callable(on_uploaded):
                        try:
                            on_uploaded(song, tid, size)
                        except Exception:
                            pass
                    return True
                else:
                    log.warning("Telegram yanıtında file_id bulunamadı (%s)", tid)
            else:
                status_code = resp.status_code if resp is not None else 0
                desc = (data.get("description") or f"HTTP {status_code}") if isinstance(data, dict) else f"HTTP {status_code}"
                log.warning("Telegram yükleme başarısız (%s): %s", tid, _mask_token(desc, token))
            return False
        except Exception as e:
            log.warning("Telegram yükleme hatası (%s): %s", tid, _mask_token(str(e), token))
            return False
        finally:
            if tmp_path and os.path.exists(tmp_path):
                try:
                    os.remove(tmp_path)
                except OSError:
                    pass
            with self._lock:
                self._uploading.discard(tid)

    def _fetch_audio_to_temp(self, song: dict) -> tuple[str | None, str]:
        """Şarkının ham ses dosyasını geçici dosyaya indirir (ffmpeg dönüştürmesi gerekmez)."""
        cached = song.get("cached_path")
        if cached and os.path.isfile(cached):
            ext = os.path.splitext(cached)[1].lower()
            ctype = {
                ".mp3": "audio/mpeg",
                ".m4a": "audio/mp4",
                ".webm": "audio/webm",
                ".opus": "audio/opus",
                ".ogg": "audio/ogg",
            }.get(ext, "audio/mpeg")
            fd, tmp_path = tempfile.mkstemp(prefix="audifly_tg_", suffix=ext or ".audio")
            os.close(fd)
            with open(cached, "rb") as src, open(tmp_path, "wb") as dst:
                while True:
                    chunk = src.read(256 * 1024)
                    if not chunk:
                        break
                    dst.write(chunk)
            return tmp_path, ctype

        stream_url = song.get("stream_url")
        if stream_url and stream_url_is_fresh(song) and not song.get("_from_cloud_cache"):
            result = self._download_direct_stream(stream_url, song.get("http_user_agent"))
            if result[0]:
                return result

        webpage_url = song.get("webpage_url")
        if not webpage_url:
            return None, "audio/webm"
        ydl_opts = yt_dlp_base_opts(
            format="bestaudio[ext=webm][protocol^=http]/bestaudio[ext=m4a][protocol^=http]/bestaudio[protocol^=http]/bestaudio",
            quiet=True,
            noplaylist=True,
        )
        with yt_dlp.YoutubeDL(ydl_opts) as ydl:
            info = ydl.extract_info(webpage_url, download=False)
            url = (info or {}).get("url")
            ua = ((info or {}).get("http_headers") or {}).get("User-Agent")
            if url:
                return self._download_direct_stream(url, ua)
        return None, "audio/webm"

    def _download_direct_stream(self, url: str, user_agent: str | None = None) -> tuple[str | None, str]:
        """YouTube CDN düz GET isteklerini ~1x oynatma hızına kısıtlar (~2 dk).
        512 KB Range parçalarıyla indirince tam hat hızında (~1-2 sn) iner."""
        base_headers = {}
        if user_agent:
            base_headers["User-Agent"] = user_agent
        fd, tmp_path = tempfile.mkstemp(prefix="audifly_tg_", suffix=".audio")
        os.close(fd)
        total_written = 0
        expected_total: int | None = None
        ctype = "audio/webm"
        chunk_step = 512 * 1024
        try:
            with open(tmp_path, "wb") as out:
                start = 0
                while True:
                    if self._closed:
                        out.close()
                        os.remove(tmp_path)
                        return None, ctype
                    end = start + chunk_step - 1
                    if expected_total is not None:
                        if start >= expected_total:
                            break
                        end = min(end, expected_total - 1)
                    headers = dict(base_headers)
                    headers["Range"] = f"bytes={start}-{end}"
                    with self._session.get(url, headers=headers, stream=True, timeout=20) as resp:
                        if resp.status_code not in (200, 206):
                            out.close()
                            os.remove(tmp_path)
                            return None, ctype
                        if start == 0:
                            ctype = (resp.headers.get("Content-Type") or "audio/webm").split(";")[0].strip()
                            if ctype.startswith("text/"):
                                out.close()
                                os.remove(tmp_path)
                                return None, ctype
                        cr = resp.headers.get("Content-Range") or ""
                        if "/" in cr:
                            try:
                                parsed_total = int(cr.rsplit("/", 1)[1])
                                if parsed_total > MAX_UPLOAD_BYTES:
                                    out.close()
                                    os.remove(tmp_path)
                                    return None, ctype
                                expected_total = parsed_total
                            except ValueError:
                                pass

                        part_bytes = 0
                        for chunk in resp.iter_content(chunk_size=128 * 1024):
                            if self._closed:
                                out.close()
                                os.remove(tmp_path)
                                return None, ctype
                            if chunk:
                                total_written += len(chunk)
                                part_bytes += len(chunk)
                                if total_written > MAX_UPLOAD_BYTES:
                                    out.close()
                                    os.remove(tmp_path)
                                    return None, ctype
                                out.write(chunk)

                        # Sunucu Range desteklemedi ve tek seferde tam dosyayı (200) döndürdü
                        if resp.status_code == 200 or part_bytes == 0:
                            break
                        start += part_bytes
                        if expected_total is not None and start >= expected_total:
                            break
                        if expected_total is None and part_bytes < chunk_step:
                            break
            return tmp_path, ctype or "audio/webm"
        except Exception as e:
            log.warning("Telegram önbellek ses indirme hatası: %s", e)
            if os.path.exists(tmp_path):
                try:
                    os.remove(tmp_path)
                except OSError:
                    pass
            return None, "audio/webm"

    def _fetch_thumbnail_jpeg(self, song: dict) -> bytes | None:
        """Telegram sendAudio kapağı için <=320x320 (<200KB) kare JPEG üretir."""
        thumb_url = (song.get("thumbnail") or "").strip()
        if not thumb_url.startswith(("http://", "https://")):
            return None
        try:
            resp = self._session.get(thumb_url, timeout=6)
            if resp.status_code != 200 or not resp.content:
                return None
            with Image.open(io.BytesIO(resp.content)) as raw:
                img = raw.convert("RGB")
            w, h = img.size
            side = min(w, h)
            left, top = (w - side) // 2, (h - side) // 2
            img = img.crop((left, top, left + side, top + side))
            img.thumbnail((320, 320), Image.Resampling.LANCZOS)
            buf = io.BytesIO()
            img.save(buf, "JPEG", quality=82)
            out = buf.getvalue()
            return out if len(out) <= 200 * 1024 else None
        except Exception:
            return None

    def local_stream_cache_stats(self) -> tuple[int, int]:
        """Yerel `telegram_stream_cache/` klasöründeki (dosya_sayısı, toplam_bayt) bilgisini döner."""
        d = os.path.join(self.data_dir, LOCAL_STREAM_CACHE_DIRNAME)
        if not os.path.isdir(d):
            return 0, 0
        count = total = 0
        for name in os.listdir(d):
            full = os.path.join(d, name)
            try:
                if os.path.isfile(full):
                    total += os.path.getsize(full)
                    count += 1
            except OSError:
                pass
        return count, total

    def clear_local_stream_cache(self) -> tuple[int, int]:
        """Yerel `telegram_stream_cache/` dosyalarını temizler (Telegram'daki bulut kopyaları korunur)."""
        d = os.path.join(self.data_dir, LOCAL_STREAM_CACHE_DIRNAME)
        if not os.path.isdir(d):
            return 0, 0
        count = total = 0
        for name in os.listdir(d):
            full = os.path.join(d, name)
            try:
                if os.path.isfile(full):
                    sz = os.path.getsize(full)
                    os.remove(full)
                    count += 1
                    total += sz
            except OSError:
                pass
        return count, total

    def backup_library_to_telegram(self, store, settings: dict) -> tuple[bool, str]:
        """Tüm çalma listelerini ve kapakları (gizli anahtarlar hariç) Telegram grubuna yedekler."""
        from mustiefly_qt.helpers.backup import export_library

        token = self._token()
        chat_id = self._chat_id()
        if not token or not chat_id:
            return False, "Önce Bot Token ve Kanal / Chat ID gir."

        fd, tmp_path = tempfile.mkstemp(prefix="audifly_lib_bkp_", suffix=".json")
        os.close(fd)
        try:
            err = export_library(store, tmp_path, settings=settings)
            if err:
                return False, f"Yedek oluşturulamadı: {err}"
            size = os.path.getsize(tmp_path)
            if size > MAX_UPLOAD_BYTES:
                return False, "Kütüphane yedeği 20 MB Telegram Bot API sınırını aşıyor."
            with open(tmp_path, "rb") as fh:
                resp = self._session.post(
                    f"{TELEGRAM_API_BASE}/bot{token}/sendDocument",
                    data={
                        "chat_id": chat_id,
                        "caption": f"Audifly Kütüphane Yedeği ({len(store.playlists)} liste)",
                        "disable_notification": "true",
                    },
                    files={"document": (REMOTE_LIBRARY_BACKUP_FILENAME, fh, "application/json")},
                    timeout=UPLOAD_TIMEOUT,
                )
            data = resp.json() if resp.content else {}
            if resp.status_code != 200 or not data.get("ok"):
                return False, "Kütüphane yedeği Telegram'a gönderilemedi."
            doc = (data.get("result") or {}).get("document") or {}
            file_id = doc.get("file_id")
            if not file_id:
                return False, "Telegram yanıtında yedek file_id bulunamadı."
            with self._lock:
                self._meta["library_backup_file_id"] = file_id
                self._meta["library_backup_at"] = int(time.time())
            self._save_meta()
            self.backup_index_to_telegram()
            return True, f"Kütüphane Telegram'a yedeklendi ({len(store.playlists)} liste, {size / 1024:.0f} KB)."
        except Exception as e:
            return False, f"Yedekleme hatası: {_mask_token(str(e), token)}"
        finally:
            if os.path.exists(tmp_path):
                try:
                    os.remove(tmp_path)
                except OSError:
                    pass

    def download_library_backup_from_telegram(self) -> tuple[bool, str]:
        """Telegram'daki son kütüphane yedeğini geçici dosyaya indirir. (ok, dosya_yolu_veya_hata)."""
        token = self._token()
        chat_id = self._chat_id()
        if not token or not chat_id:
            return False, "Önce Bot Token ve Kanal / Chat ID gir."

        with self._lock:
            file_id = self._meta.get("library_backup_file_id")
        if not file_id:
            # Yeni PC'de önce sabitlenmiş indeksi çekip yedek file_id'sini öğren
            self.sync_index_from_telegram()
            with self._lock:
                file_id = self._meta.get("library_backup_file_id")
        if not file_id:
            return False, "Telegram'da kayıtlı kütüphane yedeği bulunamadı. Önce 'Listeleri Yedekle' yap."

        fd, tmp_path = tempfile.mkstemp(prefix="audifly_lib_restore_", suffix=".json")
        os.close(fd)
        try:
            gf = self._session.get(
                f"{TELEGRAM_API_BASE}/bot{token}/getFile",
                params={"file_id": file_id},
                timeout=HTTP_TIMEOUT,
            )
            gf_data = gf.json() if gf.content else {}
            fpath = (gf_data.get("result") or {}).get("file_path") if gf_data.get("ok") else None
            if not fpath:
                os.remove(tmp_path)
                return False, "Kütüphane yedeği Telegram'dan okunamadı."
            dl = self._session.get(
                f"{TELEGRAM_API_BASE}/file/bot{token}/{fpath.lstrip('/')}",
                timeout=UPLOAD_TIMEOUT,
            )
            if dl.status_code != 200:
                os.remove(tmp_path)
                return False, f"Yedek indirilemedi (HTTP {dl.status_code})."
            with open(tmp_path, "wb") as out:
                out.write(dl.content)
            return True, tmp_path
        except Exception as e:
            if os.path.exists(tmp_path):
                try:
                    os.remove(tmp_path)
                except OSError:
                    pass
            return False, f"İndirme hatası: {_mask_token(str(e), token)}"

    def poll_incoming_youtube_urls(self) -> list[str]:
        """Kullanıcının kendi Telegram grubuna attığı yeni YouTube linklerini toplar.
        Uygulama kapalıyken biriken tüm mesajları (Telegram 24 saat saklar) tek seferde boşaltır."""
        if self._closed or not self.is_configured():
            return []
        token = self._token()
        target_chat = self._chat_id()
        with self._lock:
            last_id = int(self._meta.get("last_update_id") or 0)

        urls: list[str] = []
        seen: set[str] = set()
        max_uid = last_id
        try:
            for _page in range(5):  # en fazla 500 birikmiş mesajı tek seferde boşalt
                params = {
                    "timeout": 0,
                    "limit": 100,
                    "allowed_updates": json.dumps(["message", "channel_post"]),
                }
                if max_uid > 0:
                    params["offset"] = max_uid + 1
                resp = self._session.get(
                    f"{TELEGRAM_API_BASE}/bot{token}/getUpdates",
                    params=params,
                    timeout=HTTP_TIMEOUT,
                )
                if resp.status_code != 200:
                    break
                data = resp.json() if resp.content else {}
                if not data.get("ok"):
                    break
                batch = data.get("result") or []
                if not batch:
                    break
                for upd in batch:
                    uid = int(upd.get("update_id") or 0)
                    if uid > max_uid:
                        max_uid = uid
                    msg = upd.get("message") or upd.get("channel_post")
                    if not isinstance(msg, dict):
                        continue
                    if (msg.get("from") or {}).get("is_bot"):
                        continue
                    chat = msg.get("chat") or {}
                    chat_id_str = str(chat.get("id", ""))
                    text = (msg.get("text") or msg.get("caption") or "").strip()
                    if chat_id_str != target_chat:
                        log.info(
                            "Telegram mesajı farklı sohbetten geldiği için atlandı (gelen=%s, ayarlı=%s, tip=%s)",
                            chat_id_str, target_chat, chat.get("type"),
                        )
                        continue
                    if not text:
                        continue
                    found = _YT_URL_FINDER.findall(text)
                    if not found:
                        log.info("Telegram mesajında YouTube linki bulunamadı: %r", text[:80])
                    for m in found:
                        clean = m.rstrip(".,;:!?)")
                        if not clean.startswith(("http://", "https://")):
                            clean = "https://" + clean
                        if clean not in seen:
                            seen.add(clean)
                            urls.append(clean)
                if len(batch) < 100:
                    break
            if max_uid > last_id:
                with self._lock:
                    self._meta["last_update_id"] = max_uid
                self._save_meta()
            if urls:
                log.info("Telegram grubundan %d YouTube linki alındı.", len(urls))
            return urls
        except Exception as e:
            log.warning("Telegram gelen link tarama hatası: %s", _mask_token(str(e), token))
            return []

    def notify_chat(self, text: str):
        """Gruba sessiz bilgi mesajı yollar (örn. telefondan atılan link eklendi onayı)."""
        if self._closed or not self.is_configured():
            return
        token = self._token()
        chat_id = self._chat_id()
        try:
            self._session.post(
                f"{TELEGRAM_API_BASE}/bot{token}/sendMessage",
                data={"chat_id": chat_id, "text": text[:500], "disable_notification": "true"},
                timeout=HTTP_TIMEOUT,
            )
        except Exception:
            pass

    def invalidate_local_file(self, song: dict):
        """Bozuk/açılamayan yerel Telegram akış önbellek dosyasını temizler."""
        tid = extract_track_id(song)
        if not tid:
            return
        d = os.path.join(self.data_dir, LOCAL_STREAM_CACHE_DIRNAME)
        if not os.path.isdir(d):
            return
        prefix = f"{tid}."
        for name in os.listdir(d):
            if name.startswith(prefix):
                try:
                    os.remove(os.path.join(d, name))
                except OSError:
                    pass

    def close(self):
        self._closed = True
        try:
            self._executor.shutdown(wait=False, cancel_futures=True)
        except Exception:
            pass
        try:
            self._session.close()
        except Exception:
            pass


def check_telegram_connection(bot_token: str, chat_id: str) -> tuple[bool, str]:
    """Bot token ve kanal/sohbet erişimini doğrular (getMe + getChat)."""
    token = (bot_token or "").strip()
    cid = (chat_id or "").strip()
    if not token:
        return False, "Bot Token boş."
    if not cid:
        return False, "Kanal / Chat ID boş (örn. -1001234567890)."

    try:
        me_resp = requests.get(f"{TELEGRAM_API_BASE}/bot{token}/getMe", timeout=HTTP_TIMEOUT)
        me_data = me_resp.json() if me_resp.content else {}
        if me_resp.status_code != 200 or not me_data.get("ok"):
            return False, "Bot Token geçersiz. @BotFather'dan aldığın token'ı kontrol et."
        bot_user = (me_data.get("result") or {}).get("username") or "bot"

        chat_resp = requests.get(
            f"{TELEGRAM_API_BASE}/bot{token}/getChat",
            params={"chat_id": cid},
            timeout=HTTP_TIMEOUT,
        )
        chat_data = chat_resp.json() if chat_resp.content else {}
        if chat_resp.status_code != 200 or not chat_data.get("ok"):
            desc = (chat_data.get("description") or "") if isinstance(chat_data, dict) else ""
            return False, (
                f"Kanal bulunamadı ({desc or f'HTTP {chat_resp.status_code}'}). "
                f"@{bot_user} botunu kanala yönetici olarak eklediğinden ve Chat ID'nin doğru olduğundan emin ol."
            )
        chat_title = (chat_data.get("result") or {}).get("title") or cid
        return True, f"Bağlantı başarılı! Bot: @{bot_user} → Kanal: {chat_title}"
    except requests.exceptions.RequestException as e:
        return False, f"Telegram'a bağlanılamadı: {_mask_token(str(e), token)}"
