import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../config/mapbox_config.dart';
import '../l10n/app_localizations.dart';
import '../l10n/tier_page_strings.dart';
import '../map/flat_map_projection.dart';
import '../models/lat_lng.dart';
import '../models/ride_quote.dart';
import 'map/animated_map_label.dart';
import 'neu_style.dart';

// ═══════════════════════════════════════════════════════════════════
//  Choose-a-car redesign (owner 2026-12-13, drawings priceart /
//  vipart6): the picked tier is a BIG card ("SELECCIONADO", VIP keeps
//  "EXCLUSIVO"), the others are rows, the price is option #2 (small
//  struck fare on top, gold "−$10" pill + the new price, one-time
//  strike/count-down entrance), and each tier has its own "Conoce …"
//  page that the card or row grows into (container transform, the side
//  car flying to the top; VIP shows its top-view photo).
//
//  Presentational only: the booking screen (ride_request_widgets.dart)
//  builds these from its RideOptions and owns every tap.
// ═══════════════════════════════════════════════════════════════════

const Color kTierGold = Color(0xFFE8C547);
const Color kTierGoldLight = Color(0xFFFBE47A);
const Color kTierGrey = Color(0xFF9A9AA8);
const Color kTierWell = Color(0xFF1B1B23);
const Color kTierPageBg = Color(0xFF0B0B0F);
const Color kTierCardTop = Color(0xFF221E12);
const Color kTierCardBottom = Color(0xFF14141A);

/// The picked tier's card, and a list row, as drawn.
const double kTierBigCardHeight = 222;
const double kTierRowHeight = 60;

/// The choose-car map's line colour (ride_request_map.dart, '#F0CA3E').
const Color kTierRouteGold = Color(0xFFF0CA3E);

/// Turns the static image's factory grey into the live map's navy: each
/// pixel's lightness, re-coloured (a plain matrix — every renderer has it).
const List<double> kTierNavyStreets = <double>[
  0.6 * 0.2126, 0.6 * 0.7152, 0.6 * 0.0722, 0, 0, //
  0.72 * 0.2126, 0.72 * 0.7152, 0.72 * 0.0722, 0, 6, //
  0.95 * 0.2126, 0.95 * 0.7152, 0.95 * 0.0722, 0, 28, //
  0, 0, 0, 1, 0,
];

/// Free wait included before the per-minute charge: 5 minutes, VIP 10
/// (owner 2026-12-13).
int tierFreeWaitMinutes(String optionId) => optionId == 'suburban' ? 10 : 5;

/// "$12.30" from cents.
String tierMoney(int cents) => '\$${(cents / 100).toStringAsFixed(2)}';

double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _ease(double x) => Curves.easeInOutCubic.transform(x);
double _out(double x) => Curves.easeOutCubic.transform(x);

Widget _fade(double o, double dy, Widget child) => Opacity(
      opacity: o.clamp(0.0, 1.0),
      child: Transform.translate(offset: Offset(0, dy), child: child),
    );

/// A soft radial glow (no blur filter: it has to draw over the live map).
class TierGlow extends StatelessWidget {
  const TierGlow({
    super.key,
    required this.width,
    required this.height,
    this.color = kTierGold,
    this.alpha = 0.45,
  });

  final double width;
  final double height;
  final Color color;
  final double alpha;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: SizedBox(
          width: width,
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(colors: [
                color.withValues(alpha: alpha),
                color.withValues(alpha: 0),
              ]),
            ),
          ),
        ),
      );
}

/// Which tier's page opens on a tap — the FIRST tap on a tier in this
/// booking grows its row into its page; later taps only pick it ("Ver
/// detalles" on the big card reopens it).
class TierPageMemory {
  final Set<String> _seen = <String>{};

  /// True the first time [optionId] is tapped; records it.
  bool firstTap(String optionId) => _seen.add(optionId);

  /// The page of [optionId] was shown another way (its "Ver detalles").
  void markSeen(String optionId) => _seen.add(optionId);

  bool seen(String optionId) => _seen.contains(optionId);
}

// ── Price ──────────────────────────────────────────────────────────

/// What the price block shows, from the server quote. The strike is only
/// for a REAL discount — the quote's full fare above what is charged,
/// because of a promotion — never an invented anchor price.
@immutable
class TierPrice {
  const TierPrice._({
    required this.known,
    required this.free,
    required this.fullCents,
    required this.nowCents,
    this.pill,
  });

  factory TierPrice.of(RideOption o) {
    if (!o.hasServerPrice) {
      return const TierPrice._(
          known: false, free: false, fullCents: 0, nowCents: 0);
    }
    String? pill;
    if (o.hasAmountDiscount) {
      pill = '−\$${discountDollarsLabel(o.discountAmountCents)}';
    } else if (o.hasPercentageDiscount) {
      pill = '−${o.discountPercent}%';
    }
    return TierPrice._(
      known: true,
      free: o.isFree,
      fullCents: o.originalTotalCents!,
      nowCents: o.promoTotalCents!,
      pill: pill,
    );
  }

