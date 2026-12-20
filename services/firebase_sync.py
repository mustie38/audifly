"""Audifly Firebase Bulut Senkronizasyon Servisi (PC).

Telegram ses dosyalarını (sınırsız) saklarken Firebase Firestore yalnızca hafif
JSON üstverilerini tutar:
  - /users/{uid}/sync/library  (çalma listeleri, beğeniler, son çalınanlar, dinlenme sayıları)
  - /users/{uid}/sync/playback (diğer cihazda ne çalıyor + kaldığın yerden devam et)

Ağır SDK gerektirmez; standart Firebase Auth + Firestore REST API üzerinden çalışır.
"""
from __future__ import annotations

import threading
import time
import webbrowser
from http.server import BaseHTTPRequestHandler, HTTPServer
from typing import Any

import requests

from mustiefly_qt.helpers.logging_setup import get_logger
from mustiefly_qt.services.telegram_cache import extract_track_id

log = get_logger(__name__)

# Varsayılan Audifly Sync Firebase projesi (Web API Key istemci tanımlayıcısıdır;
# veri güvenliği Firestore Security Rules + Firebase Auth uid eşleşmesi ile sağlanır.)
DEFAULT_FIREBASE_PROJECT_ID = "audifly-sync-3838"
DEFAULT_FIREBASE_API_KEY = "AIzaSyDnjI8RW6rvB8ggY5dkWd0VPahS_o9hwro"

_IDENTITY_BASE = "https://identitytoolkit.googleapis.com/v1"
_TOKEN_URL = "https://securetoken.googleapis.com/v1/token"
_FIRESTORE_BASE = "https://firestore.googleapis.com/v1"
_GOOGLE_REDIRECT_PORT = 43821
_GOOGLE_REDIRECT_URI = f"http://localhost:{_GOOGLE_REDIRECT_PORT}/callback"
_HTTP_TIMEOUT = 12

_OAUTH_BRIDGE_HTML = """<!doctype html>
<html lang="tr"><head><meta charset="utf-8"><title>Audifly Google Giriş</title>
<style>body{background:#0e0d16;color:#f0ecf8;font-family:system-ui,sans-serif;
display:flex;align-items:center;justify-content:center;height:100vh;margin:0;text-align:center}
.card{background:#16141f;padding:28px 36px;border-radius:16px;border:1px solid #2b2640;max-width:420px}
h2{margin:0 0 8px;color:#FF7A3D}p{margin:0;color:#b8b0cc;font-size:14px}</style></head>
<body><div class="card"><h2 id="t">⏳ Giriş tamamlanıyor…</h2>
<p id="m">Lütfen birkaç saniye bekle.</p></div>
<script>
(async function(){
  try {
    const r = await fetch('/finish', {
      method: 'POST',
      headers: {'Content-Type': 'text/plain'},
      body: window.location.href
    });
    if (r.ok) {
      document.getElementById('t').textContent = '✅ Giriş Başarılı!';
      document.getElementById('m').textContent = 'Bu sekmeyi kapatıp Audifly uygulamasına dönebilirsin.';
    } else {
      document.getElementById('t').textContent = '⚠️ Giriş Tamamlanamadı';
      document.getElementById('m').textContent = 'Audifly üzerinden tekrar dene.';
    }
  } catch (e) {
    document.getElementById('t').textContent = '⚠️ Bağlantı Hatası';
    document.getElementById('m').textContent = String(e);
  }
})();
</script></body></html>"""


def _friendly_auth_error(code: str) -> str:
    c = (code or "").upper()
    if "EMAIL_NOT_FOUND" in c or "INVALID_LOGIN_CREDENTIALS" in c or "INVALID_PASSWORD" in c:
        return "E-posta veya şifre hatalı."
    if "EMAIL_EXISTS" in c:
        return "Bu e-posta zaten kayıtlı. 'Giriş Yap' butonunu kullan."
    if "WEAK_PASSWORD" in c:
        return "Şifre en az 6 karakter olmalı."
    if "INVALID_EMAIL" in c:
        return "Geçerli bir e-posta adresi gir."
    if "TOO_MANY_ATTEMPTS" in c:
        return "Çok fazla deneme yapıldı, biraz bekleyip tekrar dene."
    return f"Kimlik doğrulama hatası: {code or 'bilinmeyen hata'}"


