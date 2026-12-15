import 'app_localizations.dart';

/// The new trip receipt (rider) and trip details (driver), owner
/// 2026-12-14, drawing UYudYaqArtSnUrpsRJ3FRt. Kept in their own file;
/// use like any other: `S.of(context).receiptPageTitle`.
extension ReceiptStrings on S {
  String get receiptPageTitle => isSpanish ? 'Recibo' : 'Receipt';
  String get driverTripPageTitle =>
      isSpanish ? 'Detalle del viaje' : 'Trip details';

  // Status pills.
  String get receiptPaid => isSpanish ? 'Pagado' : 'Paid';
  String get receiptCompleted => isSpanish ? 'Completado' : 'Completed';
  String get receiptCancelled => isSpanish ? 'Cancelado' : 'Cancelled';
  String get receiptInProgress => isSpanish ? 'En curso' : 'In progress';
  String get receiptPending => isSpanish ? 'Pendiente' : 'Pending';
  String get receiptNoCharge => isSpanish ? 'Sin cargo' : 'No charge';

  /// "Ahorraste $10.00 con tu promoción".
  String receiptSaved(String amount) => isSpanish
      ? 'Ahorraste $amount con tu promoción'
      : 'You saved $amount with your promotion';

  String get receiptLoadError => isSpanish
      ? 'No se pudo cargar el recibo. Toca para intentar otra vez.'
      : 'Could not load the receipt. Tap to try again.';

  // The driver part.
  String get receiptYourDriver => isSpanish ? 'Tu conductor' : 'Your driver';
  String get receiptYourRating =>
      isSpanish ? 'Tu calificación' : 'Your rating';
  String get receiptNotRated => isSpanish ? 'Sin calificar' : 'Not rated';

  // The four facts.
  String get receiptDistance => isSpanish ? 'Distancia' : 'Distance';
  String get receiptDuration => isSpanish ? 'Duración' : 'Duration';
  String get receiptPickup => isSpanish ? 'Recogida' : 'Pickup';
  String get receiptArrival => isSpanish ? 'Llegada' : 'Arrival';

  // Options.
  String get receiptOptions => isSpanish ? 'OPCIONES' : 'OPTIONS';
  String get receiptTripWaybill =>
      isSpanish ? 'Waybill del viaje' : 'Trip waybill';
  String get receiptWaybillSub => isSpanish
      ? 'Para aeropuertos y puertos'
      : 'For airports and ports';
  String get receiptDownloadPdf =>
      isSpanish ? 'Descargar PDF' : 'Download PDF';
  String get receiptSendEmail =>
      isSpanish ? 'Enviar por correo' : 'Send by email';
  String receiptEmailSent(String to) => isSpanish
      ? 'Enviamos el recibo a $to'
      : 'We sent the receipt to $to';
  String get receiptEmailFailed => isSpanish
      ? 'No se pudo enviar el correo. Intenta otra vez.'
      : 'The email could not be sent. Try again.';
  String get receiptPdfFailed => isSpanish
      ? 'No se pudo descargar el PDF. Intenta otra vez.'
      : 'The PDF could not be downloaded. Try again.';
  String get receiptHelp =>
      isSpanish ? 'Ayuda con este viaje' : 'Help with this trip';
  String get receiptHelpSub => isSpanish
      ? 'Cobros, objetos perdidos, seguridad'
      : 'Charges, lost items, safety';

  /// "Cruiseinride, Inc. · Recibo CR-00000867".
  String receiptFooter(String number) => isSpanish
      ? 'Cruiseinride, Inc. · Recibo $number'
      : 'Cruiseinride, Inc. · Receipt $number';

  // The driver's earnings card — only what he earns (owner 2026-12-14:
  // no "Cruise commission" line).
  String get receiptEarned => isSpanish ? 'Ganaste' : 'You earned';
  String get earningsRideLine =>
      isSpanish ? 'Ganancia del viaje' : 'Ride earnings';
  String get earningsTipLine => isSpanish ? 'Propina' : 'Tip';
  String get earningsTotalLine => 'Total';

  /// "Domingo 13 de diciembre, 2026" / "Sunday, December 13, 2026". By
  /// hand: the app never loads intl's date symbols (see _fmtClock in the
  /// booking page).
  String receiptLongDate(DateTime d) {
    const wdEs = ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes',
        'Sábado', 'Domingo'];
    const wdEn = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday',
        'Saturday', 'Sunday'];
    const moEs = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
        'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
    const moEn = ['January', 'February', 'March', 'April', 'May', 'June',
        'July', 'August', 'September', 'October', 'November', 'December'];
    if (isSpanish) {
      return '${wdEs[d.weekday - 1]} ${d.day} de ${moEs[d.month - 1]}, ${d.year}';
    }
    return '${wdEn[d.weekday - 1]}, ${moEn[d.month - 1]} ${d.day}, ${d.year}';
  }

  /// "3:42 PM" — the same clock in both languages, like the booking page.
  String receiptClock(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  /// The tier as the rider booked it — "VIP", never "BLACK".
  String receiptTierName(String tier) {
    switch (tier) {
      case 'vip':
        return 'VIP';
      case 'premium':
        return 'Premium';
      case 'electric_pro':
        return 'Electric Pro';
      case 'compact':
        return 'Compact';
      default:
        return 'Standard';
    }
  }
}
