"""Shared test fixtures for the Cruise backend test suite."""

import os
import asyncio
from datetime import datetime, timezone

import pytest
import pytest_asyncio
from httpx import AsyncClient, ASGITransport

# Force SQLite in-memory for tests
os.environ["DATABASE_URL"] = "sqlite+aiosqlite:///:memory:"
os.environ["API_KEY"] = "test-api-key"
os.environ["HMAC_SECRET"] = "test-hmac-secret"
os.environ["JWT_SECRET"] = "test-jwt-secret"
os.environ["DISPATCH_API_KEY"] = "test-dispatch-key"
os.environ["STRIPE_WEBHOOK_SECRET"] = "whsec_test_secret"
os.environ["STRIPE_SECRET_KEY"] = ""  # disable real Stripe calls
# Masked-call bridge number (routers/masked_calls.py reads it at import time)
os.environ.setdefault("TWILIO_PROXY_PHONE_NUMBER", "+12065550100")
# Test-only Fernet key for SSN encryption (mandatory at import time)
os.environ.setdefault(
    "SSN_ENCRYPTION_KEY", "CHOLakXLTCPdG29vmJAiLF9C4L5pCEiB88IQZjL-tSo="
)

import sys
sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))

from main import app, engine, Base, SessionLocal, User, Trip, get_db
from sqlalchemy import select
import hashlib
import hmac as _hmac
import time
import secrets


@pytest.fixture(scope="session")
def event_loop():
    """Use a single event loop for the whole test session."""
    loop = asyncio.new_event_loop()
    yield loop
    loop.close()


@pytest_asyncio.fixture(autouse=True)
async def setup_db():
    """Create all tables before each test, drop after."""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    yield
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.drop_all)


@pytest.fixture(autouse=True)
def reset_rate_limiter():
    """Clear the in-process rate limiter before each test.

    The limiter is a module-level singleton, so its counters accumulated
    across the whole session while the database was being reset per test.
    Tests therefore passed alone and failed in the full run: by the time the
    later auth tests executed, the 20-requests-per-minute auth bucket was
    exhausted and the endpoint answered 429 instead of doing its job. That
    made the suite depend on how many tests ran before it — adding one new
    auth test could break an unrelated one.
    """
    try:
        from middleware.rate_limit import rate_limiter
        requests = getattr(rate_limiter, "_requests", None)
        if requests is not None:
            requests.clear()
    except Exception:
        # A Redis-backed limiter has no local state to clear; nothing to do.
        pass
    yield


@pytest.fixture(autouse=True)
def reset_security_ip_reputation():
    """Negative auth tests must not ban the shared test client IP."""
    from utils import security
    security._ip_blacklist.clear()
    security._ip_violations.clear()
    yield


@pytest.fixture(autouse=True)
def road_routing_offline(monkeypatch):
    """No test reaches Mapbox or OSRM. Driving-time dispatch then uses its
    straight-line fallback (AL/others 30 min -> 20 mi, FL 15 min -> 10 mi)
    unless a test fakes the provider through pickup_eta._get_json."""
    from services import pickup_eta

    async def _offline(url, timeout):
        return None

    monkeypatch.setattr(pickup_eta, "_get_json", _offline)
    # The price's road route too (services/road_route.py, 2026-12-04).
    from services import road_route

    def _no_network(url):
        raise OSError("tests are offline")

    monkeypatch.setattr(road_route, "_get", _no_network)
    # Reservations only (services/instant_rides.py) reads ON in production
    # with no row; tests that pose as production still book rides for now
    # unless they write the switch themselves.
    from services import instant_rides
    monkeypatch.setattr(instant_rides, "default_on", lambda: False)
    monkeypatch.setattr(pickup_eta, "_mapbox_down_until", 0.0)
    monkeypatch.setattr(pickup_eta, "_factors", {})
    pickup_eta._mapbox_calls.clear()
    pickup_eta._eta_cache.clear()
    yield
    pickup_eta._mapbox_calls.clear()
    pickup_eta._eta_cache.clear()


