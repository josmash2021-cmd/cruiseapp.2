import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Heat on the "pedir viaje" page (2026-12-25): seven AnimationControllers
/// went on repeat() in initState, over the live map, for as long as the
/// page was open. Two of them draw the "searching for a driver" card; the
/// other five feed widgets nothing builds any more.
void main() {
  String read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');
  final screen = read('lib/screens/ride_request_screen.dart');
  final widgets = read('lib/screens/ride_request_widgets.dart');
  // The whole library, comment lines dropped (they name the clocks too).
  final lib = [
    screen,
    widgets,
    read('lib/screens/ride_request_controller.dart'),
    read('lib/screens/ride_request_map.dart'),
  ]
      .join('\n')
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');
  String bodyOf(String src, String head, {int maxLen = 900}) {
    final at = src.indexOf(head);
    expect(at, isNonNegative, reason: 'missing: $head');
    return src.substring(at, (at + maxLen).clamp(0, src.length));
  }

  const all = [
    '_pulseCtrl',
    '_radarCtrl',
    '_shimmerCtrl',
    '_priceShimmerCtrl',
    '_badgePremiumCtrl',
    '_badgeComfortCtrl',
    '_activeCardGlowCtrl',
  ];

  test('none of the seven is started when it is created', () {
    for (final name in all) {
      final at = screen.indexOf('$name = AnimationController(');
      expect(at, isNonNegative, reason: name);
      final decl = screen.substring(at, screen.indexOf(';', at) + 1);
      expect(decl, isNot(contains('repeat(')), reason: name);
    }
  });

  test('the only repeat() of any of them is the searching-card sync', () {
    for (final name in all) {
      expect(lib, isNot(contains('$name.repeat(')), reason: name);
      expect(lib, isNot(contains('$name..repeat(')), reason: name);
    }
    final sync = bodyOf(screen, 'void _syncSearchingClocks() {', maxLen: 420);
    expect(sync, contains('for (final c in [_radarCtrl, _shimmerCtrl])'));
    expect(sync, contains('if (!c.isAnimating) c.repeat();'));
    expect(sync, contains('c.stop();'));
    expect(sync, contains('_appResumed && _searchingCardShown'));
  });

  test('the gate is the same condition the searching card is built under',
      () {
    final gate = bodyOf(screen, 'bool get _searchingCardShown {', maxLen: 360);
    for (final needle in [
      'RiderPhase.requesting',
      'RiderPhase.searchingDriver',
      'RiderPhase.driverAssigned',
      '_searchingShowMap',
    ]) {
      expect(gate, contains(needle));
    }
    final build = RegExp(
        r'if \(\(phase == RiderPhase\.requesting \|\|\s+phase == RiderPhase\.searchingDriver \|\|\s+phase == RiderPhase\.driverAssigned\) &&\s+_searchingShowMap\)\s+_buildSearchingBottomCard\(c\),');
    expect(build.hasMatch(screen), isTrue,
        reason: 'the card moved or changed its condition — move the gate too');
  });

  test('radar and shimmer are drawn by the searching card, where they were',
      () {
    final card = widgets.substring(
        widgets.indexOf('Widget _buildSearchingBottomCard(AppColors c) {'));
    expect(card, contains('animation: _radarCtrl,'));
    expect(card, contains('animation: _shimmerCtrl,'));
  });

  test('the other five have no reader the page can reach', () {
    // _pulseAnim / the glow clock: created, read by nothing.
    expect('_pulseAnim'.allMatches(lib).length, 2); // declaration + assignment
    expect('_activeCardGlowCtrl'.allMatches(lib).length, 3); // + dispose
    // Price shimmer and the two badge clocks: only inside the legacy tier
    // card and its skeleton, and nothing builds either.
    expect('_buildRideOptionCardLegacy('.allMatches(lib).length, 1);
    expect('_buildShimmerCard('.allMatches(lib).length, 1);
    expect('_buildPriceShimmer('.allMatches(lib).length, 2); // + legacy card
    final legacy = widgets.substring(
        widgets.indexOf('Widget _buildRideOptionCardLegacy('),
        widgets.indexOf('Widget _buildPriceShimmer('));
    expect(legacy, contains('_buildPriceShimmer('));
    expect(legacy, contains('_badgePremiumCtrl'));
    expect(legacy, contains('_badgeComfortCtrl'));
  });

  test('synced after every build and on pause / resume', () {
    final build = screen.substring(screen.lastIndexOf(
        'Widget build(BuildContext context) {'));
    expect(build.substring(0, 200), contains('_queueSearchingClockSync();'));
    final life = bodyOf(screen, 'void didChangeAppLifecycleState(');
    expect(life, contains('_appResumed = false;'));
    expect(life, contains('_appResumed = true;'));
    expect('_syncSearchingClocks();'.allMatches(life).length, 2);
  });

  test('all seven are still disposed', () {
    final d = bodyOf(screen, 'void dispose() {', maxLen: 1600);
    for (final name in all) {
      expect(d, contains('$name.dispose();'), reason: name);
    }
  });
}
