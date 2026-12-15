import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import 'api_service.dart';
import 'audio_session_config.dart';

/// Recording voice notes in the support chat (owner 2026-12-14, drawing
/// https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE "rider_voice",
/// CLAUDE.md #132e): hold the mic → red dot, timer, live waveform and
/// "‹ Desliza para cancelar"; let go → "Pasar a texto" (the server
/// transcribes, the text lands in the field to fix, nothing is sent) or
/// "Enviar audio" (POST /support/chats/{id}/voice, the bubble with its
/// transcript).
///
/// Recording needs the `record` plugin, which only a STORE build carries:
/// a Shorebird patch ships Dart, never a native plugin. Builds below
/// [kFirstVoiceRecordBuild] keep the "next version" sheet, and every call
/// into the plugin also catches [MissingPluginException] and falls back to
/// that sheet.

/// First store build (1.1.9+762) that carries the `record` plugin and the
/// RECORD_AUDIO permission. Read from the installed binary (PackageInfo):
/// a patch on 761 still reports 761.
const int kFirstVoiceRecordBuild = 762;

/// Longest note: the server takes 120 s (support_voice.MAX_SECONDS).
/// Recording stops on its own here.
const Duration kSupportVoiceMax = Duration(seconds: 120);

/// Shorter than this is a tap on the mic, not a note: discarded, and the
/// screen says to hold it.
const Duration kSupportVoiceMin = Duration(milliseconds: 700);

/// The microphone permission, as the screen needs to tell it apart.
enum SupportMicAccess {
  /// Already allowed: recording starts under the finger.
  granted,

  /// Allowed just now from the system prompt. The finger left the mic when
  /// the prompt came up, so nothing records yet: "hold it again".
  grantedNow,

  /// Refused, can still be asked (Android's first "Don't allow").
  denied,

  /// Refused for good (iOS after one "Don't allow", Android after two,
  /// or restricted): only Settings can turn it on.
  blocked,
}

/// What pressing the mic led to.
enum SupportVoiceStart {
  recording,
  permissionGranted,
  permissionDenied,
  permissionBlocked,

  /// Below the gate, or the plugin is missing: the "next version" sheet.
  unsupported,

  /// Let go before the recorder got going: a tap, not a note.
  tooShort,
  failed,

  /// Cancelled (slide, leaving the screen) before it started.
  cancelled,

  /// Something is already recorded / on its way.
  busy,
}

/// What lifting the finger led to.
enum SupportVoiceStop {
  /// Stopped and kept: the two buttons show.
  kept,

  /// Shorter than [kSupportVoiceMin]: discarded.
  tooShort,

  /// Still starting: [SupportVoiceController.start] answers instead.
  pending,

  /// Nothing was recording (auto-stopped at 120 s, or already cancelled).
  none,
  failed,
}

enum SupportVoicePhase {
  idle,

  /// Permission / temp file / recorder start in flight, finger down.
  starting,

  /// Finger down, mic live.
  recording,

  /// Finger up, recorder stopping.
  stopping,

  /// Kept: "Pasar a texto" / "Enviar audio".
  recorded,
  sending,
  transcribing,
}

/// The mic, as the controller sees it. The plugin implementation is
/// [PluginSupportVoiceRecorder]; tests pass a fake so they never need it.
abstract class SupportVoiceRecorder {
  /// Starts writing AAC/m4a to [path].
  Future<void> start(String path);

  /// Loudness 0…1, about every 100 ms while recording.
  Stream<double> levels();

  /// Stops and returns the file's path (null if none was written).
  Future<String?> stop();

  /// Stops and throws the recording away.
  Future<void> cancel();

  Future<void> dispose();
}

/// dBFS (−160…0) → 0…1 bar height. Speech sits around −35…−10 dBFS.
double supportVoiceLevel(double dbfs) {
  if (dbfs.isNaN) return 0.06;
  return ((dbfs + 45) / 45).clamp(0.06, 1.0).toDouble();
}

/// The `record` plugin: AAC-LC in an m4a container, mono, 48 kbps — about
/// 720 KB for the longest note, well under the server's 5 MB.
class PluginSupportVoiceRecorder implements SupportVoiceRecorder {
  AudioRecorder? _r;

