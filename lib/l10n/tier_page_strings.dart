import 'app_localizations.dart';

/// Strings of the choose-a-car cards and of each category's "Conoce …"
/// page (owner 2026-12-13, drawings priceart / vipart6). Use like any
/// other: `S.of(context).tierSeeDetails`.
///
/// Every fact here comes from the code, never from a brochure:
///  - which cars qualify and the 2018 floor: backend/services/vehicle_tiers.py
///    (VIP = the luxury three-rows — Suburban, Escalade and their class;
///    Premium = any other three-row SUV or van; Compact = a two-row SUV;
///    Standard = a sedan; Electric Pro = a battery-electric car; every car
///    on the platform is 2018 or newer, `vehicle_too_old`);
///  - the comfort words: the taglines in tier_strings.dart;
///  - the free wait: 5 minutes, VIP 10 (owner 2026-12-13).
/// A fact the code does not hold is left out, not invented — and no trim
/// colour is ever claimed for a car (owner 2026-12-13).
///
/// Keyed by the option id the quote model gives each tier: 'suburban' (VIP),
/// 'suv_xl' (Premium), 'electric_pro', 'camry' (Compact), 'fusion'
/// (Standard).
extension TierPageStrings on S {
  // ── The picked tier's big card ──
  String get tierSelectedKicker => isSpanish ? 'SELECCIONADO' : 'SELECTED';
  String get tierExclusiveKicker => isSpanish ? 'EXCLUSIVO' : 'EXCLUSIVE';
  String get tierSeeDetails => isSpanish ? 'Ver detalles' : 'See details';

  /// When the tier's nearest car would be at the pickup.
  String tierArrivesAt(String clock) =>
      isSpanish ? 'Llega $clock' : 'Arrives $clock';

  /// A reservation's own clock, on the big card.
  String tierPickupAt(String clock) =>
      isSpanish ? 'Recogida $clock' : 'Pickup $clock';

  String get tierNoDriversShort =>
      isSpanish ? 'Sin conductores cerca' : 'No drivers nearby';

  /// The chip that says Select will book it for later (nobody nearby).
  String get tierReserveChip => isSpanish ? 'Reserva' : 'Reserve';

  /// The short line under the name on the big card.
  String tierCardSubtitle(String optionId) {
    switch (optionId) {
      case 'suburban':
        return 'Suburban · Escalade';
      case 'suv_xl':
        return isSpanish ? 'SUV de 3 filas · hasta 6' : '3-row SUV · up to 6';
      case 'electric_pro':
        return isSpanish ? 'Eléctrico · silencioso' : 'Electric · quiet';
      case 'camry':
        return isSpanish ? 'SUV de 2 filas' : '2-row SUV';
      default:
        return isSpanish ? 'Sedán de todos los días' : 'Everyday sedan';
    }
  }

  /// The luggage chip on the big card — only for the tiers whose room for
  /// bags the code states (VIP: "espacio para maletas"; Premium: "XL").
  String? tierLuggageChip(String optionId) {
    switch (optionId) {
      case 'suburban':
        return isSpanish ? 'Maletas' : 'Bags';
      case 'suv_xl':
        return 'XL';
      default:
        return null;
    }
  }

  // ── The "Conoce …" page ──
  String tierPageHeader(String tierName) =>
      isSpanish ? 'Conoce $tierName' : 'Discover $tierName';

  String tierPageKicker(String optionId) {
    switch (optionId) {
      case 'suburban':
        return tierExclusiveKicker;
      case 'suv_xl':
        return 'PREMIUM';
      case 'electric_pro':
        return 'ELECTRIC PRO';
      case 'camry':
        return 'COMPACT';
      default:
        return 'STANDARD';
    }
  }

  String tierPageTitle(String optionId) {
    switch (optionId) {
      case 'suburban':
        return 'Chevy\nSuburban';
      case 'suv_xl':
        return 'Chevy Traverse';
      case 'electric_pro':
        return isSpanish ? '100% eléctrico' : '100% electric';
      case 'camry':
        return isSpanish ? 'SUV compacta' : 'Compact SUV';
      default:
        return isSpanish ? 'Sedán' : 'Sedan';
    }
  }

  String tierPageSubtitle(String optionId) {
    switch (optionId) {
      case 'suburban':
        return isSpanish ? 'o Cadillac Escalade' : 'or Cadillac Escalade';
      case 'suv_xl':
        return isSpanish
            ? 'o una SUV de 3 filas · 2018 o más nueva'
            : 'or any 3-row SUV · 2018 or newer';
      case 'electric_pro':
        return isSpanish
            ? 'Tesla u otro eléctrico · 2018 o más nuevo'
            : 'Tesla or another EV · 2018 or newer';
      case 'camry':
        return isSpanish
            ? 'De 2 filas · 2018 o más nueva'
            : '2 rows · 2018 or newer';
      default:
        return isSpanish ? 'De todos los días' : 'For every day';
    }
  }

  // Specs — title over its grey line.
  String tierSeats(int n) => isSpanish ? '$n puestos' : '$n seats';
  String get tierSpecCapacity => isSpanish ? 'Capacidad' : 'Capacity';
  String get tierSpecLargeBags =>
      isSpanish ? 'Maletas grandes' : 'Large bags';
  String get tierSpecXlLuggage => isSpanish ? 'Equipaje XL' : 'XL luggage';
  String get tierSpecCargo => isSpanish ? 'Espacio de carga' : 'Cargo space';
  String get tierSpecChauffeur =>
      isSpanish ? 'Chofer profesional' : 'Professional chauffeur';
  String get tierSpecChauffeurSub =>
      isSpanish ? 'Servicio de chofer' : 'Chauffeur service';
  String get tierSpecClimate => isSpanish ? 'Clima' : 'Climate';
  String get tierSpecClimateSub => isSpanish ? 'A tu gusto' : 'Set as you like';
  String get tierSpecZeroEmissions =>
      isSpanish ? 'Cero emisiones' : 'Zero emissions';
  String get tierSpecAllElectric =>
      isSpanish ? 'Eléctrico de batería' : 'Battery electric';
  String get tierSpecQuiet => isSpanish ? 'Silencioso' : 'Quiet';
  String get tierSpecQuietSub =>
      isSpanish ? 'Sin ruido de motor' : 'No engine noise';
  String get tierSpecCharger => isSpanish ? 'Cargador' : 'Charger';
  String get tierSpecChargerSub =>
      isSpanish ? 'Para tu teléfono' : 'For your phone';
  String get tierSpecCleanSafe =>
      isSpanish ? 'Limpio y seguro' : 'Clean and safe';
  String get tierSpecEfficient => isSpanish ? 'Eficiente' : 'Efficient';
  String get tierSpecYear =>
      isSpanish ? '2018 o más nuevo' : '2018 or newer';
  String get tierSpecModelYear => isSpanish ? 'Año del carro' : 'Model year';
  String tierFreeWait(int minutes) =>
      isSpanish ? '$minutes min gratis' : '$minutes min free';
  String get tierSpecWaitTime => isSpanish ? 'Tiempo de espera' : 'Wait time';

  String get tierTripPrice =>
      isSpanish ? 'Precio de tu viaje' : 'Your trip price';
}
