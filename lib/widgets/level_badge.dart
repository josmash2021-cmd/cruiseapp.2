import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Driver level badges (owner 2026-12-11, drawing
/// https://claude.ai/artifact/FGATyNVc5wJKP86KVSK9Zy): a SOLID disc in the
/// level's colour with a flat award — rosette (Plata), medal (Oro), trophy
/// (Platino), crown (Élite) — and its own looping motion, each on its own
/// rhythm so they never move together. Flat on purpose: no gradient, no
/// shadow, no 3D turn (the owner turned down the 3D ones).
///
/// Index order matches backend/services/driver_levels.py LEVELS.
const kLevelKeys = ['plata', 'oro', 'platino', 'elite'];
const kLevelColors = [
  Color(0xFFC9D1DA),
  Color(0xFFE8C547),
  Color(0xFF9FC6F2),
  Color(0xFFF5D990),
];
const kLevelLoops = [
  Duration(milliseconds: 3000),
  Duration(milliseconds: 3400),
  Duration(milliseconds: 4200),
  Duration(milliseconds: 2800),
];
const _kEliteDisc = Color(0xFF0E0E13);
const _kGlyphDark = Color(0xFF121218);

/// 0..3 for a level key ('plata'…'elite'); -1 when unknown.
int levelIndexOf(String? key) => kLevelKeys.indexOf((key ?? '').toLowerCase());

class LevelBadge extends StatefulWidget {
  const LevelBadge({super.key, required this.level, this.size = 64, this.animate = true});

  /// 0 Plata · 1 Oro · 2 Platino · 3 Élite.
  final int level;
  final double size;
  final bool animate;

  @override
  State<LevelBadge> createState() => _LevelBadgeState();
}

class _LevelBadgeState extends State<LevelBadge> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: kLevelLoops[_lvl]);

  int get _lvl => widget.level.clamp(0, 3).toInt();

  void _sync() {
    final still = !widget.animate || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (still) {
      _c.stop();
      _c.value = 0;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LevelBadge old) {
    super.didUpdateWidget(old);
    if (old.level != widget.level) {
      _c.duration = kLevelLoops[_lvl];
      if (_c.isAnimating) _c.repeat();
    }
    if (old.animate != widget.animate) _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(painter: LevelBadgePainter(_lvl, _c)),
      );
}

// ── geometry: a 24-unit glyph box drawn at 62 % of the disc ──

double _c01(num x) => x < 0 ? 0.0 : (x > 1 ? 1.0 : x.toDouble());
double _wrap(double x) => x - x.floorToDouble();

/// Piecewise keyframes, eased per segment (like CSS keyframes).
double _kf(double t, List<(double, double)> k, [Curve c = Curves.linear]) {
  if (t <= k.first.$1) return k.first.$2;
  for (var i = 1; i < k.length; i++) {
    final (p1, v1) = k[i];
    if (t <= p1) {
      final (p0, v0) = k[i - 1];
      final u = p1 == p0 ? 1.0 : (t - p0) / (p1 - p0);
      return v0 + (v1 - v0) * c.transform(_c01(u));
    }
  }
  return k.last.$2;
}

const _inOut = Cubic(.42, 0, .58, 1);
const _easeOut = Cubic(0, 0, .58, 1);
const _turnCurve = Cubic(.65, 0, .35, 1);
const _hopCurve = Cubic(.3, 0, .2, 1);

Path _poly(List<double> xy) {
  final p = Path()..moveTo(xy[0], xy[1]);
  for (var i = 2; i < xy.length; i += 2) {
    p.lineTo(xy[i], xy[i + 1]);
  }
  return p..close();
}

Path _star(double cx, double cy, double ro, double ri) {
  final p = Path();
  for (var k = 0; k < 10; k++) {
    final a = -math.pi / 2 + k * math.pi / 5;
    final r = k.isEven ? ro : ri;
    final x = cx + r * math.cos(a), y = cy + r * math.sin(a);
    k == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
  }
  return p..close();
}

Path _circle(double cx, double cy, double r) =>
    Path()..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));

Path _evenOdd(List<Path> parts) {
  final p = Path()..fillType = PathFillType.evenOdd;
  for (final x in parts) {
    p.addPath(x, Offset.zero);
  }
  return p;
}

