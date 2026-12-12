"""Every offer shows the driver's share of what the TRIP pays (2026-12-12).

The guardian's retry push used trip.fare — what the RIDER pays. A "Paga
Cruise" trip created in the panel has fare 0 and went out to drivers as a
$0 offer; Cruise Cash or a promo shrank it too. It now uses the same basis
as dispatch._send_offer_to_driver."""
import inspect
from types import SimpleNamespace

import guardian_agent
from routers import admin


def test_guardian_offer_uses_the_trip_basis():
    src = inspect.getsource(guardian_agent)
    assert "driver_fare_basis(trip)\n                    * vehicle_tiers.driver_share_for_trip(trip)" in src
    assert "float(trip.fare or 0.0)\n                    * vehicle_tiers.driver_share_for_trip(trip)" not in src


def test_panel_estimate_for_a_cruise_paid_trip_is_not_zero():
    trip = SimpleNamespace(
        driver_earnings=None, tip_amount=0.0, fare=0.0,
        driver_fare_cents=2240, driver_share_rate=0.90, vehicle_type="standard",
    )
    assert admin._admin_trip_driver_earnings(trip) == 20.16
