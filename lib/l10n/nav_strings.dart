import '../map/nav_incidents.dart';
import 'app_localizations.dart';

/// Driver navigation strings kept in their own file. Use like any other:
/// `S.of(context).speedLimitSignLines`.
extension NavStrings on S {
  // ── A reservation's times follow the driver's distance (owner
  //    2026-12-26: "siempre debe de guiarlo para que llegue 10 minutos
  //    antes") ──

  /// Under "Conéctate antes de las…" when he is far: "Estás a 48 min. Sal a
  /// las 9:50 AM para llegar 10 min antes."
  String resLeaveBy(int driveMin, String leaveTime, int earlyMin) => isSpanish
      ? 'Estás a $driveMin min. Sal a las $leaveTime para llegar $earlyMin min antes.'
      : 'You are $driveMin min away. Leave at $leaveTime to be there $earlyMin min early.';

  /// The same, short, for the one-line gold card.
  String resLeaveByShort(String leaveTime) =>
      isSpanish ? 'Sal a las $leaveTime' : 'Leave at $leaveTime';

  /// The words on the speed-limit sign above the mph box (owner
  /// 2026-12-11), one entry per line — the US sign reads SPEED / LIMIT.
  List<String> get speedLimitSignLines =>
      isSpanish ? const ['LÍMITE'] : const ['SPEED', 'LIMIT'];

  /// What a screen reader says for the sign.
  String speedLimitSemantics(int mph) =>
      isSpanish ? 'Límite de velocidad $mph mph' : 'Speed limit $mph mph';

  // ── Incidents on the route and "Evitar" (owner 2026-12-14, drawings
  //    UGbzFQrRvTbcPANofmB7e7 and YMCx5PLTySpygTJKRV4LCJ) ──

  /// The card's title: "Accidente a 0.1 mi".
  String navIncidentAhead(NavIncidentKind kind, String dist) {
    if (isSpanish) {
      return switch (kind) {
        NavIncidentKind.accident => 'Accidente a $dist',
        NavIncidentKind.roadClosure => 'Calle cerrada a $dist',
        NavIncidentKind.laneRestriction => 'Carril cerrado a $dist',
        NavIncidentKind.disabledVehicle => 'Carro detenido a $dist',
        NavIncidentKind.constructionClosure => 'Cerrada por obras a $dist',
      };
    }
    return switch (kind) {
      NavIncidentKind.accident => 'Accident in $dist',
      NavIncidentKind.roadClosure => 'Road closed in $dist',
      NavIncidentKind.laneRestriction => 'Lane closed in $dist',
      NavIncidentKind.disabledVehicle => 'Stalled car in $dist',
      NavIncidentKind.constructionClosure =>
        'Closed for construction in $dist',
    };
  }

  /// "1 carril cerrado" / "2 carriles cerrados".
  String navLanesClosed(int n) => isSpanish
      ? (n == 1 ? '1 carril cerrado' : '$n carriles cerrados')
      : (n == 1 ? '1 lane closed' : '$n lanes closed');

  String get navRoadClosedShort => isSpanish ? 'Vía cerrada' : 'Road closed';

  /// How long the incident runs along the road: "por 3.0 mi".
  String navIncidentFor(String dist) =>
      isSpanish ? 'por $dist' : 'for $dist';

  /// The gold button: "Evitar".
  String get navAvoid => isSpanish ? 'Evitar' : 'Avoid';

  String get navAvoidSemantics =>
      isSpanish ? 'Evitar con una ruta más rápida' : 'Avoid with a faster route';

  /// The question: "Ruta nueva · 8 min".
  String navNewRouteMinutes(int min) =>
      isSpanish ? 'Ruta nueva · $min min' : 'New route · $min min';

  /// "evita el accidente" — what the new route leaves out.
  String navAvoidsThe(NavIncidentKind kind) {
    if (isSpanish) {
      return switch (kind) {
        NavIncidentKind.accident => 'evita el accidente',
        NavIncidentKind.roadClosure => 'evita la calle cerrada',
        NavIncidentKind.laneRestriction => 'evita el carril cerrado',
        NavIncidentKind.disabledVehicle => 'evita el carro detenido',
        NavIncidentKind.constructionClosure => 'evita las obras',
      };
    }
    return switch (kind) {
      NavIncidentKind.accident => 'avoids the accident',
      NavIncidentKind.roadClosure => 'avoids the closed road',
      NavIncidentKind.laneRestriction => 'avoids the closed lane',
      NavIncidentKind.disabledVehicle => 'avoids the stalled car',
      NavIncidentKind.constructionClosure => 'avoids the construction',
    };
  }

  /// "Ahorras 2 min · evita el accidente".
  String navSavesMinutes(int min, NavIncidentKind kind) => isSpanish
      ? 'Ahorras $min min · ${navAvoidsThe(kind)}'
      : 'Saves $min min · ${navAvoidsThe(kind)}';

  String get navKeepRoute => isSpanish ? 'Seguir igual' : 'Keep route';
  String get navChangeRoute => isSpanish ? 'Cambiar ruta' : 'Change route';

  /// After "Cambiar ruta": "Ruta cambiada" / "Evitas el accidente · 8 min".
  String get navRouteChanged => isSpanish ? 'Ruta cambiada' : 'Route changed';

  String navAvoidingMinutes(NavIncidentKind kind, int min) {
    final what = navAvoidsThe(kind);
    final cap = what.isEmpty ? what : what[0].toUpperCase() + what.substring(1);
    if (isSpanish) {
      // "evita el accidente" → "Evitas el accidente".
      return '${cap.replaceFirst('Evita ', 'Evitas ')} · $min min';
    }
    return '${cap.replaceFirst('Avoids ', 'Avoiding ')} · $min min';
  }

  /// He kept to the old road: "Sigues por la ruta anterior" /
  /// "Volvimos a tu ruta · 10 min".
  String get navStayedOnRoute =>
      isSpanish ? 'Sigues por la ruta anterior' : 'You stayed on your route';

  String navBackToRouteMinutes(int min) => isSpanish
      ? 'Volvimos a tu ruta · $min min'
      : 'Back to your route · $min min';

  // ── The rider walking to the car (owner 2026-12-25, drawing
  //    https://claude.ai/artifact/NzycarZmjaC8cBfVjxwZUK). No word here
  //    depends on the rider being a man or a woman. ──

  /// Right after "Llegué": "Llegaste a la recogida" / "Ya se le avisó a
  /// María".
  String get navArrivedAtPickup =>
      isSpanish ? 'Llegaste a la recogida' : 'You are at the pickup';
  String navRiderNotified(String name) =>
      isSpanish ? 'Ya se le avisó a $name' : '$name has been told';

  String navRiderComing(String name) =>
      isSpanish ? '$name viene caminando' : '$name is walking over';
  String navRiderAway(String name) =>
      isSpanish ? '$name se está alejando' : '$name is walking away';
  String navRiderStill(String name) =>
      isSpanish ? '$name se detuvo' : '$name stopped';
  String navRiderAtCar(String name) =>
      isSpanish ? '$name llegó al carro' : '$name is at the car';
  String get navRiderAtCarHint =>
      isSpanish ? 'Desliza para recoger' : 'Slide to pick up';

  /// "100 ft · menos de 1 min" / "0.2 mi · 4 min a pie".
  String navRiderWalkLine(String dist, int walkSeconds) {
    if (walkSeconds < 60) {
      return isSpanish ? '$dist · menos de 1 min' : '$dist · under 1 min';
    }
    final min = (walkSeconds / 60).round();
    return isSpanish ? '$dist · $min min a pie' : '$dist · $min min walk';
  }
}
