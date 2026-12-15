import 'app_localizations.dart';

/// The driver's Waybill (owner 2026-12-14, "hazlo como el de Lyft, que diga
/// waybill"). The button is "Waybill" in both languages, as in Lyft. The
/// page itself stays in English: it is the document an airport or port
/// officer reads, so its labels are [WaybillLabels], not translations.
extension WaybillStrings on S {
  String get waybill => 'Waybill';

  /// Under "Waybill" in the driver menu.
  String get waybillMenuSub => isSpanish
      ? 'Tu último viaje, para aeropuertos y puertos'
      : 'Your latest trip, for airports and ports';

  /// The page could not load (no connection, server down).
  String get waybillLoadError => isSpanish
      ? 'No se pudo cargar. Toca para intentar otra vez.'
      : 'Could not load. Tap to try again.';
}

/// The Waybill's own words, in Lyft's order. English on purpose (see
/// [WaybillStrings]).
abstract final class WaybillLabels {
  static const title = 'Waybill';
  static const live = 'Live';
  static const driverName = 'Driver’s Name';
  static const plate = 'Plate #';
  static const license = 'Drivers License';
  static const vehicle = 'Vehicle';
  static const requestedVia = 'Requested Via';
  static const passengerName = 'Passenger Name';
  static const from = 'From';
  static const to = 'To';
  static const requestedAt = 'Requested At';
  static const status = 'Status';
  static const inProgress = 'In progress';
  static const completed = 'Completed';
  static const cancelled = 'Cancelled';
  static const upcoming = 'Upcoming';
  static const noTrip = 'No trips yet';
  static const notOnFile = 'Not on file';
}
