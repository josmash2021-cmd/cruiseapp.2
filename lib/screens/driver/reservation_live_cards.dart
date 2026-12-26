import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../data/airport_airlines.dart' show airlineFromAddress, tripIsAirport;
import '../../data/cruise_ports.dart'
    show cruiseLineFromAddress, isCruisePortLabel;
import '../../l10n/app_localizations.dart';
import '../../l10n/reservation_strings.dart';
import '../../services/reservation_guide.dart';
import '../../utils/app_platform.dart';
import '../../utils/name_helper.dart' as nh;
import '../../utils/server_time.dart';
import '../../utils/vehicle_tier_style.dart';
import '../../widgets/airline_logo.dart';
import '../../widgets/cruise_line_logo.dart' show CruiseLineLogo;
import '../../widgets/glass_style.dart';
import '../../widgets/offer_countdown_ring.dart';
import '../../widgets/tracking/rider_trip_sheet.dart' show RiderStopPin;
import '../../widgets/verified_avatar.dart';
import 'reservation_live_model.dart';

// ══════════════════════════════════════════════════════════════════════════
//  The driver's reservation, modernised (owner 2026-12-26, drawing
//  res.html, "hay que modernizar lo de las reservas, cómo las ve el driver
//  y cuando le abre el viaje en su app y si está lejos o cuándo debe
//  conectarse"):
//
//    1. MyReservationCard        the card of "Mis reservas", with the four
//                                steps on one rail that touches every dot;
//    2. ReservationConnectSheet  offline and his time is near: "Conéctate
//                                para conservar tu reserva";
//    3. ReservationWaitingSheet  online, before the offer: "Te avisamos
//                                para salir a las…";
//    4. ReservationConfirmSheet  the offer to leave ("Es hora de salir") —
//    5.                          in warm red when he would get there later
//                                than 10 minutes before the pickup.
//
//  Every time on them comes from ReservationGuide (the server's answer,
//  read again every minute) through ReservationPlan, and each one redraws
//  itself when that answer changes or the minute turns (ReservationTicker)
//  — nothing has to be closed and opened again.
//
//  Colours, sizes and radii are the drawing's. Top-level constants, not
//  class statics (they are used from a part file, rule 16).
// ══════════════════════════════════════════════════════════════════════════

const Color kResGold = Color(0xFFE8C547);
const Color kResInk = Color(0xFF0A0D1A);
const Color kResCard = Color(0xFF151929);
const Color kResTile = Color(0xFF1A1F31);
const Color kResWell = Color(0xFF0B1530);
const Color kResTodo = Color(0xFF1C2135);
const Color kResFar = Color(0xFFFF8A6B);
const Color kResOnWay = Color(0xFF6EE7A0);

/// The sheet's ground: the drawing's navy at 97 %.
const Color kResSheetTint = Color(0xF70F1322);

const double kResSheetRadius = 28;
const double kResSheetSide = 20;

Color _muted([double a = 0.6]) => Colors.white.withValues(alpha: a);

/// "10:30 AM" never breaks between the time and AM/PM: a title that wraps
/// keeps them on one line.
String _nb(String text) =>
    text.replaceAll(' AM', '\u00A0AM').replaceAll(' PM', '\u00A0PM');

/// The clock the reservation screens read (tests put their own here).
DateTime Function() reservationNow = DateTime.now;

/// Rebuilds what it holds when the server's times change
/// ([ReservationGuide.changed]) and as the clock moves — a card under it
/// never shows an old time, and nobody has to rebuild it from outside.
class ReservationTicker extends StatefulWidget {
  const ReservationTicker({
    super.key,
    required this.builder,
    this.every = const Duration(seconds: 20),
  });

  final Widget Function(BuildContext context, DateTime now) builder;
  final Duration every;

  @override
  State<ReservationTicker> createState() => _ReservationTickerState();
}

class _ReservationTickerState extends State<ReservationTicker> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    ReservationGuide.changed.addListener(_redraw);
    _timer = Timer.periodic(widget.every, (_) => _redraw());
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ReservationGuide.changed.removeListener(_redraw);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, reservationNow());
}

// ── Small pieces ────────────────────────────────────────────────────────────

/// The outlined pill: RESERVADO, TU RESERVA · 11:00 AM, EN CAMINO.
class ReservationPill extends StatelessWidget {
  const ReservationPill(this.label, {super.key, this.icon, this.color = kResGold});

  final String label;
  final IconData? icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.48,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The pill's icon for a ride to or from an airport or a cruise port: one
/// pill, the plane (or the ship) in the clock's place — never a second
/// badge beside it (rule 59a).
IconData? reservationPillIcon(Map<dynamic, dynamic> trip) {
  if (tripIsAirport(trip)) return Icons.flight_takeoff_rounded;
  if (isCruisePortLabel((trip['pickup_address'] ?? '').toString()) ||
      isCruisePortLabel((trip['dropoff_address'] ?? '').toString())) {
    return Icons.directions_boat_rounded;
  }
  return null;
}

/// Pickup → drop-off: gold ring, a short gold-to-white line, white ring.
class ReservationRail extends StatelessWidget {
  const ReservationRail({
    super.key,
    required this.pickup,
    required this.dropoff,
    this.stop,
  });

  final String pickup;
  final String dropoff;

  /// A booked stop between the two, or null.
  final String? stop;

