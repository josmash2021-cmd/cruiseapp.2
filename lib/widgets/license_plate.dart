import 'package:flutter/material.dart';

/// The driver's plate drawn as a plate (owner 2026-12-11, option B of
/// https://claude.ai/artifact/Dzz6zYaoXoyrQh6Qvy1CSQ): white, a frame, the
/// state on top and the number big, so the rider matches it on the street.
///
/// Florida and Alabama get their own colours (owner: "diseño de placa de
/// Florida para los drivers de Florida, de Alabama para los de Alabama"):
/// a simplified look in the state's colours, never a copy of the official
/// artwork. Any other state, or none known, is the plain plate with
/// [label] on top.
class LicensePlate extends StatelessWidget {
  const LicensePlate({
    super.key,
    required this.plate,
    this.state = '',
    this.label = 'PLACA',
    this.width = 96,
  });

  /// As the driver registered it.
  final String plate;

  /// The two letters of the state the plate is from ("FL", "AL"…).
  final String state;

  /// Shown on top when the state has no design of its own.
  final String label;
  final double width;

  static const _fl = _PlateLook(
    name: 'FLORIDA',
    frame: Color(0xFF1E7B3C),
    title: Color(0xFF1E7B3C),
    number: Color(0xFF16632F),
    mark: _PlateMark.orange,
  );

  static const _al = _PlateLook(
    name: 'ALABAMA',
    frame: Color(0xFF1B2A55),
    title: Color(0xFFB3261E),
    number: Color(0xFF1B2A55),
    mark: _PlateMark.star,
  );

  /// The look for [state]; null = the plain plate.
  static _PlateLook? _lookFor(String state) {
    switch (state.trim().toUpperCase()) {
      case 'FL':
        return _fl;
      case 'AL':
        return _al;
    }
    return null;
  }

  /// The state's name on the plate, or null when it is the plain one.
  static String? stateTitle(String state) => _lookFor(state)?.name;

  @override
  Widget build(BuildContext context) {
    final look = _lookFor(state);
    final frame = look?.frame ?? const Color(0xFF0A1128);
    final title = look?.name ?? label;
    final titleColor = look?.title ?? const Color(0xFF6B7280);
    final numberColor = look?.number ?? const Color(0xFF0A1128);
    return Container(
      key: ValueKey('license-plate-${look?.name ?? 'plain'}'),
      width: width,
      padding: const EdgeInsets.fromLTRB(6, 3, 6, 5),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: frame, width: 1.6),
        boxShadow: const [
          BoxShadow(color: Color(0x55000000), blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (look?.mark == _PlateMark.orange) ...[
                const _Orange(),
                const SizedBox(width: 3),
              ] else if (look?.mark == _PlateMark.star) ...[
                Icon(Icons.star_rounded, size: 8, color: titleColor),
                const SizedBox(width: 2),
              ],
              Text(
                title,
                style: TextStyle(
                  color: titleColor,
                  fontSize: 7.5,
                  height: 1.1,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                ),
              ),
            ],
          ),
          const SizedBox(height: 1),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              plate.trim().toUpperCase(),
              maxLines: 1,
              style: TextStyle(
                color: numberColor,
                fontSize: 17,
                height: 1.05,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _PlateMark { orange, star }

class _PlateLook {
  const _PlateLook({
    required this.name,
    required this.frame,
    required this.title,
    required this.number,
    required this.mark,
  });

  final String name;
  final Color frame;
  final Color title;
  final Color number;
  final _PlateMark mark;
}

/// Florida's orange, small: a round fruit with a leaf.
class _Orange extends StatelessWidget {
  const _Orange();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 8,
      height: 8,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            top: 1,
            child: Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: Alignment(-0.3, -0.3),
                  colors: [Color(0xFFFFB347), Color(0xFFF08A1C)],
                ),
              ),
            ),
          ),
          Positioned(
            left: 4,
            top: -1,
            child: Transform.rotate(
              angle: -0.6,
              child: Container(
                width: 4,
                height: 2.2,
                decoration: BoxDecoration(
                  color: const Color(0xFF2E8B3E),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
