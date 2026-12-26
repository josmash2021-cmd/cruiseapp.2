import 'app_localizations.dart';

/// Favorite drivers (owner 2026-12-26: "si el rider quiere guardarte como
/// conductor para los siguientes rides lo puede hacer e incluso le debe
/// salir por si quiere seleccionar el driver que marcó como favorito").
///
/// Every text of the feature, Spanish and English, kept in its own file.
/// Use like any other: `S.of(context).favSaveTitle('Carlos')`.
///
/// "Favorito" agrees with "conductor", the word the whole app uses for a
/// driver of any gender; no sentence here says "lo/la" or "him/her".
extension FavoriteStrings on S {
  // ── The rating page, after a ride ──

  String favSaveTitle(String name) => isSpanish
      ? 'Guardar a $name como favorito'
      : 'Save $name as a favorite';

  String favSaveSub(String name) => isSpanish
      ? 'Podrás pedir a $name en tus próximas reservas'
      : 'Request $name for your next reservations';

  String favAlreadyTitle(String name) => isSpanish
      ? '$name ya está en tus favoritos'
      : '$name is already a favorite';

  String favAlreadySub(String name) => isSpanish
      ? 'Puedes pedir a $name al hacer una reserva'
      : 'You can request $name when you reserve';

  String favFullTitle(int max) => isSpanish
      ? 'Ya tienes $max favoritos'
      : 'You already have $max favorites';

  String favFullSub(String name) => isSpanish
      ? 'Quita uno en Cuenta para guardar a $name'
      : 'Remove one in Account to save $name';

  // ── Reserving: the row and the "¿Quién te lleva?" sheet ──

  String get favRowLabel => isSpanish ? 'Conductor' : 'Driver';

  String get favAnyDriver => isSpanish ? 'Cualquier conductor' : 'Any driver';

  /// "Carlos M. · favorito".
  String favRowPicked(String name) =>
      isSpanish ? '$name · favorito' : '$name · favorite';

  String get favSheetTitle =>
      isSpanish ? '¿Quién te lleva?' : 'Who drives you?';

  String get favAnySub => isSpanish
      ? 'El primero disponible cerca de ti'
      : 'The first one available near you';

  String get favYourFavorites =>
      isSpanish ? 'TUS FAVORITOS' : 'YOUR FAVORITES';

  /// "14 viajes contigo" / "1 viaje contigo".
  String favRidesWithYou(int n) => isSpanish
      ? (n == 1 ? '1 viaje contigo' : '$n viajes contigo')
      : (n == 1 ? '1 ride with you' : '$n rides with you');

  /// The car cannot take the picked category: "No tiene carro VIP".
  String favNoCar(String tier) =>
      isSpanish ? 'No tiene carro $tier' : 'No $tier car';

  /// Under the list, with a favorite picked.
  String favAskFirstNote(String name, int minutes) => isSpanish
      ? 'Le avisamos primero a $name. Si no la toma en $minutes min, pasa a otros conductores.'
      : 'We ask $name first. If it is not taken in $minutes min, it goes to other drivers.';

  /// The same place when the pickup is under 2 hours away: nobody waits.
  String favAskOpenNote(String name) => isSpanish
      ? 'Tu recogida es en menos de 2 horas: le avisamos a $name y a otros conductores a la vez.'
      : 'Your pickup is in under 2 hours: we tell $name and other drivers at the same time.';

  String favRequestBtn(String name) =>
      isSpanish ? 'Pedir a $name' : 'Request $name';

  String get favUseAnyBtn =>
      isSpanish ? 'Usar cualquier conductor' : 'Use any driver';

  /// The canonical tier ("vip") as the rider reads it.
  String favTierName(String tier) {
    switch (tier.trim().toLowerCase()) {
      case 'vip':
      case 'black':
      case 'luxury':
        return 'VIP';
      case 'premium':
      case 'suv_xl':
        return 'Premium';
      case 'electric_pro':
        return 'Electric Pro';
      case 'compact':
        return 'Compact';
      case '':
        return '';
      default:
        return 'Standard';
    }
  }

  // ── The reservation's page ──

  String favRequested(String name) =>
      isSpanish ? 'Pediste a $name' : 'You requested $name';

  /// "Esperando que confirme · le quedan 24 min"; no clock yet → no minutes.
  String favWaiting(int? minutes) {
    if (minutes == null) {
      return isSpanish ? 'Esperando que confirme' : 'Waiting for confirmation';
    }
    if (minutes < 1) {
      return isSpanish
          ? 'Esperando que confirme · le queda menos de 1 min'
          : 'Waiting for confirmation · under 1 min left';
    }
    return isSpanish
        ? (minutes == 1
            ? 'Esperando que confirme · le queda 1 min'
            : 'Esperando que confirme · le quedan $minutes min')
        : 'Waiting for confirmation · $minutes min left';
  }

  /// Under 2 hours to the pickup: asked together with everyone.
  String get favOpenLine => isSpanish
      ? 'Le avisamos junto con otros conductores'
      : 'Asked along with other drivers';

  String favIfCannot(String name) => isSpanish
      ? 'Si $name no puede, buscamos otro conductor y te avisamos.'
      : 'If $name cannot, we find another driver and let you know.';

  String get favSwitchAny => isSpanish
      ? 'Cambiar a cualquier conductor'
      : 'Switch to any driver';

  String get favSwitchAskTitle => isSpanish
      ? '¿Cambiar a cualquier conductor?'
      : 'Switch to any driver?';

  String favSwitchAskBody(String name) => isSpanish
      ? '$name ya no la verá primero: tu reserva la verán todos los conductores cercanos.'
      : '$name will no longer see it first: every nearby driver will see your reservation.';

  String get favSwitchConfirm => isSpanish ? 'Cambiar' : 'Switch';

