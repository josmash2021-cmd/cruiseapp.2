import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/levels_strings.dart';
import '../../services/api_service.dart';
import '../../services/haptic_service.dart';
import '../../widgets/level_badge.dart';
import '../../widgets/neu_style.dart';

/// The driver's Levels page, monthly points (owner 2026-12-11; drawing and real
/// captures https://claude.ai/artifact/FGATyNVc5wJKP86KVSK9Zy).
///
/// Points of the month decide the level (backend/services/driver_levels.py,
/// read through GET /levels/me); the page only shows what the server says.
/// Perks listed are only the ones the server really applies.
class CruiseLevelScreen extends StatefulWidget {
  const CruiseLevelScreen({super.key, this.loader});

  /// Test seam: where the page reads its data. Defaults to the server.
  final Future<Map<String, dynamic>?> Function()? loader;

  @override
  State<CruiseLevelScreen> createState() => _CruiseLevelScreenState();
}

const _gold = Color(0xFFE8C547);
const _ink = Color(0xFF14141A);
const _ok = Color(0xFF7BE0A6);
const _warn = Color(0xFFFF9A7A);
const _spring = Cubic(.2, .85, .25, 1);
const _fallbackPoints = [0, 600, 1500, 3000];
const _fallbackRatings = <double?>[null, 4.80, 4.85, 4.90];

String _fmt(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

class _Levels {
  _Levels({
    required this.driverId,
    required this.level,
    required this.month,
    required this.daysLeft,
    required this.points,
    required this.nextLevel,
    required this.nextPoints,
    required this.pointsToNext,
    required this.rating,
    required this.nextRating,
    required this.nextRatingOk,
    required this.acceptance,
    required this.nextMonthLevel,
    required this.keptThrough,
    required this.week,
    required this.levelPoints,
    required this.levelRatings,
  });

  final int driverId;
  final int level;
  final int month;
  final int daysLeft;
  final int points;
  final int? nextLevel;
  final int? nextPoints;
  final int pointsToNext;
  final double? rating;
  final double? nextRating;
  final bool nextRatingOk;
  final double? acceptance;
  final int nextMonthLevel;
  final DateTime? keptThrough;
  final List<int> week;
  final List<int> levelPoints;
  final List<double?> levelRatings;

  int get floor => levelPoints[level];

  static int _i(Object? v, [int d = 0]) => v is num ? v.toInt() : d;
  static double? _d(Object? v) => v is num ? v.toDouble() : null;

  static _Levels? fromJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    final level = levelIndexOf(j['level'] as String?);
    if (level < 0) return null;
    final month = int.tryParse('${j['month'] ?? ''}'.split('-').last) ?? DateTime.now().month;
    final next = levelIndexOf(j['next_level'] as String?);
    final levels = (j['levels'] as List?)?.whereType<Map>().toList() ?? const [];
    final pts = <int>[..._fallbackPoints];
    final rts = <double?>[..._fallbackRatings];
    for (final l in levels) {
      final i = levelIndexOf(l['key'] as String?);
      if (i < 0) continue;
      pts[i] = _i(l['points'], pts[i]);
      rts[i] = _d(l['rating']);
    }
    final week = ((j['week'] as List?) ?? const [])
        .whereType<Map>()
        .map((d) => _i(d['points']))
        .take(7)
        .toList();
    while (week.length < 7) {
      week.add(0);
    }
    final nml = levelIndexOf(j['next_month_level'] as String?);
    return _Levels(
      driverId: _i(j['driver_id']),
      level: level,
      month: month.clamp(1, 12).toInt(),
      daysLeft: _i(j['days_left']),
      points: _i(j['points']),
      nextLevel: next < 0 ? null : next,
      nextPoints: next < 0 ? null : _i(j['next_points'], pts[next]),
      pointsToNext: _i(j['points_to_next']),
      rating: _d(j['rating']),
      nextRating: _d(j['next_rating']),
      nextRatingOk: j['next_rating_ok'] != false,
      acceptance: _d(j['acceptance_rate']),
      nextMonthLevel: nml < 0 ? level : nml,
      keptThrough: DateTime.tryParse('${j['kept_through'] ?? ''}'),
      week: week,
      levelPoints: pts,
      levelRatings: rts,
    );
  }
}