final Path _rosette = () {
  final xy = <double>[];
  for (var k = 0; k < 24; k++) {
    final a = (-90 + 15 * k) * math.pi / 180;
    final r = k.isEven ? 6.4 : 5.5;
    xy
      ..add(12 + r * math.cos(a))
      ..add(9.6 + r * math.sin(a));
  }
  return _evenOdd([_poly(xy), _circle(12, 9.6, 3.4), _circle(12, 9.6, 1.6)]);
}();
final Path _tails = Path()
  ..addPath(_poly([10.3, 14.6, 8.2, 21.2, 10.2, 20.1, 11.8, 21.5, 13.1, 15.3]), Offset.zero)
  ..addPath(_poly([13.7, 14.6, 15.8, 21.2, 13.8, 20.1, 12.2, 21.5, 10.9, 15.3]), Offset.zero);
final Path _straps = Path()
  ..addPath(_poly([6.5, 3, 10, 3, 13.2, 9, 9.7, 9]), Offset.zero)
  ..addPath(_poly([17.5, 3, 14, 3, 10.8, 9, 14.3, 9]), Offset.zero);
final Path _medal = _evenOdd([_circle(12, 15, 5.4), _circle(12, 15, 3.5), _star(12, 15, 2.1, .9)]);
final Path _cup = _evenOdd([
  Path()
    ..moveTo(7, 4)
    ..lineTo(17, 4)
    ..lineTo(17, 8.6)
    ..arcToPoint(const Offset(7, 8.6), radius: const Radius.circular(5))
    ..close(),
  _star(12, 8.3, 1.9, .8),
]);
final Path _handles = Path()
  ..moveTo(7, 5.6)
  ..lineTo(5.3, 5.6)
  ..cubicTo(4.4, 5.6, 3.7, 6.3, 3.7, 7.2)
  ..cubicTo(3.7, 9.2, 5.3, 10.8, 7.4, 10.9)
  ..moveTo(17, 5.6)
  ..lineTo(18.7, 5.6)
  ..cubicTo(19.6, 5.6, 20.3, 6.3, 20.3, 7.2)
  ..cubicTo(20.3, 9.2, 18.7, 10.8, 16.6, 10.9);
final Path _stand = Path()
  ..addRect(const Rect.fromLTWH(10.9, 13.3, 2.2, 3.1))
  ..addRRect(RRect.fromLTRBAndCorners(8, 16.4, 16, 20,
      topLeft: const Radius.circular(1.6), topRight: const Radius.circular(1.6)));
final Path _crown = _evenOdd([
  _poly([3.8, 8.4, 8.2, 12, 12, 5.8, 15.8, 12, 20.2, 8.4, 18.8, 17.4, 5.2, 17.4]),
  _circle(8.6, 15.65, .95),
  _circle(12, 15.65, .95),
  _circle(15.4, 15.65, .95),
]);
final Path _band = Path()..addRRect(RRect.fromLTRBR(5.3, 18.6, 18.7, 20.5, const Radius.circular(.6)));
const _jewels = [Offset(3.8, 7.3), Offset(12, 4.5), Offset(20.2, 7.3)];

/// Paints one badge at loop position [anim] (0..1).
class LevelBadgePainter extends CustomPainter {
  LevelBadgePainter(this.level, this.anim) : super(repaint: anim);
  final int level;
  final Animation<double> anim;

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.value;
    final color = kLevelColors[level];
    final s = size.shortestSide, r = s / 2;
    final c = Offset(r, r);
    final elite = level == 3;
    final fg = elite ? color : _kGlyphDark;
    final periodS = kLevelLoops[level].inMilliseconds / 1000;

    // Élite: two thin rings ripple out, one after the other.
    if (elite) {
      for (final delay in const [0.0, .3]) {
        final u = _wrap(t - delay);
        final sc = _kf(u, const [(0, 1), (.7, 1.45), (1, 1.45)], _easeOut);
        final op = _kf(u, const [(0, .7), (.7, 0), (1, 0)], _easeOut);
        if (op <= 0) continue;
        canvas.drawCircle(
            c,
            (r - .75) * sc,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..color = color.withValues(alpha: op));
      }
    }

    // The solid disc.
    canvas.drawCircle(c, r, Paint()..color = elite ? _kEliteDisc : color);
    if (elite) {
      canvas.drawCircle(
          c,
          r - .75,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = color);
    }

