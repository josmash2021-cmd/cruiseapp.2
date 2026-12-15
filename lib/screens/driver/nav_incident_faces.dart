import 'package:flutter/material.dart';

import '../../map/nav_incident_badge.dart';
import '../../map/nav_incidents.dart';

/// The faces the navigation panel turns into for an incident on the route
/// (owner 2026-12-14: "el panel de abajo se transforma en el aviso",
/// drawing https://claude.ai/artifact/UGbzFQrRvTbcPANofmB7e7, and the
/// "Evitar" flow https://claude.ai/artifact/YMCx5PLTySpygTJKRV4LCJ). Each
/// one replaces the closed panel's row ("4 min · 1.3 mi · Dejar a María")
/// and the panel morphs between them (NavTripPanel.notice). Every face has
/// its own key, so the panel cross-fades when the face changes and only
/// re-lays the text when its words do.

const Color _gold = Color(0xFFE8C547);
const Color _green = Color(0xFF34C759);
const double _tile = 52;

TextStyle get _titleStyle => const TextStyle(
      color: Colors.white,
      fontSize: 19,
      fontWeight: FontWeight.w700,
      height: 1.2,
    );

TextStyle get _subStyle => TextStyle(
      color: Colors.white.withValues(alpha: 0.7),
      fontSize: 14.5,
      height: 1.25,
    );

Widget _tileBox(Color color, Widget child) => Container(
      width: _tile,
      height: _tile,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(16),
      ),
      alignment: Alignment.center,
      child: child,
    );

Widget _lines(String title, String sub) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: _titleStyle),
        if (sub.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(sub,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: _subStyle),
        ],
      ],
    );

/// "Accidente a 0.1 mi · 1 carril cerrado" with the gold "Evitar −2 min"
/// when a faster way around exists ([avoidMinutes] non-null).
class NavIncidentFace extends StatelessWidget {
  const NavIncidentFace({
    super.key,
    required this.kind,
    required this.title,
    required this.detail,
    required this.avoidLabel,
    this.avoidSemantics,
    this.avoidMinutes,
    this.onAvoid,
  });

  final NavIncidentKind kind;
  final String title;
  final String detail;
  final String avoidLabel;
  final String? avoidSemantics;
  final int? avoidMinutes;
  final VoidCallback? onAvoid;

  @override
  Widget build(BuildContext context) {
    final mins = avoidMinutes;
    return Row(
      children: [
        _tileBox(
          NavIncidentBadge.colorOf(kind),
          Icon(NavIncidentBadge.iconOf(kind), color: Colors.white, size: 30),
        ),
        const SizedBox(width: 12),
        Expanded(child: _lines(title, detail)),
        AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          child: mins == null || onAvoid == null
              ? const SizedBox(height: _tile)
              : Padding(
                  padding: const EdgeInsets.only(left: 10),
                  child: _AvoidButton(
                    label: avoidLabel,
                    minutes: mins,
                    semantics: avoidSemantics,
                    onTap: onAvoid!,
                  ),
                ),
        ),
      ],
    );
  }
}

class _AvoidButton extends StatefulWidget {
  const _AvoidButton({
    required this.label,
    required this.minutes,
    required this.onTap,
    this.semantics,
  });

  final String label;
  final int minutes;
  final String? semantics;
  final VoidCallback onTap;

  @override
  State<_AvoidButton> createState() => _AvoidButtonState();
}

class _AvoidButtonState extends State<_AvoidButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.semantics,
      child: GestureDetector(
        key: const ValueKey('nav-incident-avoid'),
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.93 : 1.0,
          duration: const Duration(milliseconds: 90),
          child: Container(
            width: 78,
            height: 58,
            decoration: BoxDecoration(
              color: _down ? const Color(0xFFC9A93A) : _gold,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  widget.label,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    height: 1.15,
                  ),
                ),
                Text(
                  '−${widget.minutes} min',
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The question after "Evitar": "Ruta nueva · 8 min / Ahorras 2 min · evita
/// el accidente", "Seguir igual" (its fill drains with [remaining], 1 → 0)
/// and the gold "Cambiar ruta".
class NavEvitarAskFace extends StatelessWidget {
  const NavEvitarAskFace({
    super.key,
    required this.title,
    required this.sub,
    required this.keepLabel,
    required this.changeLabel,
    required this.remaining,
    required this.onKeep,
    required this.onChange,
  });

  final String title;
  final String sub;
  final String keepLabel;
  final String changeLabel;
  final Animation<double> remaining;
  final VoidCallback onKeep;
  final VoidCallback onChange;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _tileBox(
              _gold,
              const Icon(Icons.alt_route_rounded, color: Colors.black, size: 30),
            ),
            const SizedBox(width: 12),
            Expanded(child: _lines(title, sub)),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _PanelButton(
                key: const ValueKey('nav-evitar-keep'),
                label: keepLabel,
                onTap: onKeep,
                fill: remaining,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _PanelButton(
                key: const ValueKey('nav-evitar-change'),
                label: changeLabel,
                onTap: onChange,
                gold: true,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PanelButton extends StatefulWidget {
  const _PanelButton({
    super.key,
    required this.label,
    required this.onTap,
    this.gold = false,
    this.fill,
  });

  final String label;
  final VoidCallback onTap;
  final bool gold;

  /// The lighter fill, from the left, that drains to 0 ("Seguir igual").
  final Animation<double>? fill;

  @override
  State<_PanelButton> createState() => _PanelButtonState();
}

class _PanelButtonState extends State<_PanelButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    final fill = widget.fill;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 90),
        child: ClipRRect(
          borderRadius: radius,
          child: SizedBox(
            height: 52,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: widget.gold
                      ? (_down ? const Color(0xFFC9A93A) : _gold)
                      : Colors.white.withValues(alpha: 0.08),
                ),
                if (fill != null)
                  AnimatedBuilder(
                    animation: fill,
                    builder: (_, __) => FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: fill.value.clamp(0.0, 1.0),
                      heightFactor: 1,
                      child: ColoredBox(
                          color: Colors.white.withValues(alpha: 0.12)),
                    ),
                  ),
                Center(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.gold ? Colors.black : Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A short word after the route changed: "Ruta cambiada" (green check) or
/// "Sigues por la ruta anterior" (the way back) — then the normal face.
class NavRouteNoticeFace extends StatelessWidget {
  const NavRouteNoticeFace({
    super.key,
    required this.changed,
    required this.title,
    required this.sub,
  });

  /// True = the new route took over; false = the old one came back.
  final bool changed;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        changed
            ? _tileBox(
                _green,
                const Icon(Icons.check_rounded, color: Colors.white, size: 32),
              )
            : _tileBox(
                Colors.white.withValues(alpha: 0.14),
                const Icon(Icons.undo_rounded, color: Colors.white, size: 28),
              ),
        const SizedBox(width: 12),
        Expanded(child: _lines(title, sub)),
        // The same height as the incident face: no jump between them.
        const SizedBox(height: 58),
      ],
    );
  }
}
