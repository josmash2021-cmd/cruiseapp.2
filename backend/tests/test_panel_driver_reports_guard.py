"""Panel: a driver's report about a rider is a NUMBER, and the rider's page
shows it with the stars drivers gave (owner 2026-12-26, drawing "2 · PANEL ·
Aviso de un reporte de 1–2 estrellas").

The bundles are patched by hand (CLAUDE.md #30): these pins fail if a
rebuild or a later patch drops the wiring — or turns the number into a
notice window, a sound or a push (the owner's rule #89).
"""
import re
import shutil
import subprocess
from pathlib import Path

import pytest

BACKEND = Path(__file__).resolve().parents[1]
ASSETS = BACKEND / "dispatch_panel" / "assets"
PULSE = (ASSETS / "panel-pulse-Cruise2026.js").read_text(encoding="utf-8")
PROFILE = (ASSETS / "user-profile-Cruise2026.js").read_text(encoding="utf-8")
RIDERS = (ASSETS / "riders-list-Cruise2026.js").read_text(encoding="utf-8")
MAIN = (ASSETS / "index-CuQT_62K.js").read_text(encoding="utf-8")


def test_the_menu_counts_open_reports_on_pasajeros():
    assert PULSE.count("guard-pin driver_reports_number") == 1
    # The compiled menu already asks the pulse chunk for every row by its id;
    # "Pasajeros" is the row "riders". Nothing in the compiled chunk changed.
    assert "cruisePulse(CruisePulseBadge,{id:e.id,rail:!!rl})" in MAIN
    assert 'id:"riders",title:"Pasajeros"' in MAIN
    count_for = PULSE[PULSE.index("function countFor("):PULSE.index("function Count(")]
    assert 'case"riders":{const r=repOf(d).n;return r>0?{n:r,tone:"hot",' in count_for
    # An older server without the key reads as zero, never a crash.
    assert 'const repOf=d=>d&&d.driver_reports&&typeof d.driver_reports.n==="number"?d.driver_reports:{n:0,first:null};' in PULSE


def test_the_bell_lists_them_and_opens_the_first_one():
    attention = PULSE[PULSE.index("function attention("):PULSE.index("function PulseHeader(")]
    assert '"1 reporte de un conductor"' in attention
    assert "reportes de conductores`" in attention
    assert "to:repWhere(f)" in attention
    assert 'state:f?{profileTab:"resumen",cruiseReport:f.trip_id}:null' in attention
    # It lands on the page the report is kept on: the rider's, or the
    # driver's when the booking had no account of its own.
    assert '`/personas/${f.on.role==="driver"?"driver":"rider"}/sql_${f.on.user_id}`' in PULSE


def test_a_report_never_raises_a_window_a_sound_or_the_tab_title():
    """Rule #89: only support, trips without a driver and VIP approvals
    interrupt. Everything after PulseToasts is the notices."""
    toasts = PULSE[PULSE.index("function PulseToasts("):]
    for word in ("driver_reports", "repOf", "reporte", "ReportsStrip("):
        assert word not in toasts, word
    assert "const total=d.support.n+d.unassigned.n+vipOf(d).n;" in toasts
    assert 'const cats=[["sup",d.support],["una",d.unassigned],["vip",vipOf(d)]];' in toasts
    # The bell's red number is still the urgent three.
    assert "const urgent=d?d.support.n+d.unassigned.n+vipOf(d).n:0;" in PULSE
    # The chime is only ever called from the notices.
    before = PULSE[:PULSE.index("function PulseToasts(")]
    assert before.count("chime()") == 1          # its own definition
    # No push for it either.
    push = (BACKEND / "services" / "panel_push.py").read_text(encoding="utf-8")
    assert "driver_reports" not in push and "report" not in push.lower().replace("reported", "")
    sw = (BACKEND / "dispatch_panel" / "push-sw.js").read_text(encoding="utf-8")
    assert "reporte" not in sw.lower()


def test_no_new_timer_the_count_rides_on_the_pulse():
    assert PULSE.count("setTimeout(poll,") == 1
    strip = PULSE[PULSE.index("function ReportsStrip("):PULSE.index("// ── The two notices")]
    assert "setInterval" not in strip and "setTimeout" not in strip
    assert 'apiGet("/admin/driver-reports?status=open"' in strip
    # Asked again only when the pulse's count (or its first one) changes.
    assert "},[sig]);" in strip
    # "Marcar revisado" tells the count at once; held so a stale poll
    # cannot bring the number back.
    assert 'window.addEventListener("cruise:driver-reports"' in PULSE
    assert "if(P.hold&&Date.now()<P.hold.until)d.driver_reports=P.hold.v;" in PULSE
    assert "export{PulseBadge,PulseDot,PulseHeader,PulseToasts,ReportsStrip};" in PULSE


