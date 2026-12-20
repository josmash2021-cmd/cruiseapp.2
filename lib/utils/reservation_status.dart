/// A reservation the driver only HOLDS for later is not a ride on the road.
///
/// The driver app opens the trip screen for a live ride and keeps it until
/// the server says the ride is finished or was taken away. A ride that goes
/// back to being a reservation is neither, so the app used to keep showing it
/// until it was closed and opened again (owner 2026-12-20: "debería
/// automáticamente, sin cerrar y abrir la app, ya actualizarse").
const Set<String> kReservationHeldStatuses = {
  'scheduled',
  'scheduled_accepted',
  'scheduled_active',
};

bool isReservationHeldStatus(Object? raw) =>
    kReservationHeldStatuses.contains('${raw ?? ''}'.trim().toLowerCase());
