import 'app_localizations.dart';

/// The driver's end-of-trip page (owner 2026-12-25, option A of the
/// drawing: "modernicemos esa página pero sin que aparezca el monto", and
/// "si colocan menos de 3 estrellas abre una nota para dejar un reporte").
/// Kept in their own file; use like any other: `S.of(context).tripEndTitle`.
///
/// No sentence here takes a gender from the passenger's name.
extension TripEndStrings on S {
  String get tripEndTitle => isSpanish ? 'Viaje terminado' : 'Trip complete';

  /// "Dejaste a María en su destino". Without a name, the same fact.
  String tripEndDroppedOff(String firstName) {
    if (firstName.isEmpty) {
      return isSpanish ? 'Llegaste al destino' : 'You reached the destination';
    }
    return isSpanish
        ? 'Dejaste a $firstName en su destino'
        : 'You dropped $firstName off';
  }

  // The three tiles.
  String get tripEndDistance => isSpanish ? 'Recorrido' : 'Distance';
  String get tripEndDuration => isSpanish ? 'Duración' : 'Duration';
  String get tripEndArrival => isSpanish ? 'Llegada' : 'Arrival';

  // The rating card.
  String tripEndRateTitle(String firstName) {
    if (firstName.isEmpty) {
      return isSpanish ? '¿Cómo te fue en este viaje?' : 'How did this trip go?';
    }
    return isSpanish
        ? '¿Cómo te fue con $firstName?'
        : 'How did it go with $firstName?';
  }

  String get tripEndRatePrivate =>
      isSpanish ? 'Tu calificación es privada' : 'Your rating is private';

  /// What a screen reader says for star [n].
  String tripEndStarLabel(int n) => isSpanish
      ? (n == 1 ? '1 estrella' : '$n estrellas')
      : (n == 1 ? '1 star' : '$n stars');

  // The chips (3 stars or more).
  String get tripEndTagOnTime => isSpanish ? 'Puntual' : 'On time';
  String get tripEndTagFriendly => isSpanish ? 'Amable' : 'Friendly';
  String get tripEndTagRespect => isSpanish ? 'Con respeto' : 'Respectful';
  String get tripEndTagManners => isSpanish ? 'Buen trato' : 'Courteous';

  // The report (1 or 2 stars).
  String get tripEndReportTitle => isSpanish ? '¿Qué pasó?' : 'What happened?';

  String tripEndReportBody(String firstName) {
    if (firstName.isEmpty) {
      return isSpanish
          ? 'Cuéntanos qué pasó en este viaje. Tu reporte lo lee el equipo de Cruise y nadie más.'
          : 'Tell us what happened on this trip. Your report is read by the Cruise team and no one else.';
    }
    return isSpanish
        ? 'Cuéntanos qué pasó en este viaje. Tu reporte lo lee el equipo de Cruise; $firstName no lo ve.'
        : 'Tell us what happened on this trip. Your report is read by the Cruise team; $firstName does not see it.';
  }

  String get tripEndReportHint =>
      isSpanish ? 'Escribe lo que pasó…' : 'Write what happened…';

  /// Under the field when "Enviar y seguir" is tapped with nothing written.
  String get tripEndReportRequired => isSpanish
      ? 'Escribe qué pasó para enviar tu reporte.'
      : 'Write what happened to send your report.';

  /// Under the field when the report did not reach the server.
  String get tripEndReportFailed => isSpanish
      ? 'No se pudo enviar tu reporte. Revisa tu conexión e intenta otra vez.'
      : 'Your report could not be sent. Check your connection and try again.';

  // The pinned buttons.
  String get tripEndSend => isSpanish ? 'Enviar y seguir' : 'Send and continue';
  String get tripEndSkip => isSpanish ? 'Omitir' : 'Skip';
}