  @override
  Widget build(BuildContext context) {
    Widget ring(Color c) => Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: c, width: 3),
          ),
        );
    Widget line(Color top, Color bottom) => SizedBox(
          width: 18,
          height: 16,
          child: Center(
            child: Container(
              width: 2,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [top, bottom],
                ),
              ),
            ),
          ),
        );
    Widget? logo(String address) {
      final airline = airlineFromAddress(address);
      if (airline != null) return AirlineLogo(airline, size: 22);
      final cruise = cruiseLineFromAddress(address);
      if (cruise != null) return CruiseLineLogo(cruise, size: 22);
      return null;
    }

    Widget row(Widget mark, String address) {
      final trailing = logo(address);
      return Row(
        children: [
          SizedBox(width: 18, child: Center(child: mark)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              reservationShortPlace(address),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                height: 1.25,
              ),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing],
        ],
      );
    }

    final mid = Color.lerp(kResGold, Colors.white, 0.5)!;
    final hasStop = stop != null && stop!.trim().isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        row(ring(kResGold), pickup),
        Align(
          alignment: Alignment.centerLeft,
          child: line(kResGold, hasStop ? mid : Colors.white),
        ),
        if (hasStop) ...[
          row(
            const SizedBox(
              width: 11,
              height: 14,
              child: FittedBox(child: RiderStopPin()),
            ),
            stop!,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: line(mid, Colors.white),
          ),
        ],
        row(ring(Colors.white), dropoff),
      ],
    );
  }
}

/// Three numbers side by side: "17 min · Hasta la recogida" …
class ReservationTiles extends StatelessWidget {
  const ReservationTiles(this.tiles, {super.key});

