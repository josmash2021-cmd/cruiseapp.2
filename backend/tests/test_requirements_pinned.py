"""Every library the server installs has an exact version (owner 2026-12-20).

`cryptography>=41.0.0` moved to 51 by itself on a 4-line deploy, refused the
way SSN_ENCRYPTION_KEY is written and the server did not start for ~7
minutes. An upgrade is a decision, never a side effect of a push."""
from pathlib import Path

_REQ = Path(__file__).resolve().parents[1] / "requirements.txt"


def test_no_library_can_upgrade_by_itself():
    lines = [l.split("#")[0].strip() for l in _REQ.read_text(encoding="utf-8").splitlines()]
    loose = [l for l in lines if l and not l.startswith("-") and "==" not in l.split(";")[0]]
    assert loose == [], f"pin these with ==: {loose}"