def test_the_riders_list_shows_the_open_reports_on_top():
    assert RIDERS.count("guard-pin riders_driver_reports") == 1
    assert 'import{ReportsStrip}from"./panel-pulse-Cruise2026.js";' in RIDERS
    assert RIDERS.count("el(ReportsStrip),") == 1


def test_the_person_page_has_the_rating_card_and_the_report_cards():
    assert PROFILE.count("guard-pin profile_driver_reports") == 1
    for text in ('"Calificación que le dan los conductores"',
                 '"Todavía ningún conductor lo ha calificado."',
                 '"Marcar revisado"', '"Abrir viaje"',
                 '"Escribirle al conductor"', '"Escribirle al pasajero"',
                 "`Reporte de un conductor · viaje #${rep.trip_id}${stars}`",
                 "`${drv.name||\"Conductor\"} (conductor #${drv.id})`",
                 "`Pasajero: ${pas.name||\"—\"} · reservó sin cuenta propia`"):
        assert text in PROFILE, text
    # The numbers come with the page's own call; reviewing is one POST.
    assert "data.driver_ratings" in PROFILE and "data.driver_reports" in PROFILE
    assert "apiPost(`/admin/driver-reports/${rep.trip_id}/review`,{},{retry:{maxAttempts:1}})" in PROFILE
    # A reviewed report stays listed, greyed, with when (and who).
    assert '"up-card up-rep"+(done?" done":"")' in PROFILE
    assert ".up-rep.done{" in PROFILE and "`Revisado${" in PROFILE
    # Resumen and Historial both carry them; the tab shows how many are open.
    assert "repCards(repResumen)" in PROFILE
    assert 'const reps=tab==="historial"?repCards(reports):[];' in PROFILE
    assert 'k==="resumen"&&openReps?el("i",{className:"hot"' in PROFILE
    # The link from the bell lands on the card.
    assert 'window.addEventListener("cruise:open-report",on)' in PROFILE
    assert "document.getElementById(`up-rep-${focusRep}`)" in PROFILE
    # No star in the header until a driver has rated them.
    assert "st.rating&&(!data.driver_ratings||data.driver_ratings.count>0)?" in PROFILE


def test_writing_to_someone_goes_through_the_support_chat():
    """Rule #86: never a new channel. The report's buttons use the hook the
    header button already uses; it now also takes someone else's id."""
    assert "window.__cruiseWriteSupport=fn" in PROFILE
    assert 'if(typeof window.__cruiseWriteSupport==="function")window.__cruiseWriteSupport(uid,nm)' in PROFILE
    assert "apiGet(`/admin/users/${uid}/support-chat`,{retry:{maxAttempts:1}})" in PROFILE
    assert "el(WriteSupport,{id:writeTo.id,name:writeTo.name,navigate})" in PROFILE
    for dead in ("dispatch_chat_rooms", "dispatch_driver_chats"):
        assert dead not in PROFILE and dead not in PULSE


def test_the_new_css_is_valid_shorthand():
    """`font:600 13px inherit` is invalid and drops the whole rule (#87)."""
    for name, src in (("pulse", PULSE), ("profile", PROFILE)):
        for rule in re.findall(r"\.(?:cp-rep|cp-reps|up-rep|up-rate)[^{]*\{([^}]*)\}", src):
            assert not re.search(r"font:[^;]*inherit", rule), (name, rule)


def test_panel_text_is_spanish_and_never_gendered_by_guess():
    for chunk in (PULSE, PROFILE):
        assert "report by a driver" not in chunk.lower()
    assert "ninguna conductora" not in PROFILE and "calificada" not in PROFILE


@pytest.mark.skipif(shutil.which("node") is None, reason="node not installed")
def test_chunks_parse(tmp_path):
    for name in ("panel-pulse-Cruise2026.js", "user-profile-Cruise2026.js", "riders-list-Cruise2026.js"):
        copy = tmp_path / (name + ".mjs")
        copy.write_text((ASSETS / name).read_text(encoding="utf-8"), encoding="utf-8")
        r = subprocess.run(["node", "--check", str(copy)], capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
