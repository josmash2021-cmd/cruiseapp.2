import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/profile_strings.dart';
import '../../services/api_service.dart';
import '../../services/haptic_service.dart';
import '../../widgets/driver_public_card.dart';
import '../../widgets/neu_style.dart';

/// The driver profile's own pages (owner 2026-12-11: "cada cosa debe tener
/// página"): Performance, Ratings, Compliments, Achievements, About you and
/// What riders see. Data comes from the profile screen (GET /driver-profile/me
/// and /drivers/{id}/stats); About you saves with PUT.

const kProfileGold = Color(0xFFE8C547);
const kProfileInk = Color(0xFF14141A);
const kProfileOk = Color(0xFF7BE0A6);
const kProfileSpring = Cubic(.2, .85, .25, 1);

Color get _mute => Colors.white.withValues(alpha: .62);
Color get _dim => Colors.white.withValues(alpha: .42);

/// 0 → 1 once when a page opens: the counts, bars and rings fill, and each
/// block rises in 60 ms after the one before.
mixin ProfileIntro<T extends StatefulWidget> on State<T>, TickerProvider {
  late final AnimationController intro =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  Timer? _introDelay;

  double get k => Curves.easeOutCubic.transform(((intro.value - .12) / .7).clamp(0.0, 1.0).toDouble());

  void startIntro() {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (still) {
      intro.value = 1;
      return;
    }
    _introDelay = Timer(const Duration(milliseconds: 140), () {
      if (mounted) intro.forward();
    });
  }

  Widget rise(int i, Widget child) => AnimatedBuilder(
        animation: intro,
        child: child,
        builder: (_, c) {
          final start = i * 60 / 1400, end = math.min(1.0, start + 520 / 1400);
          final e = kProfileSpring.transform(((intro.value - start) / (end - start)).clamp(0.0, 1.0).toDouble());
          return Opacity(opacity: e, child: Transform.translate(offset: Offset(0, 14 * (1 - e)), child: c));
        },
      );

  void disposeIntro() {
    _introDelay?.cancel();
    intro.dispose();
  }
}

/// A round neu button (back, edit).
class ProfileRoundButton extends StatelessWidget {
  const ProfileRoundButton({super.key, required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 40,
            height: 40,
            decoration: neuBox(radius: 20),
            child: Icon(icon, color: Colors.white, size: icon == Icons.edit_outlined ? 19 : 22),
          ),
        ),
      );
}

/// A page of its own: back, title, and a top bar whose solid background
/// fades in once the content scrolls under it.
class ProfilePageScaffold extends StatefulWidget {
  const ProfilePageScaffold({super.key, required this.title, required this.children, this.onRefresh});
  final String title;
  final List<Widget> children;
  final Future<void> Function()? onRefresh;

  @override
  State<ProfilePageScaffold> createState() => _ProfilePageScaffoldState();
}

class _ProfilePageScaffoldState extends State<ProfilePageScaffold> {
  final _scroll = ScrollController();
  double _bar = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final v = (_scroll.offset / 36).clamp(0.0, 1.0).toDouble();
      if (v != _bar && mounted) setState(() => _bar = v);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    Widget list = ListView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: EdgeInsets.fromLTRB(0, top + 60, 0, 40 + MediaQuery.paddingOf(context).bottom),
      children: widget.children,
    );
    if (widget.onRefresh != null) {
      list = RefreshIndicator(
        color: kProfileGold,
        backgroundColor: neuSurface,
        edgeOffset: top + 56,
        onRefresh: widget.onRefresh!,
        child: list,
      );
    }
    return Scaffold(
      backgroundColor: neuBase,
      body: Stack(children: [
        const Positioned.fill(child: NeuDotsBackdrop()),
        const Positioned(
          top: 0,
          left: -80,
          right: -80,
          height: 380,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                    center: Alignment(0, -1.1), radius: .9, colors: [Color(0x30E8C547), Color(0x00E8C547)]),
              ),
            ),
          ),
        ),
        list,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(18, top + 6, 18, 8),
            decoration: BoxDecoration(
              color: neuBase.withValues(alpha: .96 * _bar),
              border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: .06 * _bar))),
            ),
            child: Row(children: [
              ProfileRoundButton(
                icon: Icons.chevron_left_rounded,
                label: MaterialLocalizations.of(context).backButtonTooltip,
                onTap: () => Navigator.maybeOf(context)?.maybePop(),
              ),
              Expanded(
                child: Text(widget.title,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 40),
            ]),
          ),
        ),
      ]),
    );
  }
}

