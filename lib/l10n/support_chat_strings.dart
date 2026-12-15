import 'app_localizations.dart';

/// The support chat redesign (owner 2026-12-14, drawing
/// https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE): the conversation,
/// "Tus conversaciones", the closed-chat bar and the voice-note bubble.
/// Rider and driver share every word here; none of them names the panel
/// (CLAUDE.md #45).
extension SupportChatStrings on S {
  bool get _sp => isSpanish;

  // ── Header ──
  /// Rider side of support, under the agent's name.
  String get supportBrand => _sp ? 'Soporte Cruise' : 'Cruise Support';

  /// Driver side of support (the driver assistant).
  String get supportDriverBrand =>
      _sp ? 'Soporte para conductores' : 'Driver Support';
  String get supportOnline => _sp ? 'En línea' : 'Online';

  /// The person is typing: the robot waits for them.
  String get supportReading => _sp ? 'Leyendo…' : 'Reading…';

  /// Support (robot or a person) is writing.
  String get supportTyping => _sp ? 'Escribiendo…' : 'Typing…';
  String get supportFindingAgent =>
      _sp ? 'Buscando agente…' : 'Finding an agent…';

  /// "Cerrada · 8 dic".
  String supportClosedOn(String day) =>
      _sp ? 'Cerrada · $day' : 'Closed · $day';
  String get supportClosedShort => _sp ? 'Cerrada' : 'Closed';
  String get supportMoreOptions => _sp ? 'Más opciones' : 'More options';
  String get supportMenuConversations =>
      _sp ? 'Tus conversaciones' : 'Your conversations';
  String get supportMenuCall => _sp ? 'Llamar a soporte' : 'Call support';
  String get supportMenuEnd => _sp ? 'Terminar chat' : 'End chat';

  // ── Trip card under the header ──
  String supportTripToday(String clock) =>
      _sp ? 'Tu viaje de hoy · $clock' : 'Your trip today · $clock';
  String supportTripOn(String day, String clock) =>
      _sp ? 'Tu viaje · $day · $clock' : 'Your trip · $day · $clock';
  String get supportTripPlain => _sp ? 'Tu viaje' : 'Your trip';
  String supportTripPickup(String name) => _sp
      ? 'Viaje en curso · Recoger a $name'
      : 'Current trip · Pick up $name';
  String get supportTripPickupRider => _sp
      ? 'Viaje en curso · Recoger al pasajero'
      : 'Current trip · Pick up the rider';
  String supportTripDropoff(String name) => _sp
      ? 'Viaje en curso · Dejar a $name'
      : 'Current trip · Drop off $name';
  String get supportTripDropoffRider => _sp
      ? 'Viaje en curso · Dejar al pasajero'
      : 'Current trip · Drop off the rider';
  String supportArrivedAt(String clock) =>
      _sp ? 'llegaste $clock' : 'arrived $clock';

  // ── Day chips and times ──
  String get supportToday => _sp ? 'Hoy' : 'Today';
  String get supportYesterday => _sp ? 'Ayer' : 'Yesterday';