  final bool known;
  final bool free;
  final int fullCents;
  final int nowCents;

  /// "−$10" / "−30%"; null when nothing is taken off.
  final String? pill;

  bool get discounted =>
      known && fullCents > nowCents && (free || pill != null);
}

/// A fare with a strike drawn across [strike] of it (0..1).
class TierStruck extends StatelessWidget {
  const TierStruck(
    this.text, {
    super.key,
    this.size = 13,
    this.strike = 1,
    this.color = kTierGrey,
  });

  final String text;
  final double size;
  final double strike;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        Text(
          text,
          maxLines: 1,
          style: TextStyle(
            fontFamily: 'Poppins',
            color: color,
            fontSize: size,
            fontWeight: FontWeight.w600,
          ),
        ),
        Positioned.fill(
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: strike.clamp(0.0, 1.0),
              child: Container(
                height: 1.4,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Price option #2 (owner pick, 2026-12-13): the full fare small and
/// struck on top, the gold "−$10" pill and the new price under it. The
/// first time it shows, [intro] (0 → 1) draws the strike, counts the
/// price down and pops the pill; without it the block is at rest.
class TierPriceBlock extends StatelessWidget {
  const TierPriceBlock({
    super.key,
    required this.price,
    required this.freeLabel,
    this.intro,
    this.scale = 1.0,
  });

  final TierPrice price;
  final String freeLabel;
  final Animation<double>? intro;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final a = intro;
    if (a == null || !price.discounted) return _at(1);
    return AnimatedBuilder(animation: a, builder: (_, __) => _at(a.value));
  }

  Widget _at(double k) {
    final priceStyle = TextStyle(
      fontFamily: 'Poppins',
      color: Colors.white,
      fontSize: 23 * scale,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
      height: 1.15,
    );
    if (!price.known) {
      return Text('—',
          key: const ValueKey('tierPriceUnknown'), style: priceStyle);
    }
    if (!price.discounted) {
      return Text(tierMoney(price.nowCents),
          key: const ValueKey('tierPriceNow'), maxLines: 1, style: priceStyle);
    }
    final strike = (k / 0.35).clamp(0.0, 1.0);
    final count =
        Curves.easeOutCubic.transform(((k - 0.3) / 0.5).clamp(0.0, 1.0));
    final pop =
        Curves.easeOutBack.transform(((k - 0.55) / 0.45).clamp(0.0, 1.0));
    final shown = (price.fullCents +
            (price.nowCents - price.fullCents) * count)
        .round();
    final Widget now = price.free
        ? Opacity(
            opacity: pop.clamp(0.0, 1.0),
            child: Text(freeLabel,
                key: const ValueKey('tierPriceNow'),
                maxLines: 1,
                style: priceStyle.copyWith(color: kTierGold)),
          )
        : Text(tierMoney(shown),
            key: const ValueKey('tierPriceNow'),
            maxLines: 1,
            style: priceStyle);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        TierStruck(
          tierMoney(price.fullCents),
          key: const ValueKey('tierPriceStruck'),
          size: 13 * scale,
          strike: strike,
        ),
        SizedBox(height: 1 * scale),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (price.pill != null) ...[
              Opacity(
                opacity: pop.clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: 0.6 + 0.4 * pop,
                  child: Container(
                    key: const ValueKey('tierPricePill'),
                    padding: EdgeInsets.symmetric(
                        horizontal: 7 * scale, vertical: 2 * scale),
                    decoration: BoxDecoration(
                      color: kTierGold,
                      borderRadius: BorderRadius.circular(8 * scale),
                    ),
                    child: Text(
                      price.pill!,
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        color: Colors.black,
                        fontSize: 12 * scale,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(width: 7 * scale),
            ],
            now,
          ],
        ),
      ],
    );
  }
}

/// A row's price: the struck full fare small on top (real discount only),
/// the price under it.
class TierRowPrice extends StatelessWidget {
  const TierRowPrice({
    super.key,
    required this.price,
    required this.freeLabel,
    this.intro,
  });

  final TierPrice price;
  final String freeLabel;
  final Animation<double>? intro;

  @override
  Widget build(BuildContext context) {
    final a = intro;
    if (a == null || !price.discounted) return _at(1);
    return AnimatedBuilder(animation: a, builder: (_, __) => _at(a.value));
  }

  Widget _at(double k) {
    const style = TextStyle(
      fontFamily: 'Poppins',
      color: Colors.white,
      fontSize: 15.5,
      fontWeight: FontWeight.w700,
    );
    if (!price.known) return const Text('—', style: style);
    final now = price.free
        ? Text(freeLabel, style: style.copyWith(color: kTierGold))
        : Text(tierMoney(price.nowCents), maxLines: 1, style: style);
    if (!price.discounted) return now;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        TierStruck(
          tierMoney(price.fullCents),
          key: const ValueKey('tierRowStruck'),
          size: 11.5,
          strike: (k / 0.35).clamp(0.0, 1.0),
        ),
        now,
      ],
    );
  }
}