  // Created on first use, never before: constructing an AudioRecorder
  // already talks to the plugin.
  AudioRecorder get _rec => _r ??= AudioRecorder();

  @override
  Future<void> start(String path) => _rec.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 48000,
          sampleRate: 44100,
          numChannels: 1,
        ),
        path: path,
      );

  @override
  Stream<double> levels() => _rec
      .onAmplitudeChanged(const Duration(milliseconds: 100))
      .map((a) => supportVoiceLevel(a.current));

  @override
  Future<String?> stop() async {
    try {
      return await _rec.stop();
    } finally {
      await _restoreAudio();
    }
  }

  @override
  Future<void> cancel() async {
    try {
      await _rec.cancel();
    } finally {
      await _restoreAudio();
    }
  }

  @override
  Future<void> dispose() async {
    final r = _r;
    _r = null;
    if (r != null) await r.dispose();
  }

  /// The recorder leaves iOS in `playAndRecord`, which keeps other apps'
  /// music stopped after the note. Back to the app's resting mix
  /// (`playback` + `mixWithOthers`, audio_session_config.dart).
  static Future<void> _restoreAudio() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await restoreAfterOfferCue();
    } catch (e) {
      debugPrint('[SupportVoice] audio restore failed: $e');
    }
  }
}

/// Everything the controller reaches outside itself. The app uses
/// [SupportVoiceDeps.platform]; widget tests pass fakes.
class SupportVoiceDeps {
  const SupportVoiceDeps({
    required this.buildNumber,
    required this.recorder,
    required this.micAccess,
    required this.tempPath,
    required this.upload,
    required this.transcribe,
    this.now = DateTime.now,
    this.deleteFile = _deleteFile,
  });

  /// The installed binary's build number (0 on web / desktop / unknown).
  final Future<int> Function() buildNumber;
  final SupportVoiceRecorder Function() recorder;
  final Future<SupportMicAccess> Function() micAccess;

  /// A fresh .m4a path in the temp directory.
  final Future<String> Function() tempPath;

  /// POST /support/chats/{id}/voice → the message dict (with `voice`).
  final Future<Map<String, dynamic>> Function(
      int chatId, String path, double seconds) upload;

  /// POST /support/chats/{id}/voice/transcribe → the transcript.
  final Future<String> Function(int chatId, String path, double seconds)
      transcribe;
  final DateTime Function() now;
  final Future<void> Function(String path) deleteFile;

  factory SupportVoiceDeps.platform() => const SupportVoiceDeps(
        buildNumber: _platformBuild,
        recorder: PluginSupportVoiceRecorder.new,
        micAccess: _platformMicAccess,
        tempPath: _platformTempPath,
        upload: _platformUpload,
        transcribe: _platformTranscribe,
      );
}

Future<int> _platformBuild() async {
  if (kIsWeb) return 0;
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return 0;
  }
  try {
    // Same read as notificationSmallIcon (kFirstStatIconAndroidBuild): the
    // installed binary's number, which a Shorebird patch never changes.
    final info = await PackageInfo.fromPlatform();
    return int.tryParse(info.buildNumber) ?? 0;
  } catch (e) {
    debugPrint('[SupportVoice] build number unknown: $e');
    return 0; // unknown = old: the sheet, never a plugin call
  }
}

Future<SupportMicAccess> _platformMicAccess() async {
  var st = await Permission.microphone.status;
  if (st.isGranted || st.isLimited) return SupportMicAccess.granted;
  if (st.isPermanentlyDenied || st.isRestricted) return SupportMicAccess.blocked;
  st = await Permission.microphone.request();
  if (st.isGranted || st.isLimited) return SupportMicAccess.grantedNow;
  if (st.isPermanentlyDenied || st.isRestricted) return SupportMicAccess.blocked;
  return SupportMicAccess.denied;
}

Future<String> _platformTempPath() async {
  final dir = await getTemporaryDirectory();
  return '${dir.path}/support_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
}

Future<Map<String, dynamic>> _platformUpload(
        int chatId, String path, double seconds) =>
    ApiService.sendSupportVoice(chatId: chatId, path: path, seconds: seconds);

Future<String> _platformTranscribe(
    int chatId, String path, double seconds) async {
  final res = await ApiService.transcribeSupportVoice(
      chatId: chatId, path: path, seconds: seconds);
  return res.transcript;
}