class ProfileRing extends CustomPainter {
  ProfileRing(this.frac, this.color, {this.stroke = 5});
  final double frac;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke);
    canvas.drawArc(r, 0, 2 * math.pi, false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..color = Colors.white.withValues(alpha: .08));
    if (frac <= 0) return;
    canvas.drawArc(r, -math.pi / 2, 2 * math.pi * frac.clamp(0.0, 1.0), false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.round
          ..color = color);
  }

  @override
  bool shouldRepaint(ProfileRing old) => old.frac != frac || old.color != color;
}

Widget _pageHead(String title, String sub) => Padding(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -.3)),
        const SizedBox(height: 4),
        Text(sub, style: TextStyle(color: _mute, fontSize: 14)),
      ]),
    );

double? _num(Object? v) => v is num ? v.toDouble() : null;

// ───────────────────────── Performance ─────────────────────────

class ProfilePerformancePage extends StatefulWidget {
  const ProfilePerformancePage({super.key, required this.stats});
  final Map<String, dynamic> stats;
  @override
  State<ProfilePerformancePage> createState() => _ProfilePerformancePageState();
}

class _ProfilePerformancePageState extends State<ProfilePerformancePage> with TickerProviderStateMixin, ProfileIntro {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (intro.status == AnimationStatus.dismissed && _introDelay == null) startIntro();
  }

  @override
  void dispose() {
    disposeIntro();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final rating = _num(widget.stats['avg_rating']);
    final acc = _num(widget.stats['acceptance_rate']) ?? 100;
    final cancel = _num(widget.stats['cancellation_rate']) ?? 0;
    final onTime = _num(widget.stats['on_time_rate']) ?? 100;
    final great = acc >= 85 && (rating == null || rating >= 4.8);
    final goals = <(IconData, String, String, double, String, bool)>[
      (Icons.star_rounded, s.perfRating, rating?.toStringAsFixed(2) ?? '—', (rating ?? 0) / 5, s.perfRatingNote,
          rating != null && rating >= 4.8),
      (Icons.check_circle_outline_rounded, s.perfAcceptance, '${acc.round()} %', acc / 100, s.perfAcceptanceNote, acc >= 85),
      (Icons.cancel_outlined, s.perfCancellation, '${cancel.round()} %', 1 - cancel / 100, s.perfCancelNote, false),
      (Icons.schedule_rounded, s.perfOnTime, '${onTime.round()} %', onTime / 100, s.perfOnTimeNote, false),
    ];
    return ProfilePageScaffold(title: s.perfTitle, children: [
      rise(0, _pageHead(great ? s.perfGreat : s.perfImprove, s.perfSub)),
      for (final (i, g) in goals.indexed)
        rise(
            i + 1,
            AnimatedBuilder(
              animation: intro,
              builder: (_, __) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: ProfileGoalCard(
                    icon: g.$1, name: g.$2, value: g.$3, frac: g.$4 * k, note: g.$5, good: g.$6, goodLabel: s.perfGood),
              ),
            )),
    ]);
  }
}