class _CruiseLevelScreenState extends State<CruiseLevelScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final _pc = PageController(viewportFraction: .8);
  late final AnimationController _fill =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 950));
  late final AnimationController _up =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  _Levels? _data;
  bool _loading = true;
  bool _failed = false;
  double _page = 0;
  int _upLevel = 2;
  Timer? _fillDelay;

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pc.addListener(() {
      final p = _pc.hasClients ? _pc.page : null;
      if (p != null && p != _page) _setState(() => _page = p);
    });
    _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Points move while the app is away (rule 93: nothing stays stale).
    if (state == AppLifecycleState.resumed) _load(quiet: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _fillDelay?.cancel();
    _fill.dispose();
    _up.dispose();
    _pc.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) _setState(() => _failed = false);
    Map<String, dynamic>? raw;
    try {
      raw = await (widget.loader ?? ApiService.getDriverLevel)();
    } catch (e) {
      debugPrint('[CruiseLevelScreen] load failed: $e');
    }
    if (!mounted) return;
    final data = _Levels.fromJson(raw);
    if (data == null) {
      if (_data == null) {
        _setState(() {
          _loading = false;
          _failed = true;
        });
      }
      return;
    }
    final first = _data == null;
    _setState(() {
      _data = data;
      _loading = false;
      _failed = false;
      if (first) _page = data.level.toDouble();
    });
    if (first) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_pc.hasClients) _pc.jumpToPage(data.level);
      });
      _fillDelay = Timer(const Duration(milliseconds: 380), () {
        if (mounted) _fill.forward(from: 0);
      });
    }
    unawaited(_celebrateIfUp(data.driverId, data.level));
  }

  /// "¡Subiste a …!" once, the first time the page sees a higher level.
  Future<void> _celebrateIfUp(int driverId, int level) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final key = 'levels_seen_${driverId}_v1';
      final seen = prefs.getInt(key);
      await prefs.setInt(key, level);
      if (!mounted) return;
      if (seen != null && level > seen) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (!mounted) return;
        _setState(() => _upLevel = level);
        HapticService.mediumImpact();
        unawaited(_up.forward(from: 0));
      }
    } catch (e) {
      debugPrint('[CruiseLevelScreen] level-up check failed: $e');
    }
  }

  Color get _tint {
    final i = math.min(3, math.max(0, _page.floor()));
    final j = math.min(3, i + 1);
    return Color.lerp(kLevelColors[i], kLevelColors[j], (_page - i).clamp(0.0, 1.0).toDouble())!;
  }

  int get _focus => math.min(3, math.max(0, _page.round()));

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final tint = _data == null ? _gold : _tint;
    return Scaffold(
      backgroundColor: neuBase,
      body: Stack(children: [
        const Positioned.fill(child: NeuDotsBackdrop()),
        Positioned(
          top: 0,
          left: -60,
          right: -60,
          height: 460,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -1.15),
                  radius: .95,
                  colors: [tint.withValues(alpha: .24), tint.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
        RefreshIndicator(
          color: _gold,
          backgroundColor: neuSurface,
          edgeOffset: top,
          onRefresh: () => _load(quiet: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: EdgeInsets.only(top: top, bottom: 34 + MediaQuery.paddingOf(context).bottom),
            children: [
              _header(s),
              if (_data != null) ...[
                _hero(s, _data!),
                _section(s.levelsAllLevels, s.levelsSwipe),
                SizedBox(
                  height: 262,
                  child: PageView.builder(
                    controller: _pc,
                    itemCount: 4,
                    itemBuilder: (_, i) {
                      final d = (_page - i).abs().clamp(0.0, 1.0).toDouble();
                      return Transform.scale(
                        scale: 1 - .07 * d,
                        child: Opacity(opacity: 1 - .4 * d, child: _tierCard(s, _data!, i, d < .5)),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 4),
                _dots(tint),
                _section(s.levelsHowToEarn, s.levelsThisWeek),
                _earn(s, _data!),
              ] else if (_loading)
                ..._skeleton()
              else if (_failed)
                _error(s),
            ],
          ),
        ),
        Positioned.fill(child: _LevelUpOverlay(anim: _up, level: _upLevel)),
      ]),
    );
  }

  Widget _round(IconData icon, String label, VoidCallback onTap) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: neuBox(radius: 20),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      );

  Widget _header(S s) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
        child: Row(children: [
          _round(Icons.chevron_left_rounded, MaterialLocalizations.of(context).backButtonTooltip,
              () => Navigator.maybeOf(context)?.maybePop()),
          Expanded(
            child: Text(s.levelsTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
          ),
          _round(Icons.info_outline_rounded, s.levelsHowItWorks, _openHow),
        ]),
      );

  Widget _hero(S s, _Levels d) {
    final mute = Colors.white.withValues(alpha: .62);
    final dim = Colors.white.withValues(alpha: .40);
    final name = s.levelName(d.level);
    final chips = <Widget>[
      if (d.rating == null)
        _chip(s.levelsNoRating, Colors.white)
      else
        _chip(
          s.levelsRatingChip(d.rating!.toStringAsFixed(2), d.nextRating?.toStringAsFixed(2), d.nextRatingOk),
          d.nextRating == null || d.nextRatingOk ? _ok : _warn,
        ),
      if (d.acceptance != null)
        _chip(s.levelsAcceptChip((d.acceptance! * 100).round()), d.acceptance! >= .85 ? _ok : Colors.white),
      if (d.level > 0)
        d.nextMonthLevel >= d.level && d.keptThrough != null
            ? _chip(s.levelsKeptThrough(name, d.keptThrough!), Colors.white)
            : _chip(s.levelsKeepHint(name, _fmt(d.floor)), _warn),
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.all(18),
      decoration: neuBox(radius: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          LevelBadge(level: d.level, size: 64),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name,
                  style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, height: 1)),
              const SizedBox(height: 6),
              Text.rich(TextSpan(style: TextStyle(color: mute, fontSize: 13), children: [
                TextSpan(text: s.levelsMonth(d.month)),
                TextSpan(
                    text: s.levelsDaysLeft(d.daysLeft),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ])),
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        AnimatedBuilder(
          animation: _fill,
          builder: (context, _) {
            final k = Curves.easeOutCubic.transform(_fill.value);
            final span = (d.nextPoints ?? d.floor) - d.floor;
            final frac = span <= 0 ? 1.0 : ((d.points - d.floor) / span).clamp(0.0, 1.0).toDouble();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(_fmt((d.points * k).round()),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          height: 1,
                          fontFeatures: [FontFeature.tabularFigures()])),
                  const SizedBox(width: 6),
                  Flexible(child: Text(s.levelsPointsThisMonth, style: TextStyle(color: mute, fontSize: 14))),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: SizedBox(
                  height: 10,
                  child: Stack(children: [
                    Positioned.fill(child: ColoredBox(color: Colors.white.withValues(alpha: .08))),
                    FractionallySizedBox(
                      widthFactor: frac * _spring.transform(_fill.value),
                      child: Container(
                          decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(99))),
                    ),
                  ]),
                ),
              ),
            ]);
          },
        ),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('$name ${_fmt(d.floor)}', style: TextStyle(color: dim, fontSize: 11.5)),
          if (d.nextLevel != null)
            Text('${s.levelName(d.nextLevel!)} ${_fmt(d.nextPoints ?? 0)}',
                style: TextStyle(color: dim, fontSize: 11.5)),
        ]),
        const SizedBox(height: 12),
        if (d.nextLevel == null)
          Text(s.levelsAtTop, style: TextStyle(color: mute, fontSize: 13.5))
        else
          Builder(builder: (_) {
            final (a, b, c, lvl, e) = s.levelsToNext(_fmt(d.pointsToNext), s.levelName(d.nextLevel!));
            const bold = TextStyle(color: Colors.white, fontWeight: FontWeight.w700);
            return Text.rich(TextSpan(style: TextStyle(color: mute, fontSize: 13.5), children: [
              TextSpan(text: a),
              TextSpan(text: b, style: bold),
              TextSpan(text: c),
              TextSpan(text: lvl, style: bold),
              TextSpan(text: e),
            ]));
          }),
        const SizedBox(height: 12),
        Wrap(spacing: 6, runSpacing: 6, children: chips),
      ]),
    );
  }

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  Widget _section(String title, String hint) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 24, 18, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(
                child: Text(title,
                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
            Text(hint, style: TextStyle(color: Colors.white.withValues(alpha: .40), fontSize: 12.5)),
          ],
        ),
      );

  Widget _tierCard(S s, _Levels d, int i, bool focused) {
    final mute = Colors.white.withValues(alpha: .62);
    final mine = i == d.level, passed = i < d.level;
    final rating = d.levelRatings[i];
    final pill = mine
        ? Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(99)),
            child: Text(s.levelsYours, style: const TextStyle(color: _ink, fontSize: 11, fontWeight: FontWeight.w700)))
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                border: Border.all(color: Colors.white.withValues(alpha: .15)), borderRadius: BorderRadius.circular(99)),
            child: Text(passed ? s.levelsPassed : s.levelsLocked,
                style: TextStyle(color: mute, fontSize: 11, fontWeight: FontWeight.w600)));
    final perks = s.levelPerks(i);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: neuBox(
        radius: 22,
        borderColor: focused ? kLevelColors[i].withValues(alpha: .55) : null,
        borderWidth: focused ? 1.2 : 1,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          LevelBadge(level: i, size: 42),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(s.levelName(i),
                      style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800, height: 1)),
                ),
                pill,
              ]),
              const SizedBox(height: 5),
              Text(
                  i == 0
                      ? s.levelsTierStart
                      : s.levelsTierPoints(_fmt(d.levelPoints[i]), rating?.toStringAsFixed(2)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: mute, fontSize: 12.5)),
            ]),
          ),
        ]),
        const SizedBox(height: 8),
        for (final (k, (title, body)) in perks.indexed) _perk(s, d, i, title, body, first: k == 0),
      ]),
    );
  }

  Widget _perk(S s, _Levels d, int i, String title, String body, {required bool first}) {
    final got = i <= d.level;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _openPerk(s, d, i, title, body),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
            border: first ? null : Border(top: BorderSide(color: Colors.white.withValues(alpha: .06)))),
        child: Row(children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: got ? _gold.withValues(alpha: .22) : Colors.white.withValues(alpha: .07),
                borderRadius: BorderRadius.circular(7)),
            child: Icon(got ? Icons.check_rounded : Icons.lock_rounded,
                size: 14, color: got ? _gold : Colors.white.withValues(alpha: .55)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13.5)),
          ),
        ]),
      ),
    );
  }

  Widget _dots(Color tint) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < 4; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: _spring,
              margin: const EdgeInsets.symmetric(horizontal: 3.5),
              width: i == _focus ? 20 : 7,
              height: 7,
              decoration: BoxDecoration(
                  color: i == _focus ? tint : Colors.white.withValues(alpha: .22),
                  borderRadius: BorderRadius.circular(99)),
            ),
        ],
      );

  Widget _earn(S s, _Levels d) {
    final dim = Colors.white.withValues(alpha: .40);
    final rows = s.levelsEarnRows;
    final top = math.max(1, d.week.fold<int>(0, math.max));
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
      decoration: neuBox(radius: 22),
      child: Column(children: [
        for (final (k, (x, a, b)) in rows.indexed)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
                border: k == 0 ? null : Border(top: BorderSide(color: Colors.white.withValues(alpha: .06)))),
            child: Row(children: [
              Container(
                constraints: const BoxConstraints(minWidth: 40),
                padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(10)),
                child: Text(x, style: const TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(a, style: const TextStyle(color: Colors.white, fontSize: 13.5)),
                  Text(b, style: TextStyle(color: dim, fontSize: 12)),
                ]),
              ),
            ]),
          ),
        const SizedBox(height: 8),
        AnimatedBuilder(
          animation: _fill,
          builder: (context, _) => SizedBox(
            height: 84,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Container(
                        height: math.max(d.week[i] > 0 ? 3.0 : 0.0,
                            d.week[i] / top * 60 * _spring.transform(_fill.value)),
                        decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(6)),
                      ),
                      const SizedBox(height: 4),
                      Text(s.levelsWeekDays[i], style: TextStyle(color: dim, fontSize: 10.5)),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      ]),
    );
  }

  List<Widget> _skeleton() => [
        Container(margin: const EdgeInsets.fromLTRB(16, 10, 16, 0), height: 236, decoration: neuBox(radius: 24)),
        const SizedBox(height: 58),
        Container(margin: const EdgeInsets.symmetric(horizontal: 40), height: 200, decoration: neuBox(radius: 22)),
      ];

  Widget _error(S s) => Padding(
        padding: const EdgeInsets.fromLTRB(32, 80, 32, 0),
        child: Column(children: [
          Icon(Icons.cloud_off_rounded, color: Colors.white.withValues(alpha: .5), size: 40),
          const SizedBox(height: 12),
          Text(s.levelsLoadError,
              textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              _setState(() => _loading = true);
              _load();
            },
            style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _ink),
            child: Text(s.retry),
          ),
        ]),
      );

  Future<void> _sheet(Widget child) => showModalBottomSheet<void>(
        context: context,
        backgroundColor: neuBase,
        barrierColor: Colors.black.withValues(alpha: .55),
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        sheetAnimationStyle: const AnimationStyle(
            duration: Duration(milliseconds: 420), reverseDuration: Duration(milliseconds: 300)),
        builder: (ctx) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(
                child: Container(
                    width: 40,
                    height: 5,
                    decoration:
                        BoxDecoration(color: Colors.white.withValues(alpha: .25), borderRadius: BorderRadius.circular(99))),
              ),
              const SizedBox(height: 14),
              child,
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.maybeOf(ctx)?.pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: _gold,
                    foregroundColor: _ink,
                    padding: const EdgeInsets.symmetric(vertical: 15),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  child: Text(S.of(ctx).gotIt, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ),
        ),
      );

  void _openPerk(S s, _Levels d, int i, String title, String body) {
    final mute = Colors.white.withValues(alpha: .62);
    final rating = d.levelRatings[i];
    _sheet(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      LevelBadge(level: i, size: 48),
      const SizedBox(height: 12),
      Text(title, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text(body, style: TextStyle(color: mute, fontSize: 14)),
      const SizedBox(height: 10),
      Text(
          i <= d.level
              ? s.levelsPerkYours(s.levelName(d.level))
              : s.levelsPerkUnlock(s.levelName(i), _fmt(d.levelPoints[i]), rating?.toStringAsFixed(2)),
          style: TextStyle(color: mute, fontSize: 14)),
    ]));
  }

  void _openHow() {
    final s = S.of(context);
    final mute = Colors.white.withValues(alpha: .62);
    _sheet(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(s.levelsHowItWorks, style: const TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text(s.levelsHowBody, style: TextStyle(color: mute, fontSize: 14)),
      const SizedBox(height: 8),
      for (final (a, b) in s.levelsHowRows)
        Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration:
              BoxDecoration(border: Border(top: BorderSide(color: Colors.white.withValues(alpha: .07)))),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: mute, fontSize: 13.5))),
            Text(b, style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      const SizedBox(height: 10),
      Text(s.levelsHowFooter, style: TextStyle(color: mute, fontSize: 14)),
    ]));
  }
}

