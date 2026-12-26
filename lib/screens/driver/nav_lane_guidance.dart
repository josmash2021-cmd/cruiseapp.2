import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/directions_service.dart';

/// Lane guidance and the exit sign of the navigation's turn box (owner
/// 2026-12-25, drawing https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT:
/// "que no se equivoquen de línea y salida").
///
/// Owner decisions, one by one:
///  * the lane to take is a GOLD ARROW — no tile behind it, and no dim
///    "straight" arrow under it ("no es mejor que sea la flecha dorada en
///    vez de un cuadro… y quítale esa flecha recta atrás");
///  * the other lanes are a clean solid grey, never see-through ("no me
///    gusta la flecha así desactivada");
///  * the row comes in and goes out animated ("deben aparecer y quitarse de
///    forma animada y fluida");
///  * the exit sign looks like the real road sign.

const Color kNavLaneGold = Color(0xFFE8C55A);
const Color kNavLaneGrey = Color(0xFF596074);
const Color kNavSignGreen = Color(0xFF006B3F);

/// One arrow shape in a 40 x 42 box: its stem, where its head points from
/// and the head's turn in degrees (0 = up).
class _Glyph {
  const _Glyph(this.stem, this.tip, this.deg);
  final Path Function() stem;
  final Offset tip;
  final double deg;
}

Path _stemStraight() => Path()
  ..moveTo(20, 38)
  ..lineTo(20, 14);
Path _stemRight() => Path()
  ..moveTo(20, 38)
  ..lineTo(20, 25)
  ..quadraticBezierTo(20, 17, 27.5, 17);
Path _stemSlightRight() => Path()
  ..moveTo(20, 38)
  ..lineTo(20, 27)
  ..lineTo(26.2, 17.6);
Path _stemSharpRight() => Path()
  ..moveTo(20, 38)
  ..lineTo(20, 19)
  ..lineTo(26.5, 25);
Path _stemUturn() => Path()
  ..moveTo(27, 38)
  ..lineTo(27, 17)
  ..arcToPoint(const Offset(14, 17),
      radius: const Radius.circular(6.5), clockwise: false)
  ..lineTo(14, 22);

// x → 40 − x: the left arrows are the right ones mirrored.
final Float64List _mirrorX = Float64List.fromList(
    const [-1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 40, 0, 0, 1]);

Path _mirror(Path p) => p.transform(_mirrorX);

/// The arrow for a Mapbox lane indication. Unknown words draw straight.
_Glyph _glyphFor(String indication) {
  switch (indication) {
    case 'right':
      return const _Glyph(_stemRight, Offset(36.5, 17), 90);
    case 'left':
      return _Glyph(() => _mirror(_stemRight()), const Offset(3.5, 17), -90);
    case 'slight right':
      return const _Glyph(_stemSlightRight, Offset(31.6, 9.4), 34);
    case 'slight left':
      return _Glyph(
          () => _mirror(_stemSlightRight()), const Offset(8.4, 9.4), -34);
    case 'sharp right':
      return const _Glyph(_stemSharpRight, Offset(33.5, 31.5), 133);
    case 'sharp left':
      return _Glyph(
          () => _mirror(_stemSharpRight()), const Offset(6.5, 31.5), -133);
    case 'uturn':
      return const _Glyph(_stemUturn, Offset(14, 32), 180);
    default:
      return const _Glyph(_stemStraight, Offset(20, 5), 0);
  }
}

/// Paints one lane: its arrows in grey, or the one to follow in gold.
class NavLaneGlyphPainter extends CustomPainter {
  const NavLaneGlyphPainter(this.lane);

  final NavLane lane;

