import 'app_localizations.dart';

/// The driver's reservation screens (owner 2026-12-26, drawing res.html:
/// the card of "Mis reservas", the map sheet when his time is near, when he
/// is online waiting, and the offer to leave), kept in their own file. Use
/// like any other: `S.of(context).resConnectTitle`.
///
/// Clock times come in already formatted ("10:30 AM", or "10:30" where
/// there is no room); durations as "13 h 12 min".
extension ReservationStrings on S {
  /// Spanish says "la 1:05" and "las 10:30".
  String _las(String clock) => clock.startsWith('1:') ? 'la $clock' : 'las $clock';

  // ── The card of "Mis reservas" ──

  /// "Faltan 13 h 12 min" — how long until the pickup.
  String resCardLeft(String duration) => isSpanish
      ? (duration == '1 min' ? 'Falta 1 min' : 'Faltan $duration')
      : 'In $duration';

  String get resCardNow => isSpanish ? 'Es ahora' : 'It is now';

  /// Step 1.
  String get resStepTaken => isSpanish ? 'Reservada' : 'Reserved';

  /// "La tomaste hoy a las 4:04 PM". [day] is "hoy", "ayer" or "el 24 dic"
  /// (es) / "today", "yesterday" or "on Dec 24" (en).
  String resStepTakenAt(String day, String time) => isSpanish
      ? 'La tomaste $day a ${_las(time)}'
      : 'You took it $day at $time';
  String get resDayToday => isSpanish ? 'hoy' : 'today';
  String get resDayYesterday => isSpanish ? 'ayer' : 'yesterday';
  String resDayOn(String date) => isSpanish ? 'el $date' : 'on $date';

  /// Step 2: "Conéctate antes de las 10:30 AM".
  String resStepOnlineBy(String time) => isSpanish
      ? 'Conéctate antes de ${_las(time)}'
      : 'Go online by $time';
  String get resStepOnlineSub => isSpanish
      ? 'Si no estás en línea a esa hora, la reserva pasa a otro conductor'
      : "If you're not online by then, the reservation goes to another driver";

  /// Step 3.
  String get resStepLeaveTitle => isSpanish
      ? 'Te avisamos cuando te toque salir'
      : "We'll tell you when it's time to leave";

  /// "Entre las 9:30 y las 10:45, según qué tan lejos estés".
  String resStepLeaveWindow(String from, String until) => isSpanish
      ? 'Entre ${_las(from)} y ${_las(until)}, según qué tan lejos estés'
      : 'Between $from and $until, depending on how far you are';

  /// Step 3 once the offer was accepted (the ride is on its way).
  String get resStepLeaveDone =>
      isSpanish ? 'Confirmada: ve a la recogida' : 'Confirmed: head to the pickup';

  /// Step 4.
  String get resStepPickup => isSpanish ? 'Recogida' : 'Pickup';

  // ── Offline, his time is near ──

  String get resConnectTitle => isSpanish
      ? 'Conéctate para conservar tu reserva'
      : 'Go online to keep your reservation';

  /// "Tienes hasta las 10:30 AM · te quedan 14 min".
  String resConnectSub(String time, int minutes) => isSpanish
      ? 'Tienes hasta ${_las(time)} · '
          '${minutes == 1 ? 'te queda 1 min' : 'te quedan $minutes min'}'
      : 'You have until $time · $minutes min left';

  /// The time has passed and the reservation is still his.
  String resConnectLate(String time) => isSpanish
      ? 'Tu hora era ${_las(time)} · conéctate ya'
      : 'Your time was $time · go online now';
  String get resConnectNow => isSpanish ? 'Conectarme ahora' : 'Go online now';
  String get resReleaseCant => isSpanish
      ? 'No podré hacerla · soltar reserva'
      : "I can't make it · release reservation";

  // ── Letting it go ──

  String get resReleaseAskTitle =>
      isSpanish ? '¿Soltar esta reserva?' : 'Release this reservation?';
  String get resReleaseAskBody => isSpanish
      ? 'Pasa a otro conductor y ya no se te vuelve a ofrecer. Al pasajero le '
          'avisamos que buscamos otro conductor.'
      : 'It goes to another driver and is not offered to you again. We tell '
          'the rider we are finding another driver.';
  String get resReleaseKeep => isSpanish ? 'Conservarla' : 'Keep it';
  String get resReleaseDo => isSpanish ? 'Soltar reserva' : 'Release';
  String get resReleasedBanner =>
      isSpanish ? 'Soltaste la reserva' : 'Reservation released';
  String get resReleaseFailed => isSpanish
      ? 'No se pudo soltar la reserva. Inténtalo de nuevo.'
      : "Couldn't release the reservation. Try again.";
  String get resNoLongerYours => isSpanish
      ? 'Esta reserva ya no está a tu nombre.'
      : 'This reservation is no longer yours.';

