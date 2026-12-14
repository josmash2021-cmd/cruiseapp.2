import 'vehicle_tier_style.dart';

/// The free wait at the pickup (owner 2026-12-14): 5 minutes on every
/// ride, airport included — 10 on VIP, a VIP airport ride too ("VIP is
/// VIP"). Past it the per-minute wait fee runs and the driver may slide
/// "Pasajero no llegó".
///
/// Mirrors `_free_wait_minutes` in backend/routers/trips.py, which is the
/// authority: it charges the wait, gates the no-show and tells the rider
/// when the free minutes are over. The rider's countdown, the driver's wait
/// bar and the driver's lock-screen card read it from here so none of them
/// says 5:00 on a VIP trip.
///
/// The wait at a rider's STOP is not this one: [kStopFreeWaitMinutes] on
/// every tier.
const int kFreeWaitMinutes = 5;
const int kVipFreeWaitMinutes = 10;
const int kStopFreeWaitMinutes = 5;

/// Free minutes at the pickup for a trip's `vehicle_type` — any spelling
/// ('vip', 'VIP', the legacy 'black' / 'luxury', the rider picker's
/// 'Suburban'); 'SUV XL' is Premium, not VIP.
int freeWaitMinutesFor(String? vehicleType) =>
    tripTierKey(vehicleType) == kTierVip
        ? kVipFreeWaitMinutes
        : kFreeWaitMinutes;

/// [freeWaitMinutesFor] in seconds.
int freeWaitSecondsFor(String? vehicleType) =>
    freeWaitMinutesFor(vehicleType) * 60;
