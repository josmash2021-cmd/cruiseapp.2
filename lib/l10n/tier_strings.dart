import 'app_localizations.dart';

/// Ride-tier strings kept in their own file. Use like any other:
/// `S.of(context).tierTagline(option.id)`.
extension TierStrings on S {
  /// The short line under the picked tier on the choose-a-ride sheet.
  ///
  /// The quote model carries these in English only (`RideOption.description`)
  /// and the sheet printed that string as is, so a rider with the app in
  /// Spanish read "Clean • Safe • Efficient" (2026-12-11). Same words, both
  /// languages, keyed by the option id the quote model gives each tier.
  String tierTagline(String optionId) {
    switch (optionId) {
      case 'suburban': // VIP
        return isSpanish
            ? 'Espacioso • Cuero • Snacks y bebidas'
            : 'Spacious • Leather • Snacks & Drinks';
      case 'suv_xl': // Premium
        return isSpanish
            ? 'Hasta 6 • Equipaje XL • Clima'
            : 'Up to 6 • XL luggage • Climate';
      case 'electric_pro':
        return isSpanish
            ? 'Eléctrico • Cero emisiones • Viaje silencioso'
            : 'Electric • Zero emissions • Silent ride';
      case 'camry': // Compact
        return isSpanish
            ? 'Comodidad • Clima • Cargador'
            : 'Comfort • Climate • Charger';
      default: // 'fusion' — Standard
        return isSpanish
            ? 'Limpio • Seguro • Eficiente'
            : 'Clean • Safe • Efficient';
    }
  }
}