  // ── Online, waiting for the offer to leave ──

  /// "TU RESERVA · 11:00 AM".
  String resYourPill(String time) =>
      isSpanish ? 'TU RESERVA · $time' : 'YOUR RESERVATION · $time';
  String get resYourReservation => isSpanish ? 'TU RESERVA' : 'YOUR RESERVATION';
  String get resOnlineOk => isSpanish ? 'En línea' : 'Online';

  /// "Te avisamos para salir a las 10:38 AM".
  String resLeaveAtTitle(String time) => isSpanish
      ? 'Te avisamos para salir a ${_las(time)}'
      : "We'll tell you to leave at $time";

  /// The time to leave has come; the offer is a moment away.
  String get resLeaveNowTitle =>
      isSpanish ? 'Ya es hora de salir' : "It's time to leave";
  String get resLeaveNowSub => isSpanish
      ? 'Tu oferta para salir llega en un momento.'
      : 'Your offer to leave arrives in a moment.';

  /// "Estás a 17 min de la recogida. Si te alejas, te avisamos antes."
  String resLeaveSub(String drive) => isSpanish
      ? 'Estás a $drive de la recogida. Si te alejas, te avisamos antes.'
      : "You're $drive from the pickup. If you move away, we'll tell you earlier.";
  String get resLeaveSubUnknown => isSpanish
      ? 'Te avisamos antes si estás lejos de la recogida.'
      : "We'll tell you earlier if you are far from the pickup.";
  String get resTileToPickup =>
      isSpanish ? 'Hasta la recogida' : 'To the pickup';
  String get resTileLeaveAt => isSpanish ? 'Hora de salir' : 'Time to leave';
  String get resTileLeaveIn =>
      isSpanish ? 'Faltan para salir' : 'Until you leave';
  String get resTileNow => isSpanish ? 'Ya' : 'Now';
  String get resLeaveNow => isSpanish ? 'Salir ya' : 'Leave now';
  String get resSeeRoute => isSpanish ? 'Ver ruta' : 'See route';
  String get resHideRoute => isSpanish ? 'Ocultar ruta' : 'Hide route';
  String get resStartFailed => isSpanish
      ? 'No se pudo empezar el viaje. Inténtalo de nuevo.'
      : "Couldn't start the ride. Try again.";
  String get resRouteFailed => isSpanish
      ? 'No se pudo cargar la ruta. Inténtalo de nuevo.'
      : "Couldn't load the route. Try again.";

  // ── The offer to leave ──

  String get resConfirmTitle =>
      isSpanish ? 'Es hora de salir' : "It's time to leave";

  /// "Recogida a las 11:00 AM · estás a 17 min".
  String resConfirmSub(String time, String? drive) => isSpanish
      ? 'Recogida a ${_las(time)}${drive == null ? '' : ' · estás a $drive'}'
      : "Pickup at $time${drive == null ? '' : " · you're $drive away"}";
  String get resTileArrive => isSpanish ? 'Llegas' : 'You arrive';
  String get resTilePlusTips => isSpanish ? '+ propinas' : '+ tips';
  String get resTilePickup => isSpanish ? 'Recogida' : 'Pickup';
  String get resAcceptAndGo => isSpanish ? 'Aceptar y salir' : 'Accept and go';
  String get resCantGo => isSpanish
      ? 'No puedo ir · soltar reserva'
      : "I can't go · release reservation";

  /// He would get there later than 10 minutes before the pickup.
  String get resFarTitle =>
      isSpanish ? 'Estás lejos: sal ahora' : "You're far: leave now";

  /// "A 42 min de la recogida · llegarías a las 11:02 AM".
  String resFarSub(String drive, String arrive) => isSpanish
      ? 'A $drive de la recogida · llegarías a ${_las(arrive)}'
      : "$drive from the pickup · you'd arrive at $arrive";
  String get resWontMakeIt => isSpanish
      ? 'No llego · soltar reserva'
      : "I won't make it · release reservation";

  /// What a screen reader says for the ring.
  String resSecondsLeft(int seconds) => isSpanish
      ? '$seconds segundos para contestar'
      : '$seconds seconds to answer';
  String resMinutesLeft(int minutes) => isSpanish
      ? '$minutes minutos para conectarte'
      : '$minutes minutes to go online';
}