Future<void> _deleteFile(String path) async {
  if (kIsWeb) return;
  try {
    final f = File(path);
    if (await f.exists()) await f.delete();
  } catch (e) {
    debugPrint('[SupportVoice] temp file not deleted: $e');
  }
}

/// The recording's state machine. The screen calls [start] when the finger
/// lands on the mic, [release] when it lifts, [cancel] on the slide, then
/// [send] or [transcribe]. Listeners hear every phase change and, while
/// recording, a tick every 100 ms (timer + waveform).
class SupportVoiceController extends ChangeNotifier {
  SupportVoiceController(this.deps);

  final SupportVoiceDeps deps;

  /// Called once when a note hits [kSupportVoiceMax] and stops by itself.
  VoidCallback? onAutoStopped;

  SupportVoicePhase _phase = SupportVoicePhase.idle;
  SupportVoicePhase get phase => _phase;

  /// Anything other than the plain mic is on screen.
  bool get active => _phase != SupportVoicePhase.idle;

  /// The finger is (or was just) on the mic and nothing is kept yet.
  bool get holding =>
      _phase == SupportVoicePhase.starting ||
      _phase == SupportVoicePhase.recording;

  /// A kept note is on screen (the two buttons), possibly busy.
  bool get kept =>
      _phase == SupportVoicePhase.stopping ||
      _phase == SupportVoicePhase.recorded ||
      _phase == SupportVoicePhase.sending ||
      _phase == SupportVoicePhase.transcribing;

  Duration _elapsed = Duration.zero;
  Duration get elapsed => _elapsed;

  /// Every loudness sample of this note, 0…1, oldest first.
  final List<double> _levels = [];
  List<double> get levels => _levels;

  bool _autoStopped = false;
  bool get autoStopped => _autoStopped;

  SupportVoiceRecorder? _rec;
  String? _path;
  DateTime? _startedAt;
  Timer? _ticker;
  StreamSubscription<double>? _levelSub;
  bool _releaseAsked = false;
  bool _cancelAsked = false;
  bool _disposed = false;

  bool? _supported;
  Future<bool>? _supportedFuture;

  /// The last answer of [supported], null until it resolves.
  bool? get supportedNow => _supported;

  /// This binary can record (build ≥ [kFirstVoiceRecordBuild] and the
  /// plugin answered). Resolved once.
  Future<bool> supported() => _supportedFuture ??= _resolveSupported();

  Future<bool> _resolveSupported() async {
    var build = 0;
    try {
      build = await deps.buildNumber();
    } catch (e) {
      debugPrint('[SupportVoice] build check failed: $e');
    }
    return _supported = build >= kFirstVoiceRecordBuild;
  }

