import 'app_localizations.dart';

/// The VIP reservation page's strings (owner 2026-12-13, drawings v5/v6 of
/// the VIP style), kept in their own file. Use like any other:
/// `S.of(context).vipResvLabel`.
extension VipReservationStrings on S {
  /// Above the time, in gold.
  String get vipResvLabel => isSpanish ? 'RESERVA VIP' : 'VIP RESERVATION';

  /// The status pill before anyone took it.
  String get vipResvBooked => isSpanish ? 'Reservada' : 'Booked';

  /// The status pill once a chauffeur took it.
  String get vipResvAssigned =>
      isSpanish ? 'Chofer asignado' : 'Chauffeur assigned';

  /// Over who is coming, in the gold card.
  String get vipYourChauffeur =>
      isSpanish ? 'TU CHOFER VIP' : 'YOUR VIP CHAUFFEUR';

  /// Under "Buscando conductor".
  String get vipSearchingSub => isSpanish
      ? 'Te avisamos en cuanto un chofer VIP tome tu reserva.'
      : "We'll let you know as soon as a VIP chauffeur takes your reservation.";

  /// What VIP sends, before there is a car to name.
  String get vipFleet => isSpanish
      ? 'Chevy Suburban o Cadillac Escalade'
      : 'Chevy Suburban or Cadillac Escalade';

  String get vipFleetSub => isSpanish
      ? 'El carro y la placa salen cuando tengas chofer'
      : 'The car and plate show once you have a chauffeur';

  /// The free wait chip (VIP: 10 minutes, owner 2026-12-13).
  String vipFreeWait(int minutes) => isSpanish
      ? '$minutes min de espera gratis'
      : '$minutes min free wait';

  /// No chauffeur yet: cancelling is free, whatever the clock says.
  String get vipCancelFreeNoDriver => isSpanish
      ? 'Cancelas gratis mientras no tengas chofer'
      : 'Free to cancel while you have no chauffeur';

  /// "Sáb 14 dic · 3:42 PM" / "Sat, Dec 14 · 3:42 PM".
  String vipWhen(DateTime t) {
    final day = reservationDate(t);
    final cap = day.isEmpty ? day : day[0].toUpperCase() + day.substring(1);
    return '$cap · ${bookedClock(t)}';
  }

  /// "Faltan 14 h 21 min" / "Starts in 14 h 21 min".
  String vipTimeLeft(Duration left) => '$resvTimeLeft ${resvCountdown(left)}';

  /// "Negra · 2024" / "Black · 2024" — the real color and year of the
  /// chauffeur's car; whichever is missing drops out. An unknown color
  /// word stays as the driver typed it.
  String vipCarDetails({required String color, required String year}) {
    final raw = color.trim();
    final known = _kVipColorWords[raw.toLowerCase()];
    var word = known == null ? raw : (isSpanish ? known.$2 : known.$1);
    if (word.isNotEmpty) word = word[0].toUpperCase() + word.substring(1);
    return [word, year.trim()].where((p) => p.isNotEmpty).join(' · ');
  }
}

/// The registered color (EN or ES) as (English, Spanish) — Spanish in the
/// feminine, for "la camioneta": "Negra", "Blanca". Same words as
/// `_kVehicleColorWords` in widgets/tracking/vehicle_identity.dart.
const Map<String, (String, String)> _kVipColorWords = {
  'black': ('Black', 'Negra'), 'negro': ('Black', 'Negra'),
  'negra': ('Black', 'Negra'),
  'white': ('White', 'Blanca'), 'blanco': ('White', 'Blanca'),
  'blanca': ('White', 'Blanca'),
  'silver': ('Silver', 'Plateada'), 'plata': ('Silver', 'Plateada'),
  'plateado': ('Silver', 'Plateada'), 'plateada': ('Silver', 'Plateada'),
  'gray': ('Gray', 'Gris'), 'grey': ('Gray', 'Gris'), 'gris': ('Gray', 'Gris'),
  'red': ('Red', 'Roja'), 'rojo': ('Red', 'Roja'), 'roja': ('Red', 'Roja'),
  'blue': ('Blue', 'Azul'), 'azul': ('Blue', 'Azul'),
  'navy': ('Navy', 'Azul marino'), 'dark blue': ('Navy', 'Azul marino'),
  'green': ('Green', 'Verde'), 'verde': ('Green', 'Verde'),
  'beige': ('Beige', 'Beige'), 'champagne': ('Champagne', 'Champán'),
  'brown': ('Brown', 'Marrón'), 'marrón': ('Brown', 'Marrón'),
  'marron': ('Brown', 'Marrón'), 'café': ('Brown', 'Marrón'),
  'cafe': ('Brown', 'Marrón'),
  'gold': ('Gold', 'Dorada'), 'dorado': ('Gold', 'Dorada'),
  'dorada': ('Gold', 'Dorada'),
  'yellow': ('Yellow', 'Amarilla'), 'amarillo': ('Yellow', 'Amarilla'),
  'amarilla': ('Yellow', 'Amarilla'),
  'orange': ('Orange', 'Naranja'), 'naranja': ('Orange', 'Naranja'),
  'maroon': ('Maroon', 'Vino'), 'burgundy': ('Maroon', 'Vino'),
  'vino': ('Maroon', 'Vino'),
  'purple': ('Purple', 'Morada'), 'morado': ('Purple', 'Morada'),
  'morada': ('Purple', 'Morada'),
};
