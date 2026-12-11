import 'app_localizations.dart';

/// The driver profile's strings (design B, owner 2026-12-11) and the rider
/// side of it (compliments when rating, the driver's public card), in
/// Spanish and English. Use like any other: `S.of(context).profileYourMonth`.
/// Never name the operators (rule 45) or another app.
extension ProfileStrings on S {
  bool get _es => isSpanish;

  static const _mEs = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  static const _mEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  String shortDate(DateTime d) =>
      _es ? '${d.day} ${_mEs[d.month - 1]} ${d.year}' : '${_mEn[d.month - 1]} ${d.day}, ${d.year}';
  String monthYear(DateTime d) => _es ? '${_mEs[d.month - 1]} ${d.year}' : '${_mEn[d.month - 1]} ${d.year}';
  String dayMonth(DateTime d) => _es ? '${d.day} ${_mEs[d.month - 1]}' : '${_mEn[d.month - 1]} ${d.day}';

  // ── header ──
  String profileSince(DateTime since, String? place) {
    final base = _es ? 'Conductor desde ${monthYear(since)}' : 'Driving since ${monthYear(since)}';
    return place == null || place.isEmpty ? base : '$base · $place';
  }

  String get profileRatingLabel => _es ? 'calificación' : 'rating';
  String get profileTripsLabel => _es ? 'viajes' : 'trips';
  String profileTenure(int months) {
    if (months >= 24) {
      final y = months ~/ 12;
      return _es ? '$y años' : '$y yrs';
    }
    return _es ? '$months m' : '$months mo';
  }

  String get profileTenureLabel => _es ? 'en Cruise' : 'on Cruise';
  String get profileSeeRiderView => _es ? 'Ver lo que ven los pasajeros' : 'See what riders see';

  // ── sections ──
  String get profileYourMonth => _es ? 'Tu mes' : 'Your month';
  String profileLevelLine(String points, String? missing, String? next) {
    if (next == null || missing == null) return _es ? '$points pts este mes' : '$points pts this month';
    return _es ? '$points pts · faltan $missing para $next' : '$points pts · $missing to $next';
  }

  String get profileHowYouDo => _es ? 'Cómo vas' : "How you're doing";
  String get perfAcceptance => _es ? 'Aceptación' : 'Acceptance';
  String get perfCancellation => _es ? 'Cancelación' : 'Cancellation';
  String get perfOnTime => _es ? 'A tiempo' : 'On time';
  String get perfRating => _es ? 'Calificación' : 'Rating';
  String get perfGood => _es ? 'Bien' : 'Good';

  String get profileRidersSay => _es ? 'Lo que dicen los pasajeros' : 'What riders say';
  String get profileSeeAll => _es ? 'Ver todo' : 'See all';
  String get profileNoComments =>
      _es ? 'Cuando un pasajero te deje un comentario, sale aquí.' : 'When a rider leaves you a comment, it shows here.';

  String get profileCompliments => _es ? 'Elogios' : 'Compliments';
  String get profileNoCompliments => _es
      ? 'Los pasajeros te los dan al calificarte con 5 estrellas.'
      : 'Riders give them with a 5-star rating.';
  String complimentLabel(String key) => switch (key) {
        'friendly' => _es ? 'Muy amable' : 'Friendly',
        'clean_car' => _es ? 'Carro limpio' : 'Clean car',
        'smooth_driving' => _es ? 'Manejo suave' : 'Smooth driving',
        'great_route' => _es ? 'Buena ruta' : 'Great route',
        'conversation' => _es ? 'Buena charla' : 'Great chat',
        'music' => _es ? 'Buena música' : 'Good music',
        _ => key,
      };

  String get profileYourCar => _es ? 'Tu carro' : 'Your car';
  String get profileYourTrips => _es ? 'Tus viajes' : 'Your trips';
  String get profileYourTripsSub => _es ? 'Historial y ganancias de cada viaje' : 'History and earnings of every trip';

  // ── achievements ──
  String get profileAchievements => _es ? 'Logros' : 'Achievements';
  String achievementLabel(String family, int n) => switch (family) {
        'trips' => n == 1 ? (_es ? 'Primer viaje' : 'First trip') : (_es ? '$n viajes' : '$n trips'),
        'five_star' => _es ? '$n de 5 ★' : '$n five-stars',
        'airports' => _es ? '$n aeropuertos' : '$n airports',
        'years' => n == 1 ? (_es ? '1 año' : '1 year') : (_es ? '$n años' : '$n years'),
        _ => '$n',
      };
  String achievementProgress(String family, int progress, int goal) {
    if (family == 'years') {
      final left = (goal - progress).clamp(0, 100000);
      return _es ? 'faltan $left días' : '$left days to go';
    }
    return _es ? '$progress de $goal' : '$progress of $goal';
  }