def _to_fs_value(val: Any) -> dict:
    """Python değerini Firestore REST Value nesnesine dönüştürür."""
    if val is None:
        return {"nullValue": None}
    if isinstance(val, bool):
        return {"booleanValue": val}
    if isinstance(val, int):
        return {"integerValue": str(val)}
    if isinstance(val, float):
        return {"integerValue": str(int(val))}
    if isinstance(val, str):
        return {"stringValue": val}
    if isinstance(val, (list, tuple)):
        return {"arrayValue": {"values": [_to_fs_value(v) for v in val]}}
    if isinstance(val, dict):
        return {"mapValue": {"fields": {str(k): _to_fs_value(v) for k, v in val.items()}}}
    return {"stringValue": str(val)}


def _from_fs_value(node: Any) -> Any:
    """Firestore REST Value nesnesini Python değerine çözer."""
    if not isinstance(node, dict):
        return None
    if "nullValue" in node:
        return None
    if "booleanValue" in node:
        return bool(node["booleanValue"])
    if "integerValue" in node:
        try:
            return int(node["integerValue"])
        except (TypeError, ValueError):
            return 0
    if "doubleValue" in node:
        try:
            return float(node["doubleValue"])
        except (TypeError, ValueError):
            return 0.0
    if "stringValue" in node:
        return str(node["stringValue"])
    if "arrayValue" in node:
        vals = node["arrayValue"].get("values") or []
        return [_from_fs_value(v) for v in vals]
    if "mapValue" in node:
        fields = node["mapValue"].get("fields") or {}
        return {k: _from_fs_value(v) for k, v in fields.items()}
    return None


def _doc_to_dict(doc: dict) -> dict:
    fields = doc.get("fields") if isinstance(doc, dict) else None
    if not isinstance(fields, dict):
        return {}
    return {k: _from_fs_value(v) for k, v in fields.items()}


def _dict_to_doc(data: dict) -> dict:
    return {"fields": {str(k): _to_fs_value(v) for k, v in data.items()}}


def _clamp_str(val: Any, max_len: int) -> str:
    s = str(val or "").strip()
    return s[:max_len] if len(s) > max_len else s