class ProfileGoalCard extends StatelessWidget {
  const ProfileGoalCard({
    super.key,
    required this.icon,
    required this.name,
    required this.value,
    required this.frac,
    required this.note,
    required this.good,
    required this.goodLabel,
  });
  final IconData icon;
  final String name;
  final String value;
  final double frac;
  final String note;
  final bool good;
  final String goodLabel;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: neuBox(radius: 20),
        child: Row(children: [
          SizedBox.square(
            dimension: 54,
            child: Stack(alignment: Alignment.center, children: [
              CustomPaint(size: const Size.square(54), painter: ProfileRing(frac, good ? kProfileOk : kProfileGold)),
              Icon(icon, color: Colors.white.withValues(alpha: .8), size: 20),
            ]),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(name, style: TextStyle(color: _mute, fontSize: 13))),
                if (good)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: kProfileOk.withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
                    child: Text(goodLabel, style: const TextStyle(color: kProfileOk, fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
              ]),
              Text(value, style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              Text(note, style: TextStyle(color: _dim, fontSize: 12)),
            ]),
          ),
        ]),
      );
}

// ───────────────────────── Ratings ─────────────────────────

class ProfileCommentCard extends StatelessWidget {
  const ProfileCommentCard({super.key, required this.comment, this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 10)});
  final Map<String, dynamic> comment;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final stars = (_num(comment['stars']) ?? 5).round();
    final date = DateTime.tryParse('${comment['date'] ?? ''}');
    return Container(
      margin: margin,
      padding: const EdgeInsets.all(16),
      decoration: neuBox(radius: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          for (var i = 0; i < 5; i++)
            Icon(Icons.star_rounded, size: 16, color: i < stars ? kProfileGold : Colors.white.withValues(alpha: .15)),
          const Spacer(),
          if (date != null) Text(s.dayMonth(date), style: TextStyle(color: _dim, fontSize: 12)),
        ]),
        const SizedBox(height: 8),
        Text('“${comment['text'] ?? ''}”',
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.4)),
      ]),
    );
  }
}

class ProfileRatingsPage extends StatefulWidget {
  const ProfileRatingsPage({super.key, required this.ratings, required this.average});
  final Map<String, dynamic> ratings;
  final double? average;
  @override
  State<ProfileRatingsPage> createState() => _ProfileRatingsPageState();
}

class _ProfileRatingsPageState extends State<ProfileRatingsPage> with TickerProviderStateMixin, ProfileIntro {
  int _filter = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (intro.status == AnimationStatus.dismissed && _introDelay == null) startIntro();
  }

  @override
  void dispose() {
    disposeIntro();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final count = (_num(widget.ratings['count']) ?? 0).round();
    final dist = widget.ratings['distribution'] is Map ? widget.ratings['distribution'] as Map : const {};
    final comments = (widget.ratings['comments'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .where((c) => _filter == 0 || (_num(c['stars']) ?? 0) >= 5)
        .toList();
    return ProfilePageScaffold(title: s.ratingsTitle, children: [
      rise(
          0,
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            padding: const EdgeInsets.all(18),
            decoration: neuBox(radius: 22),
            child: AnimatedBuilder(
              animation: intro,
              builder: (_, __) => Row(children: [
                Column(children: [
                  Text(widget.average == null ? '—' : (widget.average! * k).toStringAsFixed(2),
                      style: const TextStyle(color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800, height: 1)),
                  const SizedBox(height: 6),
                  Row(children: [for (var i = 0; i < 5; i++) const Icon(Icons.star_rounded, color: kProfileGold, size: 15)]),
                  const SizedBox(height: 4),
                  Text(s.ratingsCount(count), style: TextStyle(color: _dim, fontSize: 11.5)),
                ]),
                const SizedBox(width: 18),
                Expanded(
                  child: Column(children: [
                    for (final star in const [5, 4, 3, 2, 1])
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(children: [
                          SizedBox(width: 12, child: Text('$star', style: TextStyle(color: _mute, fontSize: 12))),
                          const SizedBox(width: 6),
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: SizedBox(
                                height: 7,
                                child: Stack(children: [
                                  Positioned.fill(child: ColoredBox(color: Colors.white.withValues(alpha: .08))),
                                  FractionallySizedBox(
                                    widthFactor: count == 0 ? 0 : ((_num(dist['$star']) ?? 0) / count) * k,
                                    child: Container(
                                        decoration: BoxDecoration(color: kProfileGold, borderRadius: BorderRadius.circular(99))),
                                  ),
                                ]),
                              ),
                            ),
                          ),
                        ]),
                      ),
                  ]),
                ),
              ]),
            ),
          )),
      rise(
          1,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
            child: Row(children: [
              for (final (i, label) in [s.ratingsAll, '5 ★'].indexed) ...[
                GestureDetector(
                  onTap: () => setState(() => _filter = i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: _filter == i ? kProfileGold : Colors.white.withValues(alpha: .06),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(label,
                        style: TextStyle(
                            color: _filter == i ? kProfileInk : Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                  ),
                ),
                const SizedBox(width: 8),
              ],
            ]),
          )),
      if (comments.isEmpty)
        rise(2, Padding(padding: const EdgeInsets.fromLTRB(18, 8, 18, 0), child: Text(s.profileNoComments, style: TextStyle(color: _mute))))
      else
        for (final (i, c) in comments.indexed) rise(math.min(i + 2, 8), ProfileCommentCard(comment: c)),
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
        child: Text(s.ratingsAnon, style: TextStyle(color: _dim, fontSize: 12.5)),
      ),
    ]);
  }
}