  /// The arrows this lane draws, and their colour — what the tests read.
  List<String> get drawn =>
      lane.valid ? [lane.goldIndication] : lane.indications;
  Color get color => lane.valid ? kNavLaneGold : kNavLaneGrey;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 40, size.height / 42);
    final stroke = lane.valid ? 5.4 : 4.6;
    if (lane.valid) {
      // A soft gold glow under the arrow to follow.
      final glow = Paint()
        ..color = kNavLaneGold.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
      _draw(canvas, glow, glow);
    }
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    _draw(canvas, line, fill);
    canvas.restore();
  }

  void _draw(Canvas canvas, Paint line, Paint fill) {
    for (final ind in drawn) {
      final g = _glyphFor(ind);
      canvas.drawPath(g.stem(), line);
      canvas.save();
      canvas.translate(g.tip.dx, g.tip.dy);
      canvas.rotate(g.deg * math.pi / 180);
      final head = Path()
        ..moveTo(0, 0)
        ..lineTo(-7, 9.6)
        ..quadraticBezierTo(0, 7.2, 7, 9.6)
        ..close();
      canvas.drawPath(head, fill);
      final edge = Paint()
        ..color = fill.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeJoin = StrokeJoin.round
        ..maskFilter = fill.maskFilter;
      canvas.drawPath(head, edge);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(NavLaneGlyphPainter old) => !identical(old.lane, lane);
}

class _LaneDivider extends StatelessWidget {
  const _LaneDivider();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 3),
        child: SizedBox(
          width: 2,
          height: 30,
          child: CustomPaint(painter: _DashPainter()),
        ),
      );
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.2);
    for (double y = 0; y < size.height; y += 8) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 5), p);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => false;
}

/// The lanes of the road before the maneuver, left to right, split like
/// the dashes painted on the street.
class NavLaneRow extends StatelessWidget {
  const NavLaneRow({super.key, required this.lanes});

  final List<NavLane> lanes;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(16),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < lanes.length; i++) ...[
              if (i > 0) const _LaneDivider(),
              SizedBox(
                width: 50,
                height: 48,
                child: Center(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: const Size(40, 42),
                      painter: NavLaneGlyphPainter(lanes[i]),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shows [NavLaneRow] while there are lanes to show, and opens and closes
/// it (height and fade together) instead of popping it in and out.
class NavLaneReveal extends StatelessWidget {
  const NavLaneReveal({super.key, required this.lanes, this.padding});

  final List<NavLane> lanes;
  final EdgeInsetsGeometry? padding;

  static const Duration duration = Duration(milliseconds: 340);

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, if (current != null) current],
      ),
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SizeTransition(
          sizeFactor: anim,
          axisAlignment: -1,
          child: child,
        ),
      ),
      child: lanes.isEmpty
          ? const SizedBox(key: ValueKey('no-lanes'), width: double.infinity)
          : Padding(
              // The same road = the same key: a refresh never restarts it.
              key: ValueKey(_signature(lanes)),
              padding: padding ?? EdgeInsets.zero,
              child: NavLaneRow(lanes: lanes),
            ),
    );
  }

  static String _signature(List<NavLane> lanes) => lanes
      .map((l) =>
          '${l.indications.join('+')}:${l.valid ? l.goldIndication : '-'}')
      .join('|');
}

/// The road's own sign at an exit or a fork: green, white border, the
/// place it names, the airplane for an airport and the arrow of the exit.
class NavExitSign extends StatelessWidget {
  const NavExitSign({super.key, required this.text, required this.modifier});

  final String text;

  /// The maneuver's modifier ("slight right", "left"…): where the arrow
  /// of the sign points.
  final String modifier;

  static bool _isAirport(String t) =>
      RegExp(r'airport|aeropuerto', caseSensitive: false).hasMatch(t);

  static double _arrowTurns(String modifier) {
    switch (modifier) {
      case 'slight right':
        return 0.125;
      case 'right':
      case 'sharp right':
        return 0.25;
      case 'slight left':
        return -0.125;
      case 'left':
      case 'sharp left':
        return -0.25;
      default:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(9, 5, 9, 5),
      decoration: BoxDecoration(
        color: kNavSignGreen,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: const [
          // The green rim outside the white border, like the real plate.
          BoxShadow(color: kNavSignGreen, spreadRadius: 2.5),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_isAirport(text)) ...[
            const Icon(Icons.flight, color: Colors.white, size: 19),
            const SizedBox(width: 7),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(width: 7),
          RotationTransition(
            turns: AlwaysStoppedAnimation(_arrowTurns(modifier)),
            child: const Icon(Icons.north_rounded,
                color: Colors.white, size: 19),
          ),
        ],
      ),
    );
  }
}