  String achievementEarnedOn(DateTime d) => _es ? 'Lo ganaste el ${shortDate(d)}' : 'Earned ${shortDate(d)}';
  String get achievementPoints => _es ? '+100 pts para tu nivel' : '+100 pts toward your level';
  String achievementsCount(int n) => _es ? (n == 1 ? '1 logro' : '$n logros') : (n == 1 ? '1 achievement' : '$n achievements');
  String get achievementsHow => _es
      ? 'Siempre hay una meta siguiente. Cada logro suma 100 puntos una vez a tu nivel del mes.'
      : 'There is always a next goal. Each one adds 100 points once to your level for the month.';
  String get achievementsNext => _es ? 'Próximas metas' : 'Next goals';
  String get achievementsEarned => _es ? 'Ganados' : 'Earned';

  // ── about you ──
  String get profileAbout => _es ? 'Sobre ti' : 'About you';
  String get aboutShownToRiders => _es ? 'lo ven los pasajeros' : 'riders see this';
  String get aboutEmpty => _es ? 'Cuéntales a los pasajeros quién eres.' : 'Tell riders a little about you.';
  String get aboutIntro => _es
      ? 'Lo ven los pasajeros cuando aceptas su viaje. Todo es opcional.'
      : 'Riders see this when you accept their ride. Everything is optional.';
  String get aboutLanguages => _es ? 'Idiomas que hablas' : 'Languages you speak';
  String get aboutHometown => _es ? 'De dónde eres' : "Where you're from";
  String get aboutBio => _es ? 'Algo que quieras que sepan' : "Something you'd like riders to know";
  String get aboutNoContact => _es
      ? 'Sin teléfonos, enlaces ni redes: el contacto va por la app.'
      : 'No phone numbers, links or handles: contact goes through the app.';
  String get aboutSave => _es ? 'Guardar' : 'Save';
  String get aboutSaved => _es ? 'Guardado' : 'Saved';
  String get aboutSaveError => _es ? 'No se pudo guardar. Intenta de nuevo.' : "Couldn't save. Try again.";
  String languageName(String code) => const {
        'es': 'Español',
        'en': 'English',
        'pt': 'Português',
        'fr': 'Français',
        'ht': 'Kreyòl',
        'it': 'Italiano',
        'de': 'Deutsch',
        'ru': 'Русский',
        'zh': '中文',
        'ar': 'العربية',
      }[code] ??
      code;
  String aboutSpeaks(String langs) => _es ? 'Habla $langs' : 'Speaks $langs';
  String aboutFrom(String place) => _es ? 'De $place' : 'From $place';

  // ── performance page ──
  String get perfTitle => _es ? 'Rendimiento' : 'Performance';
  String get perfGreat => _es ? 'Vas muy bien' : "You're doing great";
  String get perfImprove => _es ? 'Puedes mejorar' : 'Room to improve';
  String get perfSub => _es
      ? 'Así te mide Cruise para tu nivel y tus ofertas.'
      : 'How Cruise measures you for your level and your offers.';
  String get perfRatingNote => _es ? 'Oro pide 4.80 · Platino 4.85 · Élite 4.90' : 'Gold needs 4.80 · Platinum 4.85 · Elite 4.90';
  String get perfAcceptanceNote =>
      _es ? 'Baja 1 punto por cada oferta que rechazas' : 'Drops 1 point for each offer you decline';
  String get perfCancelNote => _es ? 'Sube 1 punto por cada viaje cancelado' : 'Goes up 1 point for each cancelled ride';
  String get perfOnTimeNote => _es
      ? 'Baja 1 punto por cada llegada tarde a una reserva'
      : 'Drops 1 point for each late arrival to a reservation';

  // ── ratings page ──
  String get ratingsTitle => _es ? 'Calificaciones' : 'Ratings';
  String ratingsCount(int n) => _es ? (n == 1 ? '1 calificación' : '$n calificaciones') : (n == 1 ? '1 rating' : '$n ratings');
  String get ratingsAll => _es ? 'Todos' : 'All';
  String get ratingsAnon => _es
      ? 'Los comentarios no dicen quién los escribió.'
      : "Comments don't say who wrote them.";

  // ── compliments page ──
  String complimentsTotal(int n) => _es ? (n == 1 ? '1 elogio' : '$n elogios') : (n == 1 ? '1 compliment' : '$n compliments');

  // ── what riders see ──
  String get riderViewTitle => _es ? 'Lo que ven los pasajeros' : 'What riders see';
  String get riderViewSub => _es
      ? 'Así te ven cuando aceptas su viaje: al tocar tu foto en el viaje.'
      : 'How riders see you once you accept: when they tap your photo on the trip.';
  String publicStats(String rating, int trips, int year) =>
      _es ? '★ $rating · $trips viajes · desde $year' : '★ $rating · $trips trips · since $year';
  String get publicTopCompliments => _es ? 'Lo que más le dicen' : 'What riders say most';
  String get driverProfileTitle => _es ? 'Tu conductor' : 'Your driver';

  // ── rider rating ──
  String get rateComplimentsTitle => _es ? '¿Qué te gustó?' : 'What did you like?';

  String get profileLoadError => _es ? 'No pudimos cargar el perfil.' : "We couldn't load the profile.";
}