class FirebaseSyncService:
    """PC Audifly ↔ Firebase Firestore çift yönlü senkronizasyon servisi."""

    def __init__(
        self,
        project_id: str = DEFAULT_FIREBASE_PROJECT_ID,
        api_key: str = DEFAULT_FIREBASE_API_KEY,
    ):
        self.project_id = (project_id or DEFAULT_FIREBASE_PROJECT_ID).strip()
        self.api_key = (api_key or DEFAULT_FIREBASE_API_KEY).strip()
        self.email: str = ""
        self.uid: str = ""
        self.refresh_token: str = ""
        self._id_token: str = ""
        self._id_token_expires_at: float = 0.0
        self.enabled: bool = False
        self._lock = threading.Lock()
        self._last_pushed_library_ts: int = 0
        self._session = requests.Session()

    def close(self) -> None:
        try:
            self._session.close()
        except Exception:
            pass

    def configure(
        self,
        *,
        enabled: bool = False,
        email: str = "",
        uid: str = "",
        refresh_token: str = "",
        project_id: str = "",
        api_key: str = "",
    ) -> None:
        with self._lock:
            self.enabled = bool(enabled)
            self.email = (email or "").strip()
            self.uid = (uid or "").strip()
            new_rt = (refresh_token or "").strip()
            if new_rt != self.refresh_token:
                self.refresh_token = new_rt
                self._id_token = ""
                self._id_token_expires_at = 0.0
            if project_id:
                self.project_id = project_id.strip()
            if api_key:
                self.api_key = api_key.strip()

    @property
    def is_signed_in(self) -> bool:
        return bool(self.uid and self.refresh_token)

    @property
    def is_active(self) -> bool:
        return self.enabled and self.is_signed_in

    def sign_out(self) -> None:
        with self._lock:
            self.email = ""
            self.uid = ""
            self.refresh_token = ""
            self._id_token = ""
            self._id_token_expires_at = 0.0
            self.enabled = False

    def sign_in(self, email: str, password: str) -> tuple[bool, str, dict]:
        return self._auth_request("accounts:signInWithPassword", email, password)

    def sign_up(self, email: str, password: str) -> tuple[bool, str, dict]:
        return self._auth_request("accounts:signUp", email, password)

    def sign_in_with_google(self, timeout_sec: int = 120) -> tuple[bool, str, dict]:
        """Tarayıcı üzerinden Google ile giriş yapar ve Firebase oturumu açar."""
        try:
            init_resp = requests.post(
                f"{_IDENTITY_BASE}/accounts:createAuthUri",
                params={"key": self.api_key},
                json={
                    "continueUri": _GOOGLE_REDIRECT_URI,
                    "providerId": "google.com",
                },
                timeout=_HTTP_TIMEOUT,
            )
            init_data = init_resp.json() if init_resp.content else {}
            auth_uri = str(init_data.get("authUri") or "")
            session_id = str(init_data.get("sessionId") or "")
            if init_resp.status_code != 200 or not auth_uri or not session_id:
                code = (init_data.get("error") or {}).get("message", f"HTTP {init_resp.status_code}")
                return False, f"Google girişi başlatılamadı: {code}", {}
        except requests.RequestException as e:
            return False, f"Ağ hatası: {type(e).__name__}", {}

        captured: dict[str, str] = {"url": ""}
        done_evt = threading.Event()

        class _Handler(BaseHTTPRequestHandler):
            def log_message(self, format, *args):  # noqa: A002
                return

            def do_GET(self):  # noqa: N802
                if self.path.startswith("/callback"):
                    body = _OAUTH_BRIDGE_HTML.encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "text/html; charset=utf-8")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                else:
                    self.send_response(404)
                    self.end_headers()

            def do_POST(self):  # noqa: N802
                if self.path == "/finish":
                    length = int(self.headers.get("Content-Length") or 0)
                    raw = self.rfile.read(min(length, 16384)).decode("utf-8", errors="ignore")
                    captured["url"] = raw.strip()
                    self.send_response(200)
                    self.end_headers()
                    self.wfile.write(b"OK")
                    done_evt.set()
                else:
                    self.send_response(404)
                    self.end_headers()

        class _ReusableHTTPServer(HTTPServer):
            allow_reuse_address = True

        try:
            server = _ReusableHTTPServer(("127.0.0.1", _GOOGLE_REDIRECT_PORT), _Handler)
            server.timeout = 1.0
        except OSError as e:
            return False, f"Yerel port ({_GOOGLE_REDIRECT_PORT}) açılamadı: {e}", {}

        def _serve():
            deadline = time.time() + timeout_sec
            while not done_evt.is_set() and time.time() < deadline:
                server.handle_request()

        srv_thread = threading.Thread(target=_serve, daemon=True, name="fb-google-oauth")
        srv_thread.start()
        try:
            sep = "&" if "?" in auth_uri else "?"
            webbrowser.open(f"{auth_uri}{sep}prompt=select_account")
            done_evt.wait(timeout=timeout_sec)
        finally:
            try:
                server.server_close()
            except Exception:
                pass

        callback_url = captured["url"]
        if not callback_url or "id_token=" not in callback_url:
            return False, "Google girişi iptal edildi veya zaman aşımına uğradı.", {}

        try:
            idp_resp = requests.post(
                f"{_IDENTITY_BASE}/accounts:signInWithIdp",
                params={"key": self.api_key},
                json={
                    "requestUri": callback_url,
                    "sessionId": session_id,
                    "returnIdpCredential": True,
                    "returnSecureToken": True,
                },
                timeout=_HTTP_TIMEOUT,
            )
            data = idp_resp.json() if idp_resp.content else {}
            if idp_resp.status_code != 200:
                code = (data.get("error") or {}).get("message", f"HTTP {idp_resp.status_code}")
                return False, _friendly_auth_error(code), {}
            uid = str(data.get("localId") or "")
            em = str(data.get("email") or "")
            id_token = str(data.get("idToken") or "")
            refresh_token = str(data.get("refreshToken") or "")
            expires_in = int(data.get("expiresIn") or 3600)
            if not uid or not refresh_token:
                return False, "Firebase Google oturumu eksik bilgi döndürdü.", {}
            with self._lock:
                self.email = em
                self.uid = uid
                self.refresh_token = refresh_token
                self._id_token = id_token
                self._id_token_expires_at = time.time() + max(60, expires_in - 60)
                self.enabled = True
            return True, f"Google ile giriş yapıldı: {em}", {
                "email": em,
                "uid": uid,
                "refresh_token": refresh_token,
            }
        except requests.RequestException as e:
            return False, f"Ağ hatası: {type(e).__name__}", {}

    def _auth_request(self, endpoint: str, email: str, password: str) -> tuple[bool, str, dict]:
        em = (email or "").strip()
        pw = password or ""
        if not em or not pw:
            return False, "E-posta ve şifre gerekli.", {}
        try:
            resp = self._session.post(
                f"{_IDENTITY_BASE}/{endpoint}",
                params={"key": self.api_key},
                json={"email": em, "password": pw, "returnSecureToken": True},
                timeout=_HTTP_TIMEOUT,
            )
            data = resp.json() if resp.content else {}
            if resp.status_code != 200:
                code = (data.get("error") or {}).get("message", f"HTTP {resp.status_code}")
                return False, _friendly_auth_error(code), {}
            uid = str(data.get("localId") or "")
            id_token = str(data.get("idToken") or "")
            refresh_token = str(data.get("refreshToken") or "")
            expires_in = int(data.get("expiresIn") or 3600)
            if not uid or not refresh_token:
                return False, "Firebase eksik oturum bilgisi döndürdü.", {}
            with self._lock:
                self.email = em
                self.uid = uid
                self.refresh_token = refresh_token
                self._id_token = id_token
                self._id_token_expires_at = time.time() + max(60, expires_in - 60)
                self.enabled = True
            return True, f"Giriş yapıldı: {em}", {
                "email": em,
                "uid": uid,
                "refresh_token": refresh_token,
            }
        except requests.RequestException as e:
            return False, f"Ağ hatası: {type(e).__name__}", {}

    def _ensure_id_token(self) -> str | None:
        with self._lock:
            if self._id_token and time.time() < self._id_token_expires_at:
                return self._id_token
            rt = self.refresh_token
            api_key = self.api_key
        if not rt:
            return None
        try:
            resp = self._session.post(
                _TOKEN_URL,
                params={"key": api_key},
                data={"grant_type": "refresh_token", "refresh_token": rt},
                timeout=_HTTP_TIMEOUT,
            )
            if resp.status_code != 200:
                log.warning("Firebase token yenileme başarısız: HTTP %s", resp.status_code)
                return None
            data = resp.json()
            id_token = str(data.get("id_token") or "")
            new_rt = str(data.get("refresh_token") or rt)
            uid = str(data.get("user_id") or "")
            expires_in = int(data.get("expires_in") or 3600)
            if not id_token:
                return None
            with self._lock:
                self._id_token = id_token
                self.refresh_token = new_rt
                if uid:
                    self.uid = uid
                self._id_token_expires_at = time.time() + max(60, expires_in - 60)
            return id_token
        except requests.RequestException as e:
            log.warning("Firebase token yenileme ağ hatası: %s", type(e).__name__)
            return None

    def _doc_url(self, doc_id: str) -> str:
        return (
            f"{_FIRESTORE_BASE}/projects/{self.project_id}"
            f"/databases/(default)/documents/users/{self.uid}/sync/{doc_id}"
        )

    def _get_doc(self, doc_id: str) -> dict | None:
        if not self.is_signed_in:
            return None
        token = self._ensure_id_token()
        if not token:
            return None
        try:
            resp = self._session.get(
                self._doc_url(doc_id),
                headers={"Authorization": f"Bearer {token}"},
                timeout=_HTTP_TIMEOUT,
            )
            if resp.status_code == 404:
                return None
            if resp.status_code == 401:
                with self._lock:
                    self._id_token = ""
                    self._id_token_expires_at = 0.0
                token = self._ensure_id_token()
                if not token:
                    return None
                resp = requests.get(
                    self._doc_url(doc_id),
                    headers={"Authorization": f"Bearer {token}"},
                    timeout=_HTTP_TIMEOUT,
                )
            if resp.status_code != 200:
                log.warning("Firestore GET %s başarısız: HTTP %s", doc_id, resp.status_code)
                return None
            return _doc_to_dict(resp.json())
        except requests.RequestException as e:
            log.warning("Firestore GET %s ağ hatası: %s", doc_id, type(e).__name__)
            return None

    def _put_doc(self, doc_id: str, payload: dict) -> bool:
        if not self.is_signed_in:
            return False
        token = self._ensure_id_token()
        if not token:
            return False
        body = _dict_to_doc(payload)
        try:
            resp = self._session.patch(
                self._doc_url(doc_id),
                headers={"Authorization": f"Bearer {token}"},
                json=body,
                timeout=_HTTP_TIMEOUT,
            )
            if resp.status_code == 401:
                with self._lock:
                    self._id_token = ""
                    self._id_token_expires_at = 0.0
                token = self._ensure_id_token()
                if not token:
                    return False
                resp = requests.patch(
                    self._doc_url(doc_id),
                    headers={"Authorization": f"Bearer {token}"},
                    json=body,
                    timeout=_HTTP_TIMEOUT,
                )
            if resp.status_code != 200:
                log.warning("Firestore PATCH %s başarısız: HTTP %s %s", doc_id, resp.status_code, resp.text[:200])
                return False
            return True
        except requests.RequestException as e:
            log.warning("Firestore PATCH %s ağ hatası: %s", doc_id, type(e).__name__)
            return False

    # ------------------------------------------------------------------
    # Kütüphane Senkronu (playlists, likedIds, recentIds, playCounts)
    # ------------------------------------------------------------------
    @staticmethod
    def build_library_payload(playlists: dict[str, list[dict]]) -> dict:
        """PC PlaylistStore verisini Firestore 'library' şemasına dönüştürür."""
        pl_map: dict[str, list[str]] = {}
        liked_set: list[str] = []
        liked_seen: set[str] = set()
        play_counts: dict[str, int] = {}
        recents_pairs: list[tuple[str, str]] = []

        for pl_name, songs in list(playlists.items())[:200]:
            if not isinstance(pl_name, str) or not pl_name.strip() or not isinstance(songs, list):
                continue
            ids: list[str] = []
            seen_in_pl: set[str] = set()
            for s in songs:
                tid = extract_track_id(s)
                if not tid:
                    continue
                if tid not in seen_in_pl:
                    seen_in_pl.add(tid)
                    ids.append(tid)
                if s.get("liked") is True and tid not in liked_seen and len(liked_set) < 5000:
                    liked_seen.add(tid)
                    liked_set.append(tid)
                cnt = int(s.get("play_count") or 0)
                if cnt > 0 and len(play_counts) < 10000:
                    play_counts[tid] = max(play_counts.get(tid, 0), cnt)
                lp = s.get("last_played")
                if isinstance(lp, str) and lp:
                    recents_pairs.append((lp, tid))
            pl_map[pl_name.strip()] = ids

        recents_pairs.sort(key=lambda x: x[0], reverse=True)
        recent_ids: list[str] = []
        r_seen: set[str] = set()
        for _, tid in recents_pairs:
            if tid not in r_seen:
                r_seen.add(tid)
                recent_ids.append(tid)
                if len(recent_ids) >= 200:
                    break

        return {
            "playlists": pl_map,
            "likedIds": liked_set,
            "recentIds": recent_ids,
            "playCounts": play_counts,
            "updatedAt": int(time.time() * 1000),
            "updatedBy": "pc",
            "schemaVersion": 1,
        }

    def push_library(self, playlists: dict[str, list[dict]]) -> bool:
        if not self.is_active:
            return False
        payload = self.build_library_payload(playlists)
        ok = self._put_doc("library", payload)
        if ok:
            self._last_pushed_library_ts = payload["updatedAt"]
        return ok

    def pull_library(self) -> dict | None:
        if not self.is_active:
            return None
        return self._get_doc("library")

    # ------------------------------------------------------------------
    # Canlı Çalan Durumu (playback)
    # ------------------------------------------------------------------
    def push_playback(
        self,
        *,
        title: str,
        artist: str,
        track_key: str,
        playing: bool,
        position_ms: int,
        duration_ms: int,
    ) -> bool:
        if not self.is_active:
            return False
        payload = {
            "device": "pc",
            "title": _clamp_str(title, 300),
            "artist": _clamp_str(artist, 300),
            "trackKey": _clamp_str(track_key, 500),
            "playing": bool(playing),
            "positionMs": max(0, min(86400000, int(position_ms or 0))),
            "durationMs": max(0, min(86400000, int(duration_ms or 0))),
            "updatedAt": int(time.time() * 1000),
        }
        return self._put_doc("playback", payload)

    def pull_playback(self) -> dict | None:
        if not self.is_active:
            return None
        return self._get_doc("playback")

    # ------------------------------------------------------------------
    # Kullanıcı Profili (username, email)
    # ------------------------------------------------------------------
    def pull_profile(self) -> dict | None:
        if not self.is_signed_in:
            return None
        return self._get_doc("profile")

    def push_profile(
        self,
        username: str,
        email: str = "",
        *,
        display_name: str = "",
        bio: str = "",
        avatar_emoji: str = "",
        avatar_color: str = "",
        avatar_photo: str = "",
        telegram_bot_token: str = "",
        telegram_chat_id: str = "",
    ) -> bool:
        if not self.is_signed_in:
            return False
        now_ms = int(time.time() * 1000)
        payload: dict[str, Any] = {
            "username": _clamp_str(username, 32),
            "updatedAt": now_ms,
            "createdAt": now_ms,
        }
        em = _clamp_str(email or self.email, 200)
        if em:
            payload["email"] = em
        dn = _clamp_str(display_name, 60)
        if dn:
            payload["displayName"] = dn
        b = _clamp_str(bio, 200)
        if b:
            payload["bio"] = b
        ae = _clamp_str(avatar_emoji, 16)
        if ae:
            payload["avatarEmoji"] = ae
        ac = _clamp_str(avatar_color, 16)
        if ac:
            payload["avatarColor"] = ac
        ap = (avatar_photo or "").strip()
        if ap and len(ap) <= 35000:
            payload["avatarPhoto"] = ap
        tg_tok = _clamp_str(telegram_bot_token, 200)
        if tg_tok:
            payload["telegramBotToken"] = tg_tok
        tg_cid = _clamp_str(telegram_chat_id, 64)
        if tg_cid:
            payload["telegramChatId"] = tg_cid
        return self._put_doc("profile", payload)

    # ------------------------------------------------------------------
    # Uzaktan Kumanda Komutları (command: toggle, next, prev, seek, volume, play_track)
    # ------------------------------------------------------------------
    def send_command(
        self,
        *,
        target: str,
        action: str,
        track_key: str = "",
        position_ms: int | None = None,
        volume: int | None = None,
    ) -> bool:
        if not self.is_active:
            return False
        now_ms = int(time.time() * 1000)
        payload: dict[str, Any] = {
            "id": f"{target}_{now_ms}",
            "target": target if target in ("pc", "mobile") else "mobile",
            "action": action,
            "createdAt": now_ms,
            "consumed": False,
        }
        if track_key:
            payload["trackKey"] = _clamp_str(track_key, 500)
        if position_ms is not None:
            payload["positionMs"] = max(0, min(86400000, int(position_ms)))
        if volume is not None:
            payload["volume"] = max(0, min(100, int(volume)))
        return self._put_doc("command", payload)

    def pull_command(self) -> dict | None:
        if not self.is_active:
            return None
        return self._get_doc("command")

    # ------------------------------------------------------------------
    # Çevrimdışı Link Kutusu (inbox: PC kapalıyken mobilden atılan YouTube linkleri)
    # ------------------------------------------------------------------
    def pull_inbox_urls(self) -> list[str]:
        if not self.is_active:
            return []
        doc = self._get_doc("inbox")
        if not isinstance(doc, dict):
            return []
        raw = doc.get("urls")
        if not isinstance(raw, list):
            return []
        return [str(u).strip() for u in raw if isinstance(u, str) and u.strip()][:100]

    def clear_inbox_urls(self) -> bool:
        if not self.is_active:
            return False
        return self._put_doc("inbox", {
            "urls": [],
            "updatedAt": int(time.time() * 1000),
        })

    # ------------------------------------------------------------------
    # Firebase Birlikte Dinle Odaları (/rooms/{roomCode})
    # ------------------------------------------------------------------
    def _room_url(self, code: str) -> str:
        clean = (code or "").strip().upper()
        return (
            f"{_FIRESTORE_BASE}/projects/{self.project_id}"
            f"/databases/(default)/documents/rooms/{clean}"
        )

    def get_room(self, code: str) -> dict | None:
        if not self.is_signed_in:
            return None
        token = self._ensure_id_token()
        if not token:
            return None
        try:
            resp = self._session.get(
                self._room_url(code),
                headers={"Authorization": f"Bearer {token}"},
                timeout=_HTTP_TIMEOUT,
            )
            if resp.status_code != 200:
                return None
            return _doc_to_dict(resp.json())
        except requests.RequestException:
            return None

    def put_room(self, code: str, payload: dict) -> bool:
        if not self.is_signed_in:
            return False
        token = self._ensure_id_token()
        if not token:
            return False
        try:
            resp = self._session.patch(
                self._room_url(code),
                headers={"Authorization": f"Bearer {token}"},
                json=_dict_to_doc(payload),
                timeout=_HTTP_TIMEOUT,
            )
            return resp.status_code == 200
        except requests.RequestException:
            return False