// ───────────────────────── Compliments ─────────────────────────

class ProfileComplimentsPage extends StatelessWidget {
  const ProfileComplimentsPage({super.key, required this.compliments});
  final Map<String, dynamic> compliments;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final counts = compliments['counts'] is Map ? compliments['counts'] as Map : const {};
    final total = (_num(compliments['total']) ?? 0).round();
    return ProfilePageScaffold(title: s.profileCompliments, children: [
      _pageHead(s.complimentsTotal(total), s.profileNoCompliments),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: ProfileComplimentGrid(counts: counts, columns: 2),
      ),
    ]);
  }
}

class ProfileComplimentGrid extends StatelessWidget {
  const ProfileComplimentGrid({super.key, required this.counts, this.columns = 3});
  final Map counts;
  final int columns;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final keys = [...kComplimentKeys]..sort((a, b) => ((_num(counts[b]) ?? 0)).compareTo(_num(counts[a]) ?? 0));
    return GridView.count(
      crossAxisCount: columns,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      childAspectRatio: columns == 2 ? 1.35 : 1.0,
      padding: EdgeInsets.zero,
      children: [
        for (final key in keys)
          Opacity(
            opacity: (_num(counts[key]) ?? 0) > 0 ? 1 : .45,
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: neuBox(radius: columns == 2 ? 20 : 18),
              child: Column(
                crossAxisAlignment: columns == 2 ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                mainAxisAlignment: columns == 2 ? MainAxisAlignment.start : MainAxisAlignment.center,
                children: [
                  Icon(kComplimentIcons[key], color: kProfileGold, size: columns == 2 ? 30 : 26),
                  if (columns == 2) const Spacer() else const SizedBox(height: 8),
                  Text('${(_num(counts[key]) ?? 0).round()}',
                      style: TextStyle(color: Colors.white, fontSize: columns == 2 ? 22 : 18, fontWeight: FontWeight.w800)),
                  Text(s.complimentLabel(key),
                      textAlign: columns == 2 ? TextAlign.start : TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _mute, fontSize: columns == 2 ? 13 : 12)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ───────────────────────── Achievements ─────────────────────────

const _famIcon = <String, IconData>{
  'trips': Icons.directions_car_rounded,
  'five_star': Icons.star_rounded,
  'airports': Icons.flight_rounded,
  'years': Icons.cake_rounded,
};
const _famColor = <String, Color>{
  'trips': Color(0xFFE8C547),
  'five_star': Color(0xFFF5D990),
  'airports': Color(0xFF9FC6F2),
  'years': Color(0xFFC9D1DA),
};

/// One achievement: a solid disc in its family's colour when earned; a grey
/// disc with a progress ring when it is the next goal.
class AchievementBadge extends StatelessWidget {
  const AchievementBadge({super.key, required this.family, this.progress = 1, this.size = 64});
  final String family;
  final double progress;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = _famColor[family] ?? kProfileGold;
    final earned = progress >= 1;
    return SizedBox.square(
      dimension: size,
      child: Stack(alignment: Alignment.center, children: [
        if (!earned) CustomPaint(size: Size.square(size), painter: ProfileRing(progress, color, stroke: 3)),
        Container(
          width: earned ? size * .94 : size * .78,
          height: earned ? size * .94 : size * .78,
          decoration: BoxDecoration(shape: BoxShape.circle, color: earned ? color : const Color(0xFF26262E)),
          child: Icon(_famIcon[family] ?? Icons.emoji_events_rounded,
              color: earned ? kProfileInk : Colors.white.withValues(alpha: .35), size: size * .42),
        ),
      ]),
    );
  }
}

/// (family, n, earned date or null, progress, goal) items: the earned ones
/// newest first, then the next goal of every family.
List<({String family, int n, DateTime? at, int progress, int goal})> achievementItems(Map<String, dynamic> a,
    {bool nextFirst = false}) {
  final earned = <({String family, int n, DateTime? at, int progress, int goal})>[];
  for (final e in (a['earned'] as List? ?? const []).whereType<Map>()) {
    earned.add((family: '${e['family']}', n: (_num(e['n']) ?? 0).round(), at: DateTime.tryParse('${e['at']}'), progress: 1, goal: 1));
  }
  final next = <({String family, int n, DateTime? at, int progress, int goal})>[];
  for (final f in (a['families'] as List? ?? const []).whereType<Map>()) {
    final n = f['next'];
    if (n is Map && n['n'] != null) {
      next.add((
        family: '${f['key']}',
        n: (_num(n['n']) ?? 0).round(),
        at: null,
        progress: (_num(n['progress']) ?? 0).round(),
        goal: math.max(1, (_num(n['goal']) ?? 1).round()),
      ));
    }
  }
  return nextFirst ? [...next, ...earned] : [...earned, ...next];
}

class ProfileAchievementsPage extends StatelessWidget {
  const ProfileAchievementsPage({super.key, required this.achievements});
  final Map<String, dynamic> achievements;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final items = achievementItems(achievements);
    final next = items.where((i) => i.at == null).toList();
    final earned = items.where((i) => i.at != null).toList();
    Widget grid(List<({String family, int n, DateTime? at, int progress, int goal})> list) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: .9,
            padding: EdgeInsets.zero,
            children: [
              for (final it in list)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: neuBox(radius: 20),
                  child: Column(children: [
                    AchievementBadge(family: it.family, progress: it.at != null ? 1 : it.progress / it.goal, size: 70),
                    const Spacer(),
                    Text(s.achievementLabel(it.family, it.n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                    Text(
                      it.at != null ? s.achievementEarnedOn(it.at!) : s.achievementProgress(it.family, it.progress, it.goal),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: it.at != null ? _dim : kProfileGold, fontSize: 11.5),
                    ),
                  ]),
                ),
            ],
          ),
        );
    return ProfilePageScaffold(title: s.profileAchievements, children: [
      _pageHead(s.achievementsCount(earned.length), s.achievementsHow),
      if (next.isNotEmpty) ...[
        _section(s.achievementsNext, s.achievementPoints),
        grid(next),
      ],
      if (earned.isNotEmpty) ...[
        _section(s.achievementsEarned, ''),
        grid(earned),
      ],
    ]);
  }
}

Widget _section(String t, String hint) => Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Expanded(child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
        Text(hint, style: TextStyle(color: _dim, fontSize: 12.5)),
      ]),
    );