  void _markUnsupported(Object e) {
    debugPrint('[SupportVoice] recorder plugin missing: $e');
    _supported = false;
    _supportedFuture = Future.value(false);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _clear() {
    _ticker?.cancel();
    _ticker = null;
    unawaited(_levelSub?.cancel());
    _levelSub = null;
    _startedAt = null;
    _phase = SupportVoicePhase.idle;
  }

  /// Finger down on the mic.
  Future<SupportVoiceStart> start() async {
    if (_phase != SupportVoicePhase.idle) return SupportVoiceStart.busy;
    if (!await supported()) return SupportVoiceStart.unsupported;
    if (_disposed || _phase != SupportVoicePhase.idle) {
      return SupportVoiceStart.cancelled;
    }
    _phase = SupportVoicePhase.starting;
    _releaseAsked = false;
    _cancelAsked = false;
    _autoStopped = false;
    _elapsed = Duration.zero;
    _levels.clear();
    _notify();

    final SupportMicAccess access;
    try {
      access = await deps.micAccess();
    } on MissingPluginException catch (e) {
      _markUnsupported(e);
      _clear();
      _notify();
      return SupportVoiceStart.unsupported;
    } catch (e) {
      debugPrint('[SupportVoice] permission check failed: $e');
      _clear();
      _notify();
      return SupportVoiceStart.failed;
    }
    if (_disposed) return SupportVoiceStart.cancelled;
    if (access != SupportMicAccess.granted) {
      _clear();
      _notify();
      switch (access) {
        case SupportMicAccess.grantedNow:
          return SupportVoiceStart.permissionGranted;
        case SupportMicAccess.denied:
          return SupportVoiceStart.permissionDenied;
        case SupportMicAccess.blocked:
          return SupportVoiceStart.permissionBlocked;
        case SupportMicAccess.granted:
          break; // unreachable
      }
    }
    if (_cancelAsked) {
      _clear();
      _notify();
      return SupportVoiceStart.cancelled;
    }
    if (_releaseAsked) {
      _clear();
      _notify();
      return SupportVoiceStart.tooShort;
    }

    SupportVoiceRecorder? rec;
    String? path;
    try {
      rec = deps.recorder();
      path = await deps.tempPath();
      await rec.start(path);
    } on MissingPluginException catch (e) {
      _markUnsupported(e);
      await _drop(rec, path);
      _clear();
      _notify();
      return SupportVoiceStart.unsupported;
    } catch (e) {
      debugPrint('[SupportVoice] recorder start failed: $e');
      await _drop(rec, path);
      _clear();
      _notify();
      return SupportVoiceStart.failed;
    }
    if (_disposed) {
      await _drop(rec, path);
      return SupportVoiceStart.cancelled;
    }
    _rec = rec;
    _path = path;
    _startedAt = deps.now();
    _phase = SupportVoicePhase.recording;
    _levelSub = rec.levels().listen(
      _onLevel,
      onError: (Object e) => debugPrint('[SupportVoice] level stream: $e'),
    );
    _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => _tick());
    debugPrint('[SupportVoice] recording');
    _notify();

    // The finger left (or slid away) while the recorder was starting.
    if (_cancelAsked) {
      await cancel();
      return SupportVoiceStart.cancelled;
    }
    if (_releaseAsked) {
      final r = await release();
      return r == SupportVoiceStop.kept
          ? SupportVoiceStart.recording
          : SupportVoiceStart.tooShort;
    }
    return SupportVoiceStart.recording;
  }

  void _onLevel(double v) {
    _levels.add(v.clamp(0.0, 1.0).toDouble());
    // 10 a second for 120 s, plus slack.
    if (_levels.length > 1400) _levels.removeAt(0);
  }

  void _tick() {
    final s = _startedAt;
    if (s == null || _phase != SupportVoicePhase.recording) return;
    _elapsed = deps.now().difference(s);
    if (_elapsed >= kSupportVoiceMax) {
      _elapsed = kSupportVoiceMax;
      _autoStopped = true;
      debugPrint('[SupportVoice] reached ${kSupportVoiceMax.inSeconds} s — '
          'stopped by itself');
      unawaited(_stopAndKeep().then((ok) {
        if (ok) onAutoStopped?.call();
      }));
      return;
    }
    _notify();
  }

  /// Finger up.
  Future<SupportVoiceStop> release() async {
    if (_phase == SupportVoicePhase.starting) {
      _releaseAsked = true;
      return SupportVoiceStop.pending;
    }
    if (_phase != SupportVoicePhase.recording) return SupportVoiceStop.none;
    final s = _startedAt;
    if (s != null) _elapsed = deps.now().difference(s);
    if (_elapsed < kSupportVoiceMin) {
      await _discard();
      return SupportVoiceStop.tooShort;
    }
    final ok = await _stopAndKeep();
    return ok ? SupportVoiceStop.kept : SupportVoiceStop.failed;
  }

  Future<bool> _stopAndKeep() async {
    if (_phase != SupportVoicePhase.recording) return false;
    _ticker?.cancel();
    _ticker = null;
    unawaited(_levelSub?.cancel());
    _levelSub = null;
    _phase = SupportVoicePhase.stopping;
    _notify();
    final rec = _rec;
    _rec = null;
    var ok = rec != null;
    if (rec != null) {
      try {
        final p = await rec.stop();
        if (p != null && p.isNotEmpty) _path = p;
      } on MissingPluginException catch (e) {
        _markUnsupported(e);
        ok = false;
      } catch (e) {
        debugPrint('[SupportVoice] recorder stop failed: $e');
        ok = false;
      }
      await _disposeRecorder(rec);
    }
    if (_disposed) {
      final p = _path;
      _path = null;
      if (p != null) await deps.deleteFile(p);
      return false;
    }
    if (!ok || _cancelAsked) {
      final p = _path;
      _path = null;
      _clear();
      _notify();
      if (p != null) await deps.deleteFile(p);
      return false;
    }
    _startedAt = null;
    _phase = SupportVoicePhase.recorded;
    debugPrint('[SupportVoice] kept ${_elapsed.inMilliseconds} ms');
    _notify();
    return true;
  }

