import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Pure pieces of the support chat (owner 2026-12-14, drawing
/// https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE): what a push opens,
/// what a row of `GET /support/chats` says, a voice note, the robot's
/// quick replies and how messages stick together. No widgets, no network —
/// the chat screen and main.dart read these and the tests pin them.

// ── Push routing ────────────────────────────────────────────────────────

/// Every push that belongs to a support conversation. `support_reopened`
/// = the panel reopened a closed chat (only the panel can).
const Set<String> kSupportPushTypes = {
  'support_message',
  'support_followup',
  'support_reopened',
};

bool isSupportPushType(String? type) =>
    type != null && kSupportPushTypes.contains(type);

/// Where a tapped support push goes: null = not a support push; otherwise
/// THAT conversation ([chatId]) with its history, or the default support
/// chat when an old server sent no `chat_id`.
({int? chatId})? supportPushRoute(Map<String, dynamic> data) {
  final type = data['type']?.toString();
  if (!isSupportPushType(type)) return null;
  final raw = data['chat_id']?.toString().trim() ?? '';
  final id = int.tryParse(raw);
  return (chatId: id != null && id > 0 ? id : null);
}

/// Foreground support pushes, for a chat screen that is already open: it
/// re-reads its status and messages at once instead of waiting for the poll
/// (a reopen lands on the closed chat the person is reading).
class SupportChatPushSignal {
  SupportChatPushSignal._();

  static final ValueNotifier<int> tick = ValueNotifier<int>(0);
  static int? lastChatId;

  static void notify(int? chatId) {
    lastChatId = chatId;
    tick.value++;
  }
}

// ── Chat list rows ──────────────────────────────────────────────────────

DateTime? _date(Object? v) {
  if (v == null) return null;
  final t = DateTime.tryParse(v.toString());
  return t?.toLocal();
}

String? _str(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

/// The subject every chat gets when nobody named it.
const Set<String> _genericSubjects = {
  'soporte general',
  'general support',
  'support',
  'soporte',
};

/// One row of `GET /support/chats` (newest first).
class SupportChatSummary {
  const SupportChatSummary({
    required this.id,
    required this.status,
    this.title,
    this.lastMessage,
    this.lastSender,
    this.lastSenderName,
    this.agentName,
    this.updatedAt,
    this.closedAt,
    this.botPhase,
    this.trip,
  });

  final int id;

  /// 'open' | 'closed'.
  final String status;
  final String? title;
  final String? lastMessage;

  /// 'you' | 'support' | 'bot'.
  final String? lastSender;
  final String? lastSenderName;
  final String? agentName;
  final DateTime? updatedAt;
  final DateTime? closedAt;
  final String? botPhase;

  /// The trip the chat is about, when the server sends it.
  final Map<String, dynamic>? trip;

  bool get isOpen => status == 'open';

  static SupportChatSummary? fromJson(Map<String, dynamic> j) {
    final id = (j['id'] as num?)?.toInt() ?? int.tryParse('${j['id']}');
    if (id == null) return null;
    final subject = _str(j['subject']);
    final title = _str(j['title']) ??
        (subject != null && !_genericSubjects.contains(subject.toLowerCase())
            ? subject
            : null);
    Object? last = j['last_message'];
    if (last is Map) last = last['message'] ?? last['text'];
    final trip = j['trip'];
    return SupportChatSummary(
      id: id,
      status: (_str(j['status']) ?? 'open').toLowerCase(),
      title: title,
      lastMessage: _str(last),
      lastSender: _str(j['last_sender'])?.toLowerCase(),
      lastSenderName: _str(j['last_sender_name']),
      agentName: _str(j['agent_name']),
      updatedAt: _date(j['updated_at']) ?? _date(j['created_at']),
      closedAt: _date(j['closed_at']),
      botPhase: _str(j['bot_phase']),
      trip: trip is Map ? Map<String, dynamic>.from(trip) : null,
    );
  }

  static List<SupportChatSummary> listFrom(List<dynamic> rows) => [
        for (final r in rows)
          if (r is Map)
            if (fromJson(Map<String, dynamic>.from(r)) case final s?) s,
      ];
}

// ── Message payloads ────────────────────────────────────────────────────

/// Marker the backend stores in place of a message body for a file.
const String kSupportAttachPrefix = '||ATT||';

const _audioExts = {
  '.m4a', '.mp3', '.aac', '.wav', '.ogg', '.oga', '.opus', '.webm', '.caf',
  '.mp4a', '.amr',
};

/// A voice note: the audio, how long it is and what it says (the transcript
/// is under the bubble, so support and the person can read it too).
class SupportVoice {
  const SupportVoice({this.url, this.durationS, this.transcript});

  final String? url;
  final double? durationS;
  final String? transcript;

  bool get playable => url != null && url!.isNotEmpty;
}

Map<String, dynamic>? _asMap(Object? v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  if (v is String) {
    final s = v.trim();
    if (s.startsWith('{')) {
      try {
        final d = jsonDecode(s);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
  }
  return null;
}

double? _num(Object? v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}');
}

bool _isAudioUrl(String url) {
  final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
  for (final e in _audioExts) {
    if (path.endsWith(e)) return true;
  }
  return false;
}

/// The voice note inside a message row, or null. The server's shape is
/// read defensively (2026-12-14 contract: an attachment whose payload has
/// `kind: "voice"`, `url`, `duration_s`, `transcript`): the payload may sit
/// in `attachment` / `payload` / `meta`, at the top of the row, or as JSON
/// after the attachment marker; a bare marker with an audio file is a voice
/// note without a transcript. A missing field just is not shown.
SupportVoice? parseSupportVoice(Map<String, dynamic> m) {
  final text = (m['message'] ?? '').toString();
  final afterMarker = text.startsWith(kSupportAttachPrefix)
      ? text.substring(kSupportAttachPrefix.length).trim()
      : null;

  Map<String, dynamic>? payload;
  for (final key in const ['attachment', 'payload', 'meta']) {
    final p = _asMap(m[key]);
    if (p != null && (p['kind'] ?? p['type'])?.toString() == 'voice') {
      payload = p;
      break;
    }
  }
  if (payload == null && (m['kind'] ?? '').toString() == 'voice') {
    payload = m;
  }
  if (payload == null && afterMarker != null) {
    final p = _asMap(afterMarker);
    if (p != null && (p['kind'] ?? p['type'])?.toString() == 'voice') {
      payload = p;
    }
  }

  String? markerUrl;
  if (afterMarker != null &&
      afterMarker.isNotEmpty &&
      !afterMarker.startsWith('{')) {
    markerUrl = afterMarker;
  }

  if (payload == null) {
    if (markerUrl != null && _isAudioUrl(markerUrl)) {
      return SupportVoice(
        url: markerUrl,
        transcript: _str(m['transcript']),
        durationS: _num(m['duration_s']),
      );
    }
    return null;
  }
  final url = _str(payload['url']) ??
      _str(payload['signed_url']) ??
      _str(m['url']) ??
      markerUrl;
  return SupportVoice(
    url: url,
    durationS: _num(payload['duration_s']) ??
        _num(payload['duration']) ??
        _num(m['duration_s']),
    transcript: _str(payload['transcript']) ?? _str(m['transcript']),
  );
}

/// A button the robot offers under its answer ("Sí, otro conductor").
class SupportQuickReply {
  const SupportQuickReply(this.label, this.send);
  final String label;

  /// What tapping it sends (the label unless the server says otherwise).
  final String send;
}

/// The robot's quick replies on a message row — only what the server sends
/// (`quick_replies` / `options` / `suggestions` / `choices`, strings or
/// `{label, value}`), never invented. Capped at 6.
List<SupportQuickReply> parseSupportQuickReplies(Map<String, dynamic> m) {
  Object? raw;
  final sources = <Map<String, dynamic>>[
    m,
    if (_asMap(m['attachment']) case final a?) a,
    if (_asMap(m['payload']) case final p?) p,
    if (_asMap(m['meta']) case final x?) x,
  ];
  outer:
  for (final src in sources) {
    for (final key in const ['quick_replies', 'options', 'suggestions', 'choices']) {
      final v = src[key];
      if (v is List && v.isNotEmpty) {
        raw = v;
        break outer;
      }
    }
  }
  if (raw is! List) return const [];
  final out = <SupportQuickReply>[];
  for (final e in raw) {
    if (out.length >= 6) break;
    if (e is String) {
      final s = e.trim();
      if (s.isNotEmpty) out.add(SupportQuickReply(s, s));
    } else if (e is Map) {
      final label = _str(e['label']) ?? _str(e['text']) ?? _str(e['title']);
      if (label == null) continue;
      final send = _str(e['value']) ?? _str(e['message']) ?? _str(e['send']) ?? label;
      out.add(SupportQuickReply(label, send));
    }
  }
  return out;
}

/// A system row that marks the chat closing or being reopened — drawn as a
/// gold divider instead of the grey pill.
enum SupportSystemEvent { none, closed, reopened }

SupportSystemEvent supportSystemEvent({
  required String role,
  required String text,
  Object? event,
}) {
  final e = (event ?? '').toString().toLowerCase();
  if (e.contains('reopen')) return SupportSystemEvent.reopened;
  if (e == 'closed' || e == 'chat_closed' || e == 'close') {
    return SupportSystemEvent.closed;
  }
  if (role != 'system') return SupportSystemEvent.none;
  final t = text.toLowerCase();
  if (t.contains('reabri') || t.contains('reopen')) {
    return SupportSystemEvent.reopened;
  }
  if ((t.contains('cerr') && (t.contains('chat') || t.contains('conversaci'))) ||
      t.contains('chat closed') ||
      t.contains('conversation closed') ||
      t.contains('closed this chat') ||
      t.contains('closed the chat')) {
    return SupportSystemEvent.closed;
  }
  return SupportSystemEvent.none;
}

/// Extra fields of a message row worth keeping in the on-device cache
/// (voice notes, quick replies, events), as plain JSON values.
const List<String> kSupportExtraMessageFields = [
  'attachment',
  'payload',
  'meta',
  'kind',
  'url',
  'duration_s',
  'transcript',
  'quick_replies',
  'options',
  'suggestions',
  'choices',
  'event',
];

/// [v] as plain JSON values (maps with string keys, lists, primitives), or
/// null when it cannot be stored.
Object? supportPlainJson(Object? v) {
  if (v == null || v is num || v is String || v is bool) return v;
  if (v is List) return [for (final e in v) supportPlainJson(e)];
  if (v is Map) {
    return <String, dynamic>{
      for (final e in v.entries) e.key.toString(): supportPlainJson(e.value),
    };
  }
  return null;
}

// ── Grouping ────────────────────────────────────────────────────────────

/// One message as the grouping sees it. [side] is 'me' or 'support';
/// [standalone] rows (system pills, dividers) never join a group.
class SupportGroupInput {
  const SupportGroupInput({
    required this.side,
    required this.sender,
    required this.time,
    this.standalone = false,
  });

  final String side;
  final String sender;
  final DateTime time;
  final bool standalone;
}

/// Where a message sits in its group: the name goes above the [first], the
/// tail, avatar and time under the [last]; [dayBreak] = a day chip goes
/// above it.
class SupportGroupPos {
  const SupportGroupPos({
    required this.first,
    required this.last,
    required this.dayBreak,
  });

  final bool first;
  final bool last;
  final bool dayBreak;
}

/// Consecutive messages from one side (and, for support, one sender) stick
/// together — unless a day changes, a system row sits between them or more
/// than [maxGap] passed.
List<SupportGroupPos> supportGroupPositions(
  List<SupportGroupInput> items, {
  Duration maxGap = const Duration(minutes: 10),
}) {
  bool joins(SupportGroupInput a, SupportGroupInput b) {
    if (a.standalone || b.standalone) return false;
    if (a.side != b.side) return false;
    if (a.side != 'me' && a.sender != b.sender) return false;
    final la = a.time.toLocal(), lb = b.time.toLocal();
    if (la.year != lb.year || la.month != lb.month || la.day != lb.day) {
      return false;
    }
    return lb.difference(la).abs() <= maxGap;
  }

  bool sameDay(DateTime a, DateTime b) {
    final la = a.toLocal(), lb = b.toLocal();
    return la.year == lb.year && la.month == lb.month && la.day == lb.day;
  }

  final out = <SupportGroupPos>[];
  for (var i = 0; i < items.length; i++) {
    final prev = i > 0 ? items[i - 1] : null;
    final next = i + 1 < items.length ? items[i + 1] : null;
    out.add(SupportGroupPos(
      first: prev == null || !joins(prev, items[i]),
      last: next == null || !joins(items[i], next),
      dayBreak: prev == null || !sameDay(prev.time, items[i].time),
    ));
  }
  return out;
}

// ── The trip a chat is about ────────────────────────────────────────────

/// The first part of an address ("617 SE 17th St, Fort Lauderdale…" →
/// "617 SE 17th St").
String supportShortPlace(String? address) {
  final a = (address ?? '').trim();
  if (a.isEmpty) return '';
  final i = a.indexOf(',');
  return i > 0 ? a.substring(0, i).trim() : a;
}

/// The trip card under the chat header, read from a trip row.
class SupportTripInfo {
  const SupportTripInfo({
    required this.status,
    this.id,
    this.pickup,
    this.dropoff,
    this.fare,
    this.when,
    this.arrivedAt,
    this.riderName,
  });

  final int? id;
  final String status;
  final String? pickup;
  final String? dropoff;
  final double? fare;
  final DateTime? when;
  final DateTime? arrivedAt;
  final String? riderName;

  static const _pickupPhase = {
    'accepted',
    'driver_en_route',
    'arrived',
    'scheduled_active',
  };

  bool get driverPickupPhase => _pickupPhase.contains(status);
  bool get inTrip => status == 'in_trip';
  bool get active => driverPickupPhase || inTrip || status == 'requested';

  static SupportTripInfo? fromJson(Map<String, dynamic>? j) {
    if (j == null || j.isEmpty) return null;
    final pickup = _str(j['pickup_address']);
    final dropoff = _str(j['dropoff_address']);
    if (pickup == null && dropoff == null) return null;
    final rider = _str(j['rider_name']) ??
        [_str(j['rider_first_name']), _str(j['rider_last_name'])]
            .whereType<String>()
            .join(' ');
    return SupportTripInfo(
      id: (j['id'] as num?)?.toInt(),
      status: (_str(j['status']) ?? '').toLowerCase(),
      pickup: pickup,
      dropoff: dropoff,
      fare: _num(j['fare']),
      when: _date(j['scheduled_at']) ?? _date(j['created_at']),
      arrivedAt: _date(j['arrived_at']),
      riderName: rider.isEmpty ? null : rider,
    );
  }
}

// ── Offline preview ─────────────────────────────────────────────────────

/// What the chat screen paints with no network at all — the widget tests
/// and the design renders. Rows have the shape of the messages endpoint.
@immutable
class SupportChatPreview {
  const SupportChatPreview({
    required this.chatId,
    this.messages = const [],
    this.summary,
    this.role = 'rider',
    this.agentName,
    this.trip,
    this.userTyping = false,
    this.agentTyping = false,
    this.text,
  });

  final int chatId;
  final List<Map<String, dynamic>> messages;
  final SupportChatSummary? summary;

  /// 'rider' | 'driver'.
  final String role;
  final String? agentName;
  final Map<String, dynamic>? trip;
  final bool userTyping;
  final bool agentTyping;

  /// Already in the text field.
  final String? text;
}