// ── Small parts ─────────────────────────────────────────────────────

class TierChip extends StatelessWidget {
  const TierChip({super.key, required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: kTierGold),
          const SizedBox(width: 5),
          Text(
            label,
            maxLines: 1,
            style: const TextStyle(
              fontFamily: 'Poppins',
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// "Ver detalles ›" — reopens the tier's page from the big card.
class TierSeeDetails extends StatelessWidget {
  const TierSeeDetails({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        key: const ValueKey('tierSeeDetails'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: const TextStyle(
                  fontFamily: 'Poppins',
                  color: kTierGold,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: kTierGold, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

/// The small gold "EXCLUSIVO" tag on the VIP row.
class TierExclusiveTag extends StatelessWidget {
  const TierExclusiveTag(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('tierExclusiveTag'),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: kTierGold.withValues(alpha: 0.8)),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontFamily: 'Poppins',
          color: kTierGold,
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

// ── The picked tier's card ──────────────────────────────────────────

BoxDecoration tierCardDecoration() => BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [kTierCardTop, kTierCardBottom],
      ),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: kTierGold.withValues(alpha: 0.65), width: 1.3),
    );

class TierBigCard extends StatelessWidget {
  const TierBigCard({
    super.key,
    required this.vip,
    required this.kicker,
    required this.title,
    required this.subtitle,
    required this.price,
    this.priceLines = const <Widget>[],
    required this.bottom,
    required this.car,
    this.showCar = true,
    this.bare = false,
  });

  final bool vip;

  /// "SELECCIONADO" / "EXCLUSIVO".
  final String kicker;

  /// The name (and Electric Pro's bolt), already styled.
  final Widget title;
  final String subtitle;
  final Widget price;

  /// Under the price: when it arrives, Cruise Cash.
  final List<Widget> priceLines;

  /// The chips and "Ver detalles".
  final Widget bottom;

  /// The side-view car; it fills the box it is given.
  final Widget car;
  final bool showCar;

  /// Content only — no background, border or glow (the page transition
  /// draws those itself while it grows).
  final bool bare;

  /// The name's size: 34, 28 for the long ones (Electric Pro).
  static double nameSize(String name) => name.length > 8 ? 28 : 34;

  static double carWidthFor(double cardWidth) =>
      cardWidth >= 358 ? 236 : 236 * cardWidth / 358;

  /// Where the car sits in a card of [card] size (it overhangs the right
  /// edge and is clipped by the card, as drawn).
  static Rect carRectIn(Size card) {
    final w = carWidthFor(card.width);
    return Rect.fromLTWH(card.width + 18 - w, 84, w, 96);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth.isFinite ? box.maxWidth : 358.0;
      final carRect = carRectIn(Size(w, kTierBigCardHeight));
      final content = Stack(
        children: [
          if (!bare)
            Positioned(
              right: -60,
              top: 40,
              child: TierGlow(
                  width: 320, height: 170, alpha: vip ? 0.30 : 0.18),
            ),
          if (showCar) Positioned.fromRect(rect: carRect, child: car),
          if (showCar && vip)
            Positioned(
              left: carRect.right - 46,
              top: 101,
              child: const TierGlow(
                  width: 46, height: 30, color: kTierGoldLight, alpha: 0.95),
            ),
          Positioned(
            left: 18,
            right: 18,
            top: 16,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        kicker,
                        maxLines: 1,
                        style: const TextStyle(
                          fontFamily: 'Poppins',
                          color: kTierGold,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 2.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: title,
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Poppins',
                          color: kTierGrey,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                // Never wider than ~60 % of the card: a long fare or line
                // scales down instead of pushing the name off it.
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: (w - 36) * 0.6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (final line in [price, ...priceLines])
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: line,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(left: 14, right: 14, bottom: 14, child: bottom),
        ],
      );
      if (bare) {
        return SizedBox(height: kTierBigCardHeight, child: content);
      }
      return Container(
        height: kTierBigCardHeight,
        clipBehavior: Clip.antiAlias,
        decoration: tierCardDecoration(),
        child: content,
      );
    });
  }
}

/// A tier that is not picked: small car, name over its wait, the price.
class TierListRow extends StatelessWidget {
  const TierListRow({
    super.key,
    required this.car,
    required this.title,
    this.line = '',
    required this.price,
    this.showCar = true,
  });

  final Widget car;
  final Widget title;
  final String line;
  final Widget price;
  final bool showCar;

  static Rect carRectIn(Size row) =>
      Rect.fromLTWH(6, (row.height - 30) / 2, 74, 30);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: kTierRowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            SizedBox(width: 74, height: 30, child: showCar ? car : null),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  if (line.isNotEmpty)
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Poppins',
                        color: kTierGrey,
                        fontSize: 12.5,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            price,
          ],
        ),
      ),
    );
  }
}

// ── Facts ───────────────────────────────────────────────────────────

@immutable
class TierSpec {
  const TierSpec(this.icon, this.title, this.sub);

  final IconData icon;
  final String title;
  final String sub;
}

/// The page's specs, from the code only (see tier_page_strings.dart).
List<TierSpec> tierSpecs(S s, String optionId, int capacity) {
  final seats = TierSpec(Icons.airline_seat_recline_extra_rounded,
      s.tierSeats(capacity), s.tierSpecCapacity);
  final wait = TierSpec(Icons.hourglass_bottom_rounded,
      s.tierFreeWait(tierFreeWaitMinutes(optionId)), s.tierSpecWaitTime);
  switch (optionId) {
    case 'suburban':
      return [
        seats,
        TierSpec(Icons.luggage_rounded, s.tierSpecLargeBags, s.tierSpecCargo),
        TierSpec(Icons.verified_rounded, s.tierSpecChauffeur,
            s.tierSpecChauffeurSub),
        wait,
      ];
    case 'suv_xl':
      return [
        seats,
        TierSpec(Icons.luggage_rounded, s.tierSpecXlLuggage, s.tierSpecCargo),
        TierSpec(
            Icons.ac_unit_rounded, s.tierSpecClimate, s.tierSpecClimateSub),
        wait,
      ];
    case 'electric_pro':
      return [
        seats,
        TierSpec(Icons.eco_rounded, s.tierSpecZeroEmissions,
            s.tierSpecAllElectric),
        TierSpec(Icons.volume_off_rounded, s.tierSpecQuiet, s.tierSpecQuietSub),
        wait,
      ];
    case 'camry':
      return [
        seats,
        TierSpec(
            Icons.ac_unit_rounded, s.tierSpecClimate, s.tierSpecClimateSub),
        TierSpec(Icons.power_rounded, s.tierSpecCharger, s.tierSpecChargerSub),
        wait,
      ];
    default:
      return [
        seats,
        TierSpec(Icons.event_available_rounded, s.tierSpecYear,
            s.tierSpecModelYear),
        TierSpec(Icons.shield_rounded, s.tierSpecCleanSafe, s.tierSpecEfficient),
        wait,
      ];
  }
}

/// The VIP's photo from above (only VIP has one): the Suburban in
/// How far VIP's top-view SUV hangs below the specs on its page.
const double _kVipCarOverhang = 24;

/// suburban.png, cropped to the car. Takes the height it is given.
class TierTopViewCar extends StatelessWidget {
  const TierTopViewCar({super.key});

  static const String asset = 'assets/images/suburban.png';
  static const Size _image = Size(940, 788);
  static const Rect _crop = Rect.fromLTWH(300, 40, 340, 710);

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final h = box.maxHeight.isFinite ? box.maxHeight : 384.0;
      final s = h / _crop.height;
      return SizedBox(
        width: _crop.width * s,
        height: h,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 0,
            minHeight: 0,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Transform.translate(
              offset: Offset(-_crop.left * s, -_crop.top * s),
              child: Image.asset(
                asset,
                width: _image.width * s,
                height: _image.height * s,
                fit: BoxFit.fill,
                filterQuality: FilterQuality.high,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
    });
  }
}

// ── The route card on the page ──────────────────────────────────────

/// This booking's route, as the choose-car map draws it.
@immutable
class TierRouteData {
  const TierRouteData({
    required this.points,
    required this.pickup,
    required this.dropoff,
    this.stop,
    required this.pickupLabel,
    required this.dropoffLabel,
    this.pickupDoorText = '',
    this.etaMinutes,
    this.pickupPin,
    this.dropoffPin,
  });

  /// The route already loaded for the choose-car map (no new request).
  final List<LatLng> points;
  final LatLng pickup;
  final LatLng dropoff;
  final LatLng? stop;
  final String pickupLabel;
  final String dropoffLabel;
  final String pickupDoorText;
  final String? etaMinutes;

  /// The choose-car map's own pin bitmaps (pins on their chevrons).
  final Uint8List? pickupPin;
  final Uint8List? dropoffPin;
}

/// A small map of the booking: the choose-car map's line, pins and labels
/// SCALED to the card (owner 2026-12-13: at full size they looked "ultra
/// grande" — pins ×0.30, labels ×0.68).
///
/// Never a second live Mapbox map (two surfaces close the app on iOS).
/// The line, pins and labels are drawn here from the geometry the booking
/// already has; under them, the streets are ONE Mapbox static image at the
/// same camera, without overlays — the same URL for every open of the
/// booking, so the image cache serves it after the first (static images
/// cost money; never one per frame).
class TierRouteCard extends StatelessWidget {
  const TierRouteCard({
    super.key,
    required this.data,
    required this.pickupText,
    required this.dropoffText,
    this.revealLabels = true,
    this.loadStreets = true,
  });

  final TierRouteData data;
  final String pickupText;
  final String dropoffText;
  final bool revealLabels;

  /// Off in tests and wherever the streets image must not be bought.
  final bool loadStreets;

  static const double pinScale = 0.30;
  static const double labelScale = 0.68;
  static const Color _navy = Color(0xFF0E1526);

  /// The streets image for a camera — dark style, no overlays, no logo.
  static String streetsUrl(LatLng center, double zoom, int w, int h) =>
      'https://api.mapbox.com/styles/v1/mapbox/dark-v11/static/'
      '${center.longitude.toStringAsFixed(5)},'
      '${center.latitude.toStringAsFixed(5)},'
      '${zoom.toStringAsFixed(2)},0/${w}x$h@2x'
      '?logo=false&attribution=false'
      '&access_token=${MapboxConfig.accessToken}';

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _navy,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: LayoutBuilder(builder: (context, box) {
        final size = cardSize(box);
        if (!size.width.isFinite ||
            !size.height.isFinite ||
            size.width < 40 ||
            size.height < 40) {
          return const SizedBox.shrink();
        }
        return _map(size);
      }),
    );
  }

