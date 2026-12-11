import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/page_transitions.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/levels_strings.dart';
import '../../l10n/profile_strings.dart';
import '../../services/api_service.dart';
import '../../services/haptic_service.dart';
import '../../services/local_data_service.dart';
import '../../services/user_session.dart';
import '../../widgets/common/profile_avatar.dart';
import '../../widgets/driver_public_card.dart';
import '../../widgets/level_badge.dart';
import '../../widgets/neu_style.dart';
import '../welcome_screen.dart';
import 'cruise_level_screen.dart';
import 'driver_profile_pages.dart';
import 'driver_trip_history_screen.dart';
import 'driver_vehicle_screen.dart';

/// The driver's profile — design B, "cards" (owner 2026-12-11, real Flutter
/// captures https://claude.ai/artifact/GzMSyAUwo5kDVgXZBTTtXk): who you are,
/// your month, how you're doing, what riders say, compliments, your car,
/// your trips, achievements and About you — and every one of them opens a
/// page of its own (driver_profile_pages.dart). Only real data: the old
/// screen showed four fixed "feedback" chips no rider ever gave.
class DriverProfileScreen extends StatefulWidget {
  const DriverProfileScreen({super.key, this.loader});

  /// Test seam: (me, stats, profile). Defaults to the server.
  final Future<(Map<String, dynamic>?, Map<String, dynamic>, Map<String, dynamic>?)> Function()? loader;

  @override
  State<DriverProfileScreen> createState() => _DriverProfileScreenState();
}

