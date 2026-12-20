from mustiefly_qt.services.firebase_sync import (
    FirebaseSyncService,
    _dict_to_doc,
    _doc_to_dict,
    merge_remote_library_into_pc,
)


def test_firestore_value_roundtrip():
    payload = {
        "playlists": {"Gece": ["dQw4w9WgXcQ", "abc12345678"]},
        "likedIds": ["dQw4w9WgXcQ"],
        "recentIds": ["dQw4w9WgXcQ"],
        "playCounts": {"dQw4w9WgXcQ": 7},
        "updatedAt": 1760000000000,
        "updatedBy": "pc",
        "schemaVersion": 1,
        "playing": True,
    }
    doc = _dict_to_doc(payload)
    decoded = _doc_to_dict(doc)
    assert decoded == payload


def test_build_and_merge_remote_library():
    pc_playlists = {
        "Varsayılan": [
            {
                "title": "Song A",
                "webpage_url": "https://youtu.be/dQw4w9WgXcQ",
                "uploader": "Artist A",
                "liked": False,
                "play_count": 2,
                "last_played": "2026-12-19T20:00:00",
            },
            {
                "title": "Song B",
                "webpage_url": "https://youtu.be/qgSVE71wNec",
                "uploader": "Artist B",
                "liked": True,
                "play_count": 5,
            },
        ]
    }
    payload = FirebaseSyncService.build_library_payload(pc_playlists)
    assert payload["updatedBy"] == "pc"
    assert payload["schemaVersion"] == 1
    assert payload["likedIds"] == ["qgSVE71wNec"]
    assert payload["playCounts"]["dQw4w9WgXcQ"] == 2
    assert payload["playlists"]["Varsayılan"] == ["dQw4w9WgXcQ", "qgSVE71wNec"]

    # Mobilden gelen güncelleme: Song A beğenilmiş, play_count=9, yeni "Yol" listesi var
    remote = {
        "playlists": {"Yol": ["dQw4w9WgXcQ", "unknownId999"]},
        "likedIds": ["dQw4w9WgXcQ"],
        "playCounts": {"dQw4w9WgXcQ": 9, "qgSVE71wNec": 1},
        "updatedAt": 1760000005000,
        "updatedBy": "mobile",
        "schemaVersion": 1,
    }
    changed, touched = merge_remote_library_into_pc(pc_playlists, remote)
    assert changed is True
    assert touched >= 3
    assert pc_playlists["Varsayılan"][0]["liked"] is True
    assert pc_playlists["Varsayılan"][0]["play_count"] == 9
    # Song B play_count düşürülmez (max alınır)
    assert pc_playlists["Varsayılan"][1]["play_count"] == 5
    # Yeni uzak liste PC'ye eklendi (katalogdaki eşleşen şarkı ile)
    assert "Yol" in pc_playlists
    assert len(pc_playlists["Yol"]) == 1
    assert pc_playlists["Yol"][0]["title"] == "Song A"

    # authoritative_likes=True olduğunda uzakta beğenisi kaldırılan şarkı PC'de de kalkar
    remote_unlike = {
        "likedIds": ["dQw4w9WgXcQ"],  # Song B (qgSVE71wNec) çıkarıldı
        "updatedAt": 1760000010000,
        "updatedBy": "mobile",
        "schemaVersion": 1,
    }
    changed2, _ = merge_remote_library_into_pc(
        pc_playlists, remote_unlike, authoritative_likes=True
    )
    assert changed2 is True
    assert pc_playlists["Varsayılan"][1]["liked"] is False


def test_google_user_username_suggestion_and_creation(tmp_path, monkeypatch):
    from mustiefly_qt.auth import service

    monkeypatch.setattr(service, "BASE_DIR", str(tmp_path))
    monkeypatch.setattr(service, "USERS_DIR", str(tmp_path / "users"))
    monkeypatch.setattr(service, "USERS_FILE", str(tmp_path / "users.json"))
    monkeypatch.setattr(service, "SESSION_FILE", str(tmp_path / "last_session.json"))

    assert service.suggest_username_from_email("Mustafa.38@gmail.com") == "Mustafa.38"
    assert service.suggest_username_from_email("a@b.com").startswith("a_user")

    ok, uname = service.login_or_create_google_user(
        "mustiefly_pro",
        uid="uid_12345",
        email="mustafa@gmail.com",
        refresh_token="rt_secret_xyz",
        remember=True,
    )
    assert ok is True
    assert uname == "mustiefly_pro"
    assert service.find_user_by_firebase_uid("uid_12345") == "mustiefly_pro"
    assert service.get_remembered_username() == "mustiefly_pro"

    # Ayarlara Firebase bilgileri yazılmış olmalı
    settings = service.load_settings_for(service.user_data_paths("mustiefly_pro"))
    assert settings["firebase_sync_enabled"] is True
    assert settings["firebase_uid"] == "uid_12345"
    assert settings["firebase_email"] == "mustafa@gmail.com"


def test_parse_inbox_entry_with_and_without_target_playlist():
    from mustiefly_qt.services.firebase_sync import parse_inbox_entry

    assert parse_inbox_entry("https://youtu.be/dQw4w9WgXcQ") == (
        None,
        "https://youtu.be/dQw4w9WgXcQ",
    )
    assert parse_inbox_entry("playlist:Gece Sürüşü|https://youtu.be/dQw4w9WgXcQ") == (
        "Gece Sürüşü",
        "https://youtu.be/dQw4w9WgXcQ",
    )
