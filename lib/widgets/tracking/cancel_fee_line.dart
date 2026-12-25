import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/cancel_fee_strings.dart';
import '../../services/api_service.dart';

/// The sentence of a server quote (`GET /trips/{id}/cancel-quote`). Pure, so
/// a test can read every rule without a network.
String cancelQuoteText(S s, Map<String, dynamic> quote, {String? inTripText}) {
  final rule = quote['rule']?.toString() ?? '';
  final fee = (quote['fee'] as num?)?.toDouble() ?? 0.0;
  final money = fee.toStringAsFixed(2);
  if (rule == 'full_fare') return inTripText ?? s.cancelCostsNow(money);
  if (fee <= 0) {
    final left = (quote['free_seconds_left'] as num?)?.toInt() ?? 0;
    return rule == 'free_window' && left > 0
        ? s.cancelFreeFor(s.cancelFreeLeft(left))
        : s.cancelIsFreeNow;
  }
  if (rule == 'vip_at_pickup') return s.cancelCostsVipAtPickup(money);
  final miles = (quote['miles'] as num?)?.toDouble();
  if (rule == 'distance' && miles != null && miles >= 0.1) {
    return s.cancelCostsDistance(money, miles.toStringAsFixed(1));
  }
  return s.cancelCostsNow(money);
}

/// What cancelling costs right now, read from the server while the confirm
/// dialog is open (owner 2026-12-25) and read again every [refresh] so the
/// amount on screen is the amount charged. [onToken] hands the dialog the
/// signed token of the amount last shown — null while nothing was shown, and
/// then the server keeps the flat fee [fallback] describes.
class CancelFeeLine extends StatefulWidget {
  const CancelFeeLine({
    super.key,
    required this.tripId,
    required this.fallback,
    required this.style,
    this.inTripText,
    this.onToken,
    this.loader,
    this.refresh = const Duration(seconds: 20),
  });

  final int? tripId;
  final String fallback;
  final TextStyle style;
  final String? inTripText;
  final ValueChanged<String?>? onToken;
  final Future<Map<String, dynamic>> Function(int tripId)? loader;
  final Duration refresh;

  @override
  State<CancelFeeLine> createState() => _CancelFeeLineState();
}

class _CancelFeeLineState extends State<CancelFeeLine> {
  Map<String, dynamic>? _quote;
  bool _failed = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(widget.refresh, (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final id = widget.tripId;
    if (id == null) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    try {
      final q = await (widget.loader ?? ApiService.cancelQuote)(id);
      if (!mounted) return;
      if (q['fee'] is! num || q['token'] is! String) throw StateError('no quote');
      setState(() {
        _quote = q;
        _failed = false;
      });
      widget.onToken?.call(q['token'] as String);
    } catch (e) {
      debugPrint('[CancelFeeLine] quote for trip $id failed: $e');
      if (!mounted) return;
      // A quote already on screen stays there for its three minutes; with
      // none, the older sentence and the flat fee it describes.
      if (_quote == null) {
        setState(() => _failed = true);
        widget.onToken?.call(null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final q = _quote;
    final text = q != null
        ? cancelQuoteText(s, q, inTripText: widget.inTripText)
        : (_failed ? widget.fallback : s.cancelFeeChecking);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: Text(
        text,
        key: ValueKey(text),
        textAlign: TextAlign.center,
        style: widget.style,
      ),
    );
  }
}