  static List<LatLng> _line(TierRouteData d) => d.points.length >= 2
      ? d.points
      : [d.pickup, if (d.stop != null) d.stop!, d.dropoff];

  /// The flat, north-up camera of a card of [size]: the whole route with
  /// room for the pins and their labels. Rounded the way the streets URL
  /// carries it, so the image and the drawn line agree to the pixel.
  static ({LatLng center, double zoom})? cameraFor(
      TierRouteData d, Size size) {
    final side = math.min(56.0, size.width * 0.16);
    final cam = FlatMapProjection.fitFlat(
      points: [..._line(d), d.pickup, d.dropoff, if (d.stop != null) d.stop!],
      viewport: size,
      top: 34,
      bottom: 22,
      left: side,
      right: side,
      maxZoom: 16,
    );
    if (cam == null) return null;
    return (
      center: LatLng(
        double.parse(cam.center.latitude.toStringAsFixed(5)),
        double.parse(cam.center.longitude.toStringAsFixed(5)),
      ),
      zoom: double.parse(cam.zoom.toStringAsFixed(2)),
    );
  }

  /// The card's size as it lays out (whole points).
  static Size cardSize(BoxConstraints box) =>
      Size(box.maxWidth.floorToDouble(), box.maxHeight.floorToDouble());