@pytest.fixture(autouse=True)
def zone_gate_fail_open(monkeypatch):
    """The sector connect gate reads the live map with baked FL+AL as
    fallback; most suite drivers use coordinates outside sector coverage.
    Point the baked-file loader at a file that does not exist and empty the
    in-process cache (its fail-open state); test_zone_gate.py forces a real
    load explicitly."""
    monkeypatch.setattr("services.zone_polygons._PATH",
                        "static/__definitely_not_here__.json")
    monkeypatch.setattr("services.zone_polygons._sectors", [])
    monkeypatch.setattr("services.zone_polygons._cache_ts", 0.0)
    # The sector OFF gate's 5 s read cache and the 30 s /zones/demand cache
    # (routers/system.py) must not carry one test's sectors into the next
    # test's fresh database (test_zone_demand's PUT left sectors_version 1
    # cached and test_zones_live then read 1 instead of 0).
    monkeypatch.setattr("routers.system._sector_off_cache", ())
    monkeypatch.setattr("routers.system._sector_demand_cache", ())
    # Same for the maintenance flag's 5 s cache: test_maintenance_mode turns
    # maintenance on, and the next file's heartbeat read the cached "on" and
    # got 403 dispatch_offline (test_zone_gate after it failed on HEAD too).
    monkeypatch.setattr("routers.system._maint_cache", None)
    # ...and the presence latch's 5 s cache: maintenance latches every driver
    # offline, and that cached latch answered the next file's heartbeat.
    monkeypatch.setattr("services.presence_latch._cache", None)
    monkeypatch.setattr("services.presence_latch._cache_at", 0.0)
    yield


@pytest_asyncio.fixture
async def db():
    """Provide a clean database session for direct DB operations."""
    async with SessionLocal() as session:
        yield session


def _make_auth_headers(api_key: str = "test-api-key") -> dict:
    """Create valid signed headers matching the security middleware."""
    ts = str(int(time.time()))
    nonce = secrets.token_hex(16)
    fp = "test-device-fp"
    msg = f"{api_key}:{ts}:{nonce}:{fp}"
    sig = _hmac.new("test-hmac-secret".encode(), msg.encode(), hashlib.sha256).hexdigest()
    return {
        "x-api-key": api_key,
        "x-timestamp": ts,
        "x-nonce": nonce,
        "x-signature": sig,
        "x-device-fp": fp,
        "x-client-version": "1.0.0-test",
    }


@pytest_asyncio.fixture
async def client():
    """Async HTTP client that talks to the FastAPI app."""
    transport = ASGITransport(app=app)
    async with AsyncClient(transport=transport, base_url="http://test") as ac:
        yield ac


@pytest_asyncio.fixture
async def test_rider(db):
    """Create a test rider user and return (user, jwt_token)."""
    import bcrypt as _bcrypt
    import jwt as _jwt

    pw_hash = _bcrypt.hashpw("TestPass1!".encode(), _bcrypt.gensalt()).decode()
    user = User(
        first_name="Test",
        last_name="Rider",
        email="rider@test.com",
        phone="+11234567890",
        password_hash=pw_hash,
        role="rider",
        status="active",
        # Approved — POST /trips refuses unapproved riders now, and the
        # fixture's job is a rider who can book.
        is_verified=True,
        verification_status="approved",
        created_at=datetime.now(timezone.utc),
    )
    db.add(user)
    await db.commit()
    await db.refresh(user)

    token = _jwt.encode(
        {"sub": str(user.id), "role": "rider", "type": "access"},
        "test-jwt-secret",
        algorithm="HS256",
    )
    return user, token


@pytest_asyncio.fixture
async def test_driver(db):
    """Create a test driver user and return (user, jwt_token)."""
    import bcrypt as _bcrypt
    import jwt as _jwt

    pw_hash = _bcrypt.hashpw("TestPass1!".encode(), _bcrypt.gensalt()).decode()
    user = User(
        first_name="Test",
        last_name="Driver",
        email="driver@test.com",
        phone="+11234567891",
        password_hash=pw_hash,
        role="driver",
        status="active",
        is_online=True,
        lat=25.7617,
        lng=-80.1918,
        fcm_token="test-fcm-token",
        created_at=datetime.now(timezone.utc),
    )
    db.add(user)
    await db.commit()
    await db.refresh(user)

    token = _jwt.encode(
        {"sub": str(user.id), "role": "driver", "type": "access"},
        "test-jwt-secret",
        algorithm="HS256",
    )
    return user, token


@pytest_asyncio.fixture
async def test_trip(db, test_rider, test_driver):
    """Create a test trip linked to the test rider and driver."""
    rider, _ = test_rider
    driver, _ = test_driver
    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=25.50,
        vehicle_type="comfort",
        status="in_trip",
        payment_status="unpaid",
        stripe_payment_intent_id="pi_test_123",
        created_at=datetime.now(timezone.utc),
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    return trip
