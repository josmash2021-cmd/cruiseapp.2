"""[LocTime]: where a slow location heartbeat spends its time (2026-12-15).

One line per slow heartbeat, with `pre` (auth + body before the handler,
measured from the middleware's req_t0) and one number per stage. Quiet when
fast, and it never raises (it sits on the hottest endpoint).
"""
import logging
import time

from routers import drivers


class _Req:
    def __init__(self, scope):
        self.scope = scope


def test_slow_heartbeat_logs_every_stage(monkeypatch, caplog):
    monkeypatch.setattr(drivers, "_LOC_SLOW_MS", 0.0)
    t = drivers._LocTimer(_Req({"state": {"req_t0": time.perf_counter() - 0.2}}))
    for name in ("gates", "livefix", "trip", "write", "offers", "redis"):
        t.mark(name)
    with caplog.at_level(logging.WARNING):
        t.done(7)
    line = next(r.getMessage() for r in caplog.records if "[LocTime]" in r.getMessage())
    assert "driver 7" in line
    for part in ("pre=", "gates=", "livefix=", "trip=", "write=", "offers=", "redis=", "rest="):
        assert part in line, line
    pre_ms = int(line.split("pre=")[1].split()[0])
    assert pre_ms >= 190, line  # measured from the middleware's start


def test_fast_heartbeat_is_quiet(caplog):
    t = drivers._LocTimer(_Req({"state": {"req_t0": time.perf_counter()}}))
    t.mark("gates")
    with caplog.at_level(logging.WARNING):
        t.done(7)
    assert not any("[LocTime]" in r.getMessage() for r in caplog.records)


def test_no_middleware_start_never_raises(caplog):
    # No state / garbage state: pre falls back to 0, nothing raises.
    for scope in ({}, {"state": {"req_t0": "x"}}, {"state": None}):
        t = drivers._LocTimer(_Req(scope))
        t.mark("gates")
        t.done(1)