  Widget _map(Size size) {
    final d = data;
    final line = _line(d);
    final cam = cameraFor(d, size);
    if (cam == null) return const SizedBox.shrink();
    final center = cam.center;
    final zoom = cam.zoom;
    Offset at(LatLng p) =>
        FlatMapProjection.screenOffsetFlat(
          target: p,
          cameraCenter: center,
          zoom: zoom,
          bearingDeg: 0,
          pitchDeg: 0,
          viewport: size,
        ) ??
        Offset(size.width / 2, size.height / 2);

    final pts = [for (final p in line) at(p)];
    final a = at(d.pickup);
    final b = at(d.dropoff);
    final stop = d.stop == null ? null : at(d.stop!);

    // Label geometry of the full map (13 half pin, 37 head lift), scaled
    // with the pins.
    const k = pinScale / 0.65;
    const halfPin = 13 * k;
    const headLift = 37 * k;
    const lh = AnimatedMapLabel.height * labelScale;
    Widget label(Offset pin, Widget child, {required double estWidth}) {
      final roomRight = size.width - (pin.dx + halfPin + 4);
      final roomLeft = pin.dx - halfPin - 4;
      final right = roomRight >= estWidth || roomRight >= roomLeft;
      final top =
          (pin.dy - headLift - lh / 2).clamp(4.0, size.height - lh - 4);
      return Positioned(
        left: right ? pin.dx + halfPin + 4 : null,
        right: right ? null : size.width - (pin.dx - halfPin - 4),
        top: top,
        child: Transform.scale(
          scale: labelScale,
          alignment: right ? Alignment.topLeft : Alignment.topRight,
          child: child,
        ),
      );
    }

    final labelWidth = (AnimatedMapLabel.maxTextWidth + 35) * labelScale;
    final token = MapboxConfig.accessToken;
    return Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        if (loadStreets && token.isNotEmpty)
          Positioned(
            left: 0,
            top: 0,
            width: size.width,
            height: size.height,
            // The static style is factory grey; the live map wears navy.
            child: ColorFiltered(
              colorFilter:
                  const ColorFilter.matrix(kTierNavyStreets),
              child: Image.network(
                streetsUrl(
                    center, zoom, size.width.toInt(), size.height.toInt()),
                fit: BoxFit.fill,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                frameBuilder: (_, child, frame, sync) => AnimatedOpacity(
                  opacity: sync || frame != null ? 1 : 0,
                  duration: const Duration(milliseconds: 300),
                  child: child,
                ),
              ),
            ),
          ),
        // Same veil as StaticRoutePreview, under the line.
        Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
                color: const Color(0xFF0A1128).withValues(alpha: 0.30)),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: _RoutePainter(pts)),
          ),
        ),
        if (stop != null)
          Positioned(
            left: stop.dx - 5,
            top: stop.dy - 5,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF0A1128),
                border: Border.all(color: kTierGold, width: 2.2),
              ),
            ),
          ),
        _pin(a, d.pickupPin, kTierGold),
        _pin(b, d.dropoffPin, Colors.white),
        label(
          a,
          AnimatedMapLabel(
            kind: MapLabelKind.pickup,
            address: d.pickupLabel,
            pickupText: pickupText,
            dropoffText: dropoffText,
            doorText: d.pickupDoorText,
            visible: revealLabels,
          ),
          estWidth: labelWidth,
        ),
        label(
          b,
          AnimatedMapLabel(
            kind: MapLabelKind.dropoff,
            address: d.dropoffLabel,
            pickupText: pickupText,
            dropoffText: dropoffText,
            visible: revealLabels,
            alignEnd: b.dx > size.width / 2,
            etaMinutes: d.etaMinutes,
          ),
          estWidth: labelWidth + (d.etaMinutes != null ? 38 * labelScale : 0),
        ),
      ],
    );
  }

  /// The map's pin bitmap, centred on the spot ([pinScale] of its pixels);
  /// a plain ring while the bitmap is not there.
  Widget _pin(Offset at, Uint8List? bytes, Color ring) {
    return Positioned(
      left: at.dx,
      top: at.dy,
      child: SizedBox(
        width: 0,
        height: 0,
        child: OverflowBox(
          minWidth: 0,
          minHeight: 0,
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: bytes != null
              ? Image.memory(
                  bytes,
                  scale: 1 / pinScale,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.high,
                )
              : Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF0A1128),
                    border: Border.all(color: ring, width: 3),
                  ),
                ),
        ),
      ),
    );
  }
}

