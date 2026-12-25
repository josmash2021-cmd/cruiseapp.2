import 'dart:async';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart'
    show openAppSettings;
import '../services/ai_support_service.dart';
import '../config/agent_prompts.dart';
import '../widgets/typing_indicator.dart';
import 'package:flutter/material.dart';
import '../services/haptic_service.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/app_theme.dart';
import '../config/page_transitions.dart';
import '../widgets/neu_style.dart';
import '../widgets/steering_wheel_icon.dart';
import '../l10n/app_localizations.dart';
import '../l10n/support_chat_strings.dart';
import '../services/api_service.dart';
import '../services/support_bubble_controller.dart';
import '../services/support_chat_cache.dart';
import '../services/support_chat_model.dart';
import '../services/support_voice_recorder.dart';
import '../services/user_session.dart';
import '../utils/name_helper.dart';
import '../widgets/support_voice_bubble.dart';
import '../widgets/support_voice_composer.dart';
import 'support_conversations_screen.dart';

/// Fully functional Help & Support screen with topic detail pages,
/// search, FAQs, and contact options.
class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  static const _gold = Color(0xFFE8C547);

  final _searchCtrl = TextEditingController();
  String _query = '';

  /// The topics differ by role — a driver reading "I lost an item" or "My
  /// driver made me feel unsafe" is reading someone else's manual.
  /// getMode answers 'driver' even mid-onboarding, so the Help Center
  /// opened from the To-do hub gets the registration topics too.
  bool _isDriver = false;

  @override
  void initState() {
    super.initState();
    UserSession.getMode().then((mode) {
      if (mounted && mode == 'driver') setState(() => _isDriver = true);
    });
  }

  List<_HelpCategory> _categories() =>
      _isDriver ? _driverCategories() : _riderCategories();

  List<_HelpCategory> _riderCategories() => [
    _HelpCategory(
      title: 'Trips & Fare',
      icon: Icons.directions_car_rounded,
      items: [
        _HelpTopic(
          icon: Icons.receipt_long_rounded,
          title: 'I was charged incorrectly',
          answer:
              'If you believe your fare was incorrect, please review the trip receipt in your ride history. Common reasons for fare differences include route changes, tolls, surge pricing, or wait-time charges.\n\n'
              'Steps to dispute:\n'
              '1. Go to Account → Trips\n'
              '2. Select the trip in question\n'
              '3. Review the fare breakdown\n\n'
              'If the charge still seems wrong, contact our support team using the button below and include your trip date and the amount charged.',
        ),
        _HelpTopic(
          icon: Icons.search_rounded,
          title: 'I lost an item',
          answer:
              'If you left something in your ride, don\'t worry — we can help.\n\n'
              '1. Check your trip history to find the ride details\n'
              '2. Note the driver\'s name, date, and time\n'
              '3. Contact support with these details\n\n'
              'We\'ll reach out to the driver on your behalf. Most items are recovered within 24 hours. Riders and drivers coordinate returns directly; no return fee is charged through the platform.',
        ),
        _HelpTopic(
          icon: Icons.cancel_outlined,
          title: 'Dispute a cancellation fee',
          answer:
              'A cancellation fee applies when a ride is canceled more than 2 minutes after a driver has been assigned and the driver is en route to or at the pickup location: the distance and time your driver already drove toward you, at your category\'s per-mile and per-minute rates — never less than \$5.00, never more than the trip\'s price (on VIP, 60% of the trip once your driver is waiting at the pickup). The app shows the exact amount before you confirm. You can cancel directly in the app at any time before the trip starts — free of charge before a driver is assigned and during the first 2 minutes after assignment. Wait-time charges accrue after 5 free minutes on every trip, 10 on VIP trips (airport trips included; for a scheduled ride, counted from the scheduled pickup time); partial minutes round up.\n\n'
              'You may qualify for a refund if:\n'
              '• The driver cancelled, not you\n'
              '• The driver was significantly delayed\n'
              '• There was a safety concern\n\n'
              'Contact support with your trip details for a review.',
        ),
        _HelpTopic(
          icon: Icons.access_time_rounded,
          title: 'My trip didn\'t happen',
          answer: S.of(context).tripDidntHappenAnswer,
        ),
      ],
    ),
    _HelpCategory(
      title: 'Account & Payment',
      icon: Icons.account_balance_wallet_rounded,
      items: [
        _HelpTopic(
          icon: Icons.credit_card_rounded,
          title: 'Change payment method',
          answer:
              'To change your payment method:\n\n'
              '1. Go to Account → Wallet\n'
              '2. Tap on "Manage payment methods"\n'
              '3. Add a new card or select an existing one\n'
              '4. Set your preferred method as default\n\n'
              'You can use credit cards, debit cards, Google Pay, or Cruise Cash.',
        ),
        _HelpTopic(
          icon: Icons.lock_outline_rounded,
          title: 'I can\'t access my account',
          answer:
              'If you\'re having trouble logging in:\n\n'
              '• Make sure you\'re using the correct email or phone number\n'
              '• Check that your password is correct (passwords are case-sensitive)\n'
              '• Try resetting your password using the "Forgot Password" option\n'
              '• If you used social login, make sure you\'re using the same method\n\n'
              'If none of these work, contact support for account recovery assistance.',
        ),
        _HelpTopic(
          icon: Icons.email_outlined,
          title: 'Update my email or phone',
          answer:
              'To update your contact information:\n\n'
              '1. Go to Account → Settings → Edit Profile\n'
              '2. Tap on the email or phone field\n'
              '3. Enter your new information\n'
              '4. Tap Save\n\n'
              'A verification code will be sent to your new email/phone to confirm the change.',
        ),
        _HelpTopic(
          icon: Icons.delete_outline_rounded,
          title: 'Delete my account',
          answer:
              'We\'re sorry to see you go. To delete your account:\n\n'
              '1. Go to Account → Settings → Privacy\n'
              '2. Scroll to the bottom\n'
              '3. Tap "Delete Account"\n'
              '4. Confirm your decision\n\n'
              '⚠️ This action is permanent and cannot be undone. All your data, trip history, and payment information will be permanently removed.',
        ),
      ],
    ),
    _HelpCategory(
      title: 'Safety',
      icon: Icons.shield_rounded,
      items: [
        _HelpTopic(
          icon: Icons.warning_amber_rounded,
          title: 'Report a safety issue',
          answer:
              'Your safety is our top priority. If you experienced a safety issue during a ride:\n\n'
              '1. If you\'re in immediate danger, call 911 first\n'
              '2. Report the issue through the app as soon as possible\n'
              '3. Provide as much detail as you can\n\n'
              'Our safety team reviews all reports within 1 hour and will follow up with you directly.',
        ),
        _HelpTopic(
          icon: Icons.local_hospital_outlined,
          title: 'I was in an accident',
          answer:
              'If you were in an accident during a Cruise ride:\n\n'
              '1. Ensure everyone is safe — call 911 if there are injuries\n'
              '2. File a police report\n'
              '3. Contact Cruise support immediately\n\n'
              'We have insurance coverage for all rides. Our team will guide you through the claims process and ensure you receive proper support.',
        ),
        _HelpTopic(
          icon: Icons.person_off_rounded,
          title: 'My driver made me feel unsafe',
          answer:
              'We take all safety concerns seriously. If a driver made you feel uncomfortable or unsafe:\n\n'
              '• Report the driver through the app\n'
              '• The driver will be flagged for review\n'
              '• We may temporarily suspend the driver pending investigation\n\n'
              'Your report helps keep the Cruise community safe for everyone.',
        ),
      ],
    ),
    _HelpCategory(
      title: 'Using the App',
      icon: Icons.phone_iphone_rounded,
      items: [
        _HelpTopic(
          icon: Icons.gps_fixed_rounded,
          title: S.of(context).gpsLocationIssues,
          answer:
              'If the app isn\'t detecting your location correctly:\n\n'
              '1. Make sure location services are enabled for Cruise\n'
              '2. Enable "High Accuracy" mode in your device settings\n'
              '3. Restart the app\n'
              '4. Check that you have a stable internet connection\n\n'
              'If issues persist, try clearing the app cache or reinstalling.',
        ),
        _HelpTopic(
          icon: Icons.notifications_off_outlined,
          title: 'Not receiving notifications',
          answer:
              'To fix notification issues:\n\n'
              '1. Check that notifications are enabled in your device settings\n'
              '2. Go to Account → Settings → Notifications and ensure they\'re turned on\n'
              '3. Make sure "Do Not Disturb" mode is off\n'
              '4. Restart your device\n\n'
              'On Android, also check that Cruise isn\'t being restricted by battery optimization.',
        ),
        _HelpTopic(
          icon: Icons.map_outlined,
          title: 'Map not loading',
          answer:
              'If the map isn\'t showing properly:\n\n'
              '1. Check your internet connection\n'
              '2. Make sure Google Play Services is up to date\n'
              '3. Clear the app cache\n'
              '4. Restart the app\n\n'
              'This usually resolves the issue. If not, try reinstalling the app.',
        ),
      ],
    ),
  ];

  /// Driver-side topics — every number below mirrors the real rule in the
  /// backend (review window, tier bands, referral milestones, offer timer),
  /// not marketing copy.
  List<_HelpCategory> _driverCategories() => [
    _HelpCategory(
      title: 'Getting approved',
      icon: Icons.verified_user_outlined,
      items: [
        _HelpTopic(
          icon: Icons.hourglass_top_rounded,
          title: 'When will I be approved?',
          answer:
              'Our team reviews every new driver account, which usually takes 24 to 72 hours.\n\n'
              'You don\'t need to do anything else: the To-do screen updates on its own the moment you\'re approved. '
              'If an item was rejected, it shows the reason and a Resubmit option — fix that item and the review continues.',
        ),
        _HelpTopic(
          icon: Icons.description_outlined,
          title: 'My document was rejected',
          answer:
              'Open the rejected item on your To-do screen — the rejection reason is shown there.\n\n'
              'Most rejections are photo quality:\n'
              '• All four corners of the document visible\n'
              '• No glare or blur, text clearly readable\n'
              '• The document current (not expired)\n\n'
              'Retake the photo and tap Resubmit.',
        ),
        _HelpTopic(
          icon: Icons.fact_check_outlined,
          title: 'Background check status',
          answer:
              'After you accept the background-check disclosure, the screening runs with our verification vendor. '
              'Most checks finish within a few days, and the result appears on your To-do screen automatically.\n\n'
              'If it has been more than a week, contact support and we\'ll look into it.',
        ),
      ],
    ),
    _HelpCategory(
      title: 'Earnings & tiers',
      icon: Icons.payments_outlined,
      items: [
        _HelpTopic(
          icon: Icons.percent_rounded,
          title: 'How much do I earn per trip?',
          answer:
              'You keep 60% of the fare on every trip, in every tier — plus 100% of tips.\n\n'
              'Your trips and earnings are listed in the app so you can verify each payout yourself.',
        ),
        _HelpTopic(
          icon: Icons.account_balance_rounded,
          title: 'When do I get paid?',
          answer:
              'Payouts run weekly, on Mondays (US Central time), through Stripe Connect to your linked bank account.\n\n'
              'Make sure your bank details are set up — a payout can\'t go out without them.',
        ),
        _HelpTopic(
          icon: Icons.directions_car_outlined,
          title: 'Vehicle tiers',
          answer:
              'You never pick a tier — your car does, from its body style, seats and model year:\n\n'
              '• Compact: two-row SUVs, 4-5 seats, 2018 or newer\n'
              '• Standard: four-seat cars (sedans) — 2018 or newer\n'
              '• Premium: three-row SUVs (6+ seats) 2018 or newer\n'
              '• VIP: the luxury three-rows (Suburban, Escalade, Wagoneer and their class) 2018 or newer — these also receive Premium requests\n\n'
              'Vehicles older than 2018 do not qualify for the platform. If your car landed in the wrong tier, contact support and we\'ll review it.',
        ),
        _HelpTopic(
          icon: Icons.card_giftcard_rounded,
          title: 'Driver referral bonuses',
          answer:
              'Refer a new driver with your code:\n\n'
              '• They earn \$25 after their first 2 trips\n'
              '• You earn \$50 when they reach 50 trips within 60 days\n'
              '• You earn \$150 more when they reach 200 trips within 180 days\n\n'
              'Watch the clock: if the 60-day window closes before 50 trips, the referral expires.',
        ),
      ],
    ),
    _HelpCategory(
      title: 'Driving',
      icon: Icons.toggle_on_outlined,
      items: [
        _HelpTopic(
          icon: Icons.wifi_tethering_rounded,
          title: 'Going online and trip offers',
          answer:
              'Toggle GO ONLINE to start receiving offers. Each offer shows the fare, earnings per hour, '
              'distance and duration, and gives you 20 seconds to accept before it goes to the next driver.\n\n'
              'Going offline expires any pending offer, so stay online while you wait.',
        ),
        _HelpTopic(
          icon: Icons.block_rounded,
          title: 'I can\'t go online',
          answer:
              'Going online requires all of these:\n\n'
              '• Your account approved (see "Getting approved")\n'
              '• An approved vehicle set as active\n'
              '• Its documents current: insurance, registration (and inspection where required)\n\n'
              'If everything looks right and it still won\'t let you, contact support.',
        ),
        _HelpTopic(
          icon: Icons.notifications_off_outlined,
          title: 'Not receiving trip offers',
          answer:
              'If you\'re online but no offers arrive:\n\n'
              '1. Check notifications are enabled for Cruise in your device settings\n'
              '2. Make sure "Do Not Disturb" is off\n'
              '3. On Android, exclude Cruise from battery optimization\n'
              '4. Confirm you\'re online — the app shows "Finding trips"\n\n'
              'Offers also depend on rider demand near you.',
        ),
      ],
    ),
    _HelpCategory(
      title: 'Safety & account',
      icon: Icons.shield_outlined,
      items: [
        _HelpTopic(
          icon: Icons.warning_amber_rounded,
          title: 'Report a safety issue',
          answer:
              'If a rider made you feel unsafe or something happened during a trip:\n\n'
              '1. If you\'re in immediate danger, call 911 first\n'
              '2. Report it through the app as soon as you can\n'
              '3. Include the trip details and what happened\n\n'
              'Our safety team reviews every report and follows up with you directly.',
        ),
        _HelpTopic(
          icon: Icons.delete_outline_rounded,
          title: 'Delete my account',
          answer:
              'To delete your driver account:\n\n'
              '1. Go to Account → Settings → Privacy\n'
              '2. Scroll to the bottom\n'
              '3. Tap "Delete Account"\n'
              '4. Confirm your decision\n\n'
              '⚠️ This is permanent: your data, trip history and any unpaid earnings balance are removed.',
        ),
      ],
    ),
  ];

  List<_HelpTopic> get _filteredTopics {
    if (_query.isEmpty) return [];
    final q = _query.toLowerCase();
    final results = <_HelpTopic>[];
    for (final cat in _categories()) {
      for (final item in cat.items) {
        if (item.title.toLowerCase().contains(q) ||
            item.answer.toLowerCase().contains(q)) {
          results.add(item);
        }
      }
    }
    return results;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final searchResults = _filteredTopics;

    return Scaffold(
      backgroundColor: neuBase,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 8),

            // ── Back button ──
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: neuBox(radius: 14, pressed: true),
                  child: Icon(
                    Icons.arrow_back_rounded,
                    color: c.textPrimary,
                    size: 22,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),

            // ── Title ──
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'Help & Support',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: c.textPrimary,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'How can we help you today?',
                style: TextStyle(fontSize: 15, color: c.textSecondary),
              ),
            ),
            const SizedBox(height: 20),

            // ── Search bar ──
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Container(
                decoration: neuBox(radius: 16, pressed: true).copyWith(
                  border: Border.all(
                    color: _query.isNotEmpty
                        ? _gold.withValues(alpha: 0.4)
                        : Colors.white.withValues(alpha: 0.04),
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 2,
                ),
                child: TextField(
                  controller: _searchCtrl,
                  style: TextStyle(color: c.textPrimary, fontSize: 15),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    hintText: S.of(context).searchHelpTopics,
                    hintStyle: TextStyle(color: c.textTertiary, fontSize: 15),
                    icon: Icon(
                      Icons.search_rounded,
                      color: c.textTertiary,
                      size: 22,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? GestureDetector(
                            onTap: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                            child: Icon(
                              Icons.close_rounded,
                              color: c.textTertiary,
                              size: 20,
                            ),
                          )
                        : null,
                  ),
                  onChanged: (v) => setState(() => _query = v.trim()),
                ),
              ),
            ),
            const SizedBox(height: 20),

            // ── Content ──
            Expanded(
              child: _query.isNotEmpty
                  ? _buildSearchResults(c, searchResults)
                  : _buildCategoryList(c),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchResults(AppColors c, List<_HelpTopic> results) {
    if (results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off_rounded, color: c.textTertiary, size: 48),
            const SizedBox(height: 12),
            Text(
              S.of(context).noResultsFound,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              S.of(context).tryDifferentSearch,
              style: TextStyle(fontSize: 14, color: c.textSecondary),
            ),
            const SizedBox(height: 24),
            _contactSupportButton(c),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      itemCount: results.length + 1,
      itemBuilder: (ctx, i) {
        if (i == results.length) {
          return Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 32),
            child: _contactSupportCard(c),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Container(
            decoration: neuBox(radius: 20),
            child: _topicTile(c, results[i]),
          ),
        );
      },
    );
  }

  Widget _buildCategoryList(AppColors c) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      children: [
        _quickFaqSection(c),
        const SizedBox(height: 24),
        ..._categories().map(
          (cat) => Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: _categorySection(c, cat),
          ),
        ),
        _contactSupportCard(c),
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _quickFaqSection(AppColors c) {
    // Chips are search seeds: each must be a substring of some topic's
    // title or answer for this role, or the tap lands on an empty result.
    final faqs = _isDriver
        ? const ['Approved', 'Payout', 'Vehicle tiers', 'Referral', 'Safety']
        : const ['How to pay?', 'Cancel ride', 'Lost item', 'Safety', 'Refund'];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: faqs.map((faq) {
        return GestureDetector(
          onTap: () {
            _searchCtrl.text = faq;
            setState(() => _query = faq);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: neuBox(radius: 20, pressed: true),
            child: Text(
              faq,
              style: const TextStyle(
                color: _gold,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _categorySection(AppColors c, _HelpCategory cat) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 10),
          child: Text(
            cat.title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: c.textTertiary,
            ),
          ),
        ),
        Container(
          decoration: neuBox(radius: 20),
          child: Column(
            children: [
              for (var i = 0; i < cat.items.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: 68,
                    color: Colors.white.withValues(alpha: 0.05),
                  ),
                _topicTile(c, cat.items[i]),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _topicTile(AppColors c, _HelpTopic topic) {
    return GestureDetector(
      onTap: () => _openTopicDetail(topic),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: neuBox(radius: 14, pressed: true),
              child: Icon(topic.icon, color: _gold, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                topic.title,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: c.textTertiary,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  void _openTopicDetail(_HelpTopic topic) {
    Navigator.of(
      context,
    ).push(slideFromRightRoute(_HelpTopicDetailScreen(topic: topic)));
  }

  Widget _contactSupportCard(AppColors c) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: neuBox(radius: 20),
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: neuBox(radius: 16, pressed: true),
            child: const Icon(
              Icons.headset_mic_rounded,
              color: _gold,
              size: 28,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            S.of(context).stillNeedHelp,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            S.of(context).supportAvailable247,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: c.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _contactBtn(
                  icon: Icons.email_outlined,
                  label: S.of(context).emailSupport,
                  onTap: () => _launchEmail(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _contactBtn(
                  icon: Icons.chat_bubble_outline_rounded,
                  label: S.of(context).liveChat,
                  onTap: () => _openLiveChat(context, c),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _contactBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: neuBox(radius: 14, pressed: true),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: _gold, size: 18),
              const SizedBox(width: 8),
              // Flexible: "Chat de soporte en vivo" no longer fits one line
              // on narrow phones next to the e-mail button.
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _gold,
                    height: 1.15,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _contactSupportButton(AppColors c) {
    return SizedBox(
      width: 200,
      height: 54,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: _gold,
          foregroundColor: const Color(0xFF1A1400),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          elevation: 0,
        ),
        onPressed: () => _launchEmail(context),
        child: Text(
          S.of(context).contactSupport,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }

  Future<void> _launchEmail(BuildContext context) async {
    final uri = Uri.parse(
      'mailto:support@cruiseinride.com?subject=Help%20Request',
    );
    if (await canLaunchUrl(uri)) await launchUrl(uri);
  }

  /// "Tus conversaciones" first (2026-12-14): a new conversation, or any
  /// earlier one — open to keep talking, closed to read.
  void _openLiveChat(BuildContext context, AppColors c) {
    Navigator.of(
      context,
    ).push(slideFromRightRoute(const SupportConversationsScreen()));
  }
}

// ─────────────────────────────────────────────────────────
//  Help Topic Detail Screen
// ─────────────────────────────────────────────────────────
class _HelpTopicDetailScreen extends StatefulWidget {
  final _HelpTopic topic;
  const _HelpTopicDetailScreen({required this.topic});
  @override
  State<_HelpTopicDetailScreen> createState() => _HelpTopicDetailScreenState();
}

class _HelpTopicDetailScreenState extends State<_HelpTopicDetailScreen> {
  static const _gold = Color(0xFFE8C547);
  bool _helpful = false;
  bool _voted = false;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Scaffold(
      backgroundColor: neuBase,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: neuBox(radius: 14, pressed: true),
                      child: Icon(
                        Icons.arrow_back_rounded,
                        color: c.textPrimary,
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Text(
                      'Help',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: neuBox(radius: 16, pressed: true),
                      child: Icon(widget.topic.icon, color: _gold, size: 28),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      widget.topic.title,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: c.textPrimary,
                        letterSpacing: -0.3,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      widget.topic.answer,
                      style: TextStyle(
                        fontSize: 15,
                        color: c.textSecondary,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 32),
                    // Was this helpful?
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: neuBox(radius: 16),
                      child: Column(
                        children: [
                          Text(
                            _voted
                                ? 'Thanks for your feedback!'
                                : 'Was this helpful?',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 14),
                          if (!_voted)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _feedbackBtn(
                                  c,
                                  Icons.thumb_up_rounded,
                                  'Yes',
                                  true,
                                ),
                                const SizedBox(width: 12),
                                _feedbackBtn(
                                  c,
                                  Icons.thumb_down_rounded,
                                  'No',
                                  false,
                                ),
                              ],
                            )
                          else
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  _helpful
                                      ? Icons.check_circle_rounded
                                      : Icons.support_agent_rounded,
                                  color: _helpful ? const Color(0xFFE8C547) : _gold,
                                  size: 28,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  _helpful ? 'Glad it helped!' : 'We\'ll connect you with our team.',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _gold,
                          foregroundColor: const Color(0xFF1A1400),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          elevation: 0,
                        ),
                        onPressed: () async {
                          final uri = Uri.parse(
                            'mailto:support@cruiseinride.com?subject=${Uri.encodeComponent(widget.topic.title)}',
                          );
                          if (await canLaunchUrl(uri)) await launchUrl(uri);
                        },
                        icon: const Icon(Icons.headset_mic_rounded, size: 20),
                        label: const Text(
                          'Contact Support',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _feedbackBtn(
    AppColors c,
    IconData icon,
    String label,
    bool isPositive,
  ) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticService.lightImpact();
          setState(() {
            _voted = true;
            _helpful = isPositive;
          });
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          decoration: neuBox(radius: 12, pressed: true),
          child: Row(
            children: [
              Icon(icon, color: c.textSecondary, size: 20),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────
//  Live Support Chat — 3-phase AI agent experience
//  Phase 1: Bot intake (greeting + quick actions)
//  Phase 2: Simulated queue (3-4 min timer)
//  Phase 3: Agent chat (human-like AI responses)
// ─────────────────────────────────────────────────────────
class CruiseSupportChatScreen extends StatefulWidget {
  const CruiseSupportChatScreen({
    super.key,
    this.initialMessage,
    this.inTrip = false,
    this.sessionKey,
    this.chatId,
    this.summary,
    this.newConversation = false,
    this.fromConversations = false,
    this.preview,
    this.voiceDeps,
  });

  /// Paint these rows and states with no network (widget tests, design
  /// renders). Null in the app.
  @visibleForTesting
  final SupportChatPreview? preview;

  /// What voice-note recording talks to (build gate, mic, recorder,
  /// upload). Null in the app = the real plugin and ApiService; widget
  /// tests pass fakes.
  @visibleForTesting
  final SupportVoiceDeps? voiceDeps;

  /// The chat a push notification named (`data.chat_id`), or the row tapped
  /// in "Tus conversaciones". The screen opens THAT chat with its history —
  /// open or closed (2026-12-14: a closed one is read-only, only the panel
  /// reopens it) — never the get-or-create, which hands back whichever chat
  /// is open or a brand-new one. The first frame paints its cached
  /// transcript. Null for the menu / Help entries, which open the open chat.
  final int? chatId;

  /// The "Tus conversaciones" row [chatId] came from: title, status and
  /// close date paint on the first frame.
  final SupportChatSummary? summary;

  /// "Nueva conversación": start from the welcome instead of the last chat
  /// on screen (an open chat, if there is one, still resumes — the server
  /// keeps one open chat per person).
  final bool newConversation;

  /// Opened from "Tus conversaciones": the header's "Tus conversaciones"
  /// goes back instead of stacking the list again.
  final bool fromConversations;

  /// Which chat each open support screen shows — a push for a chat already
  /// on screen refreshes it instead of stacking a second copy.
  static final Map<Object, int?> _onScreen = {};

  /// A support chat screen is showing [chatId] right now.
  static bool isShowing(int chatId) => _onScreen.values.contains(chatId);

  /// Some support chat screen is open (any chat).
  static bool get anyOpen => _onScreen.isNotEmpty;

  /// An open support screen shows [chatId], or has no chat yet (it joins
  /// the one support opened — _onBubbleChat).
  static bool canShow(int chatId) =>
      _onScreen.values.any((v) => v == null || v == chatId);

  /// Which conversation this is. When it differs from the last one opened,
  /// the previous chat is closed server-side and a clean one starts.
  ///
  /// The backend keeps one open chat per user forever, so without this a
  /// driver who asked about trip #398 was still reading that transcript on
  /// trip #400 — and if #398 had been escalated to dispatch, the bot stayed
  /// muted in it (`bot_phase == 'dispatch_takeover'` never replies again).
  /// The trip screen passes `trip:<id>`; a null key means "wherever I left
  /// off", which is what the menu and inbox entry points want.
  final String? sessionKey;

  /// Sent on the user's behalf as soon as the chat is ready.
  ///
  /// The "problem with pickup / dropoff / trip" buttons used to open a form
  /// that asked the driver to pick a reason from a list — while they were
  /// parked with a passenger waiting. Now the tap itself says who they are and
  /// what went wrong, and the agent replies to a real opening line instead of
  /// an empty chat.
  final String? initialMessage;

  /// Opened from inside an active trip. Narrows the quick actions to what can
  /// actually be done mid-ride — nobody driving a passenger needs "document
  /// help" — and adds "change destination", which only exists during a trip.
  final bool inTrip;

  @override
  State<CruiseSupportChatScreen> createState() =>
      _CruiseSupportChatScreenState();
}

enum _ChatPhase { bot, queue, agent }

class _CruiseSupportChatScreenState extends State<CruiseSupportChatScreen> {
  static const _gold = Color(0xFFE8C547);

  final _msgCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _focusNode = FocusNode();
  final List<_ChatMsg> _messages = [];
  final List<_ChatMsg> _bufferedMessages = [];

  /// When the queue card started counting, so the server's arrival row
  /// cannot cut the wait short the moment it lands.
  DateTime? _queueEnteredAt;

  /// Backstop for the handoff: the server's "has joined" row normally ends
  /// the queue, but if that row never comes (backend hiccup) the user must
  /// not sit on "Connecting…" forever — this forces the phase forward.
  Timer? _queueSafetyTimer;

  int? _chatId;
  String? _agentName;
  // 'rider' | 'driver' from the chat payload — the persona the header
  // renders (2026-10-02 redesign: two assistants).
  String? _agentAvatar;
  String _subtitle = '';
  /// Background refresh in flight. Drawn as a thin strip over the transcript
  /// (2026-10-29): the body is on screen from the first frame — cached
  /// transcript or the welcome header — never behind a full-screen spinner.
  bool _syncing = true;
  /// _userRole came from the cache / prefs already; skip the prefs read.
  bool _roleResolved = false;
  /// First server transcript after opening already merged. Until then the
  /// poll merges plainly: no typing theatre for replies that landed while
  /// the app was closed, no count short-circuit against a cached list.
  bool _firstSyncDone = false;

  /// The first message that was unread when the chat opened: "Mensajes
  /// nuevos" sits above it (owner 2026-11-02 — support wrote mid-trip).
  int? _newFromId;
  bool _sending = false;
  /// A file is on its way up — the attach button becomes a spinner and stops
  /// accepting taps, so a driver on a slow signal cannot queue five copies.
  bool _uploading = false;
  bool _chatClosed = false;
  bool _isAgentTyping = false;
  // True while a HUMAN dispatch agent is typing in the panel (polled from
  // the backend; the bot's own typing stays in _isAgentTyping).
  bool _isDispatchTyping = false;
  bool _showQuickActions = true;
  Timer? _pollTimer;
  Timer? _typingDebounce;
  bool _isUserTyping = false;
  String _userRole = 'rider';
  int _pollFailures = 0;
  int _initAttemptCount = 0;

  /// Backstop for the typing bubble: if a reply never arrives (backend
  /// hiccup between send and generation) the bubble must not sit there
  /// forever pretending someone is writing.
  Timer? _typingBackstop;
  Timer? _readingDelayTimer;

  _ChatPhase _phase = _ChatPhase.bot;
  int _queueDuration = 180;

  // Track how many messages were shown before queue started
  int _preQueueMsgCount = 0;

  // ── 2026-12-14 redesign (drawing WScY7v9wH9VSBf8uEviVkE) ──

  /// The chat asked for by id (push / "Tus conversaciones"); cleared when
  /// the person starts a new conversation from a closed one.
  int? _targetChatId;

  /// What the chat is about ("Objeto olvidado") — the header of a closed
  /// chat. From GET /support/chats.
  String? _chatTitle;

  /// When the chat closed (header "Cerrada · 8 dic", the closed bar).
  DateTime? _closedAt;

  /// The trip the chat is about (card under the header).
  SupportTripInfo? _trip;
  Map<String, dynamic>? _summaryTrip;
  bool _tripLoaded = false;

  /// The chat's status from the server (GET /support/chats), every 10 s
  /// while the screen is up — open → closed makes it read-only, closed →
  /// open (the panel reopened it) brings the input back.
  Timer? _statusTimer;
  bool _statusBusy = false;

  /// Typing heartbeat: `typing: true` every 3 s while the field has focus
  /// and the text changed in the last 3 s — the robot waits for the person
  /// to finish (the old code sent `true` on the first keystroke only).
  Timer? _typingHeartbeat;
  DateTime? _lastEditAt;

  /// [CruiseSupportChatScreen.initialMessage] already went out.
  bool _openerSent = false;

  /// Where each message sits in its group, filled by _buildBody for
  /// _buildBubble (name above the first, tail + avatar + time on the last).
  final Map<String, SupportGroupPos> _groupPos = {};

  /// First messages of the support groups that carry the name above them.
  final Set<String> _namedGroups = {};

  // ── Voice notes (build ≥ kFirstVoiceRecordBuild, CLAUDE.md #132e) ──

  /// Hold the mic → record; let go → "Pasar a texto" / "Enviar audio".
  late final SupportVoiceController _voice =
      SupportVoiceController(widget.voiceDeps ?? SupportVoiceDeps.platform())
        ..onAutoStopped = _onVoiceAutoStopped;

  /// How far left the finger slid from where it pressed the mic (≤ 0).
  final ValueNotifier<double> _voiceSlide = ValueNotifier<double>(0);

  /// The pointer holding the mic, and where it landed.
  int? _micPointer;
  double? _micDownX;

  /// The current press went to the recorder: the tap that may follow it
  /// does nothing (no second hint, no sheet on top of the answer).
  bool _micPressStarted = false;

  /// A slide that far left throws the note away.
  static const double _kVoiceSlideCancel = 110;

  /// `typing: true` every 3 s while a note is being recorded or is on
  /// screen: the robot waits for it like for typed words (#132a).
  Timer? _voiceTypingTimer;

  /// A hint or an error about the note, in a line above the composer.
  ({String text, bool error, VoidCallback? retry})? _voiceNotice;
  Timer? _voiceNoticeTimer;

  bool get _isSpanish {
    try {
      return Localizations.localeOf(context).languageCode.startsWith('es');
    } catch (_) {
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    // The rider's floating support bubble steps aside while this chat is
    // open, and looks again when it closes.
    SupportBubbleController.instance.supportChatOpened();
    // Support may write first while this screen sits on the welcome header
    // with no chat (no poll yet). The bubble learns of it from the push it
    // swallows while this screen is open — join that chat from here.
    _bubbleChatSeen = SupportBubbleController.instance.chatId;
    SupportBubbleController.instance.addListener(_onBubbleChat);
    // A support push in the foreground (a reply, the panel reopening a
    // closed chat): re-read status and messages at once.
    SupportChatPushSignal.tick.addListener(_onSupportPush);
    _focusNode.addListener(_onFocusChange);
    // Whether this binary can record, known before the first press.
    _voice.addListener(_onVoiceChanged);
    unawaited(_voice.supported());
    _queueDuration = AiSupportService.randomQueueWait();
    _targetChatId = widget.chatId;
    final preview = widget.preview;
    if (preview != null) {
      _applyPreview(preview);
      return;
    }
    // Cache first (synchronous, before the first build); the network only
    // ever updates in place from the post-frame callback below.
    _hydrateFromCache();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _initChat();
    });
  }

  @override
  void dispose() {
    SupportBubbleController.instance.removeListener(_onBubbleChat);
    SupportBubbleController.instance.supportChatClosed();
    SupportChatPushSignal.tick.removeListener(_onSupportPush);
    _focusNode.removeListener(_onFocusChange);
    CruiseSupportChatScreen._onScreen.remove(this);
    _pollTimer?.cancel();
    _statusTimer?.cancel();
    _typingDebounce?.cancel();
    _typingHeartbeat?.cancel();
    _queueSafetyTimer?.cancel();
    _typingBackstop?.cancel();
    _readingDelayTimer?.cancel();
    // A note being recorded or not yet sent is thrown away with the screen
    // (the controller deletes its temp file).
    final voiceTyping = _voiceTypingTimer != null;
    _voiceTypingTimer?.cancel();
    _voiceTypingTimer = null;
    _voiceNoticeTimer?.cancel();
    _voice.removeListener(_onVoiceChanged);
    _voice.dispose();
    _voiceSlide.dispose();
    // Leaving the chat = not typing any more.
    if ((_isUserTyping || voiceTyping) && _chatId != null) {
      _isUserTyping = false;
      unawaited(ApiService.setSupportTypingStatus(_chatId!, false));
    }
    _msgCtrl.dispose();
    _scrollCtrl.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ── Initialization ──────────────────────────────────────────────────

  /// setState that survives the screen being popped mid-await.
  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  /// The bubble's live chat this screen already knows about (the one at
  /// open, or one it joined) — never joined twice, and a chat this screen
  /// just ended is not brought back before the bubble catches up.
  int? _bubbleChatSeen;
  bool _joiningBubbleChat = false;

  /// No chat on screen yet and the bubble now knows of a live one (support
  /// wrote first): resume it the usual way so the 3 s poll starts. Same
  /// open-chat check as _initChat first — the bubble can still name a chat
  /// that just closed, and resuming that would create an empty new one.
  void _onBubbleChat() {
    final live = SupportBubbleController.instance.chatId;
    if (!mounted || live == null || live == _bubbleChatSeen) return;
    if (_chatId != null || _joiningBubbleChat || _sending) return;
    _bubbleChatSeen = live;
    _joiningBubbleChat = true;
    debugPrint('[SupportChat] support opened chat $live — joining it');
    () async {
      try {
        final chats = await ApiService.getSupportChats();
        if (!mounted || _chatId != null) return;
        if (!chats.any((c) => (c['status'] ?? 'open').toString() == 'open')) {
          return;
        }
        if (await _ensureChat()) await _loadMessages();
      } catch (e) {
        debugPrint('[SupportChat] joining chat $live failed: $e');
        _bubbleChatSeen = null; // the next bubble look tries again
      } finally {
        _joiningBubbleChat = false;
      }
    }();
  }

  /// Paint the first frame from the last known chat (2026-10-29 owner spec:
  /// the support chat has to open instantly). Synchronous, runs inside
  /// initState, so nothing here may touch inherited widgets (no S.of).
  ///
  /// The server stays the truth: _initChat runs right after the first frame
  /// and whatever it answers replaces this — but the user is already
  /// reading. Scoped to the logged-in account: the cache outlives a logout.
  void _hydrateFromCache() {
    final summary = widget.summary;
    if (summary != null) _applySummaryFields(summary);
    // "Nueva conversación" starts from the welcome, not the last chat.
    if (widget.newConversation) return;
    final last = SupportChatCache.lastChat();
    final lastId = (last?['id'] as num?)?.toInt();
    final id = widget.chatId ?? lastId;
    if (id == null) return;
    // No `last` means nothing was ever cached (saveChat always precedes the
    // first saveMessages); a different account's entry is never painted.
    final uid = UserSession.userIdSync();
    if (uid == null || last == null) return;
    if ((last['user_id']?.toString() ?? '') != uid) return;
    if (lastId == id) {
      // A closed chat paints only when it was asked for by id (push, "Tus
      // conversaciones"); the menu entry looks for the open one instead.
      if ((last['status'] as String?) == 'closed' && widget.chatId == null) {
        return;
      }
      _agentName = last['agent_name'] as String? ?? _agentName;
      _agentAvatar = last['agent_avatar'] as String?;
      final role = last['role'] as String?;
      if (role != null && role.isNotEmpty) {
        _userRole = role;
        _roleResolved = true;
      }
      _applyBotPhase(last['bot_phase'] as String?);
    }
    _chatId = id;
    _messages
      ..clear()
      ..addAll(SupportChatCache.messages(id).map(_msgFromJson))
      ..sort((a, b) => a.time.compareTo(b.time));
  }

  /// Server `bot_phase` → local phase. One place for the cache, the resume
  /// call and the poll so the three can never disagree.
  void _applyBotPhase(String? botPhase) {
    if (botPhase == 'agent_active' ||
        botPhase == 'escalated' ||
        botPhase == 'dispatch_takeover') {
      _phase = _ChatPhase.agent;
      _showQuickActions = false;
    }
  }

  /// [CruiseSupportChatScreen.preview]: everything from the given rows, no
  /// network, no timers.
  void _applyPreview(SupportChatPreview p) {
    _userRole = p.role;
    _roleResolved = true;
    _chatId = p.chatId;
    _agentName = p.agentName;
    _agentAvatar = p.role;
    _syncing = false;
    _firstSyncDone = true;
    _tripLoaded = true;
    final summary = p.summary;
    if (summary != null) _applySummaryFields(summary);
    _messages
      ..addAll(p.messages.map(_msgFromJson))
      ..sort((a, b) => a.time.compareTo(b.time));
    if (_messages.any(_isMine)) _showQuickActions = false;
    _trip = SupportTripInfo.fromJson(p.trip);
    _isUserTyping = p.userTyping;
    _isAgentTyping = p.agentTyping;
    final text = p.text;
    if (text != null) _msgCtrl.text = text;
  }

  /// A "Tus conversaciones" / GET /support/chats row → the header fields.
  /// No setState and no inherited widgets: it also runs inside initState.
  void _applySummaryFields(SupportChatSummary s) {
    _chatTitle = s.title ?? _chatTitle;
    _chatClosed = !s.isOpen;
    _closedAt = s.closedAt ?? (_chatClosed ? (_closedAt ?? s.updatedAt) : null);
    final agent = s.agentName;
    if (agent != null && agent.isNotEmpty) _agentName ??= agent;
    _applyBotPhase(s.botPhase);
    if (s.trip != null) _summaryTrip = s.trip;
  }

  _ChatMsg _msgFromJson(Map<String, dynamic> m) {
    final text = (m['message'] ?? '').toString();
    final role = (m['sender_role'] ?? '').toString();
    return _ChatMsg(
      id: (m['id'] as num?)?.toInt(),
      text: text,
      role: role,
      // The server sends UTC; every clock on screen is the phone's.
      time: DateTime.tryParse((m['created_at'] ?? '').toString())?.toLocal() ??
          DateTime.now(),
      senderName: (m['sender_name'] ?? '').toString(),
      isRead: m['is_read'] == true,
      voice: parseSupportVoice(m),
      quickReplies: parseSupportQuickReplies(m),
      event: supportSystemEvent(role: role, text: text, event: m['event']),
    );
  }

  /// Background sync. Never gates the first frame: the body is already on
  /// screen and only the thin "updating…" strip shows this is running.
  ///
  /// Awaits on this path, in order: role (prefs, skipped when cached), the
  /// open-chat lookup (GET /support/chats — only with nothing cached and no
  /// chat named by a push), resume (POST /support/chats, get-or-create) and
  /// the transcript (GET …/messages). The old version awaited all of them
  /// behind a full-screen spinner — three sequential round-trips, each with
  /// retries, before a single message was visible.
  Future<void> _initChat() async {
    _initAttemptCount++;
    if (_initAttemptCount > 3) {
      _initAttemptCount = 0;
      _setState(() => _syncing = false);
      return;
    }
    _setState(() => _syncing = true);
    try {
      if (!_roleResolved) {
        final mode = await UserSession.getMode();
        if (!mounted) return;
        _userRole = mode.isNotEmpty ? mode : 'rider';
        _roleResolved = true;
      }

      // The boot probe (main.dart) already settled the best URL — awaiting
      // another one here used to add up to 4 s to every chat open
      // (2026-10-20, user report: ~10 s to load the chat the first time).
      unawaited(ApiService.probeAndSetBestUrl(timeout: const Duration(seconds: 4)));

      // A chat asked for by id (a push, "Tus conversaciones"): THAT chat
      // with its whole history, open or closed (2026-12-14). Never the
      // get-or-create below — it hands back whichever chat is open, or a
      // brand-new one, so a "Soporte reabrió tu conversación" push used to
      // land in some other chat.
      final target = _targetChatId;
      if (target != null) {
        final opened = await _openChatById(target);
        if (!mounted) return;
        if (opened) {
          _initAttemptCount = 0;
          unawaited(_loadTripContext());
          await _sendOpenerIfAny();
          return;
        }
        debugPrint('[SupportChat] chat $target is not in the list — '
            'opening the open chat instead');
        _targetChatId = null;
      }

      // Lazy creation (2026-10-29): ask whether an open conversation exists
      // before resuming. Without one the welcome header stays and the chat
      // row is only created when they actually send something (_ensureChat
      // on send). Asked even with a cached chat on screen: that one may
      // have closed since (a closed chat is never the one to keep talking).
      final chats = await ApiService.getSupportChats();
      if (!mounted) return;
      final hasOpen =
          chats.any((c) => (c['status'] ?? 'open').toString() == 'open');
      if (!hasOpen) {
        _initAttemptCount = 0;
        if (_chatId != null) _resetToWelcome();
        // Persona subtitle before any server word: it follows the role.
        _setState(() => _agentAvatar ??= _userRole);
        unawaited(_loadTripContext());
        // The opener creates the chat (lazily, like any first message).
        await _sendOpenerIfAny();
        return;
      }

      final ok = await _ensureChat();
      if (!mounted || !ok) return;

      await _loadMessages();
      if (!mounted) return;

      _initAttemptCount = 0; // successful init
      unawaited(_loadTripContext());

      // Opening line the caller already knows. Sent through the normal send
      // path so it is stored, echoed and answered exactly like anything the
      // user types — the agent must not be able to tell the difference.
      await _sendOpenerIfAny();
    } catch (e) {
      debugPrint('[SupportChat] init error: $e');
      // _withRetry already tried 3 times — re-probe with longer timeout and try once more
      // (not for a chat asked for by id: the get-or-create would open
      // another chat than the one tapped).
      if (_chatId == null && _targetChatId == null) {
        try {
          await ApiService.probeAndSetBestUrl(timeout: const Duration(seconds: 8));
          if (!mounted) return;
          if (await _ensureChat()) await _loadMessages();
        } catch (e2) {
          debugPrint('[SupportChat] init retry also failed: $e2');
          // Show error to user — don't fail silently
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              SnackBar(
                content: Text(_isSpanish
                    ? 'No se pudo conectar al soporte. Intenta de nuevo.'
                    : 'Could not connect to support. Please try again.'),
                backgroundColor: Colors.red,
                action: SnackBarAction(
                  label: _isSpanish ? 'Reintentar' : 'Retry',
                  textColor: Colors.white,
                  onPressed: () => _initChat(),
                ),
              ),
            );
          }
        }
      }
    } finally {
      _setState(() => _syncing = false);
    }
  }

  /// Resume the user's open chat or create one — the backend's
  /// get-or-create. Called from the background sync when an open chat is
  /// known to exist, and lazily from send / attach when there is none yet.
  /// Returns false when the server answered without an id; throws on
  /// transport errors (callers decide how loud to be).
  ///
  /// 2026-10-27 (owner spec): EVERY support-chat entry point opens the
  /// driver's PENDING conversation, not a fresh per-trip one. The old
  /// per-trip sessionKey forced a brand-new empty chat (and closed the
  /// previous transcript) whenever the driver opened support from another
  /// trip — that read as "the chat got deleted on reopen". We now always
  /// resume the open chat; a new conversation only happens when there is
  /// no open one, or after 6h idle (that rule already lives in the
  /// backend, so we pass fresh: false unconditionally).
  Future<bool> _ensureChat() async {
    if (!mounted) return false;
    final locale = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    const bool fresh = false;
    final chat = await ApiService.createSupportChat(
      subject: 'Soporte general',
      locale: locale,
      fresh: fresh,
    );
    if (!mounted) return false;
    final id = (chat['id'] as num?)?.toInt();
    if (id == null) return false;
    final swapped = _chatId != null && _chatId != id;
    _setState(() {
      if (swapped) {
        // The server moved us on (6h idle, or the chat on screen closed):
        // the transcript on screen belongs to the old one. Its cached copy
        // stays — closed chats are read in "Tus conversaciones".
        _messages.clear();
        _bufferedMessages.clear();
        _phase = _ChatPhase.bot;
        _showQuickActions = true;
        _chatClosed = false;
        _firstSyncDone = false;
        _chatTitle = null;
        _closedAt = null;
        _newFromId = null;
      }
      _chatId = id;
      _agentName = chat['agent_name'] as String?;
      _agentAvatar = chat['agent_avatar'] as String?;
      _chatClosed = (chat['status'] as String? ?? 'open') == 'closed';
      _applyBotPhase(chat['bot_phase'] as String?);
      final trip = chat['trip'];
      if (trip is Map) _summaryTrip = Map<String, dynamic>.from(trip);
    });
    SupportChatCache.saveChat(chat, role: _userRole);
    _startPolling();
    return true;
  }

  /// Open the chat [id] as the server lists it (GET /support/chats): its
  /// status, title and close date, then its messages. False when the list
  /// does not have it (not this account's, or the list failed empty).
  Future<bool> _openChatById(int id) async {
    final rows = await ApiService.getSupportChats();
    if (!mounted) return false;
    SupportChatSummary? row;
    for (final r in SupportChatSummary.listFrom(rows)) {
      if (r.id == id) {
        row = r;
        break;
      }
    }
    final found = row;
    if (found == null) return false;
    final swapped = _chatId != null && _chatId != id;
    _setState(() {
      if (swapped) {
        _messages.clear();
        _bufferedMessages.clear();
        _firstSyncDone = false;
        _newFromId = null;
      }
      _chatId = id;
      _applySummaryFields(found);
    });
    if (_chatClosed) SupportChatCache.markStatus(id, 'closed');
    _startPolling();
    await _loadMessages();
    return true;
  }

  /// The 3 s message poll while the chat is open (a closed chat does not
  /// change), and the 10 s status look always — that is how a chat closing
  /// on screen turns read-only, and how a reopen brings the input back.
  void _startPolling() {
    if (_chatId == null || !mounted) return;
    if (_chatClosed) {
      _pollTimer?.cancel();
      _pollTimer = null;
    } else {
      _pollTimer ??= Timer.periodic(
        const Duration(seconds: 3),
        (_) => _loadMessages(),
      );
    }
    _statusTimer ??= Timer.periodic(
      const Duration(seconds: 10),
      (_) => _refreshChatStatus(),
    );
  }

  /// The chat's status from the server. Replaces the old closure check,
  /// which matched a goodbye text ("cerraré este chat") the server never
  /// writes (it writes "cerrare"), so a closed chat stayed writable.
  Future<void> _refreshChatStatus() async {
    final id = _chatId;
    if (id == null || _statusBusy) return;
    _statusBusy = true;
    try {
      final rows = await ApiService.getSupportChats();
      if (!mounted || _chatId != id) return;
      for (final r in SupportChatSummary.listFrom(rows)) {
        if (r.id == id) {
          _applyServerStatus(r);
          break;
        }
      }
    } catch (e) {
      debugPrint('[SupportChat] status check failed: $e');
    } finally {
      _statusBusy = false;
    }
  }

  void _applyServerStatus(SupportChatSummary row) {
    final wasClosed = _chatClosed;
    _setState(() => _applySummaryFields(row));
    final id = _chatId;
    if (id == null) return;
    if (!wasClosed && _chatClosed) {
      debugPrint('[SupportChat] chat $id closed on the server — read-only');
      _stopTyping();
      unawaited(_voice.cancel()); // a closed chat takes no voice note
      _focusNode.unfocus();
      SupportChatCache.markStatus(id, 'closed');
      _startPolling(); // stops the 3 s poll
      unawaited(_loadMessages()); // the last words before the close
    } else if (wasClosed && !_chatClosed) {
      debugPrint('[SupportChat] chat $id reopened by support');
      SupportChatCache.markStatus(id, 'open');
      _startPolling();
      unawaited(_loadMessages());
      unawaited(_loadTripContext());
    }
  }

  /// A cached chat on screen turned out closed and there is no open one:
  /// back to the welcome, the next message starts a new chat.
  void _resetToWelcome() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _statusTimer?.cancel();
    _statusTimer = null;
    _setState(() {
      _chatId = null;
      _messages.clear();
      _bufferedMessages.clear();
      _chatClosed = false;
      _firstSyncDone = false;
      _chatTitle = null;
      _closedAt = null;
      _newFromId = null;
      _agentName = null;
      _phase = _ChatPhase.bot;
      _showQuickActions = true;
    });
  }

  /// [CruiseSupportChatScreen.initialMessage], once, through the normal
  /// send path (lazy chat creation included). Never into a closed chat.
  Future<void> _sendOpenerIfAny() async {
    if (_openerSent || _chatClosed || !mounted) return;
    final opener = widget.initialMessage?.trim();
    if (opener == null || opener.isEmpty) return;
    _openerSent = true;
    _setState(() => _syncing = false);
    await _sendMessage(opener);
  }

  /// The trip the chat is about, for the card under the header: what the
  /// server attached to the chat, else the trip the screen was opened from
  /// (`trip:<id>`), else the person's active trip. Nothing on a failure.
  Future<void> _loadTripContext() async {
    if (_tripLoaded || _chatClosed) return;
    _tripLoaded = true;
    try {
      Map<String, dynamic>? raw = _summaryTrip;
      if (raw == null) {
        final key = widget.sessionKey;
        final id = key != null && key.startsWith('trip:')
            ? int.tryParse(key.substring(5))
            : null;
        raw = id != null
            ? await ApiService.getTrip(id)
            : await ApiService.getActiveTrip();
      }
      if (!mounted) return;
      final info = SupportTripInfo.fromJson(raw);
      if (info != null) _setState(() => _trip = info);
    } catch (e) {
      debugPrint('[SupportChat] trip card failed: $e');
    }
  }

  /// A foreground support push: the chat on screen (or one it names)
  /// re-reads its status and messages now — a reopen shows at once.
  void _onSupportPush() {
    final id = _chatId;
    if (!mounted || id == null) return;
    final pushed = SupportChatPushSignal.lastChatId;
    if (pushed != null && pushed != id) return;
    unawaited(_refreshChatStatus());
    unawaited(_loadMessages());
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus) _stopTyping();
  }

  // ── Message loading & polling ───────────────────────────────────────

  /// True while a poll is in flight, so two never overlap.
  ///
  /// The agent path sets _isAgentTyping, then awaits two to eight seconds of
  /// "typing" before revealing the reply. The timer keeps firing during that
  /// await, and the second poll took the default path and finished first —
  /// which is the indicator that appears, vanishes, and comes back. One poll
  /// at a time and it stops flapping.
  bool _polling = false;

  /// Polls whether a human dispatch agent is typing in the panel right now.
  /// Cheap companion of the 3 s message poll; failures read as "not typing".
  Future<void> _loadDispatchTyping() async {
    if (_chatId == null) return;
    final typing = await ApiService.getSupportTyping(_chatId!);
    if (mounted && typing != _isDispatchTyping) {
      setState(() => _isDispatchTyping = typing);
    }
  }

  Future<void> _loadMessages() async {
    if (_chatId == null || _polling) return;
    _polling = true;
    _loadDispatchTyping();
    try {
      final chatId = _chatId!;
      final msgs = await ApiService.getSupportMessages(chatId);
      if (!mounted || _chatId != chatId) return;
      _pollFailures = 0;
      // Every server answer refreshes the on-device copy the next open
      // paints its first frame from.
      SupportChatCache.saveMessages(chatId, msgs);

      final newMessages = msgs
          .whereType<Map>()
          .map((m) => _msgFromJson(Map<String, dynamic>.from(m)))
          .toList();

      // First answer after opening merges plainly: a cached transcript can
      // match the server's length with stale rows (read ticks, re-signed
      // attachment URLs), and replies that landed while the app was closed
      // must show at once — a push tap lands here.
      final firstSync = !_firstSyncDone;
      _firstSyncDone = true;
      if (firstSync) {
        for (final m in msgs.whereType<Map>()) {
          if (m['was_unread'] == true) {
            _newFromId = (m['id'] as num?)?.toInt();
            break;
          }
        }
      }
      if (!firstSync &&
          newMessages.length == _messages.length + _bufferedMessages.length) {
        return;
      }

      // The header names whoever answered last: the robot, or the person
      // from support with the name the panel picked ("Escribes como",
      // CLAUDE.md #91) — before, only the robot counted and the header kept
      // the robot's name while a person wrote as someone else.
      for (final m in newMessages) {
        if ((m.role == 'bot' || m.role == 'dispatch') &&
            m.senderName.isNotEmpty &&
            m.senderName != 'Asistente Cruise' &&
            m.senderName != 'Cruise Assistant') {
          _agentName = m.senderName;
        }
      }

      // Closure comes from the chat's status (_refreshChatStatus), not from
      // matching the robot's goodbye text — that text never matched what
      // the server writes, so closed chats stayed writable.

      if (_phase == _ChatPhase.queue) {
        // Buffer messages during queue — they'll be revealed after queue completes
        _bufferedMessages.clear();
        _bufferedMessages.addAll(newMessages.skip(_preQueueMsgCount));
        // The server owns the wait now: it inserts the "has joined" row on its
        // own clock, and that row ending the queue is what makes the handoff
        // survive the app being closed. The countdown widget is only the
        // visual — it no longer gets to decide when a supervisor arrived.
        // Only once the card has actually had its time.
        //
        // The server's "has joined" row usually lands within a second or two
        // of entering the queue, and ending the wait on it made the card
        // appear and vanish. It still ends the queue — that is what makes a
        // handover survive the app being closed — but not before the wait it
        // is showing has elapsed.
        final entered = _queueEnteredAt;
        final elapsed = entered == null
            ? Duration.zero
            : DateTime.now().difference(entered);
        if (_bufferedMessages
                .any((m) => AiSupportService.isAgentJoinedMessage(m.text)) &&
            elapsed.inSeconds >= _queueDuration) {
          _onQueueComplete();
        }
        return;
      }

      // A handover already in the history (an old chat opened from "Tus
      // conversaciones" or a push) is the past: no queue card replays it,
      // and a closed chat never shows one.
      if (_phase == _ChatPhase.bot && (firstSync || _chatClosed)) {
        final handedOver = newMessages.any((m) =>
            (m.role == 'bot' || m.role == 'system') &&
            AiSupportService.isConnectingMessage(m.text));
        if (handedOver) {
          _phase = _ChatPhase.agent;
          _showQuickActions = false;
        }
      }

      // Check if any new message triggers transition to queue
      if (_phase == _ChatPhase.bot) {
        for (var i = 0; i < newMessages.length; i++) {
          final m = newMessages[i];
          if ((m.role == 'bot' || m.role == 'system') &&
              AiSupportService.isConnectingMessage(m.text)) {
            // Show up to "connecting you" and hold back the rest.
            //
            // This used to merge the whole server list, and by the time the
            // connecting line is detected the server has usually already
            // written "X has joined" behind it — so the arrival appeared
            // above a queue card that had not started counting. Everything
            // after this message waits in the buffer for the queue to end.
            final shown = newMessages.take(i + 1).toList();
            final held = newMessages.skip(i + 1).toList();
            final stick = _atBottom();
            setState(() {
              _mergeMessages(shown);
              _bufferedMessages
                ..clear()
                ..addAll(held);
              _showQuickActions = false;
              _preQueueMsgCount = i + 1;
            });
            if (stick) _scrollToBottom();
            // Short delay then transition to queue
            await Future.delayed(const Duration(seconds: 2));
            if (mounted) {
              _queueEnteredAt = DateTime.now();
              _queueSafetyTimer?.cancel();
              _queueSafetyTimer = Timer(const Duration(seconds: 15), () {
                if (mounted && _phase == _ChatPhase.queue) _onQueueComplete();
              });
              setState(() {
                _phase = _ChatPhase.queue;
                _subtitle = _isSpanish
                    ? 'Conectando con un agente...'
                    : 'Connecting to an agent...';
              });
            }
            return;
          }
        }
      }

      // Check for agent joined (if we somehow skipped queue)
      if (_phase == _ChatPhase.bot) {
        for (final m in newMessages) {
          if (m.role == 'system' && AiSupportService.isAgentJoinedMessage(m.text)) {
            _phase = _ChatPhase.agent;
            _showQuickActions = false;
          }
        }
      }

      // Deliver new bot replies with a typing indicator, in bot AND agent
      // phase: the answer reads as written, not pasted. The delay comes
      // from the message length, so a long answer visibly takes longer.
      if (!firstSync &&
          _phase != _ChatPhase.queue &&
          newMessages.length > _messages.length) {
        final newOnes = newMessages.skip(_messages.length).toList();
        final agentMessages = newOnes.where((m) => m.role == 'bot').toList();

        if (agentMessages.isNotEmpty) {
          // Show typing indicator then reveal
          setState(() => _isAgentTyping = true);
          _scrollToBottom();

          // Wait for realistic typing duration
          final typingMs = AiSupportService.typingDuration(
            agentMessages.first.text,
          );
          await Future.delayed(Duration(milliseconds: typingMs.clamp(2000, 8000)));

          if (!mounted) return;
          final stick = _atBottom();
          setState(() {
            _typingBackstop?.cancel();
            _isAgentTyping = false;
            _mergeMessages(newMessages);
            if (_chatClosed) {
              _subtitle = S.of(context).chatClosed;
            } else if (_phase == _ChatPhase.agent && _agentName != null) {
              _subtitle = '${_agentName!} · ${_isSpanish ? 'En línea' : 'Online'}';
            }
          });
          if (stick) _scrollToBottom();
          return;
        }
      }

      // Default: just update messages
      // Follow anything that actually arrived, wherever they were reading.
      //
      // The guard below used to leave the view alone whenever the reader was
      // more than a screenful up, which was written for a poll that replaced
      // the whole list every two seconds. The merge only appends what is new
      // now, so "something was added" is a real event and worth following —
      // it is the reader's own conversation moving on, not the list churning
      // underneath them.
      var arrived = false;
      final stick = _atBottom();
      setState(() {
        arrived = _mergeMessages(newMessages);
        _sending = false;
        if (_chatClosed) {
          _subtitle = S.of(context).chatClosed;
        } else if (_phase == _ChatPhase.agent && _agentName != null) {
          _subtitle = '${_agentName!} · ${_isSpanish ? 'En línea' : 'Online'}';
        }
      });
      if (arrived || stick) _scrollToBottom(force: arrived);
    } catch (e) {
      debugPrint('[SupportChat] poll error: $e');
      _pollFailures++;
      // After 3 consecutive failures, re-probe and notify user
      if (_pollFailures >= 3 && mounted) {
        _pollFailures = 0;
        ApiService.probeAndSetBestUrl(timeout: const Duration(seconds: 6)).catchError((_) => null);
      }
    } finally {
      // finally, not the end of the body: this function returns early from
      // half a dozen places, and a flag that only clears on the happy path
      // would wedge polling shut the first time one of them fires.
      _polling = false;
    }
  }

  // ── Queue completed ─────────────────────────────────────────────────

  void _onQueueComplete() async {
    if (!mounted) return;
    _queueSafetyTimer?.cancel();
    // Both the safety timer and the poll can reach this — the poll ends
    // the wait the moment the server's "has joined" row lands, whatever the
    // timer thinks. Second callers must fall straight through or the reveal
    // loop below runs twice over the same buffer.
    if (_phase == _ChatPhase.agent) return;

    // The handover, paced like one.
    //
    // A real transfer has beats: the wait ends, a moment passes, someone
    // arrives, and only then do they start typing. Running those together
    // reads as a script firing rather than a person picking up. Two seconds
    // is enough for the beat — the greeting itself is already throttled by
    // the visible typing duration below.
    setState(() {
      _phase = _ChatPhase.agent;
      _showQuickActions = false;
    });

    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;

    // Reveal buffered messages one at a time with typing delays
    final toReveal = List<_ChatMsg>.from(_bufferedMessages);
    _bufferedMessages.clear();

    // Whatever a poll already merged in stays as it is.
    //
    // This loop used to `_messages.add()` straight, and a poll can land
    // while it is running — so the agent's opening line arrived twice, once
    // from the poll and once from here. That is the duplicate.
    bool alreadyShown(_ChatMsg m) => _messages.any((x) => x.key == m.key);

    var firstAgentLine = true;
    for (final msg in toReveal) {
      if (!mounted) return;
      if (alreadyShown(msg)) continue;

      if (msg.role == 'system') {
        // "X has joined" — instant, and the queue card goes at the same
        // moment, so the arrival and the waiting ending are one event.
        setState(() {
          _isAgentTyping = false;
          _messages.add(msg);
        });
        _scrollToBottom();
        await Future.delayed(const Duration(milliseconds: 800));
        continue;
      }

      if (msg.role == 'bot') {
        // A beat before the first line: someone who just walked in reads
        // the conversation before answering it.
        if (firstAgentLine) {
          firstAgentLine = false;
          await Future.delayed(const Duration(seconds: 15));
          if (!mounted) return;
          if (alreadyShown(msg)) continue;
        }
        if (mounted) setState(() => _isAgentTyping = true);
        _scrollToBottom();
        // Long enough to read as someone writing, and the indicator is up for
        // all of it — a silent gap between two replies reads as the chat
        // having stalled. The first line keeps its own shorter beat; it has
        // already waited out the arrival above.
        final base = AiSupportService.typingDuration(msg.text).clamp(3000, 10000);
        final delay = firstAgentLine ? base : base + 30000;
        await Future.delayed(Duration(milliseconds: delay));
        if (!mounted) return;
        if (alreadyShown(msg)) {
          setState(() => _isAgentTyping = false);
          continue;
        }
        setState(() {
          _isAgentTyping = false;
          _messages.add(msg);
        });
        _scrollToBottom();
        await Future.delayed(const Duration(milliseconds: 600));
      } else {
        if (mounted) {
          setState(() {
            _isAgentTyping = false;
            _messages.add(msg);
          });
        }
        _scrollToBottom();
      }
    }

    if (mounted) {
      setState(() {
        _isAgentTyping = false;
        if (_agentName != null) {
          _subtitle = '${_agentName!} · ${_isSpanish ? 'En línea' : 'Online'}';
        } else {
          _subtitle = _isSpanish ? 'Soporte Cruise' : 'Cruise Support';
        }
      });
    }

    // Make sure we have the latest messages
    await _loadMessages();
  }

  // ── Typing detection ─────────────────────────────────────────────────

  /// Typing heartbeat (2026-12-14): the robot waits while the person types
  /// and answers everything at once when they stop. `typing: true` goes out
  /// on the first keystroke and then every 3 s while the field has focus
  /// and the text changed in the last 3 s; `false` after 3 s idle, on send,
  /// on losing focus and on leaving. Fire-and-forget: typing never waits.
  void _onTypingChanged(String value) {
    if (mounted) setState(() {});
    _lastEditAt = DateTime.now();
    final id = _chatId;
    if (id == null || _chatClosed) return;
    if (value.trim().isEmpty) {
      _stopTyping();
      return;
    }
    if (!_isUserTyping) {
      _setState(() => _isUserTyping = true);
      unawaited(ApiService.setSupportTypingStatus(id, true));
    }
    _typingHeartbeat ??=
        Timer.periodic(const Duration(seconds: 3), (_) => _typingBeat());
    _typingDebounce?.cancel();
    _typingDebounce = Timer(const Duration(seconds: 3), _stopTyping);
  }

  void _typingBeat() {
    final id = _chatId;
    final last = _lastEditAt;
    final fresh = last != null &&
        DateTime.now().difference(last) <= const Duration(seconds: 3);
    if (!mounted || id == null || !_isUserTyping || !_focusNode.hasFocus ||
        !fresh) {
      _stopTyping();
      return;
    }
    unawaited(ApiService.setSupportTypingStatus(id, true));
  }

  void _stopTyping() {
    _typingDebounce?.cancel();
    _typingDebounce = null;
    _typingHeartbeat?.cancel();
    _typingHeartbeat = null;
    if (!_isUserTyping) return;
    final id = _chatId;
    _setState(() => _isUserTyping = false);
    if (id != null) unawaited(ApiService.setSupportTypingStatus(id, false));
  }

  // ── Send message ────────────────────────────────────────────────────

  Future<void> _sendMessage([String? prefilledText]) async {
    final text = prefilledText ?? _msgCtrl.text.trim();
    if (text.isEmpty || _sending) return;

    // If this chat session was closed, start a fresh one instead
    if (_chatClosed) {
      _startNewChat();
      return;
    }

    if (prefilledText == null) _msgCtrl.clear();
    // Clear typing status on send
    _stopTyping();

    // Hide quick actions after first message
    if (_showQuickActions) {
      setState(() => _showQuickActions = false);
    }

    // During queue, show a note that message was received
    if (_phase == _ChatPhase.queue) {
      setState(() {
        _messages.add(_ChatMsg(
          text: text,
          role: _userRole,
          time: DateTime.now(),
        ));
      });
      _scrollToBottom();
      // Send to backend silently
      if (_chatId != null) {
        try {
          await ApiService.sendSupportMessage(_chatId!, text);
        } catch (_) {}
      }
      // Show "message received" note
      await Future.delayed(const Duration(seconds: 1));
      if (mounted) {
        setState(() {
          _messages.add(_ChatMsg(
            text: _isSpanish
                ? 'Tu mensaje fue recibido. El agente lo verá cuando se conecte.'
                : 'Your message was received. The agent will see it when they connect.',
            role: 'system',
            time: DateTime.now(),
          ));
        });
        _scrollToBottom();
      }
      return;
    }

    if (_chatId == null) {
      // Lazy creation (2026-10-29): the chat row is made the moment the user
      // actually says something, never while they are only looking.
      _setState(() => _sending = true);
      var created = false;
      try {
        created = await _ensureChat();
      } catch (e) {
        debugPrint('[SupportChat] lazy create failed: $e');
      }
      if (!mounted) return;
      if (!created || _chatId == null) {
        setState(() => _sending = false);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(_isSpanish
                ? 'No se pudo conectar al soporte. Intenta de nuevo.'
                : 'Could not connect to support. Please try again.'),
            backgroundColor: Colors.red,
            action: SnackBarAction(
              label: _isSpanish ? 'Reintentar' : 'Retry',
              textColor: Colors.white,
              onPressed: () => _sendMessage(text),
            ),
          ),
        );
        return;
      }
      _sending = false;
    }

    setState(() {
      _sending = true;
      _messages.add(_ChatMsg(text: text, role: _userRole, time: DateTime.now()));
    });
    // force: the driver's own message — always follow it down.
    _scrollToBottom(force: true);

    try {
      await ApiService.sendSupportMessage(_chatId!, text);
      // Free the send button now: the person often writes in bursts
      // ("Hola" / "mi conductor no llegó" / …) and the robot waits for all.
      _setState(() => _sending = false);
      // Reading pause BEFORE the typing bubble (user spec 2026-10-04): a
      // person reads first and types after — the bubble must not appear
      // the instant the send lands. Length-paced, like a real reader.
      if (mounted && _phase != _ChatPhase.queue) {
        _readingDelayTimer?.cancel();
        final readMs = text.length < 30
            ? 2200
            : text.length < 120
                ? 4200
                : 6500;
        _readingDelayTimer = Timer(Duration(milliseconds: readMs), () {
          if (!mounted || _isAgentTyping || _chatClosed) return;
          setState(() => _isAgentTyping = true);
          _scrollToBottom(force: true);
        });
        _typingBackstop?.cancel();
        _typingBackstop =
            Timer(Duration(seconds: 25 + (readMs / 1000).ceil()), () {
          if (mounted) setState(() => _isAgentTyping = false);
        });
      }
      // Poll now.
      //
      // There was an unconditional `await Future.delayed(2s)` here before
      // this line — the send sat with _sending = true for two full seconds
      // after the server had already answered, which is the delay that made
      // the chat feel stuck on every message. The regular poll timer is the
      // safety net if this one lands too early.
      await _loadMessages();
    } catch (e) {
      debugPrint('[SupportChat] send error: $e');
      // The chat closed between two status polls (inactivity, or support
      // closed it): the server answers 409 chat_closed. Show it closed —
      // read-only with "Nueva conversación" — and keep what they wrote in
      // the field, never a "could not send" error (2026-12-14).
      if (mounted &&
          e is ApiException &&
          e.statusCode == 409 &&
          e.message.contains('chat_closed')) {
        final id = _chatId;
        if (id != null) SupportChatCache.markStatus(id, 'closed');
        _stopTyping();
        setState(() {
          if (_messages.isNotEmpty && _messages.last.role == _userRole) {
            _messages.removeLast();
          }
          _msgCtrl.text = text;
          _chatClosed = true;
          _closedAt ??= DateTime.now();
          _subtitle = S.of(context).chatClosed;
          _sending = false;
        });
        _startPolling();
        return;
      }
      if (mounted) {
        final failedText = text;
        setState(() {
          if (_messages.isNotEmpty && _messages.last.role == _userRole) {
            _messages.removeLast();
          }
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(_isSpanish
                ? 'No se pudo enviar el mensaje. Intenta de nuevo.'
                : 'Message could not be sent. Please try again.'),
            backgroundColor: Colors.red,
            action: SnackBarAction(
              label: _isSpanish ? 'Reintentar' : 'Retry',
              textColor: Colors.white,
              onPressed: () => _sendMessage(failedText),
            ),
          ),
        );
      }
    }
    if (mounted) setState(() => _sending = false);
  }

  // ── Scroll ──────────────────────────────────────────────────────────

  /// [force] scrolls even when the user has scrolled up to read back — use it
  /// for their own sends, never for an incoming poll.
  // ── Attachments ─────────────────────────────────────────────────────────

  /// Marker the backend stores in place of a message body. The row keeps the
  /// durable S3 key; what arrives here is a freshly signed URL.
  static const _attachPrefix = '||ATT||';

  static bool _isAttachment(String text) => text.startsWith(_attachPrefix);

  static String _attachUrl(String text) =>
      text.substring(_attachPrefix.length).trim();

  /// Dedup identity for the local-echo sweep in `_mergeMessages`. Attachment
  /// messages carry a freshly SIGNED url and the server re-signs on every
  /// poll, so the same photo arrives with a different query string each
  /// time — comparing the full text never matched and the photo landed
  /// twice. The URL path embeds the durable S3 key, stable across signings.
  static String _dedupKey(String role, String text) {
    if (_isAttachment(text)) {
      final uri = Uri.tryParse(_attachUrl(text));
      if (uri != null && uri.path.isNotEmpty) {
        return 'local:$role:$_attachPrefix${uri.path}';
      }
    }
    return 'local:$role:$text';
  }

  static bool _isPdfUrl(String url) {
    // Signed URLs carry a query string, so the extension is not at the end.
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    return path.endsWith('.pdf');
  }

  void _showAttachSheet() {
    HapticService.lightImpact();
    final es = _isSpanish;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: neuBase,
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: EdgeInsets.fromLTRB(
            20, 14, 20, MediaQuery.of(ctx).padding.bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40, height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 18),
            _attachOption(ctx, Icons.photo_camera_rounded,
                es ? 'Tomar foto' : 'Take a photo',
                () => _pickImage(ImageSource.camera)),
            _attachOption(ctx, Icons.photo_library_rounded,
                es ? 'Elegir de la galería' : 'Choose from library',
                () => _pickImage(ImageSource.gallery)),
            _attachOption(ctx, Icons.description_rounded,
                es ? 'Enviar documento' : 'Send a document',
                _pickDocument),
          ],
        ),
      ),
    );
  }

  Widget _attachOption(
      BuildContext ctx, IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(ctx);
        onTap();
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: neuBox(radius: 16),
        child: Row(children: [
          Container(
            width: 38, height: 38,
            decoration: neuBox(radius: 12, pressed: true),
            child: Icon(icon, color: _gold, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ),
          Icon(Icons.chevron_right_rounded,
              color: Colors.white.withValues(alpha: 0.28), size: 18),
        ]),
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      // Resized and recompressed on the way out. A modern phone camera
      // produces 4–8 MB, and the server caps uploads at 5 MB — sending the
      // original would fail for the driver and succeed for nobody.
      final shot = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 82,
      );
      if (shot == null) return;
      await _uploadAttachment(shot.path, shot.name);
    } catch (e) {
      debugPrint('[SupportChat] image pick failed: $e');
      _attachError();
    }
  }

  Future<void> _pickDocument() async {
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: false,
      );
      final files = picked?.files ?? const <PlatformFile>[];
      if (files.isEmpty) return;
      final path = files.first.path;
      if (path == null) return;
      await _uploadAttachment(path, files.first.name);
    } catch (e) {
      debugPrint('[SupportChat] document pick failed: $e');
      _attachError();
    }
  }

  Future<void> _uploadAttachment(String path, String filename) async {
    if (_chatId == null) {
      try {
        await _ensureChat();
      } catch (e) {
        debugPrint('[SupportChat] lazy create (attach) failed: $e');
      }
      if (!mounted) return;
      if (_chatId == null) {
        _attachError();
        return;
      }
    }
    if (!mounted) return;
    setState(() => _uploading = true);
    // Quick actions have served their purpose once a file is on its way.
    if (_showQuickActions) _showQuickActions = false;
    try {
      final res = await ApiService.sendSupportAttachment(
        chatId: _chatId!,
        path: path,
        filename: filename,
      );
      if (!mounted) return;
      final url = (res['signed_url'] ?? '').toString();
      setState(() {
        _uploading = false;
        // Optimistic, like a typed message: the poll will replace this with
        // the server's row a moment later.
        _messages.add(_ChatMsg(
          text: '$_attachPrefix$url',
          role: _userRole,
          time: DateTime.now(),
        ));
      });
      _scrollToBottom(force: true);
      await _loadMessages();
    } catch (e) {
      debugPrint('[SupportChat] attachment upload failed: $e');
      if (!mounted) return;
      setState(() => _uploading = false);
      _attachError();
    }
  }

  void _attachError() {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(_isSpanish
          ? 'No se pudo enviar el archivo. Intenta de nuevo.'
          : 'Could not send the file. Please try again.'),
      backgroundColor: Colors.red,
    ));
  }


  /// Fold the server's list into the one on screen, keeping what matches.
  ///
  /// Every path used to do `_messages.clear()` then `addAll(newMessages)`,
  /// on a poll that runs every couple of seconds. Three separate complaints
  /// came out of that one line:
  ///
  ///   - the message you just sent disappeared and came back, because the
  ///     local copy was thrown away before the server echoed it;
  ///   - the whole list was rebuilt, so the scroll extent collapsed for a
  ///     frame and the view jumped;
  ///   - and once it jumped, _scrollToBottom's "did they scroll up?" guard
  ///     saw the reader as having scrolled away and stopped following new
  ///     messages at all. That is why it stuck at the top.
  ///
  /// Merging by key leaves untouched messages untouched, so Flutter has
  /// nothing to rebuild and the position stays where it was.
  bool _mergeMessages(List<_ChatMsg> incoming) {
    final seen = {for (final m in _messages) m.key};
    // A local message the server has now confirmed: drop the local copy so
    // the confirmed one takes its place with a real id.
    final incomingText = {
      for (final m in incoming) if (m.role == _userRole) _dedupKey(m.role, m.text)
    };
    _messages.removeWhere(
        (m) => m.id == null && incomingText.contains(_dedupKey(m.role, m.text)));
    seen
      ..clear()
      ..addAll(_messages.map((m) => m.key));
    var added = false;
    final indexOf = {
      for (var i = 0; i < _messages.length; i++) _messages[i].key: i,
    };
    for (final m in incoming) {
      if (seen.add(m.key)) {
        _messages.add(m);
        added = true;
        continue;
      }
      // Same row, newer content (a read tick, a re-signed attachment URL
      // replacing a cached one that expired): swap it without a re-entrance.
      final i = indexOf[m.key];
      if (i != null &&
          (_messages[i].text != m.text ||
              _messages[i].isRead != m.isRead ||
              _messages[i].voice?.url != m.voice?.url ||
              _messages[i].quickReplies.length != m.quickReplies.length)) {
        _messages[i] = m;
      }
    }
    _messages.sort((a, b) => a.time.compareTo(b.time));
    return added;
  }

  /// Whether the reader is parked at the newest message.
  ///
  /// Asked BEFORE the list changes, not after. Afterwards the extent has
  /// already moved and the answer is about a list that no longer exists.
  bool _atBottom() {
    if (!_scrollCtrl.hasClients) return true;
    final pos = _scrollCtrl.position;
    return pos.maxScrollExtent - pos.pixels <= 240;
  }

  void _scrollToBottom({bool force = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollCtrl.hasClients) return;
      final pos = _scrollCtrl.position;
      // Leave them where they are if they scrolled up: a poll every couple of
      // seconds was dragging the view down out from under their thumb.
      if (!force && pos.maxScrollExtent - pos.pixels > 240) return;
      // maxScrollExtent, NOT maxScrollExtent + 80.
      //
      // That +80 animated 80 px PAST the end of the list, so iOS bouncing
      // physics stretched the content up and rubber-banded it back on every
      // single message. That spring is the "something pushes the messages up
      // and it looks bad" — it was not a layout bug, it was an overscroll
      // being requested deliberately.
      _scrollCtrl.animateTo(
        pos.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  // ── Voice call ──────────────────────────────────────────────────────

  Future<void> _startVoiceCall() async {
    try {
      final phone = await ApiService.getSupportPhoneNumber();
      if (phone == null || phone.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(
              content: Text(S.of(context).supportLineUnavailable),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }
      final uri = Uri(scheme: 'tel', path: phone);
      if (await canLaunchUrl(uri)) await launchUrl(uri);
    } catch (e) {
      debugPrint('[SupportChat] support call failed: $e');
    }
  }

  // ── End / new chat ──────────────────────────────────────────────────

  Future<void> _endChat() async {
    if (_chatId == null || _chatClosed) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: neuSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          S.of(context).endChat,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
        ),
        content: Text(
          S.of(context).endChatConfirm,
          style: TextStyle(color: Colors.grey[400]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(S.of(context).cancel, style: const TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(S.of(context).endChat, style: const TextStyle(color: _gold)),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    final id = _chatId;
    if (id == null) return;
    try {
      await ApiService.closeSupportChat(id);
      // The transcript stays (read in "Tus conversaciones"); the menu entry
      // just must not offer this one to keep talking in.
      SupportChatCache.markStatus(id, 'closed');
      _stopTyping();
      if (mounted) {
        setState(() {
          _chatClosed = true;
          _closedAt = DateTime.now();
          _subtitle = S.of(context).chatClosed;
        });
      }
      _startPolling(); // stops the 3 s poll, keeps the status look
    } catch (e) {
      debugPrint('[SupportChat] end chat failed: $e');
    }
  }

  /// "Nueva conversación" under a closed chat. No reopen here — only the
  /// panel reopens (2026-12-14). Same path as the menu entry: the open
  /// chat if there is one (one open chat per person), else the welcome and
  /// a new chat on the first message.
  void _startNewChat() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _statusTimer?.cancel();
    _statusTimer = null;
    _stopTyping();
    setState(() {
      _chatId = null;
      _targetChatId = null;
      _messages.clear();
      _bufferedMessages.clear();
      _chatClosed = false;
      _chatTitle = null;
      _closedAt = null;
      _newFromId = null;
      _syncing = true;
      _firstSyncDone = false;
      _agentName = null;
      _subtitle = '';
      _sending = false;
      _phase = _ChatPhase.bot;
      _showQuickActions = true;
      _isAgentTyping = false;
      _queueDuration = AiSupportService.randomQueueWait();
      _initAttemptCount = 0;
      _tripLoaded = false;
    });
    _initChat();
  }

  // ── BUILD ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Which chat this screen shows, for a push that names one.
    CruiseSupportChatScreen._onScreen[this] = _chatId;
    return Scaffold(
      backgroundColor: neuBase,
      resizeToAvoidBottomInset: true,
      appBar: _buildAppBar(),
      body: Column(
        children: [
          // Cache-first (2026-10-29): the transcript is on screen from the
          // first frame; the network only shows as this thin strip.
          if (_syncing) _buildSyncStrip(),
          Expanded(child: _buildBody()),
          _buildInputBar(),
        ],
      ),
    );
  }

  // ── App Bar ──────────────────────────────────────────────────────────

  PreferredSizeWidget _buildAppBar() {
    final s = S.of(context);
    final brand = _userRole == 'driver' ? s.supportDriverBrand : s.supportBrand;
    final agent = _agentName;
    // Open: whoever answers ("Sofía", or the name the panel writes as,
    // CLAUDE.md #91). Closed: what the chat was about ("Objeto olvidado").
    final String chatTitle = _chatClosed
        ? (_chatTitle ?? agent ?? brand)
        : (agent ?? brand);

    // The person is typing → the robot waits: "Leyendo…" (drawing
    // WScY7v9wH9VSBf8uEviVkE). Support writing → "Escribiendo…". A human
    // in the panel typing wins over both.
    const grey = Color(0xFF9A9AA6);
    final String statusLabel;
    final Color statusColor;
    final closedAt = _closedAt;
    if (_chatClosed) {
      statusLabel = closedAt == null
          ? s.supportClosedShort
          : s.supportClosedOn(s.supportShortDate(closedAt));
      statusColor = grey;
    } else if (_isDispatchTyping ||
        ((_isAgentTyping || _sending) && !_isUserTyping)) {
      statusLabel = s.supportTyping;
      statusColor = _gold;
    } else if (_isUserTyping && _chatId != null) {
      statusLabel = s.supportReading;
      statusColor = _gold;
    } else if (_phase == _ChatPhase.queue) {
      statusLabel = s.supportFindingAgent;
      statusColor = _gold;
    } else {
      statusLabel = chatTitle == brand
          ? s.supportOnline
          : '$brand · ${s.supportOnline}';
      statusColor = grey;
    }

    final initialSource = _chatClosed ? (agent ?? _chatTitle) : agent;
    final initial = (initialSource != null && initialSource.isNotEmpty)
        ? initialSource.characters.first.toUpperCase()
        : null;

    return AppBar(
      backgroundColor: neuSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      toolbarHeight: 66,
      titleSpacing: 0,
      leading: IconButton(
        tooltip: s.back,
        icon: const Icon(Icons.arrow_back_ios_new_rounded,
            color: Colors.white, size: 20),
        onPressed: () => Navigator.maybeOf(context)?.maybePop(),
      ),
      title: Row(
        children: [
          SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFFF2D061), Color(0xFFC9A22A)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: initial != null
                      ? Text(
                          initial,
                          style: const TextStyle(
                            color: Color(0xFF1A1405),
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        )
                      // Before anyone has a name: the assistant's glyph —
                      // wheel for the driver one, support for the rider.
                      : _userRole == 'driver'
                          ? const SteeringWheelIcon(
                              size: 22, color: Color(0xFF1A1405))
                          : const Icon(Icons.support_agent_rounded,
                              color: Color(0xFF1A1405), size: 22),
                ),
                // Online dot only while the chat is open.
                if (!_chatClosed)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      key: const ValueKey('support-online-dot'),
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: const Color(0xFF34C759),
                        shape: BoxShape.circle,
                        border: Border.all(color: neuSurface, width: 2.5),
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
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  chatTitle,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 1),
                Text(
                  statusLabel,
                  key: const ValueKey('support-status-line'),
                  style: TextStyle(
                    fontSize: 13.5,
                    color: statusColor,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: PopupMenuButton<String>(
            tooltip: s.supportMoreOptions,
            color: neuSurface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
            offset: const Offset(0, 48),
            onSelected: _onMenu,
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'conversations',
                child: _menuRow(Icons.forum_outlined, s.supportMenuConversations),
              ),
              PopupMenuItem(
                value: 'call',
                child: _menuRow(Icons.phone_rounded, s.supportMenuCall),
              ),
              if (!_chatClosed && _chatId != null)
                PopupMenuItem(
                  value: 'end',
                  child: _menuRow(Icons.close_rounded, s.supportMenuEnd),
                ),
            ],
            child: Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: Color(0xFF26262F),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.more_horiz_rounded,
                  color: Colors.white, size: 22),
            ),
          ),
        ),
      ],
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(
          height: 0.5,
          color: Colors.white.withValues(alpha: 0.07),
        ),
      ),
    );
  }

  Widget _menuRow(IconData icon, String label) => Row(
        children: [
          Icon(icon, color: _gold, size: 19),
          const SizedBox(width: 12),
          Text(label,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500)),
        ],
      );

  void _onMenu(String value) {
    switch (value) {
      case 'conversations':
        if (widget.fromConversations) {
          Navigator.maybeOf(context)?.maybePop();
        } else {
          Navigator.maybeOf(context)?.push(
              slideFromRightRoute(const SupportConversationsScreen()));
        }
      case 'call':
        unawaited(_startVoiceCall());
      case 'end':
        unawaited(_endChat());
    }
  }

  // ── Loading state ─────────────────────────────────────────────────

  /// Thin inline refresh hint in place of the old full-screen spinner: the
  /// transcript is already visible, this only says the network is busy.
  Widget _buildSyncStrip() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      color: neuBase,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(strokeWidth: 1.5, color: _gold),
          ),
          const SizedBox(width: 8),
          Text(
            S.of(context).syncingLabel,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.4),
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }

  // ── Chat body ───────────────────────────────────────────────────────

  bool _isMine(_ChatMsg m) =>
      m.role == 'rider' || m.role == 'driver' || m.role == 'user';

  bool _isStandalone(_ChatMsg m) =>
      m.role == 'system' || m.event != SupportSystemEvent.none;

  Widget _buildBody() {
    final s = S.of(context);
    final items = <Widget>[];

    // The trip the chat is about, under the header (scrolls with the
    // conversation, as drawn). Only while the chat is open.
    final trip = _trip;
    if (trip != null && !_chatClosed) items.add(_buildTripCard(trip));

    // Welcome greeting — fallback when backend hasn't loaded messages yet
    if (_phase == _ChatPhase.bot && _messages.isEmpty && !_chatClosed) {
      items.add(_buildWelcomeHeader());
    }

    // Groups (drawing WScY7v9wH9VSBf8uEviVkE): consecutive messages from
    // one side stick together — the name above the first, the tail, the
    // avatar and the time on the last; a day chip where the day changes.
    final positions = supportGroupPositions([
      for (final m in _messages)
        SupportGroupInput(
          side: _isMine(m) ? 'me' : 'support',
          sender: _displayName(m) ?? '',
          time: m.time,
          standalone: _isStandalone(m),
        ),
    ]);
    _groupPos.clear();
    _namedGroups.clear();
    // The name goes above a support group when someone new starts talking
    // (drawing: Sofía's second group, after the person's, has none).
    String? lastSupportSender;
    for (var i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      if (_isStandalone(m)) {
        lastSupportSender = null;
        continue;
      }
      if (_isMine(m)) continue;
      final sender = _displayName(m) ?? '';
      if (positions[i].first &&
          (positions[i].dayBreak || sender != lastSupportSender)) {
        _namedGroups.add(m.key);
      }
      lastSupportSender = sender;
    }

    // Message bubbles
    //
    // Each one fades and rises the first time it is built, so a reply lands
    // rather than blinking into place. Keyed by the message's own identity:
    // without a key Flutter reuses the widget for whatever text occupies that
    // slot next, and every bubble would replay its entrance each time one
    // arrived above it.
    for (var i = 0; i < _messages.length; i++) {
      final msg = _messages[i];
      final pos = positions[i];
      _groupPos[msg.key] = pos;
      if (pos.dayBreak) items.add(_buildDayChip(msg.time));
      if (_newFromId != null && msg.id == _newFromId) {
        items.add(_buildNewMessagesMark());
      }
      items.add(_ArrivingMessage(key: ValueKey(msg.key), child: _buildBubble(msg)));
    }

    // A closed chat ends on the lock divider (unless the server already
    // wrote its own close mark last).
    if (_chatClosed && _messages.isNotEmpty) {
      final last = _messages.last;
      if (last.event != SupportSystemEvent.closed) {
        final at = _closedAt;
        items.add(_buildEventDivider(
          Icons.lock_outline_rounded,
          at == null
              ? s.supportChatClosedDividerBare
              : s.supportChatClosedDivider(s.supportWhen(at)),
          key: const ValueKey('support-closed-divider'),
        ));
      }
    }

    // The robot's own answer buttons — only what the server sent, under
    // its last message, until the person says something.
    if (!_chatClosed && _messages.isNotEmpty) {
      final last = _messages.last;
      if (!_isMine(last) && last.quickReplies.isNotEmpty) {
        items.add(_buildQuickReplies(last.quickReplies));
      }
    }

    // Quick action chips — a new chat only (nothing said yet), and not
    // while the person is already writing their own words (drawing).
    if (_showQuickActions &&
        !_chatClosed &&
        !_isUserTyping &&
        !_messages.any(_isMine)) {
      items.add(_buildQuickActions());
    }

    // Queue wait widget
    //
    // Faded and collapsed rather than removed. The card used to disappear
    // between one frame and the next, which snaps the whole list upward by
    // its height — the reader's eye is on the newest message and everything
    // under it jumps. Shrinking it away moves the same distance over a beat,
    // so the arrival reads as the wait ending rather than as a glitch.
    items.add(AnimatedSize(
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedOpacity(
        opacity: _phase == _ChatPhase.queue ? 1 : 0,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOut,
        // A chat bubble, not a dashboard card: the old widget showed a fake
        // queue position, ETA and progress bar for a wait that is one AI
        // handing the chat to itself. A single inline line is all the
        // handoff needs to say.
        child: _phase == _ChatPhase.queue
            ? Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E1E),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _gold.withValues(alpha: 0.15)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.hourglass_top_rounded,
                          size: 14, color: _gold),
                      const SizedBox(width: 8),
                      Text(
                        _isSpanish
                            ? 'Conectando con un agente…'
                            : 'Connecting you with an agent…',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : const SizedBox(width: double.infinity),
      ),
    ));

    // While the person types the robot waits for them: no dots from it,
    // a quiet "Sofía espera a que termines de escribir" instead.
    final userTyping = _isUserTyping && _chatId != null && !_chatClosed;
    if (userTyping && !_isDispatchTyping) {
      items.add(_buildWaitingChip());
    }

    // Typing indicator (the robot's only once the person stopped; a person
    // in the panel always).
    if ((_isAgentTyping && !userTyping) || _isDispatchTyping) {
      items.add(Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: TypingBubble(agentName: _agentName),
      ));
    }

    items.add(const SizedBox(height: 20));

    return ListView(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
      children: items,
    );
  }

  /// The name a support message is signed with ("Sofía", "Laura"), or
  /// null for the bare brand.
  static const _brandNames = {
    '',
    'Unknown',
    'Sistema',
    'System',
    'Asistente Cruise',
    'Cruise Assistant',
    'Soporte Cruise',
    'Cruise Support',
  };

  String? _displayName(_ChatMsg m) {
    if (_isMine(m)) return null;
    final n = m.senderName.trim();
    return _brandNames.contains(n) ? null : n;
  }

  /// Card under the header (drawing): the rider's trip ("Tu viaje de hoy ·
  /// 3:05 PM / Hallandale Beach → Aventura · $18.40") or the driver's
  /// current one ("Viaje en curso · Recoger a María G.").
  Widget _buildTripCard(SupportTripInfo t) {
    final s = S.of(context);
    final isDriver = _userRole == 'driver';
    final String title;
    var sub = '';
    // "Hallandale Beach → Aventura": the arrow is an icon, not a glyph the
    // font may not have.
    var from = '';
    var to = '';
    final IconData icon;
    if (isDriver && (t.driverPickupPhase || t.inTrip)) {
      icon = Icons.navigation_rounded;
      final rider = t.riderName;
      final who = rider == null ? null : shortName(rider);
      if (t.inTrip) {
        title = who != null ? s.supportTripDropoff(who) : s.supportTripDropoffRider;
        sub = supportShortPlace(t.dropoff);
      } else {
        title = who != null ? s.supportTripPickup(who) : s.supportTripPickupRider;
        sub = supportShortPlace(t.pickup);
        final arrived = t.arrivedAt;
        if (arrived != null) {
          final a = s.supportArrivedAt(s.supportClock(arrived));
          sub = sub.isEmpty ? a : '$sub · $a';
        }
      }
    } else {
      icon = Icons.directions_car_filled_rounded;
      final when = t.when;
      if (when == null) {
        title = s.supportTripPlain;
      } else {
        final now = DateTime.now();
        final today = when.year == now.year &&
            when.month == now.month &&
            when.day == now.day;
        title = today
            ? s.supportTripToday(s.supportClock(when))
            : s.supportTripOn(s.supportShortDate(when, now: now), s.supportClock(when));
      }
      from = supportShortPlace(t.pickup);
      to = supportShortPlace(t.dropoff);
      final fare = t.fare;
      if (!isDriver && fare != null && fare > 0) {
        sub = '\$${fare.toStringAsFixed(2)}';
      }
    }
    // Opened from inside the trip: the card takes the person back to it.
    final canGoBack = widget.inTrip;
    return GestureDetector(
      key: const ValueKey('support-trip-card'),
      onTap: canGoBack ? () => Navigator.maybeOf(context)?.maybePop() : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A21),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xFF0E0E12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: _gold, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (sub.isNotEmpty || from.isNotEmpty || to.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text.rich(
                      TextSpan(children: [
                        TextSpan(text: from),
                        if (from.isNotEmpty && to.isNotEmpty)
                          const WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: 4),
                              child: Icon(Icons.arrow_forward_rounded,
                                  size: 13, color: Color(0xFF9A9AA6)),
                            ),
                          ),
                        TextSpan(text: to),
                        if (sub.isNotEmpty)
                          TextSpan(
                              text: (from.isEmpty && to.isEmpty)
                                  ? sub
                                  : ' · $sub'),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF9A9AA6),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (canGoBack)
              const Icon(Icons.chevron_right_rounded,
                  color: Color(0xFF8A8A96), size: 22),
          ],
        ),
      ),
    );
  }

  Widget _buildDayChip(DateTime t) {
    final s = S.of(context);
    final d = DateTime(t.year, t.month, t.day);
    return Padding(
      key: ValueKey('support-day-${d.millisecondsSinceEpoch}'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF26262F),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            s.supportDayChip(t),
            style: const TextStyle(
              color: Color(0xFFA0A0AA),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  /// Gold hairline + icon + label: "Chat cerrado · 8 dic", "Soporte reabrió
  /// tu conversación · hoy 10:14 AM".
  Widget _buildEventDivider(IconData icon, String label, {Key? key}) {
    Widget line() => Expanded(
          child: Container(
            constraints: const BoxConstraints(minWidth: 16),
            height: 1,
            color: _gold.withValues(alpha: 0.28),
          ),
        );
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          line(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: _gold, size: 15),
                const SizedBox(width: 6),
                ConstrainedBox(
                  // One line when it fits: the hairlines give way first
                  // (at least 16 px each side), then the label wraps.
                  constraints: BoxConstraints(
                    maxWidth: math.max(
                        80.0, MediaQuery.sizeOf(context).width - 28 - 2 * 16 - 20 - 21),
                  ),
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: _gold,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          line(),
        ],
      ),
    );
  }

  /// "Sofía espera a que termines de escribir".
  Widget _buildWaitingChip() {
    final s = S.of(context);
    final brand = _userRole == 'driver' ? s.supportDriverBrand : s.supportBrand;
    final name = _agentName ?? brand;
    return Padding(
      key: const ValueKey('support-waiting-chip'),
      padding: const EdgeInsets.only(left: 36, top: 4, bottom: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.hearing_rounded, color: _gold, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  s.supportWaitsForYou(name),
                  style: const TextStyle(
                    color: Color(0xFFB5B5C0),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The robot's answer buttons ("Sí, otro conductor" · "No, gracias").
  Widget _buildQuickReplies(List<SupportQuickReply> replies) {
    return Padding(
      key: const ValueKey('support-quick-replies'),
      padding: const EdgeInsets.only(left: 36, top: 2, bottom: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final r in replies)
            GestureDetector(
              onTap: _sending ? null : () => _sendMessage(r.send),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: _gold.withValues(alpha: 0.85), width: 1.4),
                ),
                child: Text(
                  r.label,
                  style: const TextStyle(
                    color: _gold,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Welcome greeting ─────────────────────────────────────────────

  Widget _buildWelcomeHeader() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: neuBox(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFE8C547), Color(0xFFB8921A)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFE8C547).withValues(alpha: 0.2),
                      blurRadius: 10,
                    ),
                  ],
                ),
                child: const Icon(Icons.support_agent_rounded, color: Color(0xFF0A0800), size: 22),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isSpanish ? 'Asistente Cruise' : 'Cruise Assistant',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Row(
                    children: [
                      const Icon(Icons.circle, color: Color(0xFF4CAF50), size: 7),
                      const SizedBox(width: 4),
                      Text(
                        _isSpanish ? 'Sistema automatizado' : 'Automated system',
                        style: const TextStyle(
                          color: Color(0xFF4CAF50),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _isSpanish
                ? '¡Hola! Soy el Asistente de soporte de Cruise.\n\nEstoy aquí para ayudarte en lo que necesites — viajes, pagos, cuenta o cualquier otro tema.\n\n¿En qué puedo ayudarte hoy?'
                : 'Hello! I\'m the Cruise Support Assistant.\n\nI\'m here to help with anything — trips, payments, your account, or anything else.\n\nWhat can I help you with?',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 14.5,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  // ── Quick action chips ──────────────────────────────────────────────

  /// Quick actions for a driver who is mid-trip.
  ///
  /// The standard driver set includes document and account help, which is not
  /// what someone with a passenger in the car needs, and leaves out the one
  /// thing only a live trip can ask for: a destination change. "Other" sends
  /// nothing — it just clears the chips so the driver can type the problem in
  /// their own words.
  List<Map<String, String>> _inTripQuickActions() => [
    {
      'label': _isSpanish ? 'Problema con el viaje' : 'Trip problem',
      'message': _isSpanish
          ? 'Tengo un problema con este viaje.'
          : 'I have a problem with this trip.',
    },
    {
      'label': _isSpanish ? 'Ganancias' : 'Earnings help',
      'message': _isSpanish
          ? 'Tengo una duda sobre mis ganancias.'
          : 'I have a question about my earnings.',
    },
    {
      'label': _isSpanish ? 'Cambiar destino' : 'Change destination',
      'message': _isSpanish
          ? 'El pasajero necesita cambiar el destino de este viaje.'
          : 'The passenger needs to change the destination of this trip.',
    },
    {
      'label': _isSpanish ? 'Parada / stop' : 'Stop help',
      'message': _isSpanish
          ? 'Tengo una duda con la parada (stop) de este viaje.'
          : 'I have a question about the stop on this trip.',
    },
    {
      'label': _isSpanish ? 'Hablar con un agente' : 'Talk to an agent',
      'message': _isSpanish
          ? 'Necesito hablar con un agente.'
          : 'I need to talk to an agent.',
    },
    {'label': _isSpanish ? 'Otro' : 'Other', 'message': ''},
  ];

  Widget _buildQuickActions() {
    final actions = widget.inTrip && _userRole == 'driver'
        ? _inTripQuickActions()
        : _userRole == 'driver'
            ? AgentPrompts.driverQuickActions(_isSpanish)
            : AgentPrompts.riderQuickActions(_isSpanish);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: List.generate(actions.length, (i) {
          final action = actions[i];
          return GestureDetector(
            onTap: () {
              // Empty message = "Other": stand the chips down and hand the
              // driver the keyboard instead of sending anything.
              final msg = action['message'] ?? '';
              if (msg.isEmpty) {
                setState(() => _showQuickActions = false);
                _focusNode.requestFocus();
                return;
              }
              _sendMessage(msg);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: neuBox(radius: 22, pressed: true),
              child: Text(
                action['label']!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  // ── Message bubble ──────────────────────────────────────────────────

  /// An attachment bubble: the image itself, or a tappable chip for a PDF.
  Widget _buildAttachmentBubble(
      _ChatMsg msg, bool isMe, BorderRadius radius) {
    final url = _attachUrl(msg.text);
    final unavailable = url.isEmpty;
    final isPdf = !unavailable && _isPdfUrl(url);

    Widget body;
    if (unavailable) {
      body = Text(
        _isSpanish ? 'Archivo no disponible' : 'File unavailable',
        style: TextStyle(
            color: Colors.white.withValues(alpha: 0.5), fontSize: 13),
      );
    } else if (isPdf) {
      body = Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.description_rounded, color: _gold, size: 20),
        const SizedBox(width: 9),
        Text(
          _isSpanish ? 'Documento PDF' : 'PDF document',
          style: const TextStyle(
              color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ]);
    } else {
      body = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.network(
          url,
          width: 200,
          fit: BoxFit.cover,
          // A signed URL can expire between the poll that minted it and the
          // frame that paints it. Say so instead of showing a broken box.
          errorBuilder: (_, __, ___) => Container(
            width: 200,
            height: 120,
            alignment: Alignment.center,
            color: Colors.white.withValues(alpha: 0.05),
            child: Icon(Icons.broken_image_rounded,
                color: Colors.white.withValues(alpha: 0.3), size: 28),
          ),
          loadingBuilder: (_, child, progress) => progress == null
              ? child
              : Container(
                  width: 200,
                  height: 120,
                  alignment: Alignment.center,
                  color: Colors.white.withValues(alpha: 0.04),
                  child: const CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation(_gold),
                  ),
                ),
        ),
      );
    }

    // Placed by _buildBubble like any message (side, group, time).
    return GestureDetector(
      onTap: unavailable
          ? null
          : () => launchUrl(Uri.parse(url),
              mode: LaunchMode.externalApplication),
      child: Container(
        padding: EdgeInsets.all(isPdf || unavailable ? 14 : 6),
        decoration: BoxDecoration(
          color: isMe ? const Color(0xFF2E2A1C) : const Color(0xFF26262F),
          borderRadius: radius,
        ),
        child: body,
      ),
    );
  }

  /// Gold hairlines around "Mensajes nuevos".
  Widget _buildNewMessagesMark() {
    Widget line() => Expanded(
          child: Container(height: 1, color: _gold.withValues(alpha: 0.35)),
        );
    return Padding(
      key: const ValueKey('support-new-messages'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          line(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              S.of(context).supportNewMessages,
              style: const TextStyle(
                color: _gold,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ),
          line(),
        ],
      ),
    );
  }

  Widget _buildBubble(_ChatMsg msg) {
    final s = S.of(context);
    // Close / reopen marks are gold dividers (drawing); any other system
    // row stays the small grey pill ("Un supervisor se ha conectado").
    if (msg.event == SupportSystemEvent.closed) {
      return _buildEventDivider(Icons.lock_outline_rounded,
          s.supportChatClosedDivider(s.supportWhen(msg.time)));
    }
    if (msg.event == SupportSystemEvent.reopened) {
      return _buildEventDivider(Icons.refresh_rounded,
          s.supportReopenedDivider(s.supportWhen(msg.time)));
    }
    if (msg.role == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.055),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              msg.text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.45),
                fontWeight: FontWeight.w500,
                height: 1.4,
              ),
            ),
          ),
        ),
      );
    }

    final isUser = _isMine(msg);
    final isDispatch = msg.role == 'dispatch';
    final pos = _groupPos[msg.key] ??
        const SupportGroupPos(first: true, last: true, dayBreak: false);
    final maxW = MediaQuery.sizeOf(context).width * 0.72;

    // Grouped bubbles (drawing): round on the outside, tight where two
    // messages of one group touch, the tail on the last one only.
    const r = Radius.circular(20);
    const join = Radius.circular(6);
    const tail = Radius.circular(4);
    final radius = isUser
        ? BorderRadius.only(
            topLeft: r,
            bottomLeft: r,
            topRight: pos.first ? r : join,
            bottomRight: pos.last ? tail : join,
          )
        : BorderRadius.only(
            topRight: r,
            bottomRight: r,
            topLeft: pos.first ? r : join,
            bottomLeft: pos.last ? tail : join,
          );

    final voice = msg.voice;
    final Widget content;
    if (voice != null) {
      content = SupportVoiceBubble(
        voice: voice,
        isMe: isUser,
        borderRadius: radius,
        maxWidth: maxW,
      );
    } else if (_isAttachment(msg.text)) {
      content = _buildAttachmentBubble(msg, isUser, radius);
    } else {
      content = Container(
        constraints: BoxConstraints(maxWidth: maxW),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          // The person: gold with dark text. Support — robot or a person
          // from the panel — the same dark #26262F; the name above the
          // group says who.
          gradient: isUser
              ? const LinearGradient(
                  colors: [Color(0xFFF2D061), Color(0xFFE5BC3A)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          color: isUser ? null : const Color(0xFF26262F),
          borderRadius: radius,
        ),
        child: Text(
          msg.text,
          style: TextStyle(
            color: isUser ? const Color(0xFF1A1405) : const Color(0xFFECECF1),
            fontSize: 15.5,
            height: 1.35,
          ),
        ),
      );
    }

    final brand = _userRole == 'driver' ? s.supportDriverBrand : s.supportBrand;
    final name = _displayName(msg);
    // Avatar = the initial of who wrote ("S" for Sofía, "L" for Laura); a
    // panel message under a bare label takes the chat's agent name; the
    // support glyph when there is no name at all.
    final String? initial = name != null
        ? name.characters.first.toUpperCase()
        : (isDispatch && _agentName != null && _agentName!.isNotEmpty
            ? _agentName![0].toUpperCase()
            : null);
    const avatarSize = 28.0;
    final avatar = Container(
      key: const ValueKey('support-avatar'),
      width: avatarSize,
      height: avatarSize,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFF2D061), Color(0xFFC9A22A)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: initial != null
          ? Text(
              initial,
              style: const TextStyle(
                color: Color(0xFF1A1405),
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
              ),
            )
          : const Icon(Icons.support_agent_rounded,
              color: Color(0xFF1A1405), size: 16),
    );

    // Time under the group's last message; on the person's own, the double
    // check — gold once support saw it ("visto"), a single grey tick while
    // it is only on this phone.
    Widget? meta;
    if (pos.last) {
      final timeText = voice != null
          ? '${s.supportClock(msg.time)} · ${s.supportVoiceTag}'
          : s.supportClock(msg.time);
      meta = Padding(
        key: const ValueKey('support-meta'),
        padding: EdgeInsets.only(
          top: 5,
          left: isUser ? 0 : avatarSize + 8,
          right: isUser ? 2 : 0,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              timeText,
              style: const TextStyle(
                fontSize: 12,
                color: Color(0xFF8A8A96),
              ),
            ),
            if (isUser) ...[
              const SizedBox(width: 4),
              Icon(
                msg.id == null ? Icons.check_rounded : Icons.done_all_rounded,
                key: ValueKey(msg.isRead ? 'support-seen' : 'support-sent'),
                size: 15,
                color: msg.isRead ? _gold : const Color(0xFF8A8A96),
              ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: pos.last ? 14 : 4),
      child: Column(
        crossAxisAlignment:
            isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (!isUser && _namedGroups.contains(msg.key))
            Padding(
              padding: const EdgeInsets.only(left: avatarSize + 8, bottom: 5),
              child: Text(
                name == null ? brand : '$name · $brand',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF8A8A96),
                ),
              ),
            ),
          Row(
            mainAxisAlignment:
                isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isUser) ...[
                pos.last ? avatar : const SizedBox(width: avatarSize),
                const SizedBox(width: 8),
              ],
              Flexible(child: content),
            ],
          ),
          if (meta != null) meta,
        ],
      ),
    );
  }

  // ── Input bar ───────────────────────────────────────────────────────

  Widget _buildInputBar() {
    final s = S.of(context);
    final bottom = MediaQuery.paddingOf(context).bottom;
    if (_chatClosed) {
      // Read-only (2026-12-14): only the panel reopens a chat. The person
      // reads the whole transcript and can start a new conversation.
      return Container(
        key: const ValueKey('support-closed-bar'),
        padding: EdgeInsets.fromLTRB(16, 16, 16, bottom + 14),
        decoration: BoxDecoration(
          color: neuSurface,
          border: Border(
              top: BorderSide(color: Colors.white.withValues(alpha: 0.06))),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.lock_outline_rounded,
                    color: Color(0xFFA0A0AA), size: 17),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    s.supportClosedBarTitle(_closedAt),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFA0A0AA),
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Text(
              s.supportClosedBarHint,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFF7E7E8A),
                fontSize: 13,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                key: const ValueKey('support-closed-new-conversation'),
                onPressed: _startNewChat,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: const Color(0xFF1A1405),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: Text(
                  s.supportNewConversation,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16.5),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // The composer redraws with every recorder tick (timer, waveform) —
    // only this bar, never the whole chat.
    return ListenableBuilder(
      listenable: _voice,
      builder: (context, _) => _buildComposer(s, bottom),
    );
  }

  Widget _buildComposer(S s, double bottom) {
    final decoration = BoxDecoration(
      color: neuSurface,
      border:
          Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.06))),
    );

    // Let go of the mic (drawing "rider_voice"): the note with its
    // waveform, then "Pasar a texto" and "Enviar audio".
    if (_voice.kept) {
      final phase = _voice.phase;
      return Container(
        key: const ValueKey('support-voice-composer'),
        padding: EdgeInsets.fromLTRB(14, 10, 14, bottom + 12),
        decoration: decoration,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildVoiceNotice(s),
            SupportVoiceRecordBar(
              elapsed: _voice.elapsed,
              levels: _voice.levels,
              live: false,
              slideCancelPx: _kVoiceSlideCancel,
              onCancel:
                  phase == SupportVoicePhase.recorded ? _cancelVoice : null,
            ),
            const SizedBox(height: 12),
            SupportVoiceActions(
              enabled: phase == SupportVoicePhase.recorded,
              transcribing: phase == SupportVoicePhase.transcribing,
              sending: phase == SupportVoicePhase.sending,
              onToText: _voiceToText,
              onSend: _sendVoice,
            ),
          ],
        ),
      );
    }

    // Finger on the mic: the bar covers the field (kept mounted and
    // focused underneath, so the keyboard does not jump) and the mic stays
    // where the finger is.
    final holding = _voice.holding;
    final hasText = !holding && _msgCtrl.text.trim().isNotEmpty;
    final canSend = hasText && !_sending;
    final fieldRow = Row(
      // The buttons stay at the bottom while the field grows.
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // Attach. Left of the field, not hidden behind a menu: a photo of
        // the problem is usually faster than describing it, and half of
        // what support asks for next is "can you send a picture".
        Semantics(
          button: true,
          label: s.supportAttach,
          child: GestureDetector(
            onTap: _uploading ? null : _showAttachSheet,
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: Color(0xFF26262F),
                shape: BoxShape.circle,
              ),
              child: _uploading
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation(_gold),
                      ),
                    )
                  : Icon(Icons.add_rounded,
                      color: Colors.white.withValues(alpha: 0.85), size: 24),
            ),
          ),
        ),
        const SizedBox(width: 10),
        // Grows with the message up to 6 lines, then scrolls inside
        // (drawing "rider_long"): the whole message stays in view.
        Expanded(
          child: TextField(
            key: const ValueKey('support-input'),
            controller: _msgCtrl,
            focusNode: _focusNode,
            style: const TextStyle(
                color: Colors.white, fontSize: 15.5, height: 1.3),
            maxLines: 6,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => _sendMessage(),
            onChanged: _onTypingChanged,
            cursorColor: _gold,
            decoration: InputDecoration(
              hintText: s.supportTypeMessage,
              hintMaxLines: 1,
              hintStyle: const TextStyle(color: Color(0xFF7E7E8A)),
              filled: true,
              fillColor: const Color(0xFF26262F),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(22),
                borderSide:
                    BorderSide(color: _gold.withValues(alpha: 0.7), width: 1.4),
              ),
            ),
          ),
        ),
      ],
    );
    return Container(
      padding: EdgeInsets.fromLTRB(12, 10, 12, bottom + 10),
      decoration: decoration,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildVoiceNotice(s),
          Row(
            key: const ValueKey('support-composer-row'),
            // The buttons stay at the bottom while the field grows.
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Visibility(
                      visible: !holding,
                      maintainState: true,
                      maintainAnimation: true,
                      maintainSize: true,
                      child: fieldRow,
                    ),
                    if (holding)
                      Positioned.fill(
                        child: SupportVoiceRecordBar(
                          elapsed: _voice.elapsed,
                          levels: _voice.levels,
                          live: true,
                          slideDx: _voiceSlide,
                          slideCancelPx: _kVoiceSlideCancel,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // Send (gold) with text; otherwise the mic. Hold it to record a
              // voice note (build ≥ kFirstVoiceRecordBuild); on older builds a
              // tap opens the "next version" sheet.
              Semantics(
                button: true,
                label: hasText
                    ? s.supportSend
                    : (holding ? s.supportVoiceRecording : s.supportVoiceNote),
                child: Listener(
                  onPointerDown: hasText ? null : _onMicDown,
                  onPointerMove: hasText ? null : _onMicMove,
                  onPointerUp: hasText ? null : _onMicUp,
                  onPointerCancel: hasText ? null : _onMicUp,
                  child: GestureDetector(
                    key: ValueKey(hasText ? 'support-send' : 'support-mic'),
                    onTap: hasText
                        ? (canSend ? () => _sendMessage() : null)
                        : _onMicTap,
                    child: AnimatedScale(
                      scale: holding ? 1.18 : 1,
                      duration: const Duration(milliseconds: 150),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: hasText || holding
                              ? _gold
                              : const Color(0xFF26262F),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: _sending && hasText
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF1A1405),
                                  ),
                                )
                              : Icon(
                                  hasText
                                      ? Icons.arrow_upward_rounded
                                      : (holding
                                          ? Icons.mic_rounded
                                          : Icons.mic_none_rounded),
                                  color: hasText || holding
                                      ? const Color(0xFF1A1405)
                                      : Colors.white.withValues(alpha: 0.85),
                                  size: 22,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The mic on a build below kFirstVoiceRecordBuild (or with the
  /// recorder plugin missing): recording needs a native plugin a patch
  /// cannot add, so the sheet says voice notes come with the next store
  /// version.
  void _showVoiceSoon() {
    // Also reached after an await (the recorder's answer): no navigator =
    // the screen is on its way out (CLAUDE.md #26).
    if (!mounted || Navigator.maybeOf(context) == null) return;
    HapticService.lightImpact();
    final s = S.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        key: const ValueKey('support-voice-soon'),
        decoration: const BoxDecoration(
          color: neuSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
            24, 12, 24, MediaQuery.paddingOf(ctx).bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 22),
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: _gold.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.mic_rounded, color: _gold, size: 28),
            ),
            const SizedBox(height: 14),
            Text(
              s.supportVoiceSoonTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.supportVoiceSoonBody,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFA0A0AA),
                fontSize: 14.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: () => Navigator.maybeOf(ctx)?.pop(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: const Color(0xFF1A1405),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                child: Text(
                  s.supportGotIt,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Voice notes: recording (build ≥ kFirstVoiceRecordBuild) ─────────

  /// A tap on the mic. Below the gate (or with the plugin missing) it is
  /// the "next version" sheet; on a build that records, holding is what
  /// records — the pointer handlers below do the work. Not known yet (the
  /// build number is read at open and answers in milliseconds) = the old
  /// behaviour: the sheet, never a plugin call.
  void _onMicTap() {
    // This press already went to the recorder (its answer — a hint, the
    // sheet — is shown there): never a second one from the tap.
    if (_micPressStarted) {
      _micPressStarted = false;
      return;
    }
    if (_voice.supportedNow == true) return;
    _showVoiceSoon();
  }

  void _onMicDown(PointerDownEvent e) {
    _micPressStarted = false;
    if (_micPointer != null || _voice.active || _chatClosed) return;
    if (_msgCtrl.text.trim().isNotEmpty) return; // that is the send button
    // Not known to record (yet): the tap decides (sheet or hint).
    if (_voice.supportedNow != true) return;
    _micPointer = e.pointer;
    _micDownX = e.position.dx;
    _micPressStarted = true;
    _voiceSlide.value = 0;
    HapticService.lightImpact();
    unawaited(_startVoice());
  }

  void _onMicMove(PointerMoveEvent e) {
    if (e.pointer != _micPointer) return;
    final x0 = _micDownX;
    if (x0 == null || !_voice.holding) return;
    final dx = math.min(0.0, e.position.dx - x0);
    _voiceSlide.value = dx;
    if (dx <= -_kVoiceSlideCancel) {
      // "‹ Desliza para cancelar": gone, nothing is sent.
      _micDownX = null;
      _voiceSlide.value = 0;
      HapticService.mediumImpact();
      debugPrint('[SupportVoice] cancelled by slide');
      unawaited(_voice.cancel());
    }
  }

  Future<void> _onMicUp(PointerEvent e) async {
    if (e.pointer != _micPointer) return;
    _micPointer = null;
    _micDownX = null;
    _voiceSlide.value = 0;
    final r = await _voice.release();
    if (!mounted) return;
    switch (r) {
      case SupportVoiceStop.kept:
        HapticService.selectionClick();
      case SupportVoiceStop.tooShort:
        _showVoiceNotice(S.of(context).supportVoiceHoldToRecord);
      case SupportVoiceStop.failed:
        _showVoiceNotice(S.of(context).supportVoiceRecordError, error: true);
      case SupportVoiceStop.pending:
      case SupportVoiceStop.none:
        break;
    }
  }

  Future<void> _startVoice() async {
    final r = await _voice.start();
    if (!mounted) return;
    final s = S.of(context);
    switch (r) {
      case SupportVoiceStart.recording:
      case SupportVoiceStart.cancelled:
      case SupportVoiceStart.busy:
        break;
      case SupportVoiceStart.tooShort:
        _showVoiceNotice(s.supportVoiceHoldToRecord);
      case SupportVoiceStart.permissionGranted:
        // The system prompt took the finger off the mic: hold it again.
        _showVoiceNotice(s.supportVoiceMicReady);
      case SupportVoiceStart.permissionDenied:
      case SupportVoiceStart.permissionBlocked:
        _showMicPermissionSheet();
      case SupportVoiceStart.unsupported:
        _showVoiceSoon();
      case SupportVoiceStart.failed:
        _showVoiceNotice(s.supportVoiceRecordError, error: true);
    }
  }

  void _cancelVoice() {
    HapticService.lightImpact();
    debugPrint('[SupportVoice] cancelled');
    unawaited(_voice.cancel());
  }

  void _onVoiceAutoStopped() {
    if (!mounted) return;
    HapticService.mediumImpact();
    _showVoiceNotice(S.of(context).supportVoiceMaxReached);
  }

  /// Typing heartbeat while a note is recorded or waits on screen: the
  /// robot waits for it like for typed words (#132a).
  void _onVoiceChanged() {
    if (_voice.active) {
      if (_voiceTypingTimer != null) return;
      _voiceTypingBeat();
      _voiceTypingTimer =
          Timer.periodic(const Duration(seconds: 3), (_) => _voiceTypingBeat());
    } else if (_voiceTypingTimer != null) {
      _voiceTypingTimer?.cancel();
      _voiceTypingTimer = null;
      final id = _chatId;
      if (id != null && !_isUserTyping) {
        unawaited(ApiService.setSupportTypingStatus(id, false));
      }
    }
  }

  void _voiceTypingBeat() {
    final id = _chatId;
    if (!mounted || id == null || _chatClosed) return;
    unawaited(ApiService.setSupportTypingStatus(id, true));
  }

  /// The chat to put the note in — made now if none exists yet (the chat
  /// row is only created when the person says something, 2026-10-29).
  Future<int?> _voiceChatId() async {
    if (_chatId != null) return _chatId;
    try {
      await _ensureChat();
    } catch (e) {
      debugPrint('[SupportVoice] lazy create failed: $e');
    }
    return mounted ? _chatId : null;
  }

  static bool _isChatClosedError(Object e) =>
      e is ApiException &&
      e.statusCode == 409 &&
      e.message.contains('chat_closed');

  /// The server says the chat closed meanwhile (409 chat_closed): show it
  /// closed and read-only, like a typed send does.
  void _showClosedFromServer() {
    final id = _chatId;
    if (id != null) SupportChatCache.markStatus(id, 'closed');
    _stopTyping();
    unawaited(_voice.cancel());
    setState(() {
      _chatClosed = true;
      _closedAt ??= DateTime.now();
      _subtitle = S.of(context).chatClosed;
    });
    _startPolling();
  }

  /// "Enviar audio": the note goes up and shows as a voice bubble with its
  /// transcript (the server's own message, with its id — the next poll
  /// matches it instead of adding a second one).
  Future<void> _sendVoice() async {
    if (_voice.phase != SupportVoicePhase.recorded) return;
    final chatId = await _voiceChatId();
    if (!mounted) return;
    if (chatId == null) {
      _showVoiceNotice(S.of(context).supportVoiceSendError,
          error: true, retry: _sendVoice);
      return;
    }
    try {
      final res = await _voice.send(chatId);
      if (!mounted) return;
      setState(() {
        _showQuickActions = false;
        _mergeMessages([_msgFromJson(res)]);
      });
      _scrollToBottom(force: true);
      await _loadMessages();
    } catch (e) {
      debugPrint('[SupportVoice] send error: $e');
      if (!mounted) return;
      if (_isChatClosedError(e)) {
        _showClosedFromServer();
        return;
      }
      _showVoiceNotice(S.of(context).supportVoiceSendError,
          error: true, retry: _sendVoice);
    }
  }

  /// "Pasar a texto": the server writes what was said and the text goes
  /// into the field to fix — nothing is sent.
  Future<void> _voiceToText() async {
    if (_voice.phase != SupportVoicePhase.recorded) return;
    final chatId = await _voiceChatId();
    if (!mounted) return;
    if (chatId == null) {
      _showVoiceNotice(S.of(context).supportVoiceTranscribeError,
          error: true, retry: _voiceToText);
      return;
    }
    try {
      final text = await _voice.transcribe(chatId);
      if (!mounted) return;
      if (text.isEmpty) {
        _showVoiceNotice(S.of(context).supportVoiceNothingHeard, error: true);
        return;
      }
      final current = _msgCtrl.text.trim();
      final next = current.isEmpty ? text : '$current $text';
      _msgCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      _onTypingChanged(next);
      // The field is back on screen next frame: put the cursor in it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    } catch (e) {
      debugPrint('[SupportVoice] transcribe error: $e');
      if (!mounted) return;
      if (_isChatClosedError(e)) {
        _showClosedFromServer();
        return;
      }
      _showVoiceNotice(S.of(context).supportVoiceTranscribeError,
          error: true, retry: _voiceToText);
    }
  }

  /// A line right above the composer — never a SnackBar, which would sit
  /// on top of "Pasar a texto" / "Enviar audio" and the mic. Errors stay
  /// longer (with "Reintentar" when there is something to retry).
  void _showVoiceNotice(String text,
      {bool error = false, VoidCallback? retry}) {
    if (!mounted) return;
    if (error) debugPrint('[SupportVoice] shown: $text');
    _voiceNoticeTimer?.cancel();
    setState(() => _voiceNotice = (text: text, error: error, retry: retry));
    _voiceNoticeTimer = Timer(Duration(seconds: error ? 8 : 4), () {
      _voiceNoticeTimer = null;
      _setState(() => _voiceNotice = null);
    });
  }

  void _clearVoiceNotice() {
    _voiceNoticeTimer?.cancel();
    _voiceNoticeTimer = null;
    if (_voiceNotice != null) _setState(() => _voiceNotice = null);
  }

  Widget _buildVoiceNotice(S s) {
    final n = _voiceNotice;
    if (n == null) return const SizedBox.shrink();
    final color = n.error ? const Color(0xFFFF6B61) : const Color(0xFFB9B9C4);
    final retry = n.retry;
    return Padding(
      key: const ValueKey('support-voice-notice'),
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        children: [
          Icon(
            n.error ? Icons.error_outline_rounded : Icons.mic_none_rounded,
            size: 17,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              n.text,
              style: TextStyle(color: color, fontSize: 13.5, height: 1.3),
            ),
          ),
          if (retry != null)
            TextButton(
              key: const ValueKey('support-voice-retry'),
              onPressed: () {
                _clearVoiceNotice();
                retry();
              },
              style: TextButton.styleFrom(
                foregroundColor: _gold,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                minimumSize: const Size(0, 36),
              ),
              child: Text(
                s.supportRetry,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
    );
  }

  /// The mic was refused: say why and open Settings (iOS asks once; after
  /// that only Settings can turn it on). Never a silent failure.
  void _showMicPermissionSheet() {
    if (!mounted || Navigator.maybeOf(context) == null) return;
    final s = S.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        key: const ValueKey('support-voice-permission'),
        decoration: const BoxDecoration(
          color: neuSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(
            24, 12, 24, MediaQuery.paddingOf(ctx).bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 22),
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: _gold.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.mic_off_rounded, color: _gold, size: 28),
            ),
            const SizedBox(height: 14),
            Text(
              s.supportVoiceMicTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              s.supportVoiceMicBody,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFA0A0AA),
                fontSize: 14.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                key: const ValueKey('support-voice-open-settings'),
                onPressed: () {
                  Navigator.maybeOf(ctx)?.pop();
                  openAppSettings().catchError((Object e) {
                    debugPrint('[SupportVoice] open settings failed: $e');
                    return false;
                  });
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: const Color(0xFF1A1405),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                child: Text(
                  s.supportOpenSettings,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16),
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => Navigator.maybeOf(ctx)?.pop(),
              child: Text(
                s.supportNotNow,
                style: const TextStyle(
                    color: Color(0xFFA0A0AA),
                    fontWeight: FontWeight.w600,
                    fontSize: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatMsg {
  /// The server's row id, or null while a message is only on this device.
  ///
  /// Without it there was no way to tell a message we already had from one
  /// that just arrived, so every poll replaced the whole list — see the merge
  /// in _pollMessages for what that cost.
  final int? id;
  final String text;
  final String role; // rider, bot, system, dispatch
  final DateTime time;
  final String senderName;
  // Read receipts (user spec 2026-10-15, WhatsApp-style): the sender's own
  // bubble shows ✓✓ — grey until the other side polls it, gold once read
  // ("visto", 2026-12-14).
  final bool isRead;

  /// A voice note (audio, length, transcript), when the row is one.
  final SupportVoice? voice;

  /// The robot's answer buttons on this message (server-sent only).
  final List<SupportQuickReply> quickReplies;

  /// A system row that marks the chat closing or being reopened.
  final SupportSystemEvent event;
  const _ChatMsg({
    this.id,
    required this.text,
    required this.role,
    required this.time,
    this.senderName = '',
    this.isRead = false,
    this.voice,
    this.quickReplies = const [],
    this.event = SupportSystemEvent.none,
  });

  /// Identity for merging. Falls back to content for messages this device
  /// created a moment ago and the server has not echoed back yet, which is
  /// what stops the sent message from vanishing and reappearing.
  String get key => id != null ? 'id:$id' : 'local:$role:$text';
}

class _HelpCategory {
  final String title;
  final IconData icon;
  final List<_HelpTopic> items;
  const _HelpCategory({
    required this.title,
    required this.icon,
    required this.items,
  });
}

class _HelpTopic {
  final IconData icon;
  final String title;
  final String answer;
  const _HelpTopic({
    required this.icon,
    required this.title,
    required this.answer,
  });
}


/// Fades and lifts a message into place the first time it appears.
///
/// The list is rebuilt on every poll, so this cannot animate on rebuild — it
/// runs once, in initState, and never again for that message.
class _ArrivingMessage extends StatefulWidget {
  const _ArrivingMessage({super.key, required this.child});

  final Widget child;

  @override
  State<_ArrivingMessage> createState() => _ArrivingMessageState();
}

class _ArrivingMessageState extends State<_ArrivingMessage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
  )..forward();

  late final Animation<double> _fade =
      CurvedAnimation(parent: _c, curve: Curves.easeOut);

  // Eight pixels, not thirty. A bubble that travels far reads as something
  // sliding in from off-screen; this should read as it settling.
  late final Animation<Offset> _slide = Tween<Offset>(
    begin: const Offset(0, 0.06),
    end: Offset.zero,
  ).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _fade,
        child: SlideTransition(position: _slide, child: widget.child),
      );
}