  String get favConfirmed =>
      isSpanish ? 'Tu favorito confirmó' : 'Your favorite confirmed';

  /// Under "Buscando conductor" once it passed to everyone.
  String favPassedSub(String name) => isSpanish
      ? '$name no la tomó · ya la ven otros conductores'
      : '$name did not take it · other drivers can see it now';

  /// On "Viaje reservado", right after booking with a favorite.
  String favBookedAsked(String name) => isSpanish
      ? 'Le avisamos primero a $name.'
      : 'We ask $name first.';

  // ── Account and the list page ──

  String get favDriversTitle =>
      isSpanish ? 'Conductores favoritos' : 'Favorite drivers';

  String get favNewTag => isSpanish ? 'NUEVO' : 'NEW';

  String get favListSub => isSpanish
      ? 'Puedes pedirlos al hacer una reserva.'
      : 'You can request them when you reserve.';

  /// "14 viajes contigo · último el 13 dic" / "1 viaje contigo · el 28 nov".
  String favRidesAndLast(int n, DateTime? last) {
    final rides = favRidesWithYou(n);
    if (last == null) return rides;
    final day = favShortDay(last);
    if (isSpanish) {
      return n == 1 ? '$rides · el $day' : '$rides · último el $day';
    }
    return n == 1 ? '$rides · $day' : '$rides · last on $day';
  }

  /// "13 dic" / "Dec 13" — no intl DateFormat: the app never calls
  /// initializeDateFormatting.
  String favShortDay(DateTime t) {
    const es = [
      'ene', 'feb', 'mar', 'abr', 'may', 'jun',
      'jul', 'ago', 'sep', 'oct', 'nov', 'dic',
    ];
    const en = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final l = t.toLocal();
    return isSpanish
        ? '${l.day} ${es[l.month - 1]}'
        : '${en[l.month - 1]} ${l.day}';
  }

  String get favRemove => isSpanish ? 'Quitar' : 'Remove';

  String favRemoveAsk(String name) => isSpanish
      ? '¿Quitar a $name de tus favoritos?'
      : 'Remove $name from your favorites?';

  String favRemoveBody(String name) => isSpanish
      ? 'Podrás guardar a $name otra vez al terminar un viaje.'
      : 'You can save $name again when a ride ends.';

  String get favHint => isSpanish
      ? 'Para agregar a alguien, toca «Guardar como favorito» al terminar un viaje, o toca su foto durante el viaje.'
      : 'To add someone, save them when a ride ends or from their profile during the ride.';

  String get favEmptyTitle =>
      isSpanish ? 'Aún no tienes favoritos' : 'No favorites yet';

  String get favEmptyBody => isSpanish
      ? 'Al terminar un viaje con 4 o 5 estrellas puedes guardar a quien te llevó y pedir que te lleve en tus próximas reservas.'
      : 'After a ride you rate 4 or 5 stars, you can save your driver and request them for your next reservations.';

  String get favLoadError => isSpanish
      ? 'No pudimos cargar tus favoritos'
      : 'We could not load your favorites';

  /// "3 de 10".
  String favCount(int n, int max) => isSpanish ? '$n de $max' : '$n of $max';

  // ── The driver's public profile (the heart) ──

  String get favSaveShort =>
      isSpanish ? 'Guardar como favorito' : 'Save as a favorite';

  String get favSavedShort => isSpanish ? 'En tus favoritos' : 'In your favorites';

  String favSavedToast(String name) => isSpanish
      ? '$name está en tus favoritos'
      : '$name is in your favorites';

  String favRemovedToast(String name) => isSpanish
      ? 'Quitaste a $name de tus favoritos'
      : '$name was removed from your favorites';

  String favFullToast(int max) => isSpanish
      ? 'Ya tienes $max favoritos. Quita uno en Cuenta.'
      : 'You already have $max favorites. Remove one in Account.';

  String get favSaveError => isSpanish
      ? 'No se pudo guardar. Intenta de nuevo.'
      : 'Could not save. Try again.';

  // ── The driver: a rider asked for them ──

  String get favPickedYou =>
      isSpanish ? 'TE ELIGIÓ COMO FAVORITO' : 'PICKED YOU AS A FAVORITE';

  /// "Tienes 24 min para tomarla. Después pasa a otros conductores."
  String favDriverDeadline(int? minutes) {
    if (minutes == null) {
      return isSpanish
          ? 'Otros conductores también la ven.'
          : 'Other drivers can see it too.';
    }
    if (minutes < 1) {
      return isSpanish
          ? 'Te queda menos de 1 min para tomarla. Después pasa a otros conductores.'
          : 'Under 1 min left to take it. Then it goes to other drivers.';
    }
    return isSpanish
        ? 'Tienes $minutes min para tomarla. Después pasa a otros conductores.'
        : 'You have $minutes min to take it. Then it goes to other drivers.';
  }

  String get favCannotThatDay =>
      isSpanish ? 'No puedo ese día' : "I can't that day";

  String get favDeclineAskTitle =>
      isSpanish ? '¿No puedes ese día?' : "Can't make it that day?";

  String get favDeclineAskBody => isSpanish
      ? 'La reserva pasa a otros conductores y ya no la verás.'
      : 'The reservation goes to other drivers and you will not see it again.';

  String get favDeclineConfirm =>
      isSpanish ? 'Sí, no puedo' : "Yes, I can't";

  String get favDeclineBack => isSpanish ? 'Volver' : 'Go back';

  String get favDeclinedToast => isSpanish
      ? 'Listo. La reserva pasó a otros conductores.'
      : 'Done. The reservation went to other drivers.';

  String get favDeclineError => isSpanish
      ? 'No se pudo enviar. Intenta de nuevo.'
      : 'Could not send. Try again.';
}
