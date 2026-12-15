import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../l10n/support_chat_strings.dart';

/// The recording bar of the support chat (drawing WScY7v9wH9VSBf8uEviVkE,
/// "rider_voice"): red dot, timer, the note's real waveform and
/// "‹ Desliza para cancelar". [live] while the finger holds the mic (the
/// dot breathes, the newest bars come in on the right, the hint follows
/// the finger by [slideDx]); frozen once the finger lifts, when a swipe
/// left on the bar — or a tap on the hint — throws the note away.
class SupportVoiceRecordBar extends StatefulWidget {
  const SupportVoiceRecordBar({
    super.key,
    required this.elapsed,
    required this.levels,
    required this.live,
    this.slideDx,
    this.slideCancelPx = 110,
    this.onCancel,
  });

  final Duration elapsed;

  /// Loudness samples 0…1, oldest first (about 10 a second).
  final List<double> levels;
  final bool live;

  /// How far left the finger moved from where it pressed the mic (≤ 0).
  final ValueListenable<double>? slideDx;

  /// The slide that cancels — the hint fades out on its way there.
  final double slideCancelPx;

  /// Frozen bar: swipe left / tap the hint. Null = not cancellable now
  /// (the note is on its way up).
  final VoidCallback? onCancel;

  @override
  State<SupportVoiceRecordBar> createState() => _SupportVoiceRecordBarState();
}

class _SupportVoiceRecordBarState extends State<SupportVoiceRecordBar> {
  /// The frozen bar's own swipe (the live one follows the mic's pointer).
  double _drag = 0;

  static const _red = Color(0xFFFF453A);
  static const _gold = Color(0xFFE8C547);

