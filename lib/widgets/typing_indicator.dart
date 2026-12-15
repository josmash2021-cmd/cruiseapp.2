import 'package:flutter/material.dart';

/// Animated three-dot typing indicator that mimics "someone is typing..."
///
/// Each dot bounces sequentially with a staggered delay, creating a
/// wave-like animation. Used in the support chat to indicate the agent
/// is preparing a response.
class TypingIndicator extends StatefulWidget {
  const TypingIndicator({
    super.key,
    this.dotSize = 8.0,
    this.dotColor = const Color(0xFFE8C547),
    this.spacing = 4.0,
  });

  final double dotSize;
  final Color dotColor;
  final double spacing;

  @override
  State<TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<TypingIndicator>
    with TickerProviderStateMixin {
  late final List<AnimationController> _controllers;
  late final List<Animation<double>> _animations;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(3, (i) {
      return AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 600),
      );
    });

    _animations = _controllers.map((ctrl) {
      return Tween<double>(begin: 0.0, end: -6.0).animate(
        CurvedAnimation(parent: ctrl, curve: Curves.easeInOut),
      );
    }).toList();

    // Start staggered animation loop
    _startAnimation();
  }

  void _startAnimation() async {
    while (mounted) {
      for (int i = 0; i < 3; i++) {
        if (!mounted) return;
        _controllers[i].forward();
        await Future.delayed(const Duration(milliseconds: 150));
      }
      await Future.delayed(const Duration(milliseconds: 200));
      for (int i = 0; i < 3; i++) {
        if (!mounted) return;
        _controllers[i].reverse();
        await Future.delayed(const Duration(milliseconds: 100));
      }
      await Future.delayed(const Duration(milliseconds: 300));
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(3, (i) {
        return AnimatedBuilder(
          animation: _animations[i],
          builder: (_, child) {
            return Container(
              margin: EdgeInsets.only(
                right: i < 2 ? widget.spacing : 0,
              ),
              child: Transform.translate(
                offset: Offset(0, _animations[i].value),
                child: child,
              ),
            );
          },
          child: Container(
            width: widget.dotSize,
            height: widget.dotSize,
            decoration: BoxDecoration(
              color: widget.dotColor,
              shape: BoxShape.circle,
            ),
          ),
        );
      }),
    );
  }
}

/// A chat bubble containing the typing indicator, styled to look like
/// an incoming agent message.
class TypingBubble extends StatelessWidget {
  const TypingBubble({super.key, this.agentName});

  /// Agent's first name. First letter is shown as the avatar initial.
  final String? agentName;

  @override
  Widget build(BuildContext context) {
    final initial = (agentName != null && agentName!.isNotEmpty)
        ? agentName![0].toUpperCase()
        : 'C';
    return Align(
      alignment: Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // Agent avatar
          Container(
            width: 28,
            height: 28,
            margin: const EdgeInsets.only(right: 6, bottom: 8),
            // Same avatar and bubble as the support chat's messages
            // (2026-12-14 redesign: support bubbles #26262F, light dots).
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xFFF2D061), Color(0xFFC9A22A)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                initial,
                style: const TextStyle(
                  color: Color(0xFF1A1405),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
          // Typing bubble
          Container(
            margin: const EdgeInsets.only(bottom: 8, left: 2),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFF26262F),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(20),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(4),
                bottomRight: Radius.circular(20),
              ),
            ),
            child: const TypingIndicator(dotColor: Color(0xFFD9D9E0)),
          ),
        ],
      ),
    );
  }
}
