import 'package:flutter/material.dart';

import '../../utils/place_label.dart';

/// Tier for the map label — drives the icon + the prominent "RECOGIDA"
/// or "DESTINO" kind text.
enum MapLabelKind { pickup, dropoff }

/// Floating pill label that sits beside a pickup/dropoff pin: a gold icon
/// chip, the kind (RECOGIDA / DESTINO, «· ENTRADA» at a business door), the
/// place's name large and its street under it (owner 2026-12-10, option 2:
/// the old one-line address was cut at "Crunch Fitness - Halla…").
///
/// It slides out of its pin once the pin has stuck into the map — no 3D
/// tilt, no breathing glow.
class AnimatedMapLabel extends StatefulWidget {
  final MapLabelKind kind;
  final String address;
  final String pickupText;
  final String dropoffText;
  final bool visible;
  final bool alignEnd;
  final int revealDelayMs;

  /// The word after the kind at a business's door: «ENTRADA». Empty = none.
  final String doorText;

  /// Trip minutes (pickup → dropoff) shown as a gold box GLUED to the
  /// pill's right edge — e.g. "11" renders as a stacked 11 / MIN chip.
  /// Null hides the box entirely (pickup label, or route not loaded yet).
  final String? etaMinutes;

  const AnimatedMapLabel({
    super.key,
    required this.kind,
    required this.address,
    required this.pickupText,
    required this.dropoffText,
    required this.visible,
    this.alignEnd = false,
    this.revealDelayMs = 0,
    this.doorText = '',
    this.etaMinutes,
  });

  /// Size the positioning math in ride_request_widgets plans for.
  static const double height = 46;
  static const double maxTextWidth = 170;

  @override
  State<AnimatedMapLabel> createState() => _AnimatedMapLabelState();
}

class _AnimatedMapLabelState extends State<AnimatedMapLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entryCtl;
  bool _queuedShow = false;

  static const _gold = Color(0xFFE8C547);

  @override
  void initState() {
    super.initState();
    _entryCtl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    if (widget.visible) _scheduleReveal();
  }

  @override
  void didUpdateWidget(covariant AnimatedMapLabel old) {
    super.didUpdateWidget(old);
    if (widget.visible && !old.visible && !_queuedShow) {
      _scheduleReveal();
    } else if (!widget.visible && old.visible) {
      _queuedShow = false;
      _entryCtl.reverse();
    }
  }

  void _scheduleReveal() {
    _queuedShow = true;
    if (widget.revealDelayMs <= 0) {
      _entryCtl.forward();
      return;
    }
    Future.delayed(Duration(milliseconds: widget.revealDelayMs), () {
      if (mounted && widget.visible) _entryCtl.forward();
    });
  }

  @override
  void dispose() {
    _entryCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isPickup = widget.kind == MapLabelKind.pickup;
    final kindText = isPickup ? widget.pickupText : widget.dropoffText;
    final icon = isPickup ? Icons.place_rounded : Icons.flag_rounded;
    final lines = mapLabelLines(widget.address);
    final door = lines.named && widget.doorText.isNotEmpty
        ? ' · ${widget.doorText}'
        : '';

    return AnimatedBuilder(
      animation: _entryCtl,
      builder: (_, child) {
        final t = Curves.easeOutCubic.transform(_entryCtl.value);
        // Out of its pin: a label on the pin's left slides in leftward.
        final dir = widget.alignEnd ? 1.0 : -1.0;
        return Opacity(
          opacity: _entryCtl.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(dir * 10 * (1 - t), 0),
            child: child,
          ),
        );
      },
      child: _pill('$kindText$door', lines.title, lines.subtitle, icon),
    );
  }

  Widget _pill(String kind, String title, String subtitle, IconData icon) {
    final eta = widget.etaMinutes;
    return Container(
      decoration: BoxDecoration(
        // Pure black per the 2026-04-27 spec — was navy (0xF50F1120).
        color: Colors.black,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _gold.withValues(alpha: 0.35),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
          BoxShadow(
            color: _gold.withValues(alpha: 0.14),
            blurRadius: 24,
          ),
        ],
      ),
      // Clip so the gold ETA section's corners follow the pill's radius —
      // it must read as one piece ("pegado"), not a floating chip.
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 5, 10, 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Gold icon chip
                    Container(
                      width: 19,
                      height: 19,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFFF5DC7A), Color(0xFFD4A800)],
                        ),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      alignment: Alignment.center,
                      child: Icon(icon, color: Colors.black, size: 11),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                          maxWidth: AnimatedMapLabel.maxTextWidth),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            kind,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Poppins',
                              color: _gold,
                              fontSize: 7.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                              height: 1.0,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Poppins',
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              height: 1.15,
                            ),
                          ),
                          if (subtitle.isNotEmpty)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                color: Colors.white.withValues(alpha: 0.55),
                                fontSize: 9.5,
                                fontWeight: FontWeight.w500,
                                height: 1.2,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Trip-minutes box, full pill height, flush on the right.
              if (eta != null)
                Container(
                  constraints: const BoxConstraints(minWidth: 32),
                  padding: const EdgeInsets.symmetric(horizontal: 7),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFFF5DC7A), Color(0xFFD4A800)],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        eta,
                        maxLines: 1,
                        style: const TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.black,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          height: 1.0,
                        ),
                      ),
                      const Text(
                        'MIN',
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.black,
                          fontSize: 6.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
