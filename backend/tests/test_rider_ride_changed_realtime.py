"""A rider's ride that changes reaches the app at once, by socket (owner
2026-12-13: "debe actualizarse en tiempo real sin necesidad de cerrar y abrir
la aplicación, y debe aparecer smooth la página del viaje").

Before, Inicio only learned that a reservation had started from the push (and
a one-minute check). Now every point that changes a rider's ride also sends
`ride_changed` to the rider's own socket room; the app forwards it to the
signal Inicio, the reservation page and Programar already obey."""
from pathlib import Path
from unittest.mock import AsyncMock

import pytest

_ROOT = Path(__file__).resolve().parents[1]


def _src(rel):
    return (_ROOT / rel).read_text(encoding="utf-8")


def _fn(src, header):
    start = src.index(header)
    nxt = src.find("\nasync def ", start + 10)
    nxt2 = src.find("\n@router.", start + 10)
    ends = [i for i in (nxt, nxt2) if i != -1]
    return src[start:min(ends) if ends else len(src)]


@pytest.mark.asyncio
async def test_it_goes_to_the_riders_own_room(monkeypatch):
    from services import socketio_service
    emit = AsyncMock()
    monkeypatch.setattr(socketio_service.sio, "emit", emit)
    await socketio_service.notify_rider_ride_changed(51, 862, "driver_en_route")
    args, kwargs = emit.await_args
    assert args[0] == "ride_changed"
    assert args[1]["trip_id"] == 862 and args[1]["status"] == "driver_en_route"
    assert kwargs["room"] == "user:51"
    assert set(args[1]) == {"trip_id", "status", "timestamp"}, "ids and status only"


@pytest.mark.asyncio
async def test_no_rider_no_emit(monkeypatch):
    from services import socketio_service
    emit = AsyncMock()
    monkeypatch.setattr(socketio_service.sio, "emit", emit)
    await socketio_service.notify_rider_ride_changed(None, 862, "scheduled")
    emit.assert_not_awaited()


@pytest.mark.asyncio
async def test_a_socket_failure_never_breaks_the_caller(monkeypatch):
    from services import socketio_service
    monkeypatch.setattr(socketio_service.sio, "emit", AsyncMock(side_effect=RuntimeError("down")))
    await socketio_service.notify_rider_ride_changed(51, 862, "scheduled")


@pytest.mark.parametrize("rel,header", [
    # a driver takes it: accept (incl. the reservation's leave-now) and the board claim
    ("routers/dispatch.py", "async def _announce_driver_assignment("),
    # dispatch takes it off a driver (live) / hands a reservation on
    ("routers/dispatch.py", "async def admin_reassign_trip("),
    ("routers/dispatch.py", "async def _reassign_reservation("),
    # every status the driver's app sets (en route, arrived, in trip, done)
    ("routers/trips.py", "async def update_trip_status("),
    # the driver claims or starts a reservation from his list
    ("routers/scheduled.py", "async def claim_scheduled_trip("),
    # the reservation goes back to the board (not online / no answer)
    ("main.py", "async def _release_reservation("),
    # the panel sets a status or a driver
    ("routers/admin.py", "async def admin_update_trip("),
])
def test_every_change_point_tells_the_rider(rel, header):
    assert "notify_rider_ride_changed(" in _fn(_src(rel), header)


def test_starting_a_reservation_from_the_drivers_list_tells_the_rider():
    src = _src("routers/scheduled.py")
    i = src.index('trip.status = "driver_en_route"')
    assert "notify_rider_ride_changed(" in src[i:i + 400]


def test_the_app_listens_and_forwards_it():
    app = (_ROOT.parent / "lib")
    socket = (app / "services" / "socket_service.dart").read_text(encoding="utf-8")
    main = (app / "main.dart").read_text(encoding="utf-8")
    assert "_socket!.on('ride_changed'" in socket
    assert "rideChanged.value++" in socket
    assert "SocketService.rideChanged" in main
    assert "HomeScreen.scheduledRideRefresh.value++" in main.split("SocketService.rideChanged", 1)[1][:200]