class _RoutePainter extends CustomPainter {
  _RoutePainter(this.pts);

  final List<Offset> pts;

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, stroke(const Color(0x990A1128), 5));
    canvas.drawPath(path, stroke(kTierRouteGold, 2.5));
  }

  @override
  bool shouldRepaint(_RoutePainter old) => !_same(old.pts, pts);

  static bool _same(List<Offset> a, List<Offset> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

// ── The page and the transition into it ─────────────────────────────

/// Where the page puts things, from the screen alone — so the car can
/// fly to its place before the page has laid out.
@immutable
class TierPageGeometry {
  const TierPageGeometry(this.size, this.padding);

  final Size size;
  final EdgeInsets padding;

  double get headerTop => padding.top + 6;
  double get carTop => headerTop + 44 + 6;
  double get carHeight => math.min(150.0, (size.width - 32) * 0.40);

  /// The side car's place at the top of the page (every tier but VIP).
  Rect get carRect => Rect.fromLTWH(16, carTop, size.width - 32, carHeight);

  double get bottomGap => math.max(padding.bottom, 12) + 12;
}

/// The page of one tier ("Conoce VIP", "Conoce Premium" …) at [t] of the
/// transition that grows it out of [origin] — the big card ([fromCard])
/// or the row that was tapped. 0 = the card/row, 1 = the page open.
/// Back runs the same transition the other way, into the big card.
class TierShowcaseMorph extends StatelessWidget {
  const TierShowcaseMorph({
    super.key,
    required this.t,
    required this.origin,
    required this.fromCard,
    required this.originContent,
    required this.car,
    required this.vip,
    required this.header,
    required this.kicker,
    required this.title,
    required this.subtitle,
    required this.specs,
    required this.price,
    this.priceCaption,
    required this.selectLabel,
    this.mapCard,
    this.onBack,
    this.onSelect,
    this.interactive = false,
    this.backLabel = 'Back',
  });

  final double t;
  final Rect origin;
  final bool fromCard;

  /// The card's / row's own content (no car, no background), faded out
  /// as it grows.
  final Widget originContent;

  /// The side-view car (fills the box it is given).
  final Widget car;
  final bool vip;
  final String header;
  final String kicker;
  final String title;
  final String subtitle;
  final List<TierSpec> specs;
  final Widget price;
  final String? priceCaption;
  final String selectLabel;
  final Widget? mapCard;
  final VoidCallback? onBack;
  final VoidCallback? onSelect;
  final bool interactive;
  final String backLabel;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.maybeOf(context)?.padding ?? EdgeInsets.zero;
    return LayoutBuilder(builder: (context, box) {
      final size = box.biggest;
      final g = TierPageGeometry(size, padding);
      final e = _ease(_seg(t, 0, 0.55));
      final r = Rect.lerp(origin, Offset.zero & size, e)!;
      final radius = ui.lerpDouble(fromCard ? 22 : 18, 0, e)!;
      final cardOut = 1 - _seg(t, 0.0, 0.26);
      final top = Color.lerp(fromCard ? kTierCardTop : neuBase, kTierPageBg, e)!;
      final bottom =
          Color.lerp(fromCard ? kTierCardBottom : neuBase, kTierPageBg, e)!;

      final carFrom = (fromCard
              ? TierBigCard.carRectIn(origin.size)
              : TierListRow.carRectIn(origin.size))
          .shift(origin.topLeft);
      final Widget flyingCar;
      if (vip) {
        // The side SUV drives off to the right; its photo from above
        // slides in on the page.
        final drive = Curves.easeInCubic.transform(_seg(t, 0.0, 0.45));
        final rect = carFrom.translate(260 * drive, fromCard ? 40 * e : 0);
        flyingCar = Positioned.fromRect(
          rect: rect.shift(-r.topLeft),
          child: Opacity(
            opacity: 1 - _seg(t, 0.25, 0.45),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(child: car),
                Positioned(
                  right: 0,
                  top: rect.height * 0.18,
                  child: TierGlow(
                    width: rect.width * 0.2,
                    height: rect.height * 0.31,
                    color: kTierGoldLight,
                    alpha: 0.95,
                  ),
                ),
              ],
            ),
          ),
        );
      } else {
        // Every other tier: its car flies to the top of the page, and the
        // title comes in once it has passed (Premium proposal frames).
        final f = _ease(_seg(t, 0.02, 0.50));
        final rect = Rect.lerp(carFrom, g.carRect, f)!;
        flyingCar =
            Positioned.fromRect(rect: rect.shift(-r.topLeft), child: car);
      }

      return Stack(
        children: [
          Positioned.fill(
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.55 * e)),
          ),
          Positioned.fromRect(
            rect: r,
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [top, bottom],
                ),
                borderRadius: BorderRadius.circular(radius),
                border: fromCard
                    ? Border.all(
                        color: kTierGold.withValues(alpha: 0.65 * (1 - e)),
                        width: 1.3)
                    : null,
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (fromCard)
                    Positioned(
                      right: -60,
                      top: 40,
                      child: Opacity(
                        opacity: cardOut,
                        child: TierGlow(
                            width: 320, height: 170, alpha: vip ? 0.30 : 0.18),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    top: (fromCard ? 30 : 12) * e,
                    width: origin.width,
                    height: origin.height,
                    child: IgnorePointer(
                      child: Opacity(opacity: cardOut, child: originContent),
                    ),
                  ),
                  Positioned(
                    left: -r.left,
                    top: -r.top,
                    width: size.width,
                    height: size.height,
                    child: IgnorePointer(
                      ignoring: !interactive,
                      child: _page(g),
                    ),
                  ),
                  flyingCar,
                ],
              ),
            ),
          ),
        ],
      );
    });
  }

  Widget _circleBtn(VoidCallback? onTap) => Semantics(
        button: true,
        label: backLabel,
        child: GestureDetector(
          key: const ValueKey('tierPageBack'),
          onTap: onTap,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: const Color(0xCC15151C),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              boxShadow: const [
                BoxShadow(
                    color: Colors.black54, blurRadius: 10, offset: Offset(0, 3)),
              ],
            ),
            child: const Icon(Icons.arrow_back_rounded,
                color: Colors.white, size: 22),
          ),
        ),
      );

  Widget _goldButton() => GestureDetector(
        key: const ValueKey('tierPageSelect'),
        onTap: onSelect,
        child: Container(
          height: 56,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [kTierGoldLight, kTierGold]),
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: kTierGold.withValues(alpha: 0.30),
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              selectLabel,
              maxLines: 1,
              style: const TextStyle(
                fontFamily: 'Poppins',
                color: Colors.black,
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      );

  Widget _specVip(int i, TierSpec s) {
    final p = _out(_seg(t, 0.30 + 0.05 * i, 0.62 + 0.05 * i));
    return _fade(
      p,
      18 * (1 - p),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: kTierWell,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
              ),
              child: Icon(s.icon, color: kTierGold, size: 23),
            ),
            const SizedBox(width: 14),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                  Text(s.sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontFamily: 'Poppins',
                          color: kTierGrey,
                          fontSize: 12.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _specCell(int i, TierSpec s) {
    final p = _out(_seg(t, 0.46 + 0.05 * i, 0.74 + 0.05 * i));
    return _fade(
      p,
      18 * (1 - p),
      Container(
        height: 57,
        padding: const EdgeInsets.only(left: 10, right: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF131318),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Row(
          children: [
            Container(
              width: 37,
              height: 37,
              decoration: BoxDecoration(
                color: kTierWell,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(s.icon, color: kTierGold, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(s.title,
                        maxLines: 1,
                        style: const TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700)),
                  ),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(s.sub,
                        maxLines: 1,
                        style: const TextStyle(
                            fontFamily: 'Poppins',
                            color: kTierGrey,
                            fontSize: 12)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _titleBlock({required double titleSize}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          kicker,
          style: const TextStyle(
            fontFamily: 'Poppins',
            color: kTierGold,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 2.4,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          title,
          style: TextStyle(
            fontFamily: 'Poppins',
            color: Colors.white,
            fontSize: titleSize,
            fontWeight: FontWeight.w800,
            height: 1.02,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
              fontFamily: 'Poppins', color: kTierGrey, fontSize: 15),
        ),
      ],
    );
  }

  Widget _mapArea(double mapIn) {
    final card = mapCard;
    if (card == null) return const SizedBox.shrink();
    return _fade(
      mapIn,
      26 * (1 - mapIn),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: LayoutBuilder(builder: (context, box) {
          // A short phone gives the map what is left; under ~90 pt it is
          // no map at all, so it steps aside.
          final h = math.min(196.0, box.maxHeight);
          if (h < 90) return const SizedBox.shrink();
          return Align(
            alignment: Alignment.topCenter,
            child: SizedBox(height: h, width: box.maxWidth, child: card),
          );
        }),
      ),
    );
  }

  Widget _bar(double barIn) {
    return _fade(
      barIn,
      30 * (1 - barIn),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          children: [
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                price,
                if (priceCaption != null)
                  Text(
                    priceCaption!,
                    style: const TextStyle(
                        fontFamily: 'Poppins', color: kTierGrey, fontSize: 12.5),
                  ),
              ],
            ),
            const SizedBox(width: 18),
            Expanded(child: _goldButton()),
          ],
        ),
      ),
    );
  }

  Widget _page(TierPageGeometry g) {
    final topIn = _out(_seg(t, 0.24, 0.64));
    // VIP: the drawing's timing (its side car drives off while the title
    // comes in). The others: the title waits for the flying car to pass.
    final pageIn = vip
        ? _out(_seg(t, 0.20, 0.62))
        : _out(_seg(t, 0.40, 0.74));
    final mapIn = vip
        ? _out(_seg(t, 0.50, 0.90))
        : _out(_seg(t, 0.60, 0.95));
    final barIn = vip
        ? _out(_seg(t, 0.44, 0.82))
        : _out(_seg(t, 0.52, 0.88));
    final carIn = vip
        ? _out(_seg(t, 0.16, 0.72))
        : _out(_seg(t, 0.30, 0.70));

    final headerRow = _fade(
      topIn,
      -10 * (1 - topIn),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              _circleBtn(onBack),
              Expanded(
                child: Center(
                  child: Text(
                    header,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Poppins',
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 44),
            ],
          ),
        ),
      ),
    );

    if (vip) {
      final narrow = math.min(1.0, g.size.width / 390);
      return Stack(
        children: [
          Positioned(
            right: -120 - 140 * (1 - carIn),
            top: g.headerTop + 120,
            child: Opacity(
              opacity: carIn,
              child: const TierGlow(width: 330, height: 420, alpha: 0.20),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: g.headerTop),
              headerRow,
              const SizedBox(height: 10),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    right: -50 - 170 * (1 - carIn),
                    top: 0,
                    bottom: -_kVipCarOverhang,
                    child: Opacity(
                      opacity: carIn,
                      child: Transform.scale(
                        scale: narrow,
                        alignment: Alignment.topRight,
                        child: const TierTopViewCar(),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 24, right: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _fade(pageIn, 16 * (1 - pageIn),
                            _titleBlock(titleSize: 36)),
                        const SizedBox(height: 16),
                        for (var i = 0; i < specs.length; i++)
                          _specVip(i, specs[i]),
                      ],
                    ),
                  ),
                ],
              ),
              // The SUV hangs [_kVipCarOverhang] below the specs: the map
              // starts past it, never over its rear (owner 2026-12-15, "el
              // mapa pega del carro"). A short phone takes it from the map.
              const SizedBox(height: _kVipCarOverhang + 18),
              Expanded(child: _mapArea(mapIn)),
              const SizedBox(height: 12),
              _bar(barIn),
              SizedBox(height: g.bottomGap),
            ],
          ),
        ],
      );
    }

    final rows = <Widget>[];
    for (var i = 0; i < specs.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 11));
      rows.add(Row(
        children: [
          Expanded(child: _specCell(i, specs[i])),
          const SizedBox(width: 11),
          Expanded(
            child: i + 1 < specs.length
                ? _specCell(i + 1, specs[i + 1])
                : const SizedBox.shrink(),
          ),
        ],
      ));
    }
    return Stack(
      children: [
        Positioned(
          left: g.carRect.left - 20,
          right: 0,
          top: g.carRect.top - 40,
          height: g.carRect.height + 80,
          child: Opacity(
            opacity: carIn,
            child: const TierGlow(width: double.infinity, height: double.infinity, alpha: 0.16),
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: g.headerTop),
            headerRow,
            // The car's slot — the transition draws the car here.
            SizedBox(height: 6 + g.carHeight + 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: _fade(
                  pageIn, 16 * (1 - pageIn), _titleBlock(titleSize: 34)),
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: rows),
            ),
            const SizedBox(height: 14),
            Expanded(child: _mapArea(mapIn)),
            const SizedBox(height: 12),
            _bar(barIn),
            SizedBox(height: g.bottomGap),
          ],
        ),
      ],
    );
  }
}