  /// (value, label)
  final List<(String, String)> tiles;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                decoration: BoxDecoration(
                  color: kResTile,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        tiles[i].$1,
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          height: 1.25,
                        ),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      tiles[i].$2,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _muted(0.55),
                        fontSize: 11.5,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The gold button (54 high): "Conectarme ahora", "Aceptar y salir".
class ReservationGoldButton extends StatelessWidget {
  const ReservationGoldButton({
    super.key,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final dead = onTap == null && !busy;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: kResGold.withValues(alpha: busy || dead ? 0.55 : 1),
            borderRadius: BorderRadius.circular(16),
          ),
          child: busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation(kResInk),
                  ),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, color: kResInk, size: 20),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          style: const TextStyle(
                            color: kResInk,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// The outlined button (48 high): "Ver detalles", "Salir ya", "Ver ruta".
class ReservationOutlineButton extends StatelessWidget {
  const ReservationOutlineButton({
    super.key,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.gold = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final color = gold ? kResGold : Colors.white;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: gold
                  ? kResGold.withValues(alpha: 0.6)
                  : Colors.white.withValues(alpha: 0.16),
            ),
          ),
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation(color),
                  ),
                )
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      color: color,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// The quiet line under the gold button: "No podré hacerla · soltar
/// reserva". A full-width, 44-pt target.
class ReservationTextLink extends StatelessWidget {
  const ReservationTextLink({
    super.key,
    required this.label,
    required this.onTap,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: busy ? null : onTap,
        child: SizedBox(
          height: 44,
          width: double.infinity,
          child: Center(
            child: busy
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(_muted()),
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(color: _muted(), fontSize: 14),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The ring with a number in it: minutes left to go online. The arc is
/// what is left of the last 15 minutes.
class ReservationMinutesRing extends StatelessWidget {
  const ReservationMinutesRing({
    super.key,
    required this.minutes,
    this.outOf = 15,
    this.color = kResGold,
    this.size = 58,
  });

  final int minutes;
  final int outOf;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final shown = minutes < 0 ? 0 : minutes;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ArcPainter(
          progress: outOf <= 0 ? 0 : (shown / outOf).clamp(0.0, 1.0),
          color: color,
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Text(
                '$shown',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArcPainter extends CustomPainter {
  _ArcPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 4.0;
    final centre = (Offset.zero & size).center;
    final radius = (math.min(size.width, size.height) - stroke) / 2;
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..color = color.withValues(alpha: 0.22),
    );
    if (progress <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_ArcPainter old) =>
      old.progress != progress || old.color != color;
}

/// The alert at the top of a sheet: the ring, a title and a line under it,
/// in gold — or warm red when he is far.
class ReservationAlertBox extends StatelessWidget {
  const ReservationAlertBox({
    super.key,
    required this.ring,
    required this.title,
    required this.sub,
    this.far = false,
  });

  final Widget ring;
  final String title;
  final String sub;
  final bool far;

  /// The box: gold at 12 % with a gold edge, or the warm red of "far".
  static BoxDecoration decoration({bool far = false, bool shown = true}) {
    final c = far ? const Color(0xFFFF785A) : kResGold;
    return BoxDecoration(
      color: c.withValues(alpha: shown ? 0.12 : 0),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(
          color: c.withValues(alpha: shown ? (far ? 0.55 : 0.5) : 0)),
    );
  }

  static const EdgeInsets padding =
      EdgeInsets.symmetric(horizontal: 14, vertical: 12);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: decoration(far: far),
      child: Row(
        children: [
          ring,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _nb(title),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    height: 1.22,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  _nb(sub),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _muted(),
                    fontSize: 13.5,
                    height: 1.25,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One step of the reservation's timeline.
enum ReservationStepState { done, now, todo }

@immutable
class ReservationStep {
  const ReservationStep({
    required this.state,
    required this.title,
    this.sub,
    this.right,
  });

  final ReservationStepState state;
  final String title;
  final String? sub;

  /// The time on the right ("10:30", "~10:38").
  final String? right;
}

/// The steps on ONE rail: each dot sits on the line and the line runs from
/// dot to dot without a gap (owner 2026-12-26: "la línea debe conectar los
/// puntos"). Gold up to the step he is on.
class ReservationStepsTimeline extends StatelessWidget {
  const ReservationStepsTimeline(this.steps, {super.key});

  final List<ReservationStep> steps;

  static const Key railKey = ValueKey('res-steps-rail');

  Widget _dot(ReservationStepState s, int number) {
    switch (s) {
      case ReservationStepState.done:
        return Container(
          width: 22,
          height: 22,
          decoration:
              const BoxDecoration(shape: BoxShape.circle, color: kResGold),
          child: const Icon(Icons.check_rounded, size: 15, color: kResInk),
        );
      case ReservationStepState.now:
        return Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: kResWell,
            border: Border.all(color: kResGold, width: 2.5),
            boxShadow: [
              BoxShadow(
                color: kResGold.withValues(alpha: 0.16),
                spreadRadius: 5,
              ),
            ],
          ),
          child: Text(
            '$number',
            style: const TextStyle(
              color: kResGold,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
        );
      case ReservationStepState.todo:
        return Container(
          width: 22,
          height: 22,
          alignment: Alignment.center,
          decoration:
              const BoxDecoration(shape: BoxShape.circle, color: kResTodo),
          child: Text(
            '$number',
            style: TextStyle(
              color: _muted(0.55),
              fontSize: 12,
              fontWeight: FontWeight.w800,
              height: 1,
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: railKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < steps.length; i++)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 26,
                  child: Column(
                    children: [
                      KeyedSubtree(
                        key: ValueKey('res-step-dot-$i'),
                        child: _dot(steps[i].state, i + 1),
                      ),
                      // The line starts at the dot's own edge and ends at
                      // the next row's dot: no gap at either end.
                      if (i < steps.length - 1)
                        Expanded(
                          child: Container(
                            key: ValueKey('res-step-line-$i'),
                            width: 2,
                            constraints: const BoxConstraints(minHeight: 12),
                            color: steps[i].state == ReservationStepState.done
                                ? kResGold
                                : Colors.white.withValues(alpha: 0.16),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                        top: 1, bottom: i < steps.length - 1 ? 16 : 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _nb(steps[i].title),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                        if ((steps[i].sub ?? '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 1),
                            child: Text(
                              _nb(steps[i].sub!),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: _muted(0.58),
                                fontSize: 12.5,
                                height: 1.25,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if ((steps[i].right ?? '').isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      steps[i].right!,
                      style: TextStyle(
                        color: _muted(0.75),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

// ── Shared data readers ─────────────────────────────────────────────────────

String _str(Object? v) => (v ?? '').toString().trim();

String _money(Object? fare) {
  final v = fare is num ? fare.toDouble() : double.tryParse('$fare') ?? 0;
  return '\$${v.toStringAsFixed(2)}';
}

const List<String> _kMonthsEn = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec', //
];
const List<String> _kMonthsEs = [
  'ene', 'feb', 'mar', 'abr', 'may', 'jun',
  'jul', 'ago', 'sep', 'oct', 'nov', 'dic', //
];
const List<String> _kDaysEn = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];
const List<String> _kDaysEs = [
  'Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo',
];

int _dayDiff(DateTime a, DateTime from) =>
    DateTime(a.year, a.month, a.day)
        .difference(DateTime(from.year, from.month, from.day))
        .inDays;

/// "Hoy · 11:00 AM" / "Mañana · 11:00 AM" / "Jueves 5 de nov · 7:40 AM".
String reservationWhen(S s, DateTime pickupAt, DateTime now) {
  final at = pickupAt.toLocal();
  final diff = _dayDiff(at, now.toLocal());
  final String day;
  if (diff == 0) {
    day = s.resDetailToday;
  } else if (diff == 1) {
    day = s.resDetailTomorrow;
  } else if (s.isSpanish) {
    day = '${_kDaysEs[at.weekday - 1]} ${at.day} de ${_kMonthsEs[at.month - 1]}';
  } else {
    day = '${_kDaysEn[at.weekday - 1]}, ${_kMonthsEn[at.month - 1]} ${at.day}';
  }
  return '$day · ${reservationClock(at)}';
}

String _takenLine(S s, DateTime takenAt, DateTime now) {
  final at = takenAt.toLocal();
  final diff = _dayDiff(at, now.toLocal());
  final String day;
  if (diff == 0) {
    day = s.resDayToday;
  } else if (diff == -1) {
    day = s.resDayYesterday;
  } else {
    day = s.resDayOn(s.isSpanish
        ? '${at.day} ${_kMonthsEs[at.month - 1]}'
        : '${_kMonthsEn[at.month - 1]} ${at.day}');
  }
  return s.resStepTakenAt(day, reservationClock(at));
}

String _tierName(Object? vehicleType) {
  switch (tierKey(vehicleType?.toString())) {
    case 'vip':
      return 'VIP';
    case 'premium':
      return 'Premium';
    case kTierElectricPro:
      return 'Electric Pro';
    case 'compact':
      return 'Compact';
    default:
      return 'Standard';
  }
}

/// Who rides: photo or initials, "Frances S. · ★ 4.9", the category, and
/// what the ride pays on the right.
class ReservationRiderRow extends StatelessWidget {
  const ReservationRiderRow({
    super.key,
    required this.name,
    required this.category,
    required this.price,
    this.rating,
    this.photoUrl = '',
  });

  final String name;
  final String category;
  final String price;
  final double? rating;
  final String photoUrl;

  @override
  Widget build(BuildContext context) {
    final initials = reservationInitials(name);
    return Row(
      children: [
        if (photoUrl.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: kResGold, width: 2.5),
            ),
            child: VerifiedAvatar(
              photoUrl: photoUrl,
              radius: 17.5,
              fallbackName: name,
              role: 'rider',
            ),
          )
        else
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: kResWell,
              border: Border.all(color: kResGold, width: 2.5),
            ),
            child: initials.isEmpty
                ? const Icon(Icons.person_rounded, color: kResGold, size: 20)
                : Text(
                    initials,
                    style: const TextStyle(
                      color: kResGold,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      name.isEmpty ? '—' : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                  ),
                  if (rating != null && rating! > 0) ...[
                    Text(' · ',
                        style: TextStyle(color: _muted(), fontSize: 15)),
                    Icon(Icons.star_rounded, color: _muted(), size: 15),
                    const SizedBox(width: 2),
                    Text(
                      rating!.toStringAsFixed(1),
                      style: TextStyle(
                        color: _muted(),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                      ),
                    ),
                  ],
                ],
              ),
              Text(
                category,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _muted(), fontSize: 13, height: 1.3),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          price,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

// ── 1. The card of "Mis reservas" ───────────────────────────────────────────

/// One reservation the driver holds: when it is and how long is left, the
/// ride, who rides and the pay, and its four steps — taken, be online by,
/// the offer to leave, the pickup — on one rail. The times are the
/// server's ([ReservationPlan.of]) and move with him.
///
/// [trip] is a row of `/trips/scheduled/driver/{id}`. A ride already on its
/// way (`driver_en_route`) says EN CAMINO and its button navigates.
class MyReservationCard extends StatelessWidget {
  const MyReservationCard({
    super.key,
    required this.trip,
    required this.onDetails,
    required this.onNavigate,
    this.stops = 0,
  });

  final Map<String, dynamic> trip;
  final VoidCallback onDetails;
  final VoidCallback onNavigate;

  /// Booked stops ("El viaje tiene 1 parada").
  final int stops;

  static Key ctaKey(Object? id) => ValueKey('my-res-cta-$id');

  @override
  Widget build(BuildContext context) {
    return ReservationTicker(builder: (context, now) => _build(context, now));
  }

  Widget _build(BuildContext context, DateTime now) {
    final s = S.of(context);
    final t = trip;
    final at = parseServerTime(t['scheduled_at']);
    final enRoute = _str(t['status']) == 'driver_en_route';
    final pickup = _str(t['pickup_address']);
    final dropoff = _str(t['dropoff_address']);
    final rider = nh.shortName(_str(t['rider_name']));
    final rating = (t['rider_rating'] as num?)?.toDouble();
    final left = at == null ? 0 : minutesUntil(at, now);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: kResCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (enRoute)
                ReservationPill(
                  s.myResOnTheWay,
                  icon: Icons.navigation_rounded,
                  color: kResOnWay,
                )
              else
                ReservationPill(
                  s.badgeReserved,
                  icon: reservationPillIcon(t),
                ),
              const SizedBox(width: 10),
              if (at != null)
                Expanded(
                  child: Text(
                    left <= 0
                        ? s.resCardNow
                        : s.resCardLeft(reservationDuration(left)),
                    key: const ValueKey('my-res-left'),
                    maxLines: 1,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _muted(), fontSize: 13),
                  ),
                ),
            ],
          ),
          if (at != null) ...[
            const SizedBox(height: 10),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                _nb(reservationWhen(s, at, now)),
                maxLines: 1,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  height: 1.2,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          ReservationRail(pickup: pickup, dropoff: dropoff),
          if (stops > 0) ...[
            const SizedBox(height: 10),
            Row(
              key: const ValueKey('my-res-stops'),
              children: [
                const SizedBox(
                  width: 18,
                  child: Center(
                    child: SizedBox(
                      width: 11,
                      height: 14,
                      child: FittedBox(child: RiderStopPin()),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    s.myResStops(stops),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: _muted(0.65), fontSize: 13.5),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          ReservationRiderRow(
            name: rider,
            rating: rating,
            photoUrl: _str(t['rider_photo_url']),
            category: _tierName(t['vehicle_type']),
            price: _money(t['fare']),
          ),
          Container(
            height: 1,
            margin: const EdgeInsets.only(top: 14, bottom: 16),
            color: Colors.white.withValues(alpha: 0.07),
          ),
          if (at != null)
            ReservationStepsTimeline(_steps(s, t, at, now, enRoute, pickup)),
          const SizedBox(height: 16),
          // One button. "Avisarme antes" of the drawing is not here: the
          // app cannot fire a local reminder on Android without a native
          // change (no ScheduledNotificationReceiver in the manifest), and
          // a button that works on one phone only is not a button.
          KeyedSubtree(
            key: ctaKey(t['id']),
            child: enRoute
                ? ReservationGoldButton(
                    label: s.myResNavigate,
                    icon: Icons.navigation_rounded,
                    onTap: onNavigate,
                  )
                : ReservationOutlineButton(
                    label: s.myResDetails,
                    onTap: onDetails,
                  ),
          ),
        ],
      ),
    );
  }

  List<ReservationStep> _steps(S s, Map<String, dynamic> t, DateTime at,
      DateTime now, bool enRoute, String pickup) {
    final plan = ReservationPlan.of(t['id'], at);
    final pastOnline = !now.isBefore(plan.goOnlineBy);
    final done = ReservationStepState.done;
    return [
      ReservationStep(
        state: done,
        title: s.resStepTaken,
        sub: plan.takenAt == null ? null : _takenLine(s, plan.takenAt!, now),
      ),
      ReservationStep(
        state: enRoute || pastOnline ? done : ReservationStepState.now,
        title: s.resStepOnlineBy(reservationClock(plan.goOnlineBy)),
        sub: s.resStepOnlineSub,
        right: reservationClockShort(plan.goOnlineBy),
      ),
      ReservationStep(
        state: enRoute
            ? done
            : pastOnline
                ? ReservationStepState.now
                : ReservationStepState.todo,
        title: enRoute ? s.resStepLeaveDone : s.resStepLeaveTitle,
        sub: enRoute
            ? null
            : s.resStepLeaveWindow(reservationClockShort(plan.offerFrom),
                reservationClockShort(plan.offerUntil)),
        right: enRoute || plan.leaveAt == null
            ? null
            : '~${reservationClockShort(plan.leaveAt!)}',
      ),
      ReservationStep(
        state: enRoute ? ReservationStepState.now : ReservationStepState.todo,
        title: s.resStepPickup,
        sub: reservationShortPlace(pickup),
        right: reservationClockShort(at),
      ),
    ];
  }
}

// ── The sheet the map screens share ─────────────────────────────────────────

/// The sheet's frame: the map sheet's glass (rule 43 — a GlassSurface with
/// the round frost on iOS; the caller never puts it under an Opacity < 1 at
/// rest), or the same ground solid for the offer (offers are never glass),
/// with the grabber and the drawing's padding. The bottom stays clear of
/// the system bar: all of it on Android, half on iOS (rule 77d).
class ReservationSheetShell extends StatelessWidget {
  const ReservationSheetShell({
    super.key,
    required this.child,
    this.glass = true,
    this.bottomInset = 0,
    this.endsWithLink = false,
    this.onClose,
  });

  final Widget child;
  final bool glass;
  final double bottomInset;

  /// The last control is the quiet text link, not a button.
  final bool endsWithLink;

  /// A tap on the grabber or a swipe down puts the sheet away; null = it
  /// stays (the offer has its own X).
  final VoidCallback? onClose;

  static const Key grabKey = ValueKey('res-sheet-grab');

  /// What the sheet leaves under its last control: the drawing's 30 under
  /// a button; under the text link (a 44-pt target with its own air) what
  /// keeps the words at that same 30.
  static double bottomPadding(double inset, {bool endsWithLink = false}) {
    final clear = AppPlatform.isAndroid ? inset : inset * 0.5;
    return endsWithLink ? math.max(17.0, clear) : math.max(30.0, 14 + clear);
  }

  @override
  Widget build(BuildContext context) {
    const radius =
        BorderRadius.vertical(top: Radius.circular(kResSheetRadius));
    final body = AnimatedPadding(
      // Eases when the sheet changes face (a link at the end, or a button).
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeInOutCubic,
      padding: EdgeInsets.fromLTRB(
          kResSheetSide,
          0,
          kResSheetSide,
          bottomPadding(bottomInset, endsWithLink: endsWithLink)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            key: grabKey,
            behavior: HitTestBehavior.opaque,
            onTap: onClose,
            child: SizedBox(
              height: 28,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      ),
    );
    final Widget surface = glass
        ? GlassSurface(
            borderRadius: radius,
            tint: kResSheetTint,
            roundFrostOnIOS: true,
            border: Border(
              top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: body,
          )
        : DecoratedBox(
            decoration: BoxDecoration(
              color: kResSheetTint,
              borderRadius: radius,
              border: Border(
                top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 40,
                  offset: const Offset(0, -16),
                ),
              ],
            ),
            child: body,
          );
    if (onClose == null) return surface;
    return GestureDetector(
      behavior: HitTestBehavior.deferToChild,
      onVerticalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) > 250) onClose!();
      },
      child: surface,
    );
  }
}

/// The reservation in a sheet: the pill, when it is, and the ride.
class _SheetReservationCard extends StatelessWidget {
  const _SheetReservationCard({
    required this.trip,
    required this.at,
    required this.now,
    this.onTap,
  });

  final Map<String, dynamic> trip;
  final DateTime at;
  final DateTime now;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return GestureDetector(
      key: const ValueKey('res-sheet-card'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: kResCard,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                ReservationPill(s.badgeReserved,
                    icon: reservationPillIcon(trip)),
                const SizedBox(width: 10),
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      _nb(reservationWhen(s, at, now)),
                      maxLines: 1,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ReservationRail(
              pickup: _str(trip['pickup_address']),
              dropoff: _str(trip['dropoff_address']),
            ),
          ],
        ),
      ),
    );
  }
}

// ── 2. Offline, his time is near ────────────────────────────────────────────

/// "Conéctate para conservar tu reserva": the minutes he has left (the
/// time is the server's, earlier when he is far), the reservation, the
/// button that goes online and the line that lets the reservation go.
class ReservationConnectSheet extends StatelessWidget {
  const ReservationConnectSheet({
    super.key,
    required this.reservation,
    required this.onConnect,
    required this.onRelease,
    this.onOpenReservation,
    this.onClose,
    this.connecting = false,
    this.releasing = false,
    this.bottomInset = 0,
  });

  final Map<String, dynamic> reservation;

  /// The GO button's own action (null = GO cannot be tapped right now).
  final VoidCallback? onConnect;
  final VoidCallback onRelease;
  final VoidCallback? onOpenReservation;
  final VoidCallback? onClose;
  final bool connecting;
  final bool releasing;
  final double bottomInset;

  static const Key connectKey = ValueKey('res-connect-now');
  static const Key releaseKey = ValueKey('res-connect-release');

  @override
  Widget build(BuildContext context) {
    return ReservationSheetShell(
      bottomInset: bottomInset,
      endsWithLink: true,
      onClose: onClose,
      child: ReservationConnectBody(
        reservation: reservation,
        onConnect: onConnect,
        onRelease: onRelease,
        onOpenReservation: onOpenReservation,
        connecting: connecting,
        releasing: releasing,
      ),
    );
  }
}

/// What [ReservationConnectSheet] holds, without the sheet around it.
class ReservationConnectBody extends StatelessWidget {
  const ReservationConnectBody({
    super.key,
    required this.reservation,
    required this.onConnect,
    required this.onRelease,
    this.onOpenReservation,
    this.connecting = false,
    this.releasing = false,
  });

  final Map<String, dynamic> reservation;
  final VoidCallback? onConnect;
  final VoidCallback onRelease;
  final VoidCallback? onOpenReservation;
  final bool connecting;
  final bool releasing;

  @override
  Widget build(BuildContext context) {
    final at = parseServerTime(reservation['scheduled_at']);
    if (at == null) return const SizedBox.shrink();
    return ReservationTicker(
      every: const Duration(seconds: 10),
      builder: (context, now) => _body(context, at, now),
    );
  }

  Widget _body(BuildContext context, DateTime at, DateTime now) {
    final s = S.of(context);
    final plan = ReservationPlan.of(reservation['id'], at);
    final left = minutesUntil(plan.goOnlineBy, now);
    final by = reservationClock(plan.goOnlineBy);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ReservationAlertBox(
          ring: Semantics(
            label: s.resMinutesLeft(left),
            excludeSemantics: true,
            child: ReservationMinutesRing(
              key: const ValueKey('res-connect-ring'),
              minutes: left,
            ),
          ),
          title: s.resConnectTitle,
          sub: left > 0 ? s.resConnectSub(by, left) : s.resConnectLate(by),
        ),
        const SizedBox(height: 12),
        _SheetReservationCard(
          trip: reservation,
          at: at,
          now: now,
          onTap: onOpenReservation,
        ),
        const SizedBox(height: 14),
        ReservationGoldButton(
          key: ReservationConnectSheet.connectKey,
          label: s.resConnectNow,
          onTap: onConnect,
          busy: connecting,
        ),
        const SizedBox(height: 2),
        ReservationTextLink(
          key: ReservationConnectSheet.releaseKey,
          label: s.resReleaseCant,
          onTap: onRelease,
          busy: releasing,
        ),
      ],
    );
  }
}

// ── 3. Online, waiting for the offer to leave ───────────────────────────────

/// "Te avisamos para salir a las 10:38 AM": how far he is, the bar toward
/// the time to leave, the three numbers, the ride, and "Salir ya" / "Ver
/// ruta".
class ReservationWaitingSheet extends StatelessWidget {
  const ReservationWaitingSheet({
    super.key,
    required this.reservation,
    required this.onLeaveNow,
    required this.onSeeRoute,
    this.onClose,
    this.routeShown = false,
    this.routeLoading = false,
    this.starting = false,
    this.bottomInset = 0,
  });

  final Map<String, dynamic> reservation;
  final VoidCallback onLeaveNow;
  final VoidCallback onSeeRoute;
  final VoidCallback? onClose;
  final bool routeShown;
  final bool routeLoading;
  final bool starting;
  final double bottomInset;

  static const Key leaveKey = ValueKey('res-wait-leave');
  static const Key routeKey = ValueKey('res-wait-route');
  static const Key barKey = ValueKey('res-wait-bar');

  @override
  Widget build(BuildContext context) {
    return ReservationSheetShell(
      bottomInset: bottomInset,
      onClose: onClose,
      child: ReservationWaitingBody(
        reservation: reservation,
        onLeaveNow: onLeaveNow,
        onSeeRoute: onSeeRoute,
        routeShown: routeShown,
        routeLoading: routeLoading,
        starting: starting,
      ),
    );
  }
}

/// What [ReservationWaitingSheet] holds, without the sheet around it.
class ReservationWaitingBody extends StatelessWidget {
  const ReservationWaitingBody({
    super.key,
    required this.reservation,
    required this.onLeaveNow,
    required this.onSeeRoute,
    this.routeShown = false,
    this.routeLoading = false,
    this.starting = false,
  });

  final Map<String, dynamic> reservation;
  final VoidCallback onLeaveNow;
  final VoidCallback onSeeRoute;
  final bool routeShown;
  final bool routeLoading;
  final bool starting;

  @override
  Widget build(BuildContext context) {
    final at = parseServerTime(reservation['scheduled_at']);
    if (at == null) return const SizedBox.shrink();
    return ReservationTicker(
      every: const Duration(seconds: 10),
      builder: (context, now) => _body(context, at, now),
    );
  }

  Widget _body(BuildContext context, DateTime at, DateTime now) {
    final s = S.of(context);
    final plan = ReservationPlan.of(reservation['id'], at);
    final leaveAt = plan.leaveAtOrDeadline;
    final toLeave = minutesUntil(leaveAt, now);
    final drive = plan.driveMinutes;
    final due = toLeave <= 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: ReservationPill(
                    _nb(s.resYourPill(reservationClock(at))),
                  icon: reservationPillIcon(reservation),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(s.resOnlineOk,
                style: TextStyle(color: _muted(), fontSize: 13)),
            const SizedBox(width: 3),
            Icon(Icons.check_rounded, size: 15, color: _muted()),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          due
              ? s.resLeaveNowTitle
              : _nb(s.resLeaveAtTitle(reservationClock(leaveAt))),
          key: const ValueKey('res-wait-title'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            height: 1.18,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          due
              ? s.resLeaveNowSub
              : drive == null
                  ? s.resLeaveSubUnknown
                  : s.resLeaveSub(reservationDuration(drive)),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _muted(), fontSize: 14, height: 1.25),
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            height: 6,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.white.withValues(alpha: 0.12)),
                // Eases to the new length when the server moves the time.
                TweenAnimationBuilder<double>(
                  tween: Tween(end: plan.leaveProgress(now)),
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOutCubic,
                  builder: (_, v, __) => FractionallySizedBox(
                    key: ReservationWaitingSheet.barKey,
                    alignment: Alignment.centerLeft,
                    widthFactor: v.clamp(0.0, 1.0),
                    child: const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [kResGold, Color(0xFFF3E3AE)],
                        ),
                        borderRadius: BorderRadius.all(Radius.circular(3)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        ReservationTiles([
          (drive == null ? '—' : reservationDuration(drive), s.resTileToPickup),
          (reservationClockShort(leaveAt), s.resTileLeaveAt),
          (due ? s.resTileNow : reservationDuration(toLeave), s.resTileLeaveIn),
        ]),
        const SizedBox(height: 12),
        ReservationRail(
          pickup: _str(reservation['pickup_address']),
          dropoff: _str(reservation['dropoff_address']),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: ReservationOutlineButton(
                key: ReservationWaitingSheet.leaveKey,
                label: s.resLeaveNow,
                onTap: onLeaveNow,
                busy: starting,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ReservationOutlineButton(
                key: ReservationWaitingSheet.routeKey,
                label: routeShown ? s.resHideRoute : s.resSeeRoute,
                onTap: onSeeRoute,
                busy: routeLoading,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ── 2 ↔ 3 on the map: one sheet, two faces ─────────────────────────────────

/// The reservation's sheet on the driver's map: [ReservationLiveKind.connect]
/// or [ReservationLiveKind.waiting] inside ONE glass. Going online crosses
/// the first into the second — the words fade and the sheet eases to its new
/// height, never a jump — and the glass itself is never under a fade
/// (rule 43: a blur under an Opacity < 1 does not see the map).
class ReservationLiveSheet extends StatelessWidget {
  const ReservationLiveSheet({
    super.key,
    required this.kind,
    required this.reservation,
    required this.onConnect,
    required this.onRelease,
    required this.onLeaveNow,
    required this.onSeeRoute,
    this.onOpenReservation,
    this.onClose,
    this.connecting = false,
    this.releasing = false,
    this.starting = false,
    this.routeShown = false,
    this.routeLoading = false,
    this.bottomInset = 0,
  });

  final ReservationLiveKind kind;
  final Map<String, dynamic> reservation;
  final VoidCallback? onConnect;
  final VoidCallback onRelease;
  final VoidCallback onLeaveNow;
  final VoidCallback onSeeRoute;
  final VoidCallback? onOpenReservation;
  final VoidCallback? onClose;
  final bool connecting;
  final bool releasing;
  final bool starting;
  final bool routeShown;
  final bool routeLoading;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final Widget face = switch (kind) {
      ReservationLiveKind.connect => ReservationConnectBody(
          reservation: reservation,
          onConnect: onConnect,
          onRelease: onRelease,
          onOpenReservation: onOpenReservation,
          connecting: connecting,
          releasing: releasing,
        ),
      ReservationLiveKind.waiting => ReservationWaitingBody(
          reservation: reservation,
          onLeaveNow: onLeaveNow,
          onSeeRoute: onSeeRoute,
          routeShown: routeShown,
          routeLoading: routeLoading,
          starting: starting,
        ),
      ReservationLiveKind.none => const SizedBox(width: double.infinity),
    };
    return ReservationSheetShell(
      bottomInset: bottomInset,
      endsWithLink: kind == ReservationLiveKind.connect,
      onClose: onClose,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeInOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 320),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (c, a) => FadeTransition(opacity: a, child: c),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, if (current != null) current],
          ),
          child: KeyedSubtree(
            key: ValueKey('res-live-${kind.name}'),
            child: face,
          ),
        ),
      ),
    );
  }
}

// ── 4 / 5. The offer to leave ───────────────────────────────────────────────

/// The reservation's confirm offer (payload `reservation_confirm`): "Es
/// hora de salir", with the offer's own countdown in the ring. Accept and
/// release are the offer's accept and reject, unchanged.
///
/// When leaving now he would get there later than 10 minutes before the
/// pickup, it is the same card in warm red: "Estás lejos: sal ahora".
///
/// His drive is the server's measure for this reservation
/// ([ReservationGuide], with traffic); until that answer is in,
/// [fallbackDriveMinutes] — the offer card's own estimate.
class ReservationConfirmSheet extends StatelessWidget {
  const ReservationConfirmSheet({
    super.key,
    required this.offer,
    required this.onAccept,
    required this.onRelease,
    required this.onExpired,
    this.fallbackDriveMinutes,
    this.accepting = false,
    this.countdownActive = true,
    this.bottomInset = 0,
  });

  final Map<String, dynamic> offer;
  final VoidCallback onAccept;
  final VoidCallback onRelease;
  final VoidCallback onExpired;
  final int? fallbackDriveMinutes;
  final bool accepting;
  final bool countdownActive;
  final double bottomInset;

  static const Key acceptKey = ValueKey('res-confirm-accept');
  static const Key releaseKey = ValueKey('res-confirm-release');
  static const Key farKey = ValueKey('res-confirm-far');

  @override
  Widget build(BuildContext context) {
    return ReservationSheetShell(
      glass: false,
      bottomInset: bottomInset,
      endsWithLink: true,
      child: ReservationTicker(
        every: const Duration(seconds: 5),
        builder: _body,
      ),
    );
  }

  Widget _body(BuildContext context, DateTime now) {
    final s = S.of(context);
    final at = parseServerTime(offer['reservation_pickup_at']);
    final tripId = offer['trip_id'] ?? offer['id'];
    final guide = ReservationGuide.of(tripId);
    final drive = guide?.driveMinutes ?? fallbackDriveMinutes;
    final early = guide?.arriveEarlyMinutes ?? 10;
    final arrives = drive == null ? null : now.add(Duration(minutes: drive));
    final far = reservationWouldBeLate(
        pickupAt: at, arrives: arrives, arriveEarlyMinutes: early);
    final driveText = drive == null ? null : reservationDuration(drive);
    final offerId = _str(offer['offer_id'] ?? offer['id']);

    // ONE ring in one place for both looks: it is the offer's own clock,
    // and a ring that changed parents would start its 20 seconds again.
    final ring = Semantics(
      label: s.resSecondsLeft(kOfferCountdownSeconds),
      excludeSemantics: true,
      child: OfferCountdownRing(
        key: ValueKey('res-confirm-ring-$offerId'),
        size: 58,
        stroke: 4,
        color: far ? kResFar : kResGold,
        active: countdownActive,
        onExpired: onExpired,
        secondsStyle: const TextStyle(
          color: Colors.white,
          fontSize: 19,
          fontWeight: FontWeight.w800,
        ),
      ),
    );

    final Widget words = far
        ? Column(
            key: farKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                s.resFarTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  height: 1.22,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                _nb(s.resFarSub(driveText!, reservationClock(arrives!))),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style:
                    TextStyle(color: _muted(), fontSize: 13.5, height: 1.25),
              ),
            ],
          )
        : Column(
            key: const ValueKey('res-confirm-normal'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (reservationPillIcon(offer) != null) ...[
                    Icon(reservationPillIcon(offer), size: 14, color: kResGold),
                    const SizedBox(width: 5),
                  ],
                  Flexible(
                    child: Text(
                      s.resYourReservation,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: kResGold,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.75,
                        height: 1.25,
                      ),
                    ),
                  ),
                ],
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  s.resConfirmTitle,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    height: 1.2,
                  ),
                ),
              ),
              if (at != null)
                Text(
                  _nb(s.resConfirmSub(reservationClock(at), driveText)),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      TextStyle(color: _muted(), fontSize: 14, height: 1.25),
                ),
            ],
          );

    // The box eases in around the same ring when his drive makes him late
    // (never a jump); the words cross over.
    final Widget head = AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
      padding: far ? ReservationAlertBox.padding : EdgeInsets.zero,
      decoration: ReservationAlertBox.decoration(far: true, shown: far),
      child: Row(
        children: [
          ring,
          SizedBox(width: far ? 12 : 14),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, if (current != null) current],
              ),
              child: words,
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        head,
        const SizedBox(height: 12),
        ReservationTiles([
          (driveText ?? '—', s.resTileToPickup),
          (arrives == null ? '—' : reservationClockShort(arrives), s.resTileArrive),
          if (far)
            (reservationClockShort(at!), s.resTilePickup)
          else
            (_money(offer['fare']), s.resTilePlusTips),
        ]),
        const SizedBox(height: 12),
        ReservationRail(
          pickup: _str(offer['pickup_address']),
          dropoff: _str(offer['dropoff_address']),
        ),
        const SizedBox(height: 16),
        ReservationGoldButton(
          key: acceptKey,
          label: s.resAcceptAndGo,
          onTap: onAccept,
          busy: accepting,
        ),
        const SizedBox(height: 2),
        ReservationTextLink(
          key: releaseKey,
          label: far ? s.resWontMakeIt : s.resCantGo,
          onTap: accepting ? null : onRelease,
        ),
      ],
    );
  }
}