def parse_inbox_entry(raw: str) -> tuple[str | None, str]:
    """'playlist:ListeAdı|https://...' veya düz URL biçimini (hedef_liste, url) olarak ayrıştırır."""
    s = (raw or "").strip()
    if s.startswith("playlist:") and "|" in s:
        head, url = s.split("|", 1)
        pl = head[len("playlist:"):].strip()[:60]
        return (pl or None), url.strip()
    return None, s

    def mark_command_consumed(self, cmd: dict) -> bool:
        if not self.is_active or not isinstance(cmd, dict):
            return False
        payload: dict[str, Any] = {
            "id": _clamp_str(cmd.get("id") or "cmd", 100),
            "target": cmd.get("target") if cmd.get("target") in ("pc", "mobile") else "pc",
            "action": cmd.get("action") or "toggle",
            "createdAt": max(0, int(cmd.get("createdAt") or 0)),
            "consumed": True,
        }
        if isinstance(cmd.get("trackKey"), str):
            payload["trackKey"] = _clamp_str(cmd["trackKey"], 500)
        if isinstance(cmd.get("positionMs"), (int, float)):
            payload["positionMs"] = max(0, min(86400000, int(cmd["positionMs"])))
        if isinstance(cmd.get("volume"), (int, float)):
            payload["volume"] = max(0, min(100, int(cmd["volume"])))
        return self._put_doc("command", payload)