/// "¡Subiste a …!": the new badge lands flat, two thin rings open, flat
/// confetti bursts out. Draws nothing when idle.
class _LevelUpOverlay extends StatelessWidget {
  const _LevelUpOverlay({required this.anim, required this.level});
  final AnimationController anim;
  final int level;

  static final _bits = () {
    final rng = math.Random(7);
    return List.generate(26, (i) {
      final a = rng.nextDouble() * 2 * math.pi, r = 120 + rng.nextDouble() * 120;
      return (Offset(math.cos(a) * r, math.sin(a) * r), rng.nextDouble() * 9.4, i % 4, rng.nextDouble() * .15);
    });
  }();

  static double _c01(num x) => x < 0 ? 0.0 : (x > 1 ? 1.0 : x.toDouble());

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: anim,
        builder: (context, _) {
          if (anim.value == 0 || anim.value == 1) return const SizedBox.shrink();
          final s = S.of(context);
          final color = kLevelColors[level];
          final ms = anim.value * 2600;
          final fade = ms < 300 ? ms / 300 : (ms > 2300 ? (2600 - ms) / 300 : 1.0);
          final land = _c01(ms / 700);
          final ls = land < .6
              ? .35 + (1.07 - .35) * _spring.transform(land / .6)
              : 1.07 - .07 * Curves.easeOut.transform((land - .6) / .4);
          final lo = _c01(land / .6);
          Widget ring(double delayMs) {
            final u = _c01((ms - 250 - delayMs) / 1000);
            final e = Curves.easeOut.transform(u);
            return Opacity(
              opacity: u <= 0 ? 0 : .8 * (1 - e),
              child: Transform.scale(
                scale: 1 + .9 * e,
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color, width: 2)),
                ),
              ),
            );
          }

          final confetti = [_gold, kLevelColors[2], Colors.white, kLevelColors[3]];
          return GestureDetector(
            onTap: () => anim.value = 1,
            child: Opacity(
              opacity: _c01(fade),
              child: Container(
                color: const Color(0xF20B0B0F),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(0, -.16),
                      radius: .7,
                      colors: [color.withValues(alpha: .30), color.withValues(alpha: 0)],
                    ),
                  ),
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                          for (final b in _bits)
                            Builder(builder: (_) {
                              final u = _c01((ms / 1000 - b.$4) / 1.3);
                              final e = const Cubic(.15, .7, .3, 1).transform(u);
                              return Transform.translate(
                                offset: b.$1 * e,
                                child: Transform.rotate(
                                  angle: b.$2 * e,
                                  child: Opacity(
                                    opacity: u <= 0 ? 0 : 1 - u,
                                    child: Container(
                                        width: 8,
                                        height: 12,
                                        decoration: BoxDecoration(
                                            color: confetti[b.$3], borderRadius: BorderRadius.circular(2))),
                                  ),
                                ),
                              );
                            }),
                          ring(0),
                          ring(200),
                          Opacity(
                              opacity: lo,
                              child: Transform.scale(scale: ls, child: LevelBadge(level: level, size: 120))),
                        ]),
                      ),
                      const SizedBox(height: 18),
                      Text(s.levelsLevelUp(s.levelName(level)),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(s.levelsLevelUpPerk(s.levelPerks(level).first.$1),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 15)),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