  /// Slide to cancel (or leaving / the chat closing): nothing is sent.
  Future<void> cancel() async {
    switch (_phase) {
      case SupportVoicePhase.idle:
      case SupportVoicePhase.sending:
      case SupportVoicePhase.transcribing:
        return;
      case SupportVoicePhase.starting:
      case SupportVoicePhase.stopping:
        _cancelAsked = true;
        return;
      case SupportVoicePhase.recording:
      case SupportVoicePhase.recorded:
        await _discard();
    }
  }

  Future<void> _discard() async {
    final rec = _rec;
    _rec = null;
    final path = _path;
    _path = null;
    _clear();
    debugPrint('[SupportVoice] discarded');
    _notify();
    await _drop(rec, path);
  }

  Future<void> _drop(SupportVoiceRecorder? rec, String? path) async {
    if (rec != null) {
      try {
        await rec.cancel();
      } catch (e) {
        debugPrint('[SupportVoice] recorder cancel failed: $e');
      }
      await _disposeRecorder(rec);
    }
    if (path != null) await deps.deleteFile(path);
  }

  Future<void> _disposeRecorder(SupportVoiceRecorder rec) async {
    try {
      await rec.dispose();
    } catch (e) {
      debugPrint('[SupportVoice] recorder dispose failed: $e');
    }
  }

  double get _seconds => _elapsed.inMilliseconds / 1000.0;

  /// "Enviar audio": uploads the note and returns the server's message
  /// (with `voice`). On failure the note stays on screen to try again and
  /// the error is rethrown for the screen to show.
  Future<Map<String, dynamic>> send(int chatId) async {
    final path = _path;
    if (_phase != SupportVoicePhase.recorded || path == null) {
      throw StateError('no voice note to send');
    }
    _phase = SupportVoicePhase.sending;
    _notify();
    try {
      final res = await deps.upload(chatId, path, _seconds);
      _path = null;
      await deps.deleteFile(path);
      if (!_disposed) {
        _clear();
        _notify();
      }
      debugPrint('[SupportVoice] sent to chat $chatId');
      return res;
    } catch (e) {
      debugPrint('[SupportVoice] send failed: $e');
      if (_disposed) {
        _path = null;
        await deps.deleteFile(path);
      } else {
        _phase = SupportVoicePhase.recorded;
        _notify();
      }
      rethrow;
    }
  }

  /// "Pasar a texto": the server transcribes, nothing is stored or sent.
  /// Returns the text (the note is dropped), or '' when nothing could be
  /// made out — the note then stays so it can still go as audio.
  Future<String> transcribe(int chatId) async {
    final path = _path;
    if (_phase != SupportVoicePhase.recorded || path == null) {
      throw StateError('no voice note to transcribe');
    }
    _phase = SupportVoicePhase.transcribing;
    _notify();
    try {
      final text = (await deps.transcribe(chatId, path, _seconds)).trim();
      if (_disposed) {
        _path = null;
        await deps.deleteFile(path);
        return text;
      }
      if (text.isEmpty) {
        _phase = SupportVoicePhase.recorded;
        _notify();
        return '';
      }
      _path = null;
      await deps.deleteFile(path);
      _clear();
      _notify();
      return text;
    } catch (e) {
      debugPrint('[SupportVoice] transcribe failed: $e');
      if (_disposed) {
        _path = null;
        await deps.deleteFile(path);
      } else {
        _phase = SupportVoicePhase.recorded;
        _notify();
      }
      rethrow;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    unawaited(_levelSub?.cancel());
    _levelSub = null;
    final rec = _rec;
    _rec = null;
    final busy = _phase == SupportVoicePhase.sending ||
        _phase == SupportVoicePhase.transcribing ||
        _phase == SupportVoicePhase.stopping;
    final path = busy ? null : _path;
    if (!busy) _path = null;
    // Fire-and-forget: the screen is going away. An upload in flight
    // deletes its own file when it answers.
    unawaited(_drop(rec, path));
    super.dispose();
  }
}
