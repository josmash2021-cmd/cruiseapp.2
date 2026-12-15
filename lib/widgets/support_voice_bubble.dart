import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../l10n/support_chat_strings.dart';
import '../services/support_chat_model.dart';

/// A voice note in the support chat (drawing WScY7v9wH9VSBf8uEviVkE,
/// "rider_voice"): play / pause, a waveform that fills as it plays, the
/// length, and the transcript under it so it can be read too. Plays with
/// the `audioplayers` package the app already ships — nothing native is
/// added, so it travels in a Shorebird patch. Recording is NOT here: that
/// needs a plugin a patch cannot add (the mic button says so).
class SupportVoiceBubble extends StatefulWidget {
  const SupportVoiceBubble({
    super.key,
    required this.voice,
    required this.isMe,
    required this.borderRadius,
    required this.maxWidth,
  });

  final SupportVoice voice;

  /// The person's own note (gold) or support's (dark).
  final bool isMe;
  final BorderRadius borderRadius;
  final double maxWidth;

  @override
  State<SupportVoiceBubble> createState() => _SupportVoiceBubbleState();
}

class _SupportVoiceBubbleState extends State<SupportVoiceBubble> {
  /// One note at a time: starting another pauses this one.
  static _SupportVoiceBubbleState? _playingNow;

  AudioPlayer? _player;
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _playing = false;
  bool _loading = false;
  Duration _position = Duration.zero;
  Duration? _duration;

  static const _ink = Color(0xFF1A1405);
  static const _gold = Color(0xFFE8C547);

  @override
  void initState() {
    super.initState();
    final d = widget.voice.durationS;
    if (d != null && d > 0) {
      _duration = Duration(milliseconds: (d * 1000).round());
    }
  }

  @override
  void dispose() {
    if (identical(_playingNow, this)) _playingNow = null;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final p = _player;
    _player = null;
    if (p != null) {
      p.dispose().catchError((Object e) {
        debugPrint('[SupportChat] voice player dispose failed: $e');
      });
    }
    super.dispose();
  }

  AudioPlayer _ensurePlayer() {
    final existing = _player;
    if (existing != null) return existing;
    final p = AudioPlayer();
    _subs.add(p.onPositionChanged.listen((pos) {
      if (mounted) setState(() => _position = pos);
    }));
    _subs.add(p.onDurationChanged.listen((d) {
      if (mounted && d > Duration.zero) setState(() => _duration = d);
    }));
    _subs.add(p.onPlayerStateChanged.listen((s) {
      if (!mounted) return;
      setState(() {
        _playing = s == PlayerState.playing;
        if (s == PlayerState.completed) _position = Duration.zero;
      });
    }));
    _player = p;
    return p;
  }

  Future<void> _pauseFromOther() async {
    try {
      await _player?.pause();
    } catch (e) {
      debugPrint('[SupportChat] voice pause failed: $e');
    }
  }

  Future<void> _toggle() async {
    final url = widget.voice.url;
    if (url == null || url.isEmpty || _loading) return;
    final p = _ensurePlayer();
    try {
      if (_playing) {
        await p.pause();
        return;
      }
      final other = _playingNow;
      if (other != null && !identical(other, this)) {
        unawaited(other._pauseFromOther());
      }
      _playingNow = this;
      if (_position > Duration.zero && p.state == PlayerState.paused) {
        await p.resume();
      } else {
        setState(() => _loading = true);
        await p.play(UrlSource(url));
      }
    } catch (e) {
      debugPrint('[SupportChat] voice play failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(S.of(context).supportVoicePlayError)),
      );
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final voice = widget.voice;
    final isMe = widget.isMe;
    final fg = isMe ? _ink : const Color(0xFFECECF1);
    final total = _duration;
    final progress = (total == null || total.inMilliseconds <= 0)
        ? 0.0
        : (_position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final shownTime = _playing || _position > Duration.zero
        ? _position
        : (total ?? Duration.zero);
    final transcript = voice.transcript;

    return Container(
      constraints: BoxConstraints(maxWidth: widget.maxWidth),
      padding: const EdgeInsets.fromLTRB(10, 10, 14, 12),
      decoration: BoxDecoration(
        gradient: isMe
            ? const LinearGradient(
                colors: [Color(0xFFF2D061), Color(0xFFE5BC3A)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        color: isMe ? null : const Color(0xFF26262F),
        borderRadius: widget.borderRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                button: true,
                label: _playing ? s.supportVoicePause : s.supportVoicePlay,
                child: GestureDetector(
                  key: const ValueKey('support-voice-play'),
                  onTap: voice.playable ? _toggle : null,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: isMe ? _ink : _gold,
                      shape: BoxShape.circle,
                    ),
                    child: _loading
                        ? Padding(
                            padding: const EdgeInsets.all(11),
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: isMe ? _gold : _ink,
                            ),
                          )
                        : Icon(
                            _playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            color: voice.playable
                                ? (isMe ? _gold : _ink)
                                : (isMe ? _gold : _ink).withValues(alpha: 0.4),
                            size: 26,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: SizedBox(
                  width: 150,
                  height: 30,
                  child: CustomPaint(
                    painter: SupportWaveformPainter(
                      seed: (voice.url ?? voice.transcript ?? '').hashCode,
                      progress: progress,
                      played: isMe ? _ink : _gold,
                      rest: isMe
                          ? _ink.withValues(alpha: 0.35)
                          : Colors.white.withValues(alpha: 0.28),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                voice.playable || total != null
                    ? _fmt(shownTime)
                    : s.supportVoiceUnavailable,
                style: TextStyle(
                  color: fg.withValues(alpha: 0.85),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (transcript != null) ...[
            Container(
              margin: const EdgeInsets.only(top: 10, bottom: 8, left: 2),
              height: 1,
              color: fg.withValues(alpha: 0.14),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Text(
                transcript,
                key: const ValueKey('support-voice-transcript'),
                style: TextStyle(
                  color: fg.withValues(alpha: 0.92),
                  fontSize: 14.5,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bars of a voice note. The heights come from a seed (the audio's URL), so
/// a note always looks the same; [progress] fills them as it plays.
class SupportWaveformPainter extends CustomPainter {
  SupportWaveformPainter({
    required this.seed,
    required this.progress,
    required this.played,
    required this.rest,
  });

  final int seed;
  final double progress;
  final Color played;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    const bar = 2.6;
    const gap = 2.4;
    final count = math.max(8, (size.width / (bar + gap)).floor());
    final rnd = math.Random(seed);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar;
    final mid = size.height / 2;
    for (var i = 0; i < count; i++) {
      // A gentle envelope so the ends taper like speech.
      final env = 0.45 + 0.55 * math.sin(math.pi * (i + 0.5) / count);
      final h = (0.22 + 0.78 * rnd.nextDouble()) * env * size.height;
      final x = i * (bar + gap) + bar / 2;
      paint.color = (i + 0.5) / count <= progress ? played : rest;
      canvas.drawLine(
        Offset(x, mid - h / 2),
        Offset(x, mid + h / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(SupportWaveformPainter old) =>
      old.progress != progress ||
      old.seed != seed ||
      old.played != played ||
      old.rest != rest;
}
