"""Editing a person in the panel goes to the server FIRST (owner 2026-12-12,
Frances #593: "no lo guarda si quiero entrar a esa cuenta con ese número").

The hand-patched chunk (CLAUDE.md #30) used to write the Firestore card
first and turn any server refusal into a note on a green "actualizado" toast,
so a phone the server never took looked saved. Now the server validates and
normalizes (test_admin_phone_edit.py) and only an accepted edit is mirrored,
with the phone exactly as the server stored it."""
from pathlib import Path

CHUNK = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets" / "users-DWu98l86.js"


def test_save_is_server_first_and_mirrors_the_server_phone():
    src = CHUNK.read_text(encoding="utf-8")
    assert "guard-pin panel_profile_server_first" in src
    assert ("async function oe(e,t,s){const a=p(e),srv=await z(e,t,s),f={...s};"
            in src)
    assert 'f.phone=srv.phone' in src
    assert "return Object.keys(i).length>0?await P(`/admin/users/${n}`,i):null}" in src


def test_no_green_toast_for_a_change_the_server_refused():
    src = CHUNK.read_text(encoding="utf-8")
    assert "Los cambios se guardaron en el panel, pero no se sincronizaron" not in src