  static String fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (widget.onCancel == null) return;
    setState(() => _drag = math.min(0, _drag + d.delta.dx));
  }

  void _onDragEnd(DragEndDetails d) {
    final cancel = widget.onCancel;
    final far = _drag <= -widget.slideCancelPx ||
        ((d.primaryVelocity ?? 0) < -700 && _drag < -24);
    setState(() => _drag = 0);
    if (far && cancel != null) cancel();
  }

  Widget _hint(S s, double dx) {
    final t = (dx.abs() / widget.slideCancelPx).clamp(0.0, 1.0);
    return Transform.translate(
      offset: Offset(dx, 0),
      child: Opacity(
        opacity: (1 - t * 0.85).clamp(0.0, 1.0),
        child: Semantics(
          button: widget.onCancel != null,
          label: s.supportVoiceCancel,
          child: GestureDetector(
            key: const ValueKey('support-voice-slide-hint'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.live ? null : widget.onCancel,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.chevron_left_rounded,
                      size: 16, color: Color(0xFF8E8E9A)),
                  Flexible(
                    child: Text(
                      s.supportVoiceSlideToCancel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      softWrap: false,
                      style: const TextStyle(
                        color: Color(0xFF8E8E9A),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Semantics(
      liveRegion: widget.live,
      label: widget.live ? s.supportVoiceRecording : null,
      child: Container(
        key: const ValueKey('support-voice-bar'),
        height: 44,
        padding: const EdgeInsets.only(left: 6),
        child: LayoutBuilder(builder: (context, box) {
          final row = _row(s, box.maxWidth);
          return widget.live
              ? row
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragUpdate: _onDragUpdate,
                  onHorizontalDragEnd: _onDragEnd,
                  child: row,
                );
        }),
      ),
    );
  }

  /// Dot · timer · waveform · hint. The hint keeps its natural width up to
  /// 70 % of what the dot and timer leave (the drawing's proportions); the
  /// waveform takes the rest.
  Widget _row(S s, double width) {
    final hintMax = math.max(60.0, (width - 84) * 0.7);
    return Row(
      children: [
        _RecordDot(live: widget.live, color: _red),
        const SizedBox(width: 10),
        Text(
          fmt(widget.elapsed),
          key: const ValueKey('support-voice-timer'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 19,
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 30,
            child: CustomPaint(
              painter: SupportLiveWaveformPainter(
                levels: widget.levels,
                live: widget.live,
                color: _gold,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: hintMax),
          child: widget.live && widget.slideDx != null
              ? ValueListenableBuilder<double>(
                  valueListenable: widget.slideDx!,
                  builder: (_, dx, __) => _hint(s, dx),
                )
              : _hint(s, _drag),
        ),
      ],
    );
  }
}

/// The red recording dot. Breathes while live; steady once stopped.
class _RecordDot extends StatefulWidget {
  const _RecordDot({required this.live, required this.color});

  final bool live;
  final Color color;

  @override
  State<_RecordDot> createState() => _RecordDotState();
}

class _RecordDotState extends State<_RecordDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  @override
  void initState() {
    super.initState();
    if (widget.live) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_RecordDot old) {
    super.didUpdateWidget(old);
    if (widget.live && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.live && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween<double>(begin: 1, end: 0.25).animate(_c),
        child: Container(
          key: const ValueKey('support-voice-dot'),
          width: 12,
          height: 12,
          decoration:
              BoxDecoration(color: widget.color, shape: BoxShape.circle),
        ),
      );
}

/// The note's waveform from its real loudness. Live: the latest samples,
/// filling in from the left and then scrolling. Frozen: the whole note
/// squeezed into the bars (each bar = the loudest sample of its slice).
class SupportLiveWaveformPainter extends CustomPainter {
  SupportLiveWaveformPainter({
    required List<double> levels,
    required this.live,
    required this.color,
  })  : _levels = List<double>.of(levels),
        _count = levels.length;

  final List<double> _levels;
  final int _count;
  final bool live;
  final Color color;

  static const double bar = 3;
  static const double gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final slots = math.max(6, ((size.width + gap) / (bar + gap)).floor());
    final List<double> shown;
    if (_levels.isEmpty) {
      shown = const [];
    } else if (live || _levels.length <= slots) {
      shown = _levels.length > slots
          ? _levels.sublist(_levels.length - slots)
          : _levels;
    } else {
      shown = List<double>.generate(slots, (i) {
        final a = (i * _levels.length / slots).floor();
        final b = math.max(a + 1, ((i + 1) * _levels.length / slots).floor());
        var m = 0.0;
        for (var j = a; j < b && j < _levels.length; j++) {
          m = math.max(m, _levels[j]);
        }
        return m;
      });
    }
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar;
    final mid = size.height / 2;
    // Empty slots: a faint baseline of dots, like the drawing's quiet ends.
    for (var i = 0; i < slots; i++) {
      final x = i * (bar + gap) + bar / 2;
      final has = i < shown.length;
      final v = has ? shown[i] : 0.0;
      final h = math.max(3.0, v * size.height);
      paint.color = has ? color : color.withValues(alpha: 0.22);
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(SupportLiveWaveformPainter old) =>
      old._count != _count || old.live != live || old.color != color;
}

/// "Pasar a texto" (outlined) and "Enviar audio" (gold) under the stopped
/// note. A spinner shows on the one working; both wait meanwhile.
class SupportVoiceActions extends StatelessWidget {
  const SupportVoiceActions({
    super.key,
    required this.onToText,
    required this.onSend,
    this.transcribing = false,
    this.sending = false,
    this.enabled = true,
  });

  final VoidCallback onToText;
  final VoidCallback onSend;
  final bool transcribing;
  final bool sending;
  final bool enabled;

  static const _gold = Color(0xFFE8C547);
  static const _ink = Color(0xFF1A1405);

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final idle = enabled && !transcribing && !sending;
    Widget spinner(Color c) => SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: c),
        );
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 52,
            child: OutlinedButton(
              key: const ValueKey('support-voice-to-text'),
              onPressed: idle ? onToText : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: _gold,
                disabledForegroundColor: _gold.withValues(alpha: 0.45),
                side: BorderSide(
                    color: _gold.withValues(alpha: idle ? 0.85 : 0.35),
                    width: 1.4),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: transcribing
                  ? spinner(_gold)
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.notes_rounded, size: 22),
                          const SizedBox(width: 8),
                          Text(
                            s.supportVoiceToText,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SizedBox(
            height: 52,
            child: ElevatedButton(
              key: const ValueKey('support-voice-send'),
              onPressed: idle ? onSend : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: _gold,
                foregroundColor: _ink,
                disabledBackgroundColor: _gold.withValues(alpha: 0.55),
                disabledForegroundColor: _ink.withValues(alpha: 0.7),
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              child: sending
                  ? spinner(_ink)
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.graphic_eq_rounded, size: 22),
                          const SizedBox(width: 8),
                          Text(
                            s.supportVoiceSendAudio,
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 16),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}
