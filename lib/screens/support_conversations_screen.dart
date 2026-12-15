import 'package:flutter/material.dart';

import '../config/page_transitions.dart';
import '../l10n/app_localizations.dart';
import '../l10n/support_chat_strings.dart';
import '../services/api_service.dart';
import '../services/haptic_service.dart';
import '../services/support_chat_model.dart';
import '../widgets/neu_style.dart';
import 'help_screen.dart' show CruiseSupportChatScreen;

/// "Tus conversaciones" (owner 2026-12-14, drawing
/// WScY7v9wH9VSBf8uEviVkE, "rider_history"): conversations no longer get
/// lost. A "Nueva conversación" card on top and every chat the person had
/// with support, open and closed, newest first; a tap opens THAT chat — an
/// open one to keep talking, a closed one to read (only the panel reopens).
/// Riders and drivers share it.
class SupportConversationsScreen extends StatefulWidget {
  const SupportConversationsScreen({super.key, this.load});

  /// Test seam: the rows of `GET /support/chats`.
  final Future<List<Map<String, dynamic>>> Function()? load;

  @override
  State<SupportConversationsScreen> createState() =>
      _SupportConversationsScreenState();
}

class _SupportConversationsScreenState
    extends State<SupportConversationsScreen> with WidgetsBindingObserver {
  static const _gold = Color(0xFFE8C547);
  static const _card = Color(0xFF1C1C24);
  static const _muted = Color(0xFF9A9AA6);

  List<SupportChatSummary>? _chats;
  bool _failed = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    // Up to date without reopening (CLAUDE.md #93): back from the
    // background, and on a support push (a reply, a reopen).
    WidgetsBinding.instance.addObserver(this);
    SupportChatPushSignal.tick.addListener(_onPush);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SupportChatPushSignal.tick.removeListener(_onPush);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _load();
  }

  void _onPush() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final rows = await (widget.load ?? ApiService.getSupportChats)();
      if (!mounted) return;
      setState(() => _chats = SupportChatSummary.listFrom(rows));
    } catch (e) {
      debugPrint('[SupportChat] conversations load failed: $e');
      if (!mounted) return;
      setState(() => _failed = _chats == null);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(SupportChatSummary chat) async {
    HapticService.selectionClick();
    await Navigator.maybeOf(context)?.push(slideFromRightRoute(
      CruiseSupportChatScreen(
        chatId: chat.id,
        summary: chat,
        fromConversations: true,
      ),
    ));
    if (!mounted) return;
    await _load();
  }

  Future<void> _newConversation() async {
    HapticService.selectionClick();
    await Navigator.maybeOf(context)?.push(slideFromRightRoute(
      const CruiseSupportChatScreen(
        newConversation: true,
        fromConversations: true,
      ),
    ));
    if (!mounted) return;
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final chats = _chats;
    return Scaffold(
      backgroundColor: neuBase,
      appBar: AppBar(
        backgroundColor: neuSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          tooltip: s.back,
          icon: const Icon(Icons.arrow_back_ios_new_rounded,
              color: Colors.white, size: 20),
          onPressed: () => Navigator.maybeOf(context)?.maybePop(),
        ),
        title: Text(
          s.supportPageTitle,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: RefreshIndicator(
        color: _gold,
        backgroundColor: _card,
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 32),
          children: [
            _newCard(s),
            const SizedBox(height: 26),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 10),
              child: Text(
                s.supportYourConversations,
                style: const TextStyle(
                  color: Color(0xFF8A8A96),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                ),
              ),
            ),
            if (chats == null && _failed)
              _message(s.supportConversationsError, onTap: _load)
            else if (chats == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: _gold),
                  ),
                ),
              )
            else if (chats.isEmpty)
              _message(s.supportConversationsEmpty)
            else
              Container(
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(20),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < chats.length; i++) ...[
                      if (i > 0)
                        Container(
                          margin: const EdgeInsets.only(left: 72),
                          height: 1,
                          color: Colors.white.withValues(alpha: 0.05),
                        ),
                      _row(s, chats[i]),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _message(String text, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted, fontSize: 14, height: 1.4),
        ),
      ),
    );
  }

  Widget _newCard(S s) {
    return Semantics(
      button: true,
      child: GestureDetector(
        key: const ValueKey('support-new-conversation'),
        onTap: _newConversation,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 18, 14, 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              colors: [
                _gold.withValues(alpha: 0.10),
                const Color(0xFF1A1A21),
                const Color(0xFF1A1A21),
              ],
              stops: const [0.0, 0.55, 1.0],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            border: Border.all(color: _gold.withValues(alpha: 0.28)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: _gold,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.chat_bubble_rounded,
                    color: Color(0xFF1A1405), size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.supportNewConversation,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      s.supportNewConversationSub,
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 13.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded, color: _gold, size: 24),
            ],
          ),
        ),
      ),
    );
  }

  /// "Laura: el reembolso…", "Tú: gracias…" — never a raw attachment marker.
  String _preview(S s, SupportChatSummary c) {
    var text = c.lastMessage ?? '';
    if (text.startsWith(kSupportAttachPrefix)) {
      final voice = parseSupportVoice({'message': text});
      text = voice != null ? s.supportVoiceNote : s.supportAttachmentPreview;
    }
    text = text.replaceAll('\n', ' ').trim();
    if (text.isEmpty) return '';
    final who = switch (c.lastSender) {
      'you' => s.supportYou,
      'support' || 'bot' => c.lastSenderName ?? c.agentName,
      _ => null,
    };
    return who == null ? text : '$who: $text';
  }

  String _time(S s, DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final sameDay =
        t.year == now.year && t.month == now.month && t.day == now.day;
    return sameDay ? s.supportClock(t) : s.supportShortDate(t, now: now);
  }

  Widget _row(S s, SupportChatSummary c) {
    final name = c.agentName ?? c.lastSenderName;
    final initial = (name != null && name.isNotEmpty)
        ? name.characters.first.toUpperCase()
        : 'S';
    final preview = _preview(s, c);
    return InkWell(
      key: ValueKey('support-conversation-${c.id}'),
      onTap: () => _open(c),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: Row(
          children: [
            SizedBox(
              width: 46,
              height: 46,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFFF2D061), Color(0xFFC9A22A)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      initial,
                      style: const TextStyle(
                        color: Color(0xFF1A1405),
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (c.isOpen)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: const Color(0xFF34C759),
                          shape: BoxShape.circle,
                          border: Border.all(color: _card, width: 2.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.title ?? s.supportConversationFallbackTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _time(s, c.isOpen ? c.updatedAt : (c.closedAt ?? c.updatedAt)),
                        style: const TextStyle(color: _muted, fontSize: 13),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _muted, fontSize: 14),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _pill(s, c.isOpen),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(S s, bool open) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: open
            ? const Color(0xFF34C759).withValues(alpha: 0.14)
            : Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        open ? s.supportOpenPill : s.supportClosedPill,
        style: TextStyle(
          color: open ? const Color(0xFF34C759) : const Color(0xFFA8A8B2),
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
