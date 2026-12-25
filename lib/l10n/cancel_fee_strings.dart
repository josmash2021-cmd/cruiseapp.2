import 'app_localizations.dart';

/// What cancelling costs right now, as the server quotes it (owner
/// 2026-12-25): the road the driver drove towards the pickup, 60 % of the
/// price on a VIP whose driver already waits. Use like any other string:
/// `S.of(context).cancelCostsNow('7.40')`.
extension CancelFeeStrings on S {
  /// While the amount is being read.
  String get cancelFeeChecking => isSpanish
      ? 'Calculando cuánto cuesta cancelar…'
      : 'Working out what cancelling costs…';

  /// Free: no driver yet, or inside the two free minutes.
  String get cancelIsFreeNow => isSpanish
      ? 'Cancelar ahora es gratis.'
      : 'Cancelling now is free.';

  /// Inside the free window, with the time that is left.
  String cancelFreeFor(String left) => isSpanish
      ? 'Cancelar ahora es gratis. Te quedan $left para cancelar sin costo.'
      : 'Cancelling now is free. You have $left left to cancel at no cost.';

  /// "1 min 20 s" / "40 s".
  String cancelFreeLeft(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    if (m <= 0) return '$s s';
    return s == 0 ? '$m min' : '$m min $s s';
  }

  /// The amount alone (a reservation, or a stretch nobody measured).
  String cancelCostsNow(String fee) => isSpanish
      ? 'Cancelar ahora cuesta \$$fee.'
      : 'Cancelling now costs \$$fee.';

  /// The stretch the driver has already driven.
  String cancelCostsDistance(String fee, String miles) => isSpanish
      ? 'Cancelar ahora cuesta \$$fee: tu conductor ya manejó $miles mi hacia ti.'
      : 'Cancelling now costs \$$fee: your driver has already driven $miles mi toward you.';

  /// VIP, the driver already at the pickup.
  String cancelCostsVipAtPickup(String fee) => isSpanish
      ? 'Cancelar ahora cuesta \$$fee: tu conductor ya te espera, y en VIP se cobra el 60 % del viaje.'
      : 'Cancelling now costs \$$fee: your driver is already waiting, and on VIP 60% of the trip is charged.';
}