// ───────────────────────── About you ─────────────────────────

const _languageOrder = ['es', 'en', 'pt', 'fr', 'ht', 'it', 'de', 'ru', 'zh', 'ar'];

/// Edit "About you". Pops with the saved value.
class ProfileAboutPage extends StatefulWidget {
  const ProfileAboutPage({super.key, this.about});
  final Map<String, dynamic>? about;
  @override
  State<ProfileAboutPage> createState() => _ProfileAboutPageState();
}

class _ProfileAboutPageState extends State<ProfileAboutPage> {
  late final Set<String> _langs = {...((widget.about?['languages'] as List?) ?? const []).map((e) => '$e')};
  late final _home = TextEditingController(text: (widget.about?['hometown'] ?? '').toString());
  late final _bio = TextEditingController(text: (widget.about?['bio'] ?? '').toString());
  bool _saving = false;

  @override
  void dispose() {
    _home.dispose();
    _bio.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final s = S.of(context);
    final res = await ApiService.saveDriverAbout({
      'languages': [for (final c in _languageOrder) if (_langs.contains(c)) c],
      'hometown': _home.text,
      'bio': _bio.text,
    });
    if (!mounted) return;
    setState(() => _saving = false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (res.about != null) {
      HapticService.lightImpact();
      messenger?.showSnackBar(SnackBar(content: Text(s.aboutSaved)));
      Navigator.maybeOf(context)?.pop(res.about);
    } else {
      messenger?.showSnackBar(SnackBar(content: Text(res.rejected ? s.aboutNoContact : s.aboutSaveError)));
    }
  }

  Widget _field(String label, Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(label, style: TextStyle(color: _mute, fontSize: 13, fontWeight: FontWeight.w600)),
          ),
          child,
        ]),
      );

  Widget _input(TextEditingController c, {int maxLength = 60, int lines = 1}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: neuBox(radius: 16, pressed: true),
        child: TextField(
          controller: c,
          maxLength: maxLength,
          minLines: lines,
          maxLines: lines,
          style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35),
          cursorColor: kProfileGold,
          decoration: const InputDecoration(border: InputBorder.none, counterText: ''),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ProfilePageScaffold(title: s.profileAbout, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        child: Text(s.aboutIntro, style: TextStyle(color: _mute, fontSize: 14)),
      ),
      _field(
          s.aboutLanguages,
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final code in _languageOrder)
              GestureDetector(
                onTap: () => setState(() => _langs.contains(code) ? _langs.remove(code) : _langs.add(code)),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: _langs.contains(code) ? kProfileGold : Colors.white.withValues(alpha: .06),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (_langs.contains(code))
                      const Padding(padding: EdgeInsets.only(right: 4), child: Icon(Icons.check_rounded, size: 16, color: kProfileInk)),
                    Text(s.languageName(code),
                        style: TextStyle(
                            color: _langs.contains(code) ? kProfileInk : Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
          ])),
      _field(s.aboutHometown, _input(_home)),
      _field(s.aboutBio, _input(_bio, maxLength: 160, lines: 3)),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Text(s.aboutNoContact, style: TextStyle(color: _dim, fontSize: 12.5)),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              backgroundColor: kProfileGold,
              foregroundColor: kProfileInk,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            child: _saving
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2, color: kProfileInk))
                : Text(s.aboutSave, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    ]);
  }
}

// ───────────────────────── What riders see ─────────────────────────

class ProfileRiderViewPage extends StatelessWidget {
  const ProfileRiderViewPage({super.key, required this.card});
  final Map<String, dynamic> card;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ProfilePageScaffold(title: s.riderViewTitle, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
        child: Text(s.riderViewSub, style: TextStyle(color: _mute, fontSize: 14)),
      ),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: DriverPublicCard(data: card)),
    ]);
  }
}
