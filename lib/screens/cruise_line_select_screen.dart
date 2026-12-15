import 'package:flutter/material.dart';

import '../data/cruise_ports.dart';
import '../l10n/app_localizations.dart';
import '../l10n/cruise_strings.dart';
import '../widgets/cruise_line_logo.dart';
import '../widgets/neu_style.dart';

const Color _kGold = Color(0xFFE8C547);

/// Push "¿Con qué naviera viajas?" for [port] (owner 2026-12-14, drawings
/// https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx and
/// https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ). Returns the pick, or
/// null when the rider skips or goes back — the address then stays as it
/// was, like the airline page.
Future<CruisePortSelection?> showCruiseLineSelect(
  BuildContext context,
  CruisePort port,
) {
  final nav = Navigator.maybeOf(context);
  if (nav == null) return Future.value(null);
  return nav.push<CruisePortSelection>(
    PageRouteBuilder(
      pageBuilder: (_, __, ___) => CruiseLineSelectScreen(port: port),
      transitionsBuilder: (_, anim, __, child) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
      transitionDuration: const Duration(milliseconds: 320),
    ),
  );
}

/// The cruise line page — the airline page's twin: the port's lines with
/// their real logos and terminals, "Otra naviera" for the terminals the port
/// does not tie to a line, Omitir top-right. A line that sails from more
/// than one terminal asks which one is on the boarding pass.
class CruiseLineSelectScreen extends StatelessWidget {
  const CruiseLineSelectScreen({super.key, required this.port});

  final CruisePort port;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Scaffold(
      backgroundColor: neuBase,
      body: Stack(
        children: [
          const Positioned.fill(child: NeuDotsBackdrop()),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Top row: back / Omitir ──
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Row(
                    children: [
                      GestureDetector(
                        key: const ValueKey('cruise-back'),
                        onTap: () => Navigator.maybeOf(context)?.pop(),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.arrow_back_ios_new_rounded,
                              color: Colors.white, size: 18),
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        key: const ValueKey('cruise-skip'),
                        onTap: () => Navigator.maybeOf(context)?.pop(),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            s.cruiseSkip,
                            style: const TextStyle(
                              color: _kGold,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    s.cruiseSelectTitle,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    s.cruiseSelectSubtitle(port.name),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 15,
                      height: 1.35,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                    children: [
                      Text(
                        s.cruiseLinesAt(port.name),
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final line in port.lines)
                        _CruiseRow(
                          key: ValueKey('cruise-line-${line.key}'),
                          logo: CruiseLineLogo(line.name),
                          title: line.name,
                          subtitle: s.cruiseTerminals(line.terminals),
                          onTap: () => _pickLine(context, line),
                        ),
                      if (port.otherTerminals.isNotEmpty)
                        _CruiseRow(
                          key: const ValueKey('cruise-line-other'),
                          logo: const CruiseAnchorTile(),
                          title: s.cruiseOtherLine,
                          subtitle: s.cruiseOtherHint(port.otherTerminals),
                          onTap: () => _pickOther(context),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickLine(BuildContext context, CruiseLine line) async {
    final nav = Navigator.maybeOf(context);
    if (line.terminals.length == 1) {
      nav?.pop(CruisePortSelection(
          port: port, line: line.name, terminalId: line.terminals.first));
      return;
    }
    final pick = await _askTerminal(context,
        line: line, terminals: line.terminals);
    if (pick == null || !context.mounted) return;
    Navigator.maybeOf(context)?.pop(CruisePortSelection(
        port: port, line: line.name, terminalId: pick.terminalId));
  }

  Future<void> _pickOther(BuildContext context) async {
    final pick = await _askTerminal(context,
        line: null, terminals: port.otherTerminals);
    if (pick == null || !context.mounted) return;
    Navigator.maybeOf(context)?.pop(
        CruisePortSelection(port: port, terminalId: pick.terminalId));
  }

  Future<_TerminalPick?> _askTerminal(
    BuildContext context, {
    required CruiseLine? line,
    required List<String> terminals,
  }) {
    return showModalBottomSheet<_TerminalPick>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (_) => CruiseTerminalSheet(
        port: port,
        line: line,
        terminals: terminals,
      ),
    );
  }
}

/// The sheet's answer: a terminal, or null for "No lo sé".
class _TerminalPick {
  const _TerminalPick(this.terminalId);
  final String? terminalId;
}

class _CruiseRow extends StatelessWidget {
  const _CruiseRow({
    super.key,
    required this.logo,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Widget logo;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: neuBox(radius: 16),
          child: Row(
            children: [
              logo,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 13.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: Colors.white.withValues(alpha: 0.35), size: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Carnival sale de 3 terminales. ¿Cuál dice tu pase de abordar?" — the
/// terminals as big chips, "No lo sé" (→ the port's main entrance) and
/// "Listo · Terminal E".
class CruiseTerminalSheet extends StatefulWidget {
  const CruiseTerminalSheet({
    super.key,
    required this.port,
    required this.line,
    required this.terminals,
  });

  final CruisePort port;

  /// Null = "Otra naviera".
  final CruiseLine? line;
  final List<String> terminals;

  @override
  State<CruiseTerminalSheet> createState() => _CruiseTerminalSheetState();
}

class _CruiseTerminalSheetState extends State<CruiseTerminalSheet> {
  String? _picked;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final line = widget.line;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(
        color: neuSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(22, 12, 22, 18 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              line == null
                  ? const CruiseAnchorTile(size: 34)
                  : CruiseLineLogo(line.name, size: 34),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  line?.name ?? s.cruiseOtherLine,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            line == null
                ? s.cruiseOtherWhichTerminal
                : s.cruiseWhichTerminal(
                    s.cruiseShortLine(line.name), widget.terminals.length),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.88),
              fontSize: 15.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, box) {
            const gap = 12.0;
            final w = (box.maxWidth - gap * 2) / 3;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final id in widget.terminals)
                  _chip(id, w, s.cruiseTerminalWord),
              ],
            );
          }),
          const SizedBox(height: 14),
          GestureDetector(
            key: const ValueKey('cruise-dont-know'),
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.maybeOf(context)
                ?.pop(const _TerminalPick(null)),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              decoration: BoxDecoration(
                color: neuPressed,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  const Icon(Icons.help_outline_rounded, color: _kGold, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      s.cruiseDontKnow(widget.port.name),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _doneButton(s),
        ],
      ),
    );
  }

  Widget _chip(String id, double width, String word) {
    final on = _picked == id;
    return GestureDetector(
      key: ValueKey('cruise-terminal-$id'),
      onTap: () => setState(() => _picked = id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: width,
        height: 64,
        decoration: BoxDecoration(
          color: on ? _kGold : neuPressed,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: on ? _kGold : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              word,
              style: TextStyle(
                color: on
                    ? Colors.black.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.6),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              id,
              style: TextStyle(
                color: on ? Colors.black : Colors.white,
                fontSize: 23,
                fontWeight: FontWeight.w800,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _doneButton(S s) {
    final id = _picked;
    return Opacity(
      opacity: id == null ? 0.4 : 1,
      child: GestureDetector(
        key: const ValueKey('cruise-done'),
        onTap: id == null
            ? null
            : () => Navigator.maybeOf(context)?.pop(_TerminalPick(id)),
        child: Container(
          width: double.infinity,
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              colors: [Color(0xFFFBE38A), _kGold],
            ),
          ),
          child: Text(
            id == null ? s.cruiseDone : s.cruiseDoneTerminal(id),
            style: const TextStyle(
              color: Colors.black,
              fontSize: 16.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}