def merge_remote_library_into_pc(
    playlists: dict[str, list[dict]],
    remote: dict,
    *,
    authoritative_likes: bool = False,
) -> tuple[bool, int]:
    """Firestore'dan gelen kütüphane durumunu PC listeleriyle birleştirir.

    Döner: (değişiklik_oldu_mu, eklenen_veya_güncellenen_öğe_sayısı).
    authoritative_likes=True ise uzak beğeni listesi daha yeni kabul edilir ve
    uzakta beğenisi kaldırılan şarkıların PC'de de beğenisi kaldırılır.
    """
    if not isinstance(remote, dict):
        return False, 0

    changed = False
    touched = 0

    # Katalog haritası: track_id -> örnek şarkı kopyası
    catalog: dict[str, dict] = {}
    for songs in playlists.values():
        for s in songs:
            tid = extract_track_id(s)
            if tid and tid not in catalog:
                catalog[tid] = dict(s)

    remote_liked = set(str(x) for x in (remote.get("likedIds") or []) if x)
    remote_counts = {
        str(k): int(v)
        for k, v in (remote.get("playCounts") or {}).items()
        if isinstance(v, (int, float)) and int(v) > 0
    }

    # 1) Beğeni ve dinlenme sayılarını senkronize et (sayılarda max alınır)
    for songs in playlists.values():
        for s in songs:
            tid = extract_track_id(s)
            if not tid:
                continue
            should_like = tid in remote_liked
            if should_like and not s.get("liked"):
                s["liked"] = True
                changed = True
                touched += 1
            elif authoritative_likes and not should_like and s.get("liked"):
                s["liked"] = False
                changed = True
                touched += 1
            rc = remote_counts.get(tid, 0)
            if rc > int(s.get("play_count") or 0):
                s["play_count"] = rc
                changed = True
                touched += 1

    # 2) Uzak özel listeleri PC'ye ekle / eksik şarkıları tamamla
    remote_playlists = remote.get("playlists")
    if isinstance(remote_playlists, dict):
        for pl_name, raw_ids in remote_playlists.items():
            if not isinstance(pl_name, str) or not pl_name.strip() or not isinstance(raw_ids, list):
                continue
            name = pl_name.strip()
            existing_songs = playlists.get(name)
            existing_ids = {extract_track_id(s) for s in (existing_songs or [])}
            to_add = []
            for tid in raw_ids:
                tid_s = str(tid or "")
                if not tid_s or tid_s in existing_ids:
                    continue
                template = catalog.get(tid_s)
                if template:
                    copy_song = dict(template)
                    if tid_s in remote_liked:
                        copy_song["liked"] = True
                    to_add.append(copy_song)
                    existing_ids.add(tid_s)
            if to_add:
                if name not in playlists:
                    playlists[name] = to_add
                else:
                    playlists[name].extend(to_add)
                changed = True
                touched += len(to_add)

    return changed, touched