    // Oro: a flat reflection sweeps across.
    if (level == 1) {
      final p = _kf(t, const [(0, 0), (.45, 0), (.75, 1), (1, 1)], _inOut);
      final w = s * .34;
      final x = w * (-1.4 + 4.6 * p);
      final k = math.tan(22 * math.pi / 180);
      double sk(double y) => -k * (y - r);
      final top = -.25 * s, bot = 1.25 * s;
      canvas.save();
      canvas.clipPath(_circle(r, r, r));
      canvas.drawPath(
          _poly([x + sk(top), top, x + w + sk(top), top, x + w + sk(bot), bot, x + sk(bot), bot]),
          Paint()..color = Colors.white.withValues(alpha: .38));
      canvas.restore();
    }

    // Platino: a light runs around the edge.
    if (level == 2) {
      canvas.drawCircle(
          c,
          r - 1,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..shader = SweepGradient(
              colors: const [Color(0x00FFFFFF), Color(0x00FFFFFF), Colors.white],
              stops: const [0, .6, 1],
              transform: GradientRotation(t * 2 * math.pi - math.pi / 2),
            ).createShader(Rect.fromCircle(center: c, radius: r)));
    }

    final gs = s * .62;
    canvas.save();
    canvas.translate((s - gs) / 2, (s - gs) / 2);
    canvas.scale(gs / 20);
    canvas.translate(-2, -2);
    final fill = Paint()..color = fg;
    Paint edge(double w) => Paint()
      ..color = fg
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void rotateAbout(double x, double y, double deg) {
      canvas.translate(x, y);
      canvas.rotate(deg * math.pi / 180);
      canvas.translate(-x, -y);
    }

    switch (level) {
      case 0: // rosette: turns to its own shape, ribbons sway
        canvas.save();
        rotateAbout(12, 14.6,
            _kf(t, const [(0, 0), (.12, 6), (.26, -4), (.40, 2), (.52, 0), (1, 0)], _inOut));
        canvas.drawPath(_tails, fill);
        canvas.restore();
        canvas.save();
        rotateAbout(12, 9.6, _kf(t, const [(0, 0), (.25, 30), (1, 30)], _turnCurve));
        canvas.drawPath(_rosette, fill);
        canvas.drawPath(_rosette, edge(.9));
        canvas.restore();
      case 1: // medal: swings on its ribbon
        rotateAbout(12, 2.8,
            _kf(t, const [(0, 0), (.10, 10), (.24, -7), (.38, 4), (.50, -1.5), (.60, 0), (1, 0)], _inOut));
        canvas.drawPath(_straps, fill);
        canvas.drawPath(_straps, edge(.6));
        canvas.drawPath(_medal, fill);
      case 2: // trophy: a little hop, squash on take-off and landing
        final seg = _kf(t, const [(0, 0), (.07, 1), (.20, 2), (.31, 3), (.40, 4), (1, 4)], _hopCurve);
        const sx = [1.0, 1.05, 1.0, 1.04, 1.0];
        const sy = [1.0, .90, 1.0, .93, 1.0];
        const ty = [0.0, 0.0, -2.0, 0.0, 0.0];
        final i0 = math.min(4, math.max(0, seg.floor()));
        final i1 = math.min(4, i0 + 1);
        final f = seg - i0;
        double lerp(List<double> v) => v[i0] + (v[i1] - v[i0]) * f;
        canvas.translate(12, 21);
        canvas.translate(0, lerp(ty));
        canvas.scale(lerp(sx), lerp(sy));
        canvas.translate(-12, -21);
        canvas.drawPath(_cup, fill);
        canvas.drawPath(_handles, edge(1.7)..strokeJoin = StrokeJoin.miter);
        canvas.drawPath(_stand, fill);
      default: // crown: the jewels light up one after another
        canvas.drawPath(_crown, fill);
        canvas.drawPath(_crown, edge(.7));
        canvas.drawPath(_band, fill);
        for (var j = 0; j < 3; j++) {
          final u = _wrap(t - (.18 * j) / periodS);
          final sc = _kf(u, const [(0, 1), (.10, 1.7), (.22, 1), (1, 1)], _inOut);
          canvas.drawCircle(_jewels[j], 1.3 * sc, fill);
        }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LevelBadgePainter old) => old.level != level;
}