class _DriverProfileScreenState extends State<DriverProfileScreen>
    with TickerProviderStateMixin, ProfileIntro, WidgetsBindingObserver {
  final _scroll = ScrollController();
  final _comments = PageController(viewportFraction: .84);
  double _off = 0;

  String _first = '';
  String _last = '';
  String? _photoUrl;
  String? _dispatchPassword;
  bool _showPassword = false;
  bool _isVerified = false;
  Timer? _clipboardTimer;

  Map<String, dynamic> _stats = const {};
  Map<String, dynamic>? _profile;
  bool _loading = true;
  bool _started = false;

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enforceDriverRole();
    _scroll.addListener(() {
      final o = _scroll.offset;
      if ((o - _off).abs() > .5) _setState(() => _off = o);
    });
    final cached = UserSession.photoUrlNotifier.value;
    if (cached.isNotEmpty) _photoUrl = cached;
    UserSession.photoNotifier.addListener(_onPhotoChanged);
    UserSession.photoUrlNotifier.addListener(_onPhotoChanged);
    _loadVerifiedState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      startIntro();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Ratings, compliments and achievements move while the app is away (rule 93).
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clipboardTimer?.cancel();
    UserSession.photoNotifier.removeListener(_onPhotoChanged);
    UserSession.photoUrlNotifier.removeListener(_onPhotoChanged);
    _scroll.dispose();
    _comments.dispose();
    disposeIntro();
    super.dispose();
  }

  void _enforceDriverRole() {
    if (widget.loader != null) return;
    UserSession.getMode().then((mode) {
      if (mode != 'driver' && mounted) {
        Navigator.maybeOf(context)?.pushAndRemoveUntil(fadeThroughRoute(const WelcomeScreen()), (_) => false);
      }
    });
  }

  void _onPhotoChanged() {
    final v = UserSession.photoNotifier.value;
    final url = UserSession.photoUrlNotifier.value;
    _setState(() {
      if (v.isNotEmpty) _photoUrl = v;
      if (url.isNotEmpty) _photoUrl = url;
    });
  }

  Future<void> _loadVerifiedState() async {
    if (widget.loader != null) return;
    final v = await LocalDataService.isIdentityVerified();
    if (v) _setState(() => _isVerified = true);
  }

  Future<(Map<String, dynamic>?, Map<String, dynamic>, Map<String, dynamic>?)> _fromServer() async {
    final me = await ApiService.getMe();
    final id = await ApiService.getCurrentUserId();
    final results = await Future.wait<Object?>([
      if (id != null) ApiService.getDriverStats(id) else Future.value(<String, dynamic>{}),
      ApiService.getDriverProfile(),
    ]);
    return (me, (results[0] as Map<String, dynamic>?) ?? <String, dynamic>{}, results[1] as Map<String, dynamic>?);
  }

  Future<void> _load() async {
    try {
      final (me, stats, profile) = await (widget.loader ?? _fromServer)();
      if (!mounted) return;
      _setState(() {
        if (me != null) {
          _first = (me['first_name'] ?? '').toString();
          _last = (me['last_name'] ?? '').toString();
          final url = me['photo_url']?.toString();
          if (url != null && url.isNotEmpty) _photoUrl = url;
          _dispatchPassword = (me['password_visible'] ?? me['password_plain'])?.toString();
          if (me['is_verified'] == true) _isVerified = true;
        }
        if (stats.isNotEmpty) _stats = stats;
        if (profile != null) _profile = profile;
        _loading = false;
      });
      final url = _photoUrl;
      if (url != null && url.startsWith('http')) unawaited(UserSession.savePhotoUrl(url));
    } catch (e) {
      debugPrint('[DriverProfileScreen] load failed: $e');
      _setState(() => _loading = false);
    }
  }

  String? get _resolvedPhotoUrl {
    final p = _photoUrl;
    if (p == null || p.isEmpty) return null;
    if (p.startsWith('http')) return p;
    final clean = p.startsWith('/') ? p.substring(1) : p;
    return '${ApiService.publicBaseUrl}/$clean';
  }

  int get _level => levelIndexOf(((_profile?['level'] as Map?)?['level'] ?? _stats['level']) as String?);
  double? get _rating => (_profile?['rating'] ?? _stats['avg_rating']) is num
      ? ((_profile?['rating'] ?? _stats['avg_rating']) as num).toDouble()
      : null;
  int get _trips => (_stats['completed_trips'] as num?)?.toInt() ?? 0;
  DateTime? get _since => DateTime.tryParse('${_profile?['since'] ?? ''}');
  int get _months {
    final since = _since;
    if (since == null) return 0;
    final now = DateTime.now();
    return math.max(0, (now.year - since.year) * 12 + now.month - since.month);
  }

  Map<String, dynamic> get _publicCard {
    final p = _profile ?? const {};
    final counts = (p['compliments'] as Map?)?['counts'] as Map? ?? const {};
    final top = counts.entries.where((e) => (e.value as num? ?? 0) > 0).toList()
      ..sort((a, b) => (b.value as num).compareTo(a.value as num));
    return {
      'first_name': _first,
      'last_initial': _last.isEmpty ? '' : '${_last[0].toUpperCase()}.',
      'photo_url': _resolvedPhotoUrl,
      'rating': _rating,
      'trips': _trips,
      'since': p['since'],
      'level': _level >= 0 ? kLevelKeys[_level] : null,
      'compliments': [for (final e in top.take(3)) {'key': e.key, 'count': e.value}],
      'about': p['about'],
      'vehicle': p['vehicle'],
    };
  }

  void _open(Widget page) => Navigator.maybeOf(context)?.push(slideFromRightRoute(page));

  Future<void> _openAbout() async {
    final saved = await Navigator.maybeOf(context)?.push<Map<String, dynamic>>(
        slideFromRightRoute(ProfileAboutPage(about: _profile?['about'] as Map<String, dynamic>?)));
    if (!mounted || saved == null) return;
    _setState(() => _profile = {...?_profile, 'about': saved});
  }

  // ───────────────────────── build ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final top = MediaQuery.paddingOf(context).top;
    final titleIn = ((_off - 150) / 60).clamp(0.0, 1.0).toDouble();
    final name = '$_first $_last'.trim();
    return Scaffold(
      backgroundColor: neuBase,
      body: Stack(children: [
        const Positioned.fill(child: NeuDotsBackdrop()),
        Positioned(
          top: -_off * .5,
          left: -80,
          right: -80,
          height: 520,
          child: const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                    center: Alignment(0, -.9), radius: .85, colors: [Color(0x3DE8C547), Color(0x00E8C547)]),
              ),
            ),
          ),
        ),
        RefreshIndicator(
          color: kProfileGold,
          backgroundColor: neuSurface,
          edgeOffset: top + 56,
          onRefresh: _load,
          child: ListView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: EdgeInsets.only(top: top + 56, bottom: 40 + MediaQuery.paddingOf(context).bottom),
            children: [
              rise(0, _hero(s, name)),
              const SizedBox(height: 18),
              rise(1, _statStrip(s)),
              const SizedBox(height: 12),
              rise(2, _riderViewButton(s)),
              if (_profile != null) ...[
                rise(3, _title(s.profileYourMonth, s.levelsMonth(DateTime.now().month).replaceAll(' · ', ''))),
                rise(3, _levelCard(s)),
              ],
              rise(4, _title(s.profileHowYouDo, '', onTap: () => _open(ProfilePerformancePage(stats: _stats)))),
              rise(4, _perfGrid(s)),
              if (_profile != null) ...[
                rise(5, _title(s.profileRidersSay, s.profileSeeAll, onTap: _openRatings)),
                rise(5, _commentsStrip(s)),
                rise(6, _title(s.profileCompliments, s.complimentsTotal(_complimentTotal),
                    onTap: () => _open(ProfileComplimentsPage(compliments: _complimentsMap)))),
                rise(6, GestureDetector(
                  onTap: () => _open(ProfileComplimentsPage(compliments: _complimentsMap)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: ProfileComplimentGrid(counts: (_complimentsMap['counts'] as Map?) ?? const {}),
                  ),
                )),
                if (_profile!['vehicle'] is Map) ...[
                  rise(7, _title(s.profileYourCar, '', onTap: () => _open(const DriverVehicleScreen()))),
                  rise(7, _carCard()),
                ],
                rise(8, Padding(padding: const EdgeInsets.only(top: 12), child: _tripsRow(s))),
                rise(9, _title(s.profileAchievements, s.achievementsCount(_earnedCount),
                    onTap: () => _open(ProfileAchievementsPage(achievements: _achievements)))),
                rise(9, _achievementStrip(s)),
                rise(10, _title(s.profileAbout, s.aboutShownToRiders, onTap: _openAbout)),
                rise(10, _aboutCard(s)),
              ] else if (_loading)
                ..._skeleton()
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 30, 24, 0),
                  child: Text(s.profileLoadError, textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: .6))),
                ),
              if (_dispatchPassword != null && _dispatchPassword!.isNotEmpty) ...[
                const SizedBox(height: 28),
                Center(child: _passwordChip(s)),
              ],
            ],
          ),
        ),
        // The bar: the name slides into it once the photo has scrolled away.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(18, top + 6, 18, 8),
            decoration: BoxDecoration(
              color: neuBase.withValues(alpha: titleIn * .96),
              border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: .06 * titleIn))),
            ),
            child: Row(children: [
              ProfileRoundButton(
                icon: Icons.chevron_left_rounded,
                label: MaterialLocalizations.of(context).backButtonTooltip,
                onTap: () => Navigator.maybeOf(context)?.maybePop(),
              ),
              Expanded(
                child: Stack(alignment: Alignment.center, children: [
                  Opacity(
                    opacity: 1 - titleIn,
                    child: Text(s.profileTitle,
                        style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700)),
                  ),
                  Opacity(
                    opacity: titleIn,
                    child: Transform.translate(
                      offset: Offset(0, 8 * (1 - titleIn)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (_level >= 0) ...[LevelBadge(level: _level, size: 22), const SizedBox(width: 8)],
                        Flexible(
                          child: Text(name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
                        ),
                      ]),
                    ),
                  ),
                ]),
              ),
              ProfileRoundButton(icon: Icons.edit_outlined, label: s.profileAbout, onTap: _openAbout),
            ]),
          ),
        ),
      ]),
    );
  }

  Map<String, dynamic> get _complimentsMap =>
      (_profile?['compliments'] as Map?)?.cast<String, dynamic>() ?? const {'total': 0, 'counts': {}};
  int get _complimentTotal => (_complimentsMap['total'] as num?)?.toInt() ?? 0;
  Map<String, dynamic> get _achievements => (_profile?['achievements'] as Map?)?.cast<String, dynamic>() ?? const {};
  int get _earnedCount => (_achievements['earned_count'] as num?)?.toInt() ?? 0;

  void _openRatings() => _open(ProfileRatingsPage(
        ratings: (_profile?['ratings'] as Map?)?.cast<String, dynamic>() ?? const {},
        average: _rating,
      ));

  Widget _hero(S s, String name) {
    final lvl = _level;
    final ring = lvl >= 0 ? kLevelColors[lvl] : kProfileGold;
    final since = _since;
    final place = [
      (_profile?['city'] ?? '').toString(),
      (_profile?['state'] ?? '').toString(),
    ].where((e) => e.isNotEmpty).join(', ');
    return Column(children: [
      AnimatedBuilder(
        animation: intro,
        builder: (_, child) {
          final e = kProfileSpring.transform((intro.value / .4).clamp(0.0, 1.0).toDouble());
          return Transform.scale(scale: .86 + .14 * e, child: Opacity(opacity: e, child: child));
        },
        child: SizedBox(
          width: 124,
          height: 134,
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.topCenter, children: [
            ProfileAvatar(
              imageUrl: _resolvedPhotoUrl,
              imagePath: _photoUrl != null && !_photoUrl!.startsWith('http') ? _photoUrl : null,
              name: name.isEmpty ? null : name,
              size: 120,
              isVerified: _isVerified,
              borderColor: ring,
              uid: UserSession.currentUid,
              role: 'driver',
            ),
            if (lvl >= 0)
              Positioned(
                bottom: -2,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(3, 3, 11, 3),
                  decoration: BoxDecoration(
                    color: neuSurface,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: ring.withValues(alpha: .45)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    LevelBadge(level: lvl, size: 24),
                    const SizedBox(width: 6),
                    Text(s.levelName(lvl), style: TextStyle(color: ring, fontSize: 12.5, fontWeight: FontWeight.w800)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
      const SizedBox(height: 18),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(name.isEmpty ? ' ' : name,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -.4)),
      ),
      if (since != null) ...[
        const SizedBox(height: 4),
        Text(s.profileSince(since, place), style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 13.5)),
      ],
    ]);
  }

  Widget _statStrip(S s) {
    Widget cell(String value, String label, {bool star = false, VoidCallback? onTap}) => Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(value,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800,
                        fontFeatures: [FontFeature.tabularFigures()])),
                if (star)
                  const Padding(padding: EdgeInsets.only(left: 3), child: Icon(Icons.star_rounded, color: kProfileGold, size: 18)),
              ]),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(color: Colors.white.withValues(alpha: .42), fontSize: 11.5)),
            ]),
          ),
        );
    Widget line() => Container(width: 1, height: 34, color: Colors.white.withValues(alpha: .07));
    return AnimatedBuilder(
      animation: intro,
      builder: (_, __) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: neuBox(radius: 22),
        child: Row(children: [
          cell(_rating == null ? '—' : (_rating! * k).toStringAsFixed(2), s.profileRatingLabel,
              star: _rating != null, onTap: _profile == null ? null : _openRatings),
          line(),
          cell('${(_trips * k).round()}', s.profileTripsLabel, onTap: () => _open(const DriverTripHistoryScreen())),
          line(),
          cell(s.profileTenure((_months * k).round()), s.profileTenureLabel),
        ]),
      ),
    );
  }

  Widget _riderViewButton(S s) => GestureDetector(
        onTap: () => _open(ProfileRiderViewPage(card: _publicCard)),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          height: 48,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: .16)),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.visibility_outlined, color: Colors.white.withValues(alpha: .62), size: 19),
            const SizedBox(width: 8),
            Flexible(
              child: Text(s.profileSeeRiderView,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      );

  Widget _title(String t, String hint, {VoidCallback? onTap}) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 26, 14, 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
                child: Text(t,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
            if (hint.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: Text(hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(color: Colors.white.withValues(alpha: .42), fontSize: 12.5)),
              ),
            if (onTap != null) Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: .42), size: 20),
          ]),
        ),
      );

  Widget _levelCard(S s) {
    final lvl = (_profile?['level'] as Map?) ?? const {};
    final idx = _level;
    final points = (lvl['points'] as num?)?.toInt() ?? 0;
    final next = levelIndexOf(lvl['next_level'] as String?);
    final nextPts = (lvl['next_points'] as num?)?.toInt();
    final missing = (lvl['points_to_next'] as num?)?.toInt();
    final floor = idx >= 0 ? const [0, 600, 1500, 3000][idx] : 0;
    final frac = nextPts == null || nextPts <= floor ? 1.0 : ((points - floor) / (nextPts - floor)).clamp(0.0, 1.0).toDouble();
    String fmt(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return GestureDetector(
      onTap: () => _open(const CruiseLevelScreen()),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.all(16),
        decoration: neuBox(radius: 22, borderColor: kProfileGold.withValues(alpha: .28)),
        child: Column(children: [
          Row(children: [
            if (idx >= 0) LevelBadge(level: idx, size: 52),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(idx >= 0 ? s.levelName(idx) : '—',
                    style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  s.profileLevelLine(fmt(points), missing == null ? null : fmt(missing), next >= 0 ? s.levelName(next) : null),
                  style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 13),
                ),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: .42)),
          ]),
          const SizedBox(height: 14),
          AnimatedBuilder(
            animation: intro,
            builder: (_, __) => ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: SizedBox(
                height: 8,
                child: Stack(children: [
                  Positioned.fill(child: ColoredBox(color: Colors.white.withValues(alpha: .08))),
                  FractionallySizedBox(
                    widthFactor: frac * k,
                    child: Container(decoration: BoxDecoration(color: kProfileGold, borderRadius: BorderRadius.circular(99))),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _perfGrid(S s) {
    final acc = (_stats['acceptance_rate'] as num?)?.toDouble() ?? 100;
    final cancel = (_stats['cancellation_rate'] as num?)?.toDouble() ?? 0;
    final onTime = (_stats['on_time_rate'] as num?)?.toDouble() ?? 100;
    final rating = _rating;
    Widget tile(String value, String label, double frac, Color color) => Expanded(
          child: GestureDetector(
            onTap: () => _open(ProfilePerformancePage(stats: _stats)),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: neuBox(radius: 20),
              child: Row(children: [
                AnimatedBuilder(
                  animation: intro,
                  builder: (_, __) => SizedBox.square(dimension: 44, child: CustomPaint(painter: ProfileRing(frac * k, color))),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(value, style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 12)),
                  ]),
                ),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(children: [
        Row(children: [
          tile('${acc.round()} %', s.perfAcceptance, acc / 100, acc >= 85 ? kProfileOk : kProfileGold),
          const SizedBox(width: 10),
          tile('${cancel.round()} %', s.perfCancellation, 1 - cancel / 100, kProfileOk),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          tile('${onTime.round()} %', s.perfOnTime, onTime / 100, kProfileGold),
          const SizedBox(width: 10),
          tile(rating == null ? '—' : rating.toStringAsFixed(2), s.perfRating, (rating ?? 0) / 5, kProfileGold),
        ]),
      ]),
    );
  }

  Widget _commentsStrip(S s) {
    final list = ((_profile?['ratings'] as Map?)?['comments'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .take(5)
        .toList();
    if (list.isEmpty) {
      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.all(16),
        decoration: neuBox(radius: 20),
        child: Text(s.profileNoComments, style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 14)),
      );
    }
    return SizedBox(
      height: 150,
      child: PageView.builder(
        controller: _comments,
        padEnds: false,
        itemCount: list.length,
        itemBuilder: (_, i) => GestureDetector(
          onTap: _openRatings,
          child: ProfileCommentCard(
            comment: list[i],
            margin: EdgeInsets.only(left: i == 0 ? 16 : 5, right: 5),
          ),
        ),
      ),
    );
  }

  Widget _carCard() {
    final v = (_profile?['vehicle'] as Map).cast<String, dynamic>();
    final color = (v['color'] ?? '').toString();
    return GestureDetector(
      onTap: () => _open(const DriverVehicleScreen()),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        height: 118,
        decoration: neuBox(radius: 22),
        clipBehavior: Clip.antiAlias,
        child: Stack(children: [
          Positioned(
            right: -18,
            bottom: 6,
            child: Image.asset(driverCarAsset(v['vehicle_type'] as String?), width: 200,
                errorBuilder: (_, __, ___) => const SizedBox.shrink()),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${v['make'] ?? ''} ${v['model'] ?? ''}'.trim(),
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
              Text([if (v['year'] != null) '${v['year']}', if (color.isNotEmpty) color].join(' · '),
                  style: TextStyle(color: Colors.white.withValues(alpha: .62), fontSize: 13)),
              const Spacer(),
              if ((v['plate'] ?? '').toString().isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                  child: Text('${v['plate']}',
                      style: const TextStyle(color: kProfileInk, fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: .6)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _tripsRow(S s) => GestureDetector(
        onTap: () => _open(const DriverTripHistoryScreen()),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: neuBox(radius: 20),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: neuBox(radius: 12, pressed: true),
              child: const Icon(Icons.receipt_long_rounded, color: kProfileGold, size: 20),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.profileYourTrips, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                Text(s.profileYourTripsSub, style: TextStyle(color: Colors.white.withValues(alpha: .42), fontSize: 12.5)),
              ]),
            ),
            Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: .42)),
          ]),
        ),
      );

  Widget _achievementStrip(S s) {
    final items = achievementItems(_achievements, nextFirst: true).take(8).toList();
    return SizedBox(
      height: 108,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final it in items)
            GestureDetector(
              onTap: () => _open(ProfileAchievementsPage(achievements: _achievements)),
              child: SizedBox(
                width: 82,
                child: Column(children: [
                  AnimatedBuilder(
                    animation: intro,
                    builder: (_, __) => AchievementBadge(
                        family: it.family, progress: it.at != null ? 1 : (it.progress / it.goal) * k, size: 64),
                  ),
                  const SizedBox(height: 6),
                  Text(s.achievementLabel(it.family, it.n),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: it.at != null ? .62 : .42),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600)),
                  if (it.at == null)
                    Text(s.achievementProgress(it.family, it.progress, it.goal),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: kProfileGold, fontSize: 10.5)),
                ]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _aboutCard(S s) {
    final about = (_profile?['about'] as Map?) ?? const {};
    final langs = (about['languages'] as List? ?? const []).map((e) => s.languageName('$e')).toList();
    final home = (about['hometown'] ?? '').toString();
    final bio = (about['bio'] ?? '').toString();
    final empty = langs.isEmpty && home.isEmpty && bio.isEmpty;
    Widget row(IconData icon, String text, {bool first = false}) => Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
              border: first ? null : Border(top: BorderSide(color: Colors.white.withValues(alpha: .06)))),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 32,
              height: 32,
              decoration: neuBox(radius: 10, pressed: true),
              child: Icon(icon, color: kProfileGold, size: 17),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.35)),
              ),
            ),
          ]),
        );
    return GestureDetector(
      onTap: _openAbout,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        decoration: neuBox(radius: 22),
        child: empty
            ? row(Icons.add_rounded, s.aboutEmpty, first: true)
            : Column(children: [
                if (langs.isNotEmpty) row(Icons.translate_rounded, langs.join(' · '), first: true),
                if (home.isNotEmpty) row(Icons.home_outlined, s.aboutFrom(home), first: langs.isEmpty),
                if (bio.isNotEmpty) row(Icons.chat_bubble_outline_rounded, bio, first: langs.isEmpty && home.isEmpty),
              ]),
      ),
    );
  }

  Widget _passwordChip(S s) => GestureDetector(
        onTap: () {
          Clipboard.setData(ClipboardData(text: _dispatchPassword!));
          HapticService.lightImpact();
          // Never "dispatch" in user-facing copy (rule #45).
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(S.of(context).passwordCopiedClears)));
          _clipboardTimer?.cancel();
          _clipboardTimer = Timer(const Duration(seconds: 30), () => Clipboard.setData(const ClipboardData(text: '')));
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: neuBox(radius: 12, pressed: true),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.key_rounded, size: 16, color: Colors.white70),
            const SizedBox(width: 6),
            Text(_showPassword ? _dispatchPassword! : '••••••••',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                _setState(() => _showPassword = !_showPassword);
                HapticService.lightImpact();
              },
              child: Icon(_showPassword ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                  size: 16, color: Colors.white70),
            ),
          ]),
        ),
      );

  List<Widget> _skeleton() => [
        const SizedBox(height: 26),
        Container(margin: const EdgeInsets.symmetric(horizontal: 16), height: 110, decoration: neuBox(radius: 22)),
        const SizedBox(height: 26),
        Container(margin: const EdgeInsets.symmetric(horizontal: 16), height: 150, decoration: neuBox(radius: 22)),
      ];
}