  /// "8 dic" / "Dec 8" — with the year when it is not this year. Built by
  /// hand: the app never calls initializeDateFormatting (CLAUDE.md #73).
  String supportShortDate(DateTime t, {DateTime? now}) {
    const moEs = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago',
        'sep', 'oct', 'nov', 'dic'];
    const moEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug',
        'Sep', 'Oct', 'Nov', 'Dec'];
    final n = now ?? DateTime.now();
    final base = _sp
        ? '${t.day} ${moEs[t.month - 1]}'
        : '${moEn[t.month - 1]} ${t.day}';
    return t.year == n.year ? base : (_sp ? '$base ${t.year}' : '$base, ${t.year}');
  }

  /// "3:22 PM" in both languages, as the rest of the app (bookedClock).
  String supportClock(DateTime t) {
    final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h12:${t.minute.toString().padLeft(2, '0')} '
        '${t.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Day chip over a day's messages: "Hoy", "Ayer", "8 dic".
  String supportDayChip(DateTime t, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final d = DateTime(t.year, t.month, t.day);
    final today = DateTime(n.year, n.month, n.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return supportToday;
    if (diff == 1) return supportYesterday;
    return supportShortDate(t, now: n);
  }

  /// Inside a divider: "hoy 10:14 AM", "ayer 3:31 PM", "8 dic".
  String supportWhen(DateTime t, {DateTime? now}) {
    final n = now ?? DateTime.now();
    final d = DateTime(t.year, t.month, t.day);
    final today = DateTime(n.year, n.month, n.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return _sp ? 'hoy ${supportClock(t)}' : 'today ${supportClock(t)}';
    if (diff == 1) {
      return _sp ? 'ayer ${supportClock(t)}' : 'yesterday ${supportClock(t)}';
    }
    return supportShortDate(t, now: n);
  }

  // ── Dividers ──
  String supportChatClosedDivider(String when) =>
      _sp ? 'Chat cerrado · $when' : 'Chat closed · $when';
  String get supportChatClosedDividerBare => _sp ? 'Chat cerrado' : 'Chat closed';
  String supportReopenedDivider(String when) => _sp
      ? 'Soporte reabrió tu conversación · $when'
      : 'Support reopened your conversation · $when';
  String get supportReopenedDividerBare => _sp
      ? 'Soporte reabrió tu conversación'
      : 'Support reopened your conversation';

  /// Under the messages while the person types (the robot waits).
  String supportWaitsForYou(String name) => _sp
      ? '$name espera a que termines de escribir'
      : '$name is waiting for you to finish typing';

  // ── Closed chat (read-only) ──
  String supportClosedBarTitle(DateTime? closedAt, {DateTime? now}) {
    if (closedAt == null) {
      return _sp
          ? 'Esta conversación está cerrada'
          : 'This conversation is closed';
    }
    final n = now ?? DateTime.now();
    final d = DateTime(closedAt.year, closedAt.month, closedAt.day);
    final diff = DateTime(n.year, n.month, n.day).difference(d).inDays;
    if (diff == 0) {
      return _sp
          ? 'Esta conversación se cerró hoy'
          : 'This conversation closed today';
    }
    if (diff == 1) {
      return _sp
          ? 'Esta conversación se cerró ayer'
          : 'This conversation closed yesterday';
    }
    final day = supportShortDate(closedAt, now: n);
    return _sp
        ? 'Esta conversación se cerró el $day'
        : 'This conversation closed on $day';
  }

  String get supportClosedBarHint => _sp
      ? 'Si soporte la reabre, te llega un aviso y sigue aquí mismo.'
      : "If support reopens it, you'll get a notification and it continues right here.";

  // ── Input bar ──
  String get supportTypeMessage =>
      _sp ? 'Escribe un mensaje…' : 'Write a message…';
  String get supportAttach => _sp ? 'Adjuntar' : 'Attach';
  String get supportSend => _sp ? 'Enviar' : 'Send';
  String get supportVoiceNote => _sp ? 'Nota de voz' : 'Voice note';
  String get supportVoiceSoonTitle => _sp ? 'Notas de voz' : 'Voice notes';
  String get supportVoiceSoonBody => _sp
      ? 'Las notas de voz llegan con la próxima versión de la app'
      : 'Voice notes are coming with the next app version';
  String get supportGotIt => _sp ? 'Entendido' : 'Got it';

  // ── Recording a voice note (build ≥ 762) ──
  String get supportVoiceSlideToCancel =>
      _sp ? 'Desliza para cancelar' : 'Slide to cancel';
  String get supportVoiceCancel =>
      _sp ? 'Cancelar nota de voz' : 'Cancel voice note';
  String get supportVoiceRecording =>
      _sp ? 'Grabando nota de voz' : 'Recording voice note';
  String get supportVoiceToText => _sp ? 'Pasar a texto' : 'Convert to text';
  String get supportVoiceSendAudio => _sp ? 'Enviar audio' : 'Send audio';
  String get supportVoiceHoldToRecord => _sp
      ? 'Mantén presionado el micrófono para grabar.'
      : 'Hold the mic to record.';
  String get supportVoiceMicReady => _sp
      ? 'Listo. Mantén presionado el micrófono para grabar.'
      : 'All set. Hold the mic to record.';
  String get supportVoiceMaxReached => _sp
      ? 'Las notas de voz duran hasta 2 minutos.'
      : 'Voice notes can be up to 2 minutes long.';
  String get supportVoiceMicTitle =>
      _sp ? 'Permite el micrófono' : 'Allow the microphone';
  String get supportVoiceMicBody => _sp
      ? 'Para grabar notas de voz, Cruise necesita acceso al micrófono. Actívalo en Ajustes.'
      : 'To record voice notes, Cruise needs access to the microphone. Turn it on in Settings.';
  String get supportOpenSettings => _sp ? 'Abrir ajustes' : 'Open Settings';
  String get supportNotNow => _sp ? 'Ahora no' : 'Not now';
  String get supportRetry => _sp ? 'Reintentar' : 'Retry';
  String get supportVoiceRecordError => _sp
      ? 'No se pudo grabar. Intenta de nuevo.'
      : "Couldn't record. Please try again.";
  String get supportVoiceSendError => _sp
      ? 'No se pudo enviar la nota de voz. Intenta de nuevo.'
      : "Couldn't send the voice note. Please try again.";
  String get supportVoiceTranscribeError => _sp
      ? 'No se pudo pasar a texto. Intenta de nuevo o envíala como audio.'
      : "Couldn't convert it to text. Try again or send it as audio.";
  String get supportVoiceNothingHeard => _sp
      ? 'No se entendió el audio. Puedes enviarlo como audio o grabar otra vez.'
      : "We couldn't make out the audio. Send it as audio or record again.";

  // ── Voice bubble ──
  /// Under a voice bubble: "3:41 PM · nota de voz".
  String get supportVoiceTag => _sp ? 'nota de voz' : 'voice note';
  String get supportVoicePlay =>
      _sp ? 'Reproducir nota de voz' : 'Play voice note';
  String get supportVoicePause => _sp ? 'Pausar nota de voz' : 'Pause voice note';
  String get supportVoiceUnavailable =>
      _sp ? 'Audio no disponible' : 'Audio unavailable';
  String get supportVoicePlayError =>
      _sp ? 'No se pudo reproducir el audio.' : "Couldn't play the audio.";

  // ── "Tus conversaciones" ──
  String get supportPageTitle => _sp ? 'Soporte' : 'Support';
  String get supportNewConversation =>
      _sp ? 'Nueva conversación' : 'New conversation';
  String get supportNewConversationSub => _sp
      ? 'Te respondemos en minutos, en español o inglés'
      : 'We reply in minutes, in English or Spanish';
  String get supportYourConversations =>
      _sp ? 'TUS CONVERSACIONES' : 'YOUR CONVERSATIONS';
  String get supportOpenPill => _sp ? 'Abierta' : 'Open';
  String get supportClosedPill => _sp ? 'Cerrada' : 'Closed';
  String get supportYou => _sp ? 'Tú' : 'You';
  String get supportAttachmentPreview =>
      _sp ? 'Archivo adjunto' : 'Attachment';
  String get supportConversationFallbackTitle =>
      _sp ? 'Conversación con soporte' : 'Support conversation';
  String get supportConversationsEmpty => _sp
      ? 'Aquí verás tus conversaciones con soporte.'
      : 'Your conversations with support show up here.';
  String get supportConversationsError => _sp
      ? 'No se pudieron cargar tus conversaciones. Toca para intentar otra vez.'
      : "Couldn't load your conversations. Tap to try again.";
}
