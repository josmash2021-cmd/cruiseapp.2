import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The pin that sticks into the map (owner 2026-12-10, drawing
/// https://claude.ai/artifact/GT93ReiigjUsQtzgYm5Pd1, "se debería de anclar
/// en el mapa y el circulito donde la suelta hace como que si se inserta y
/// se transforma en 2 chevrones a los laditos", then "más pequeñitos").
///
/// Lifted while the map moves (a shadow stays on the ground), it falls,
/// the round tip presses into the map with a gold ring on the ground, and
/// opens into two small chevrons, one each side of the point.
///
/// The widget is [width] × [height]; the point on the map is [tip] inside
/// it, so the caller places it with its tip on the camera's focal point.
class AnchoredPin extends StatelessWidget {
  const AnchoredPin({
    super.key,
    required this.head,
    this.lift = 0,
    this.anchor = 1,
    this.squash = 0,
    this.ripple = 0,
    this.gold = const Color(0xFFE8C547),
    this.navy = const Color(0xFF0A1128),
  });

  /// The pin's head or a pill, bottom-aligned in a [headHeight] box.
  final Widget head;

  /// How far above the ground the pin floats, in logical pixels.
  final double lift;

  /// 0 = the round tip, 1 = the two chevrons (an overshoot past 1 is the
  /// little bounce as they open).
  final double anchor;

  /// 0..1, the tip pressing into the map.
  final double squash;

  /// 0..1 progress of the ring that spreads on the ground; 0 or 1 = none.
  final double ripple;

  final Color gold;
  final Color navy;

  static const double width = 220;
  static const double headHeight = 46;
  static const double stem = 10;

  /// The map point, in this widget's coordinates.
  static const Offset tip = Offset(width / 2, headHeight + stem);
  static const double height = headHeight + stem + 14;

  /// Lift while the map is dragged.
  static const double liftPx = 16;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // On the ground: the shadow under a lifted pin and the ring.
          Positioned.fill(
            child: CustomPaint(
              painter: _GroundPainter(
                lift: lift,
                ripple: ripple,
                gold: gold,
              ),
            ),
          ),
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(0, -lift),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: headHeight,
                    child: Align(alignment: Alignment.bottomCenter, child: head),
                  ),
                  Positioned(
                    left: tip.dx - 1.5,
                    top: headHeight,
                    width: 3,
                    height: stem,
                    child: ColoredBox(color: gold),
                  ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: AnchorTipPainter(
                        anchor: anchor,
                        squash: squash,
                        gold: gold,
                        navy: navy,
                        center: tip,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The tip: a round dot that morphs into two chevrons (the left half of
/// the dot becomes "‹", the right half "›").
class AnchorTipPainter extends CustomPainter {
  AnchorTipPainter({
    required this.anchor,
    required this.squash,
    required this.gold,
    required this.navy,
    required this.center,
  });

  final double anchor;
  final double squash;
  final Color gold;
  final Color navy;
  final Offset center;

  static const int _n = 11;

  /// The left chevron at rest, around the point: top, apex, bottom.
  static const List<Offset> _chevron = [
    Offset(-4, -3.6),
    Offset(-7.4, 0),
    Offset(-4, 3.6),
  ];

  static List<Offset> leftHalf(double m) {
    final out = <Offset>[];
    for (var i = 0; i < _n; i++) {
      final t = (-90 - 180 * i / (_n - 1)) * math.pi / 180;
      final arc = Offset(3 * math.cos(t), 3 * math.sin(t));
      final f = i / (_n - 1) * 2;
      final j = f < 1 ? 0 : 1;
      final k = f < 1 ? f : f - 1;
      final chev = Offset.lerp(_chevron[j], _chevron[j + 1], k)!;
      out.add(Offset(arc.dx + (chev.dx - arc.dx) * m, arc.dy + (chev.dy - arc.dy) * m));
    }
    return out;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final c = anchor.clamp(0.0, 1.0);
    final w = 6 + (2.3 - 6) * c;
    final o = w + 3.5 + (2.6 - 3.5) * c;
    final left = leftHalf(anchor);
    Path path(List<Offset> pts) {
      final p = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final q in pts.skip(1)) {
        p.lineTo(q.dx, q.dy);
      }
      return p;
    }

    final l = path(left);
    final r = path([for (final q in left) Offset(-q.dx, q.dy)]);
    canvas.save();
    canvas.translate(center.dx, center.dy + 1.6 * squash);
    canvas.scale(1 + .45 * squash, 1 - .5 * squash);
    Paint stroke(Color color, double width) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(l, stroke(navy, o));
    canvas.drawPath(r, stroke(navy, o));
    canvas.drawPath(l, stroke(gold, w));
    canvas.drawPath(r, stroke(gold, w));
    canvas.restore();
  }

  @override
  bool shouldRepaint(AnchorTipPainter old) =>
      old.anchor != anchor || old.squash != squash || old.center != center;
}

class _GroundPainter extends CustomPainter {
  _GroundPainter({
    required this.lift,
    required this.ripple,
    required this.gold,
    this.center = AnchoredPin.tip,
  });

  final double lift;
  final double ripple;
  final Color gold;

  /// The point on the map, in the pin widget's coordinates.
  final Offset center;

  @override
  void paint(Canvas canvas, Size size) {
    final c = center;
    final k = (lift / AnchoredPin.liftPx).clamp(0.0, 1.0);
    if (k > 0) {
      final s = 1 - .25 * k;
      canvas.drawOval(
        Rect.fromCenter(center: c, width: 20 * s, height: 8 * s),
        Paint()
          ..color = Colors.black.withValues(alpha: .55 * k)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
      );
    }
    if (ripple > 0 && ripple < 1) {
      final e = 1 - math.pow(1 - ripple, 3).toDouble();
      canvas.drawOval(
        Rect.fromCenter(center: c, width: 14 * (1 + 2.6 * e), height: 14 * (.55 + 1.45 * e)),
        Paint()
          ..color = gold.withValues(alpha: .75 * (1 - ripple))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_GroundPainter old) =>
      old.lift != lift || old.ripple != ripple || old.center != center;
}

/// The ride-selection page's pin B — the app's gold pin standing on its two
/// chevrons (`pinOnChevrons`) — as a widget, so it can fall and stick in
/// like [AnchoredPin]: the reservation page (owner 2026-12-11, drawing
/// https://claude.ai/artifact/V4tCR3LP9QgMZht1fg39p2).
///
/// [pin] is the pin image with its tip at its bottom edge, [gap] above the
/// point; the point is [tip] inside this [width] × [height] widget. Drive
/// it with [AnchoredPinMotion] (set `lift` to 1 first for a fall from the
/// sky).
class ChevronPin extends StatelessWidget {
  const ChevronPin({
    super.key,
    required this.pin,
    this.lift = 0,
    this.anchor = 1,
    this.squash = 0,
    this.ripple = 0,
    this.gold = const Color(0xFFE8C547),
    this.navy = const Color(0xFF0A1128),
  });

  final Widget pin;
  final double lift;
  final double anchor;
  final double squash;
  final double ripple;
  final Color gold;
  final Color navy;

  static const double width = 64;

  /// The box the pin stands in, bottom-aligned (the map's pin is 52 × 48).
  static const double pinBox = 50;

  /// pinOnChevrons stands the pin 3 points above the point.
  static const double gap = 3;
  static const Offset tip = Offset(width / 2, pinBox + gap);
  static const double height = pinBox + gap + 12;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _GroundPainter(
                lift: lift,
                ripple: ripple,
                gold: gold,
                center: tip,
              ),
            ),
          ),
          Positioned.fill(
            child: Transform.translate(
              offset: Offset(0, -lift),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    height: pinBox,
                    child: Align(alignment: Alignment.bottomCenter, child: pin),
                  ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: AnchorTipPainter(
                        anchor: anchor,
                        squash: squash,
                        gold: gold,
                        navy: navy,
                        center: tip,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The anchor's choreography, shared by every page that shows the pin:
/// lift on drag, then fall, press in, ring, and open into the chevrons.
class AnchoredPinMotion {
  AnchoredPinMotion(TickerProvider vsync)
      : lift = AnimationController(
            vsync: vsync, duration: const Duration(milliseconds: 170)),
        anchor = AnimationController(
            vsync: vsync, duration: const Duration(milliseconds: 470)),
        squash = AnimationController(
            vsync: vsync, duration: const Duration(milliseconds: 190)),
        ripple = AnimationController(
            vsync: vsync, duration: const Duration(milliseconds: 560)) {
    anchor.value = 1;
  }

  final AnimationController lift;
  final AnimationController anchor;
  final AnimationController squash;
  final AnimationController ripple;

  Listenable get listenable => Listenable.merge([lift, anchor, squash, ripple]);

  double get liftPx => lift.value * AnchoredPin.liftPx;

  /// The anchor value with its little bounce (easeOutBack), 0..~1.1.
  double get anchorValue {
    final v = anchor.value;
    if (v >= 1) return 1;
    // The first 70 ms after the impact the tip is still pressing in.
    final t = ((v - _press) / (1 - _press)).clamp(0.0, 1.0);
    return Curves.easeOutBack.transform(t);
  }

  static const double _press = 70 / 470;

  double get squashValue => math.sin(math.pi * squash.value);

  int _run = 0;

  /// The map started moving: the chevrons close and the pin rises.
  void up({bool reduceMotion = false}) {
    _run++;
    if (reduceMotion) {
      lift.value = 1;
      anchor.value = 0;
      return;
    }
    anchor.animateTo(0,
        duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
    lift.animateTo(1, curve: Curves.easeOut);
  }

  /// The pin falls and sticks into the map. [onImpact] runs when the tip
  /// touches the ground (haptic, swap the pill in).
  Future<void> down({bool reduceMotion = false, VoidCallback? onImpact}) async {
    final run = ++_run;
    if (reduceMotion) {
      lift.value = 0;
      squash.value = 0;
      ripple.value = 0;
      anchor.value = 1;
      onImpact?.call();
      return;
    }
    anchor.value = 0;
    try {
      await lift
          .animateTo(0,
              duration: const Duration(milliseconds: 210), curve: Curves.easeIn)
          .orCancel;
    } on TickerCanceled {
      return;
    }
    if (run != _run) return;
    onImpact?.call();
    squash.forward(from: 0);
    ripple.forward(from: 0);
    anchor.animateTo(1, duration: const Duration(milliseconds: 470));
  }

  void dispose() {
    lift.dispose();
    anchor.dispose();
    squash.dispose();
    ripple.dispose();
  }
}

/// The pin's head: navy disc, gold ring, an icon (the rider, the flag).
class AnchoredPinHead extends StatelessWidget {
  const AnchoredPinHead({
    super.key,
    required this.icon,
    this.gold = const Color(0xFFE8C547),
    this.navy = const Color(0xFF0A1128),
  });

  final IconData icon;
  final Color gold;
  final Color navy;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        color: navy,
        shape: BoxShape.circle,
        border: Border.all(color: gold, width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Icon(icon, color: gold, size: 24),
    );
  }
}

/// The gold pill that takes the head's place: «Entrada», «Recomendado».
class AnchoredPinPill extends StatelessWidget {
  const AnchoredPinPill({
    super.key,
    required this.text,
    required this.icon,
    this.gold = const Color(0xFFE8C547),
  });

  final String text;
  final IconData icon;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: gold,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.black, size: 16),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

/// The head swaps for a pill with a little pop, anchored at its bottom.
Widget anchoredPinSwitcher(Widget child) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 260),
      switchInCurve: Curves.easeOutBack,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(
            scale: anim, alignment: Alignment.bottomCenter, child: child),
      ),
      child: child,
    );

