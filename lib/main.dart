import 'dart:typed_data';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart';
import 'config/mapbox_config.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb, kReleaseMode;
import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:cloud_firestore/cloud_firestore.dart' as firestore;
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'config/smooth_transitions.dart';
import 'config/page_transitions.dart';
import 'widgets/reservation_card.dart';
import 'config/api_keys.dart';
import 'config/app_theme.dart';
import 'config/env.dart';
import 'config/theme_notifier.dart';
import 'config/feature_flags.dart';
import 'config/route_observers.dart';
import 'state/accessibility_notifier.dart';
import 'screens/splash_screen.dart';
import 'screens/maintenance_screen.dart';
import 'screens/update_required_screen.dart';
import 'screens/driver/driver_online_screen.dart';
import 'screens/driver/driver_inbox_screen.dart';
import 'screens/driver/driver_waitlist_screen.dart';
import 'screens/inbox_screen.dart';
import 'screens/driver/onboarding/driver_approved_celebration_screen.dart';
import 'screens/driver/driver_trip_accept_screen.dart';
import 'screens/driver/scheduled_rides_map_screen.dart';
import 'services/api_service.dart';
import 'services/account_session_guard.dart';
import 'services/map_controller_cache.dart';
import 'services/notification_service.dart';
import 'widgets/glass_notification_banner.dart';
import 'widgets/support_bubble.dart';
import 'services/live_activity_service.dart';
import 'services/referral_link_service.dart';
import 'services/security_service.dart';
import 'services/user_session.dart';
import 'services/local_data_service.dart';
import 'services/local_cache.dart';
import 'services/cache_service.dart';
import 'services/map_cache_service.dart';
import 'services/network_service.dart';
import 'services/keep_alive_service.dart';
import 'services/background_service.dart';
import 'services/analytics_service.dart';
import 'services/firebase_auth_recovery.dart';
import 'services/prefs_cache.dart';
import 'services/socket_service.dart';
import 'services/driver_trip_launch.dart';
import 'services/rider_presence_service.dart';
import 'services/support_bubble_controller.dart';
import 'services/support_chat_model.dart';
import 'services/patch_updater.dart';
import 'screens/chat_screen.dart';
import 'screens/help_screen.dart';
import 'screens/ride_request_screen.dart';
import 'screens/home_screen.dart';
import 'screens/ride_booking_confirmed_screen.dart';
import 'screens/rider_tracking_screen.dart';
import 'models/lat_lng.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'firebase_options.dart';
import 'l10n/app_localizations.dart';
import 'utils/responsive.dart';
import 'utils/trip_stops.dart';
import 'utils/offer_metrics.dart';

/// Global theme notifier so any screen can toggle night mode.
final themeNotifier = ThemeNotifier();

/// Global accessibility notifier for app-wide a11y settings.
final accessibilityNotifier = AccessibilityNotifier();

/// M2: Global navigator key for imperative navigation (auto-logout on 401).
final _navigatorKey = GlobalKey<NavigatorState>();

/// What is on top of the navigator, for the rider's support bubble: it
/// stays off the splash / login pages and from under dialogs and sheets.
final _supportBubbleRouteObserver = SupportBubbleRouteObserver(
  SupportBubbleController.instance,
  blocks: (route) => route is PopupRoute || isAuthRouteName(route.settings.name),
);

bool _riderPresenceSyncScheduled = false;
bool _riderPresenceConsentPromptOpen = false;

void _requestRiderPresenceSync() {
  if (_riderPresenceSyncScheduled) return;
  _riderPresenceSyncScheduled = true;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _riderPresenceSyncScheduled = false;
    unawaited(_syncRiderPresence());
  });
}

Future<void> _syncRiderPresence() async {
  final token = await ApiService.getToken();
  if (token == null) return;
  final me = await ApiService.getMe();
  if (me?['role']?.toString().toLowerCase() != 'rider') {
    await RiderPresenceService.instance.stop();
    return;
  }
  if (token != await ApiService.getToken()) return;

  final prefs = await SharedPreferences.getInstance();
  var consent = prefs.getBool(RiderPresenceService.consentPreferenceKey);
  if (consent == null) {
    if (_riderPresenceConsentPromptOpen) return;
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    _riderPresenceConsentPromptOpen = true;
    try {
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Text(S.of(dialogContext).riderPresenceConsentTitle),
          content: Text(S.of(dialogContext).riderPresenceConsentBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(S.of(dialogContext).riderPresenceConsentDecline),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(S.of(dialogContext).riderPresenceConsentAccept),
            ),
          ],
        ),
      );
      consent = accepted == true;
      await prefs.setBool(
        RiderPresenceService.consentPreferenceKey,
        consent,
      );
    } finally {
      _riderPresenceConsentPromptOpen = false;
    }
  }
  if (consent != true) return;
  if (!(prefs.getBool(RiderPresenceService.privacyPreferenceKey) ?? true)) {
    await RiderPresenceService.instance.stop();
    return;
  }

  final lifecycle = WidgetsBinding.instance.lifecycleState;
  if (lifecycle == AppLifecycleState.paused ||
      lifecycle == AppLifecycleState.hidden ||
      lifecycle == AppLifecycleState.detached) {
    return;
  }
  if (token != await ApiService.getToken()) return;
  await RiderPresenceService.instance.start();
}

Future<void> _stopRiderPresenceThenGoOffline() async {
  await RiderPresenceService.instance.stop();
  final mode = await UserSession.getMode();
  if (mode != 'driver') await ApiService.goOffline();
}

/// Background FCM handler — runs in a separate Dart isolate when the app is
/// killed or backgrounded. Shows a local offer notification with the distinct
/// cruise_offer.wav sound so the driver is alerted even when not in the app.
/// Fallback titles for push notifications when backend sends no title.
String _riderNotifTitle(String type) {
  final isEs = PlatformDispatcher.instance.locale.languageCode == 'es';
  return switch (type) {
    // ── Rider notifications ──
    'driver_assigned'    => isEs ? 'Conductor Asignado' : 'Driver Assigned',
    'driver_arriving'    => isEs ? 'Tu Conductor Está Cerca' : 'Driver Is Almost There',
    'driver_arrived'     => isEs ? 'Tu Conductor Ha Llegado' : 'Driver Has Arrived',
    'driver_found'       => isEs ? 'Conductor Encontrado' : 'Driver Found',
    'arrived_dropoff'    => isEs ? 'Has Llegado' : 'You Have Arrived',
    'fast_ride'          => isEs ? 'Conductores Disponibles Cerca' : 'Drivers Available Nearby',
    'driver_cancelled' || 'ride_reassigned' => isEs ? 'Actualización de Viaje' : 'Ride Update',
    'scheduled_claimed'  => isEs ? 'Conductor Aceptó Tu Viaje' : 'Driver Accepted Your Ride',
    'scheduled_driver_cancelled' => isEs ? 'Conductor Canceló Tu Viaje' : 'Driver Cancelled Your Ride',
    'arrived'            => isEs ? 'Tu Conductor Ha Llegado' : 'Driver Has Arrived',
    'in_trip'            => isEs ? 'Viaje Iniciado' : 'Trip Started',
    'completed'          => isEs ? 'Viaje Completado' : 'Trip Completed',
    'scheduled_reminder' => isEs ? 'Recordatorio de Viaje Próximo' : 'Upcoming Ride Reminder',
    // ── Driver notifications ──
    'trip_offer' || 'new_offer' => isEs ? 'Nueva Oferta de Viaje' : 'New Ride Offer',
    'rider_cancelled'    => isEs ? 'Viaje Cancelado' : 'Ride Cancelled',
    'trip_canceled' || 'trip_cancelled' => isEs ? 'Viaje Cancelado' : 'Trip Cancelled',
    'trip_reassigned'    => isEs ? 'Viaje reasignado' : 'Trip reassigned',
    'scheduled_cancelled' => isEs ? 'Viaje Programado Cancelado' : 'Scheduled Ride Cancelled',
    'tip_received'       => isEs ? '¡Recibiste una Propina!' : 'You Got a Tip!',
    'level_up'           => isEs ? '¡Subiste de Nivel!' : 'Level Up!',
    'level_down'         => isEs ? 'Actualización de Nivel' : 'Level Update',
    'instant_cashout'    => isEs ? 'Retiro Instantáneo' : 'Instant Cashout',
    'driver_waitlisted'  => isEs ? 'Estás en lista de espera' : "You're on the waitlist!",
    'support_reopened'   => isEs ? 'Soporte Cruise' : 'Cruise Support',
    _ => 'Cruise',
  };
}

/// Fallback bodies for push notifications when backend sends no body.
String _riderNotifBody(String type) {
  final isEs = PlatformDispatcher.instance.locale.languageCode == 'es';
  return switch (type) {
    // ── Rider notifications ──
    'driver_assigned'    => isEs ? 'Se ha asignado un conductor a tu viaje.' : 'A driver has been assigned to your ride.',
    'driver_arriving'    => isEs ? 'Tu driver llega en 2 minutos o menos.' : 'Your driver arrives in 2 minutes or less.',
    'driver_arrived'     => isEs ? 'Tu conductor está en el punto de recogida.' : 'Your driver is at the pickup location.',
    'driver_found'       => isEs ? '¡Encontramos un conductor para tu viaje!' : 'We found a driver for your ride!',
    'arrived_dropoff'    => isEs ? 'Has llegado a tu destino. ¡Gracias por viajar con Cruise!' : 'You have arrived at your destination. Thanks for riding with Cruise!',
    'fast_ride'          => isEs ? 'Hay conductores cerca — ¡pide un viaje ahora!' : 'There are drivers near you — request a ride now!',
    'driver_cancelled'   => isEs ? 'Tu conductor canceló. Estamos asignando un nuevo conductor.' : 'Your driver cancelled. We are assigning a new driver.',
    'ride_reassigned'    => isEs ? 'Se está asignando un nuevo conductor a tu viaje.' : 'A new driver is being assigned to your ride.',
    'scheduled_claimed'  => isEs ? 'Un conductor ha aceptado tu viaje programado.' : 'A driver has accepted your scheduled ride.',
    'scheduled_driver_cancelled' => isEs ? 'Tu conductor canceló el viaje reservado. Estamos buscando otro.' : 'Your driver cancelled the scheduled ride. We are looking for another.',
    'arrived'            => isEs ? 'Tu conductor está esperando en el punto de recogida.' : 'Your driver is waiting at the pickup location.',
    'in_trip'            => isEs ? 'Estás en camino a tu destino.' : 'You are on your way to your destination.',
    'completed'          => isEs ? 'Has llegado. ¡Gracias por viajar con Cruise!' : 'You have arrived. Thanks for riding with Cruise!',
    'scheduled_reminder' => isEs ? 'Tu viaje programado está por comenzar.' : 'Your scheduled ride is coming up soon.',
    // ── Driver notifications ──
    'trip_offer' || 'new_offer' => isEs ? 'Un pasajero necesita un viaje — abre Cruise para aceptar.' : 'A rider needs a ride — open Cruise to accept.',
    'rider_cancelled'    => isEs ? 'El pasajero canceló el viaje.' : 'The rider has cancelled the ride.',
    'trip_canceled' || 'trip_cancelled' => isEs ? 'El viaje fue cancelado.' : 'The trip has been cancelled.',
    'trip_reassigned'    => isEs ? 'Este viaje fue asignado a otro conductor. Sigues en línea.' : 'This trip was assigned to another driver. You are still online.',
    'scheduled_cancelled' => isEs ? 'Un viaje programado ha sido cancelado por el pasajero.' : 'A scheduled ride has been cancelled by the rider.',
    'tip_received'       => isEs ? 'Un pasajero te dejó una propina. ¡Sigue así!' : 'A rider left you a tip. Keep up the great work!',
    'level_up'           => isEs ? '¡Felicidades! Subiste de nivel en Cruise.' : 'Congratulations! You leveled up in Cruise.',
    'level_down'         => isEs ? 'Tu nivel de conductor ha cambiado. Revisa la app.' : 'Your driver level has changed. Check the app for details.',
    'instant_cashout'    => isEs ? 'Tu retiro instantáneo se procesó exitosamente.' : 'Your instant cashout has been processed successfully.',
    'support_reopened'   => isEs ? 'Reabrimos tu conversación · Toca para verla' : 'We reopened your conversation · Tap to see it',
    'driver_waitlisted'  => isEs ? 'Tu cuenta está en revisión. Te notificaremos en cuanto sea aprobada.' : 'Your account is under review. We will notify you as soon as it is approved.',
    _ => '',
  };
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  }
  final type = message.data['type'] as String? ?? '';

  // The system already drew this one.
  //
  // The backend sends offers with a `notification` block, so FCM renders the
  // alert itself the instant it arrives — guaranteed, even from a cold
  // process, and with the tap wired to onMessageOpenedApp. Drawing a second
  // copy here put TWO alerts on the driver's phone for one offer.
  //
  // Dropping the backend block instead was tried and reverted: without it,
  // onMessageOpenedApp never fires and the notification became untappable.
  // And the reason this copy existed at all — fullScreenIntent — has never
  // worked: USE_FULL_SCREEN_INTENT was missing from the manifest, so Android
  // has silently ignored the flag since API 29. The permission is declared
  // now, but earning a real full-screen takeover also needs the Android 14
  // user grant, so it cannot be the only path an offer arrives by.
  if (type == 'trip_offer' || type == 'new_offer') return;

  final plugin = FlutterLocalNotificationsPlugin();
  final androidSettings =
      AndroidInitializationSettings(await notificationSmallIcon());
  await plugin.initialize(
    settings: InitializationSettings(android: androidSettings),
  );

  // System push notifications for rider + driver (show even when app is killed)
  const riderTypes = {
    // Rider
    'driver_assigned',
    'driver_arriving',
    'driver_arrived',
    'driver_found',
    'arrived_dropoff',
    'fast_ride',
    'driver_cancelled',
    'ride_reassigned',
    'scheduled_claimed',
    'scheduled_driver_cancelled',
    'arrived',
    'in_trip',
    'completed',
    'scheduled_reminder',
    // Driver
    'rider_cancelled',
    'scheduled_cancelled',
    'tip_received',
    'level_up',
    'level_down',
    'instant_cashout',
    'driver_waitlisted',
  };
  if (riderTypes.contains(type)) {
    final title = message.notification?.title ?? message.data['title'] ?? _riderNotifTitle(type);
    final body = message.notification?.body ?? message.data['body'] ?? _riderNotifBody(type);
    await plugin.show(
      id: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      title: title,
      body: body,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'cruise_premium',
          'Cruise Notifications',
          channelDescription: 'Ride status updates',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          sound: const RawResourceAndroidNotificationSound('cruise_online'),
          enableVibration: true,
          vibrationPattern: Int64List.fromList([0, 150, 100, 150, 100, 150]),
          color: const Color(0xFFE8C547),
          icon: notificationSmallIconSync,
        ),
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          sound: 'cruise_online.wav',
          interruptionLevel: InterruptionLevel.timeSensitive,
        ),
      ),
      payload: type,
    );
  }
}

/// Navigate to DriverOnlineScreen when driver taps a "new_offer" FCM notification.
void _handleDriverRideOffer(RemoteMessage message) {
  if ((message.data['type'] as String? ?? '') != 'new_offer') return;
  _openDriverRideOffer(
    offerId: message.data['offer_id']?.toString() ?? '',
    tripId: message.data['trip_id']?.toString() ?? '',
    data: message.data,
  );
}

/// The offer card built straight from the push payload (2026-08-09).
///
/// The tap must show the offer INSTANTLY — waiting for the pending-offers
/// round trip first was the "tapped the banner, nothing happened for
/// seconds" report. The backend now sends every field the card reads
/// (dispatch.py push_data); the server only confirms after. Returns null
/// when the payload predates that change (or comes from the local
/// notification path, which carries ids only) — the caller then keeps the
/// old lookup-first flow.
Map<String, dynamic>? _provisionalOfferFromPush(Map<String, dynamic> data) {
  final offerId = int.tryParse('${data['offer_id'] ?? ''}');
  final tripId = int.tryParse('${data['trip_id'] ?? ''}');
  if (offerId == null || tripId == null) return null;
  // No coordinates, no card worth drawing provisionally — fall back to the
  // server lookup rather than showing a route-less guess.
  final pickupLat = double.tryParse('${data['pickup_lat'] ?? ''}');
  final pickupLng = double.tryParse('${data['pickup_lng'] ?? ''}');
  if (pickupLat == null || pickupLng == null) return null;
  return {
    'offer_id': offerId,
    'trip_id': tripId,
    'chained': data['chained'] == '1' || data['chained'] == true,
    'rider_name': data['rider_name'] ?? '',
    'rider_phone': data['rider_phone'] ?? '',
    'rider_photo_url': data['rider_photo_url'] ?? '',
    'rider_rating': double.tryParse('${data['rider_rating'] ?? ''}') ?? 0.0,
    'rider_is_new': data['rider_is_new'] == '1' || data['rider_is_new'] == true,
    'pickup_address': data['pickup_address'] ?? '',
    'dropoff_address': data['dropoff_address'] ?? '',
    'pickup_lat': pickupLat,
    'pickup_lng': pickupLng,
    'dropoff_lat': double.tryParse('${data['dropoff_lat'] ?? ''}'),
    'dropoff_lng': double.tryParse('${data['dropoff_lng'] ?? ''}'),
    'vehicle_type': data['vehicle_type'] ?? '',
    // The booking-time stop arrives as flat push strings; fold it into the
    // same `stops` JSON shape the SSE/pending payloads carry, so the map
    // preview parses ONE shape no matter which channel delivered the offer.
    if (double.tryParse('${data['stop_lat'] ?? ''}') != null &&
        double.tryParse('${data['stop_lng'] ?? ''}') != null)
      'stops': jsonEncode([
        {
          'lat': double.parse('${data['stop_lat']}'),
          'lng': double.parse('${data['stop_lng']}'),
          'label': data['stop_address'] ?? '',
        }
      ]),
    if (double.tryParse('${data['driver_earnings'] ?? ''}') != null)
      'driver_earnings': double.parse('${data['driver_earnings']}'),
    if (double.tryParse('${data['driver_earnings'] ?? ''}') != null)
      'fare': double.parse('${data['driver_earnings']}'),
    'offer_timeout_seconds':
        int.tryParse('${data['offer_timeout_seconds'] ?? ''}') ?? 20,
  };
}

/// Route a tap on a local notification written with [_offerPayload].
///
/// The notification the background isolate puts up is a local one, so nothing
/// about the tap reaches [FirebaseMessaging.onMessageOpenedApp] — the ids come
/// back out of the payload string instead.
void handleOfferNotificationPayload(String? payload) {
  if (payload == null || !payload.startsWith('trip_offer')) return;
  final parts = payload.split(':');
  _openDriverRideOffer(
    offerId: parts.length > 2 ? parts[2] : '',
    tripId: parts.length > 1 ? parts[1] : '',
  );
}

/// Route a tap on the local heads-up the foreground handler draws for
/// `scheduled_ride` broadcasts — the local-notification counterpart of
/// [_handleScheduledRidePush] (which only sees FCM-drawn alerts). Driver-only.
void handleScheduledRideNotificationPayload(String? payload) {
  if (payload == null) return;
  final parts = payload.split(':');
  if (parts.length < 2 || parts[0] != 'scheduled_ride') return;
  final tripId = int.tryParse(parts[1]);
  UserSession.getMode().then((mode) {
    if (mode != 'driver') return;
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(
      builder: (_) => ScheduledRidesMapScreen(initialTripId: tripId),
    ));
  });
}

/// How long a tap waits for the offer lookup before the screen is pushed
/// anyway. The tap is the driver's, not the network's: past this the screen
/// goes up and its own poll finds the offer the way it always did. Five
/// seconds because the lookup now retries past the server's 1.5 s cache
/// window instead of reading one stale empty list.
const Duration _offerLookupBudget = Duration(milliseconds: 5000);

/// What [_fetchPendingOffer] answers: the offer, and whether dispatch was
/// reachable at all.
typedef _PendingOfferLookup = ({bool reachable, Map<String, dynamic>? offer});

/// Open the driver's online screen ON the offer the notification was about.
///
/// Instant first (2026-08-09): when the push carries the card fields
/// ([_provisionalOfferFromPush]) the card goes up from the payload itself —
/// no network in the way, because "tapped the banner and nothing happened
/// for seconds" was the report. The server then reconciles in the
/// background: a full pending offer replaces the provisional card, and a
/// reachable answer WITHOUT it means the cascade reassigned the ride — the
/// provisional card comes down and the driver is told out loud instead of
/// being left to work it out.
///
/// Payloads without the card fields (an older backend, or the local
/// notification path that carries ids only) keep the old flow: look the
/// offer up by id first, hand it to the screen whole.
void _openDriverRideOffer({
  required String offerId,
  required String tripId,
  Map<String, dynamic>? data,
}) {
  UserSession.getMode().then((mode) async {
    if (mode != 'driver') return;

    final provisional = data != null ? _provisionalOfferFromPush(data) : null;

    void pushScreen(Map<String, dynamic>? deepLinkOffer) {
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      nav.push(PageRouteBuilder(
        opaque: false,
        pageBuilder: (_, __, ___) =>
            DriverOnlineScreen(
              deepLinkOffer: deepLinkOffer,
              // Dispatch only offers rides to drivers who are ALREADY online,
              // so arriving here from a notification is a resume by
              // definition. Left at the default `false` the screen replayed
              // the entire go-online handshake — with an offer waiting and 45
              // seconds on the clock.
              resuming: true,
            ),
        transitionDuration: const Duration(milliseconds: 280),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
          child: child,
        ),
      ));
    }

    if (provisional != null) {
      // ── Instant path: card up now, server confirms after ──
      if (DriverOnlineScreen.mountedCount > 0) {
        // The screen that DREW this notification is still up. Pushing a
        // second copy buries the live one; the notifier puts the card on
        // the mounted screen at once.
        debugPrint('[FCM] offer tap — injecting provisional card');
        DriverOnlineScreen.deepLinkOfferNotifier.value = provisional;
      } else {
        pushScreen(provisional);
        debugPrint('[FCM] offer tap → DriverOnlineScreen (provisional card) '
            'offer=$offerId trip=$tripId');
      }
      if (offerId.isEmpty && tripId.isEmpty) return;
      final found = await _fetchPendingOffer(offerId, tripId)
          .then<_PendingOfferLookup?>((r) => r)
          .timeout(_offerLookupBudget, onTimeout: () => null);
      if (found == null || !found.reachable) {
        // A dead connection is never reported as a taken ride — and the
        // provisional card stays: the screen's own poll/SSE reconciles it.
        return;
      }
      final full = found.offer;
      if (full != null) {
        // The real offer, with everything the payload cannot carry — same
        // notifier the mounted path uses; the pushed screen listens too.
        DriverOnlineScreen.deepLinkOfferNotifier.value = full;
        return;
      }
      // Reachable and NOT pending: the ride already went to the next
      // driver. Take the provisional card down and say so.
      final oid = int.tryParse(offerId);
      if (oid != null) {
        DriverOnlineScreen.removeOfferNotifier.value = oid;
      }
      _showOfferGoneNotice();
      return;
    }

    // ── Legacy path (ids only): lookup first, then show ──
    final Future<_PendingOfferLookup?>? lookup =
        offerId.isEmpty && tripId.isEmpty
            ? null
            : _fetchPendingOffer(offerId, tripId);
    _PendingOfferLookup? found;
    if (lookup != null) {
      found = await lookup.timeout(_offerLookupBudget, onTimeout: () => null);
    }

    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    if (DriverOnlineScreen.mountedCount > 0) {
      debugPrint('[FCM] offer tap — driver screen already up, injecting offer');
      final offer = found?.offer;
      if (offer != null) {
        DriverOnlineScreen.deepLinkOfferNotifier.value = offer;
      }
      return;
    }
    pushScreen(found?.offer);
    debugPrint('[FCM] offer tap → DriverOnlineScreen '
        'offer=$offerId trip=$tripId card=${found?.offer != null}');

    if (lookup == null || found?.offer != null) return;
    // Either the lookup outran the budget above or it answered while the
    // route was going up; this is the settled answer either way.
    lookup.then((result) {
      if (result == null || !result.reachable) return;
      final late = result.offer;
      if (late != null) {
        // The screen went up bare because the budget expired first, but the
        // offer IS still pending. Hand it over through the same notifier
        // the mounted-screen path uses — the pushed DriverOnlineScreen
        // already listens on it. Dropping this answer was a "Finding trips"
        // forever case: SSE carries no snapshot, so nothing else ever
        // delivered it.
        DriverOnlineScreen.deepLinkOfferNotifier.value = late;
        return;
      }
      _showOfferGoneNotice();
    });
  });
}

/// The still-pending offer with this id, straight from dispatch.
///
/// `reachable` is false when the question could not be asked — no session, no
/// network — so a dead connection is never reported to the driver as a ride
/// somebody else took.
Future<_PendingOfferLookup> _fetchPendingOffer(
  String offerId,
  String tripId,
) async {
  // One question, three answers, each one logged by name. The offer tap was
  // landing on "Finding trips" with the card nowhere, and every step in this
  // chain used to fail silently — so nobody could tell WHICH one lost the
  // ride: no user id, a server error, a still-empty list inside the 1.5 s
  // pending-cache window, or an offer that genuinely expired.
  var everAnswered = false;
  for (var attempt = 0; attempt < 3; attempt++) {
    if (attempt > 0) {
      // The server's pending list sits behind a 1.5 s cache — a tap that
      // lands inside it reads a stale EMPTY list while the offer exists.
      // Two beats past it guarantees one fresh read.
      await Future.delayed(const Duration(milliseconds: 1700));
    }
    try {
      final driverId = await ApiService.getCurrentUserId();
      if (driverId == null) {
        debugPrint('[OfferTap] attempt ${attempt + 1}: NO driverId (session '
            'not ready)');
        continue;
      }
      final pending = await ApiService.getDriverPendingOffers(driverId);
      everAnswered = true;
      debugPrint('[OfferTap] attempt ${attempt + 1}: ${pending.length} '
          'pending offer(s) for driver $driverId');
      for (final o in pending) {
        // In a pending row `offer_id` is the offer and `id` is the trip it
        // was cut from — the row is the offer merged with _trip_dict, see
        // backend/routers/dispatch.py. The push carries both ids, and either
        // one names the ride the driver just tapped.
        final matchesOffer =
            offerId.isNotEmpty && o['offer_id']?.toString() == offerId;
        final matchesTrip = tripId.isNotEmpty &&
            (o['trip_id'] ?? o['id'])?.toString() == tripId;
        if (matchesOffer || matchesTrip) return (reachable: true, offer: o);
      }
      // Reachable, but this offer is not among the pending ones. Asking
      // again cannot help — it expired or went to the next driver.
      if (attempt > 0 || pending.isNotEmpty) {
        debugPrint('[OfferTap] offer $offerId trip $tripId NOT in pending — '
            'already gone');
        return (reachable: true, offer: null);
      }
    } catch (e) {
      debugPrint('[OfferTap] attempt ${attempt + 1} failed: $e');
    }
  }
  // Three rounds, never an answer: that is a dead connection, not a taken
  // ride — do not tell the driver someone else got it.
  return (reachable: everAnswered, offer: null);
}

/// Say the offer is gone. The driver opened the app from a notification about
/// one specific ride, and landing on the searching bar with nothing said reads
/// as the app having lost it.
void _showOfferGoneNotice() {
  final ctx = _navigatorKey.currentContext;
  if (ctx == null) return;
  // The glass banner on the root overlay (owner spec 2026-11-01) — no
  // ScaffoldMessenger lookup, which can settle mid-rebuild here.
  GlassNotificationBanner.show(
    title: S.of(ctx).tripNoLongerAvailable,
    icon: Icons.local_taxi_rounded,
  );
}

/// Push types whose banner tap opens something useful from INSIDE the app.
/// Left out on purpose: the tracking pushes (driver_arriving/arrived,
/// scheduled_*) — their tap handler pushes a second RiderTrackingScreen,
/// i.e. a second live Mapbox surface, over the one already open; the
/// approval pushes, whose foreground branch already navigated; and types
/// whose tap only refreshes a card.
const _kPushBannerTapTypes = {
  'dispatch_notification',
  'scheduled_ride',
  'face_check_rejected',
  'face_check_approved',
  'driver_waitlisted',
  'chat_message',
  'support_message',
  'support_followup',
  'support_reopened',
};

/// First iOS build whose AppDelegate stops presenting the system banner for a
/// foreground FCM push (the glass banner replaces it). Builds up to 1.1.8+753
/// were archived before that change.
const int kFirstQuietForegroundPushIosBuild = 754;

/// The installed binary's build number (PackageInfo), read at startup.
int? _nativeBuildNumber;

/// A foreground push -> the glass banner (owner spec 2026-11-01: every
/// in-app notification arrives as frosted glass at the top). iOS no longer
/// draws its own copy for FCM pushes while the app is open (AppDelegate
/// willPresent keeps only sound + badge) and Android never did, so this is
/// the one banner on both platforms. The tap goes where the system
/// notification's tap would.
void _showPushBanner(
  RemoteMessage message, {
  required String type,
  required String title,
  required String body,
}) {
  // An iOS binary older than the AppDelegate change still draws the system
  // banner for a foreground FCM push — a Shorebird patch carries this Dart
  // but not that Swift, and two banners would stack. Unknown build = old.
  if (!kIsWeb &&
      Platform.isIOS &&
      (_nativeBuildNumber ?? 0) < kFirstQuietForegroundPushIosBuild) {
    return;
  }
  GlassNotificationBanner.show(
    title: title,
    body: body,
    // A rider asked for this driver (owner 2026-12-26): the heart.
    icon: message.data['favorite'] == '1'
        ? Icons.favorite_rounded
        : glassBannerIconForType(type),
    onTap: _kPushBannerTapTypes.contains(type)
        ? () => _handleNotificationTap(message)
        : null,
  );
}

/// A foreground support push. Riders: the support bubble refreshes and pops
/// its "Support wrote to you" preview instead of the glass banner — the
/// banner is drawn only when the bubble cannot show (driver mode, the
/// bubble overlay not mounted, a dialog/sheet on top, the call failed).
/// With the support chat itself on screen the message is already there.
Future<void> _showSupportPush(
  RemoteMessage message, {
  required String type,
  required String title,
  required String body,
}) async {
  // An old iOS binary already drew the system banner: the bubble only
  // updates, no second notice (same cut-off as _showPushBanner).
  final systemBannerShown = !kIsWeb &&
      Platform.isIOS &&
      (_nativeBuildNumber ?? 0) < kFirstQuietForegroundPushIosBuild;
  // A support chat on screen re-reads at once (a reply, or the panel
  // reopening the closed chat being read — 2026-12-14).
  final pushedChat = supportPushRoute(message.data)?.chatId;
  SupportChatPushSignal.notify(pushedChat);
  // A chat screen is open on ANOTHER conversation: no bubble answer — the
  // banner below, so its tap opens the conversation the push is about.
  final otherChatOnScreen = pushedChat != null &&
      CruiseSupportChatScreen.anyOpen &&
      !CruiseSupportChatScreen.canShow(pushedChat);
  final handledByBubble = !otherChatOnScreen &&
      await SupportBubbleController.instance
          .handleForegroundPush(systemBannerShown: systemBannerShown);
  if (handledByBubble) return;
  // Same text rule as the general foreground path: a data-only push with no
  // copy of its own and no fallback stays silent.
  final hasText = (message.notification?.title ?? '').trim().isNotEmpty ||
      (message.notification?.body ?? '').trim().isNotEmpty ||
      (message.data['title']?.toString() ?? '').trim().isNotEmpty ||
      (message.data['body']?.toString() ?? '').trim().isNotEmpty ||
      _riderNotifBody(type).isNotEmpty;
  if (!hasText) return;
  _showPushBanner(message, type: type, title: title, body: body);
}

/// Unified notification tap handler — routes to correct screen by FCM type.
void _handleNotificationTap(RemoteMessage message) {
  final type = message.data['type'] as String? ?? '';

  // Driver: ride offer → DriverOnlineScreen
  if (type == 'new_offer') {
    _handleDriverRideOffer(message);
    return;
  }

  if (type == 'dispatch_notification') {
    UserSession.getMode().then((mode) {
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      if (mode == 'driver') {
        nav.push(slideFromRightRoute(const DriverInboxScreen()));
      } else if (mode == 'rider') {
        nav.push(slideFromRightRoute(const InboxScreen()));
      }
    });
    return;
  }

  // Driver: reserved scheduled ride assigned directly by the backend — no
  // offer to accept, the trip is already theirs.
  if (type == 'driver_assigned') {
    _handleDriverAssigned(message);
    return;
  }

  // Driver: new scheduled ride in the marketplace → open the browse map
  // straight into that ride's detail (user spec 2026-09-27).
  if (type == 'scheduled_ride') {
    _handleScheduledRidePush(message);
    return;
  }

  // Demand waitlist (2026-10-17): the rider asked with no drivers online
  // and one just went online in their area — tap drops them on the
  // booking home.
  if (type == 'drivers_available') {
    _handleDriversAvailablePush();
    return;
  }

  // Driver: the 12 h shift cap fired server-side (user spec 2026-09-27) —
  // flip the live UI to offline too.
  if (type == 'driver_shift_ended') {
    DriverOnlineScreen.shiftEndedNotifier.value++;
    return;
  }

  // Driver: Dispatch's online/offline switch (owner spec 2026-10-29) — same
  // stream as the socket event; the live DriverOnlineScreen runs its own
  // GO / offline flow on it.
  if (type == 'dispatch_presence_set') {
    SocketService.injectDispatchPresence(
        message.data['online']?.toString() == '1');
    return;
  }

  // Driver: dispatch rejected the dress-code selfie / approved the pending
  // one (2026-10-23) — dialog + the live screen re-reads the GO gate.
  if (type == 'face_check_rejected') {
    _handleFaceCheckResult(approved: false);
    return;
  }
  if (type == 'face_check_approved') {
    _handleFaceCheckResult(approved: true);
    return;
  }

  // Driver: dispatch moved the account to the waitlist (user spec
  // 2026-10-13) — open the waitlist page.
  if (type == 'driver_waitlisted') {
    _handleDriverWaitlisted();
    return;
  }

  // Rider: scheduled ride starting → fetch trip and open tracking
  if (type == 'scheduled_trip_starting' || type == 'scheduled_claimed') {
    final tripId = int.tryParse(message.data['trip_id'] ?? '');
    if (tripId != null) {
      _navigateToScheduledTracking(tripId);
    }
    return;
  }

  // Rider: a reservation's "on the way" (the driver started it from the
  // reservation) — open that ride. On-demand trips keep their own screen.
  if (type == 'driver_en_route') {
    final tripId = int.tryParse(message.data['trip_id'] ?? '');
    if (tripId != null) {
      UserSession.getMode().then((mode) {
        if (mode != 'rider') return;
        _navigateToScheduledTracking(tripId, reservationsOnly: true);
      });
    }
    return;
  }

  // Rider: driver cancelled scheduled → refresh home card
  if (type == 'scheduled_driver_cancelled' ||
      type == 'scheduled_driver_dropped') {
    HomeScreen.scheduledRideRefresh.value++;
    return;
  }

  // Rider: the <=2 min and actual-arrival pushes open the current trip leg.
  if (type == 'driver_arriving' || type == 'driver_arrived') {
    final tripId = int.tryParse(message.data['trip_id'] ?? '');
    if (tripId != null) {
      UserSession.getMode().then((mode) {
        if (mode != 'rider') return;
        _navigateToScheduledTracking(tripId);
      });
    }
    return;
  }

  // ── Chat message tap ──
  if (type == 'chat_message') {
    final tripId = int.tryParse(message.data['trip_id'] ?? '');
    if (tripId != null) {
      _navigateToChat(tripId);
    }
    return;
  }

  // ── Support chat tap (2026-10-20, user spec: "cuando le dan abre el chat
  // ya listo") — a bot/dispatch message, or the panel reopening a closed
  // chat (`support_reopened`, 2026-12-14), lands here; the screen opens
  // THAT chat (`chat_id`) with its full transcript.
  final supportRoute = supportPushRoute(message.data);
  if (supportRoute != null) {
    _navigateToSupportChat(chatId: supportRoute.chatId);
    return;
  }

  // ── Trip cancelled from the panel ──
  // Backend sends 'trip_canceled' (1 l) when dispatch cancels a trip.
  // The Firestore watcher on each screen handles the actual UI update,
  // but the notification tap should refresh the home screen so the user
  // sees the trip is gone if they open the app from the notification.
  // 'trip_reassigned' (dispatch moved the trip to another driver) takes
  // the same path: the trip screen's poll/Firestore watcher does the exit.
  if (type == 'trip_canceled' ||
      type == 'trip_cancelled' ||
      type == 'trip_reassigned') {
    HomeScreen.scheduledRideRefresh.value++;
    return;
  }

  // ── Account approval / rejection taps ──
  if (type == 'driver_approved' || type == 'rider_approved') {
    _handleAccountApproved(type == 'driver_approved');
    return;
  }
  if (type == 'driver_rejected' || type == 'rider_rejected') {
    _handleAccountRejected(type == 'driver_rejected');
    return;
  }
}

/// Driver tapped "New Scheduled Ride Available": open the marketplace map
/// with that ride pre-selected (its detail + Reserve). Role-gated like
/// every driver push — the backend fan-out only targets drivers, but the
/// tap handler never trusts that.
void _handleScheduledRidePush(RemoteMessage message) {
  final tripId = int.tryParse('${message.data['trip_id'] ?? ''}');
  UserSession.getMode().then((mode) {
    if (mode != 'driver') return;
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(
      builder: (_) => ScheduledRidesMapScreen(initialTripId: tripId),
    ));
  });
}

/// Rider tapped a "drivers_available" push (demand waitlist, 2026-10-17):
/// they asked with no drivers online and a driver just went online in
/// their area — drop them on the booking home. Rider-only.
void _handleDriversAvailablePush() {
  UserSession.getMode().then((mode) {
    if (mode == 'driver') return;
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    nav.pushAndRemoveUntil(
      smoothFadeRoute(const HomeScreen()),
      (_) => false,
    );
  });
}

/// Driver pushed a face-check decision (dress-code review, 2026-10-23):
/// rejected = the selfie failed the dress code (the backend already flips
/// them offline); approved = the pending selfie passed and GO works again.
/// Role-gated driver like every driver push; the notifier refreshes the
/// live DriverOnlineScreen gate state.
void _handleFaceCheckResult({required bool approved}) {
  UserSession.getMode().then((mode) {
    if (mode != 'driver') return;
    DriverOnlineScreen.faceReviewNotifier.value++;
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    showDialog(
      context: nav.context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A22),
        title: Text(
          approved
              ? S.of(ctx).faceApprovedTitle
              : S.of(ctx).faceRejectedTitle,
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          approved ? S.of(ctx).faceApprovedBody : S.of(ctx).faceRejectedBody,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(S.of(ctx).gotIt),
          ),
        ],
      ),
    );
  });
}

/// Driver tapped a "driver_waitlisted" push: dispatch moved the account to
/// the waitlist (backend `verification_status == 'waitlist'`). Cache the
/// status so the next boot routes the same way, then open the waitlist
/// page. Role-gated like every driver push — the tap handler never trusts
/// the backend targeting.
void _handleDriverWaitlisted() {
  UserSession.getMode().then((mode) {
    if (mode != 'driver') return;
    LocalDataService.setDriverApprovalStatus('waitlist');
    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    nav.push(MaterialPageRoute(builder: (_) => const DriverWaitlistScreen()));
  });
}

/// Haversine distance in km — same formula the driver home uses to estimate
/// distance/ETA to pickup when resuming a trip.
double _haversineKm(LatLng a, LatLng b) {
  const r = 6371.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(a.latitude * math.pi / 180) *
          math.cos(b.latitude * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// Driver tapped a "driver_assigned" push: the backend assigned a reserved
/// scheduled trip straight to this driver (no offer to accept). Fetch the
/// trip and hand it to DriverTripAcceptScreen, the same screen a successful
/// accept lands on. The type is shared with the rider-facing notification of
/// the same name, so the role gate comes first.
/// Foreground pushes after which a trip or reservation on screen is re-read.
const _tripRefreshPushTypes = {
  'scheduled_claimed', 'scheduled_driver_cancelled',
  // "Buscando otro conductor": the server's type when a reservation goes
  // back to everyone (released, or a favorite who did not take it).
  'scheduled_driver_dropped',
  'driver_assigned', 'driver_en_route', 'driver_arrived',
  'trip_completed', 'trip_canceled', 'trip_cancelled',
};

void _handleDriverAssigned(RemoteMessage message) {
  final tripId = int.tryParse('${message.data['trip_id'] ?? ''}');
  if (tripId == null) return;
  UserSession.getMode().then((mode) {
    // The rider gets this type too: "your driver is on the way" when a
    // reservation starts (the driver accepted its confirm). The tap opens
    // that ride — it used to open nothing. Reservations only: an on-demand
    // rider is already on the screen that turns into tracking.
    if (mode == 'rider') {
      _navigateToScheduledTracking(tripId, reservationsOnly: true);
      return;
    }
    if (mode != 'driver') return;
    ApiService.getTrip(tripId).then((trip) {
      final status = (trip['status'] ?? '').toString().toLowerCase();
      const activeStatuses = {
        'accepted', 'driver_en_route', 'driver_arriving', 'arrived',
        'driver_arrived', 'in_trip', 'in_progress',
      };
      if (!activeStatuses.contains(status)) return;

      double dbl(dynamic v) {
        final n = v is num ? v : num.tryParse('${v ?? ''}');
        final d = n?.toDouble();
        return (d != null && d.isFinite) ? d : 0.0;
      }

      String str(dynamic v, String fallback) {
        final s = v?.toString().trim() ?? '';
        return s.isEmpty ? fallback : s;
      }

      final pickupLat = dbl(trip['pickup_lat']);
      final pickupLng = dbl(trip['pickup_lng']);
      final dropoffLat = dbl(trip['dropoff_lat']);
      final dropoffLng = dbl(trip['dropoff_lng']);
      if (pickupLat == 0 || pickupLng == 0) return;
      final pickup = LatLng(pickupLat, pickupLng);
      final dropoff = LatLng(dropoffLat, dropoffLng);

      final driverPos = () {
        final lat = LocalCache.get<double>('last_driver_lat');
        final lng = LocalCache.get<double>('last_driver_lng');
        return (lat != null && lng != null) ? LatLng(lat, lng) : pickup;
      }();

      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      // The online map's own check (resume / foreground push) may be
      // opening this same trip right now — only one of them pushes.
      if (!DriverTripLaunch.claim(tripId)) return;
      final distKm = _haversineKm(driverPos, pickup);
      final etaMin = offerLegMinutes(km: distKm);
      nav.push(MaterialPageRoute(
        builder: (_) => DriverTripAcceptScreen(
          tripId: tripId,
          riderName: str(trip['rider_name'] ?? trip['passenger_name'], 'Rider'),
          riderPhotoUrl: str(trip['rider_photo_url'], ''),
          riderRating: dbl(trip['rider_rating']),
          riderIsNew: trip['rider_is_new'] == true,
          riderId: int.tryParse(
              '${trip['rider_id'] ?? ''}'.replaceFirst('sql_', '')),
          pickupLatLng: pickup,
          dropoffLatLng: dropoff,
          pickupAddress: str(trip['pickup_address'], 'Pickup'),
          dropoffAddress: str(trip['dropoff_address'], 'Drop-off'),
          fare: dbl(trip['fare']),
          vehicleType: str(trip['vehicle_type'], 'Ride'),
          driverPos: driverPos,
          distToPickupKm: distKm,
          etaMinutes: etaMin,
          riderPhone: str(trip['rider_phone'], ''),
          tripAlreadyStarted: true,
        ),
      ));
    }).catchError((e) {
      debugPrint('[FCM] Failed to fetch assigned trip $tripId: $e');
      // Fallback: driver home polls for the active trip and auto-resumes it.
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const DriverOnlineScreen(resuming: true)),
        (r) => false,
      );
    });
  });
}

/// Fetch scheduled trip from backend and navigate to RiderTrackingScreen.
void _navigateToScheduledTracking(int tripId, {bool reservationsOnly = false}) {
  ApiService.getTrip(tripId).then((fresh) {
    final status = (fresh['status'] ?? '').toString().toLowerCase();
    final hasSchedule = (fresh['scheduled_at'] ?? '').toString().isNotEmpty;
    if (reservationsOnly && !hasSchedule) return;
    // A reservation a driver took but has not started ("Conductor
    // asignado", maybe days ahead) is its own page, not live tracking — the
    // tap used to open a map announcing a driver on the way.
    const reservedStatuses = {'scheduled', 'scheduled_accepted', 'scheduled_active'};
    if (reservedStatuses.contains(status)) {
      final r = hasSchedule ? Reservation.fromTrip(fresh) : null;
      final nav = _navigatorKey.currentState;
      if (r == null || nav == null) return;
      nav.push(slideFromRightRoute(RideBookingConfirmedScreen.reservation(r)));
      return;
    }
    if (!Reservation.liveStatuses.contains(status) ||
        fresh['driver_id'] == null) {
      return;
    }

    final pickupLat = (fresh['pickup_lat'] as num?)?.toDouble();
    final pickupLng = (fresh['pickup_lng'] as num?)?.toDouble();
    final dropoffLat = (fresh['dropoff_lat'] as num?)?.toDouble();
    final dropoffLng = (fresh['dropoff_lng'] as num?)?.toDouble();
    if (pickupLat == null || pickupLng == null ||
        dropoffLat == null || dropoffLng == null) {
      return;
    }

    final nav = _navigatorKey.currentState;
    if (nav == null) return;
    // Inicio's own check may be opening this ride right now (app back
    // from the background) — only one of them pushes.
    if (!HomeScreen.claimTripLaunch(tripId)) return;
    HomeScreen.shownTripIds.add(tripId);
    nav.push(MaterialPageRoute(
      builder: (_) => RiderTrackingScreen(
        pickupLatLng: LatLng(pickupLat, pickupLng),
        dropoffLatLng: LatLng(dropoffLat, dropoffLng),
        driverName: (fresh['driver_name'] ?? 'Driver').toString(),
        driverPhone: (fresh['driver_phone'] ?? '').toString().isNotEmpty
            ? fresh['driver_phone'].toString()
            : null,
        driverRating: (fresh['driver_rating'] as num?)?.toDouble() ?? 4.9,
        vehicleMake: (fresh['vehicle_make'] ?? '').toString(),
        vehicleModel: (fresh['vehicle_model'] ?? '').toString(),
        vehicleColor: (fresh['vehicle_color'] ?? '').toString(),
        vehiclePlate: (fresh['vehicle_plate'] ?? '').toString(),
        vehicleYear: (fresh['vehicle_year'] ?? '').toString(),
        rideName: (fresh['vehicle_type'] ?? 'Ride').toString(),
        price: (fresh['fare'] as num?)?.toDouble() ?? 0,
        pickupLabel: (fresh['pickup_address'] ?? '').toString(),
        dropoffLabel: (fresh['dropoff_address'] ?? '').toString(),
        tripId: tripId,
        firestoreTripId: 'sql_$tripId',
        stopLatLng: parseTripStop(fresh)?.point,
        stopLabel: parseTripStop(fresh)?.label ?? '',
        driverPhotoUrl: (fresh['driver_photo_url'] ?? '').toString(),
        driverId: (fresh['driver_id'] ?? '').toString(),
        initialStatus: status,
      ),
    ));
  }).catchError((e) {
    debugPrint('[FCM] Failed to fetch scheduled trip $tripId: $e');
  });
}

/// Navigate to the support chat from an FCM tap (bot or dispatch wrote).
/// CruiseSupportChatScreen resumes the user's open chat with its transcript;
/// [chatId] is the push's `data.chat_id`, so the first frame paints that
/// chat's cached transcript before the network answers (2026-10-29).
///
/// From a terminated state the tap arrives on the first frame, while the
/// splash is still the top route — and the splash hands over with
/// pushReplacement, which would replace the chat we just pushed. So the push
/// waits until the splash is gone (bounded: ~12 s, then push anyway).
void _navigateToSupportChat({int? chatId, int attempt = 0}) {
  final nav = _navigatorKey.currentState;
  if (nav == null || (attempt < 40 && _isSplashOnTop(nav))) {
    if (attempt < 40) {
      Future.delayed(
        const Duration(milliseconds: 300),
        () => _navigateToSupportChat(chatId: chatId, attempt: attempt + 1),
      );
    }
    return;
  }
  // That chat is already on screen: refresh it, never a second copy on top.
  if (chatId != null && CruiseSupportChatScreen.isShowing(chatId)) {
    SupportChatPushSignal.notify(chatId);
    debugPrint('[FCM] Support chat $chatId already on screen — refreshed');
    return;
  }
  nav.push(MaterialPageRoute(
    builder: (_) => CruiseSupportChatScreen(chatId: chatId),
  ));
  debugPrint('[FCM] Navigated to CruiseSupportChatScreen chat=$chatId');
}

/// Whether the splash is still the visible route (cold start in progress).
/// `home:` gives it the default '/' name; the re-launch paths name it
/// [splashRouteName]. popUntil with a `true` predicate only inspects.
bool _isSplashOnTop(NavigatorState nav) {
  String? topName;
  var sawTop = false;
  nav.popUntil((route) {
    if (!sawTop) {
      sawTop = true;
      topName = route.settings.name;
    }
    return true;
  });
  return topName == Navigator.defaultRouteName || topName == splashRouteName;
}

/// Navigate to ChatScreen from FCM tap.
void _navigateToChat(int tripId) {
  final nav = _navigatorKey.currentState;
  if (nav == null) return;

  ApiService.getTrip(tripId).then((trip) {
    final driverName = (trip['driver_name'] ?? 'Driver').toString();
    final driverPhoto = trip['driver_photo_url']?.toString();

    nav.push(MaterialPageRoute(
      builder: (_) => ChatScreen(
        recipientName: driverName,
        tripId: tripId,
        avatarInitial: driverName.isNotEmpty ? driverName[0] : 'D',
      ),
    ));
    debugPrint('[FCM] Navigated to ChatScreen for trip $tripId');
  }).catchError((e) {
    debugPrint('[FCM] Failed to fetch trip $tripId for chat navigation: $e');
  });
}

/// Navigate to the correct screen after account approval.
/// Drivers land on the new celebration flow (payout gate → first-trip guide →
/// home); riders go straight home.
void _handleAccountApproved(bool isDriver) {
  final nav = _navigatorKey.currentState;
  if (nav == null) return;

  // A rider whose Inicio is already in the stack — on screen, or under a
  // booking or a live trip map (the first two rides need no approval, so
  // this push can land mid-ride): Inicio re-reads the verification where it
  // is. Replacing the whole stack with a new Inicio wiped whatever was open
  // and looked like the app had restarted (owner 2026-12-25).
  if (!isDriver && HomeScreen.liveCount > 0) {
    HomeScreen.accountApproved.value++;
    debugPrint('[FCM] Rider approved — Inicio refreshed in place');
    return;
  }

  // Remove any pending-review screen from the stack and push the new flow
  final route = isDriver
      ? onboardingFadeSlideRoute(const DriverApprovedCelebrationScreen())
      : MaterialPageRoute(builder: (_) => const HomeScreen());

  nav.pushAndRemoveUntil(route, (r) => false);
  debugPrint('[FCM] Navigated to ${isDriver ? "DriverApprovedCelebrationScreen" : "HomeScreen"} after approval');
}

/// Navigate to the waitlist screen (rejected variant) after account
/// rejection — the pending-review page was retired 2026-10-13.
void _handleAccountRejected(bool isDriver, {int attempt = 0}) {
  if (!isDriver) return; // riders don't have a waitlist screen
  // The socket already put the to-do hub on the rejected page (2026-10-29):
  // a second copy would only replay the entrance.
  if (DriverWaitlistScreen.liveRejected > 0) return;

  final nav = _navigatorKey.currentState;
  // Cold start from the push tap (Android: the tap launches the app): the
  // tap lands on the first frame while the splash is still on top, and the
  // splash's pushReplacement would then REPLACE the page pushed here with
  // its own pick. Wait for the splash to hand over (bounded ~12 s) — same
  // rule as _navigateToSupportChat.
  if (nav == null || (attempt < 40 && _isSplashOnTop(nav))) {
    if (attempt < 40) {
      Future.delayed(
        const Duration(milliseconds: 300),
        () => _handleAccountRejected(isDriver, attempt: attempt + 1),
      );
    }
    return;
  }

  nav.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const DriverWaitlistScreen.rejected()),
    (r) => false,
  );
  debugPrint('[FCM] Navigated to DriverWaitlistScreen after rejection');
}

void main() async {
  // Performance profiling: track cold start
  final perfStopwatch = Stopwatch()..start();

  // Catch all unhandled async Dart errors
  await runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      // Every in-app notification is the glass banner on the root overlay
      // (owner spec 2026-11-01) — push handlers have no context of their own.
      GlassNotificationBanner.navigatorKey = _navigatorKey;
      debugPrint('[Perf] Flutter binding: ${perfStopwatch.elapsedMilliseconds}ms');

      // CRASH FIX: Clear potentially corrupted SharedPreferences on first run
      // after app update. This prevents crashes caused by schema changes
      // between versions (e.g., cached data from v470 incompatible with v471).
      try {
        final prefs = await SharedPreferences.getInstance().timeout(const Duration(seconds: 2));
        final lastVersion = prefs.getString('app_last_version');
        // FIX: Use PackageInfo to get the real build number instead of a
        // hardcoded string that gets forgotten on every version bump. This
        // was causing crashes because builds 478-479 never triggered cache
        // cleanup — stale data from previous builds accumulated and corrupted
        // the app state on launch.
        final packageInfo = await PackageInfo.fromPlatform().timeout(const Duration(seconds: 2));
        final currentVersion = '${packageInfo.version}+${packageInfo.buildNumber}';
        _nativeBuildNumber = int.tryParse(packageInfo.buildNumber);
        if (lastVersion != currentVersion) {
          debugPrint('[Startup] Version changed from $lastVersion to $currentVersion — clearing potentially stale caches');
          // Only clear caches that might be schema-incompatible, NOT user data
          await prefs.remove('cache_active_trip_v1');
          await prefs.remove('cache_active_trip_id_v1');
          await prefs.remove('sched_avail_cache');
          await prefs.remove('sched_mine_cache');
          await prefs.remove('pending_offers_cache');
          await prefs.remove('cache_user_v1');
          await prefs.remove('cache_driver_v1');
          await prefs.remove('cache_route_coords_v1');
          await prefs.remove('cache_last_driver_pos_v1');
          await prefs.remove('cache_last_eta_v1');
          await prefs.setString('app_last_version', currentVersion);
        }
      } catch (e) {
        debugPrint('[Startup] Version check failed: $e');
      }

      // Clear any stale MapControllerCache from previous session.
      // A cached controller from a crashed session can cause native
      // PlatformView errors on next launch.
      MapControllerCache.instance.dispose();
      debugPrint('[Startup] MapControllerCache cleared');

      // M1: Catch platform-level errors (native threads, plugin exceptions)
      WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
        debugPrint('[PlatformError] $error\n$stack');
        if (kReleaseMode && !_isExpectedNetworkError(error)) {
          FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
        }
        return true; // mark as handled — prevents default crash dialog
      };

      // Catch any Flutter framework errors and log them instead of crashing
      FlutterError.onError = (FlutterErrorDetails details) {
        FlutterError.presentError(details);
        debugPrint('[FlutterError] ${details.exception}\n${details.stack}');
        // Los errores de red ambientales (imágenes/requests que fallan en
        // túneles, VPN o señal mala) NO son crashes — no se graban
        // (2026-10-17: clusters "HTTP request" / "HandshakeException" del
        // build 733, 80 fallas grabadas como si fueran crashes).
        if (kReleaseMode && !_isExpectedNetworkError(details.exception)) {
          FirebaseCrashlytics.instance.recordFlutterFatalError(details);
        }
      };

      // M1: Graceful error widget in release mode — NON-BLOCKING.
      // Widget build errors are almost always transient (null during async
      // load, NaN from backend, brief memory pressure). Showing a full-screen
      // modal blocks the user from interacting with the UI and prevents the
      // widget from self-healing on the next rebuild.
      //
      // Strategy:
      //   - First 5 errors in 10s → return SizedBox.shrink() so the tree
      //     rebuilds cleanly on the next frame. Log to Crashlytics.
      //   - >5 errors in 10s → something is genuinely broken (infinite loop,
      //     memory exhaustion). Show the blocking modal as last resort.
      // Not on web. The modal covers the whole screen after five failed
      // builds, and on web a single unsupported plugin widget reaches five in
      // one frame — so the one thing the browser build exists to show would be
      // hidden behind "Something went wrong".
      if (kReleaseMode && !kIsWeb) {
        final errorTimes = <DateTime>[];
        ErrorWidget.builder = (FlutterErrorDetails details) {
          final now = DateTime.now();
          errorTimes.removeWhere((t) => now.difference(t).inSeconds > 10);
          errorTimes.add(now);

          // Always log the error — except benign noise: network failures
          // (bad signal, VPN, tunnels) and camera-teardown races are not
          // bugs (2026-10-17 Crashlytics clusters: "HTTP request",
          // "HandshakeException", "Disposed CameraController").
          if (!_isExpectedNetworkError(details.exception) &&
              !'${details.exception}'.contains('Disposed CameraController')) {
            FirebaseCrashlytics.instance.recordError(
              details.exception,
              details.stack,
              fatal: false,
              reason: 'Build error: ${details.exception.toString().substring(0, details.exception.toString().length.clamp(0, 200))}',
            );
          }

          // Fatal threshold: >5 build errors in 10 seconds
          if (errorTimes.length > 5) {
            return Material(
              color: Colors.black.withValues(alpha: 0.92),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline, color: Colors.white38, size: 40),
                      const SizedBox(height: 16),
                      const Text(
                        'Something went wrong',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70, fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Please restart the app.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 14),
                      ),
                      // The modal used to say nothing (2026-08-28): a crash
                      // loop with no visible cause is undebuggable from a
                      // screenshot. The exception is already logged to
                      // Crashlytics above; showing it here lets a photo of
                      // the screen carry the diagnosis home.
                      const SizedBox(height: 10),
                      Text(
                        details.exception.toString().substring(
                            0, details.exception.toString().length.clamp(0, 300)),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 11, fontFamily: 'monospace'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          // Non-fatal: invisible placeholder. The framework will rebuild
          // this subtree on the next frame. If the error was transient
          // (e.g., null during offer card render), the user sees nothing.
          return const SizedBox.shrink();
        };
      }

      // Guard: fail loudly in release mode if secrets were not injected at build time.
      // This catches a failed CI/CD env injection before the app reaches users.
      if (kReleaseMode) {
        assert(
          Env.apiKey.isNotEmpty,
          'FATAL: CRUISE_API_KEY not injected at build time. '
          'Pass --dart-define=CRUISE_API_KEY=... to flutter build.',
        );
        assert(
          Env.hmacSecret.isNotEmpty,
          'FATAL: CRUISE_HMAC_SECRET not injected at build time. '
          'Pass --dart-define=CRUISE_HMAC_SECRET=... to flutter build.',
        );
      }

      // ── Parallel startup: independent inits run concurrently ──
      // FIX: Each init has its own try/catch so one failure doesn't crash the app
      // Group 1: no dependencies between these
      debugPrint('[Perf] Starting Group 1 inits...');
      final group1Results = await Future.wait([
        _safeInit('PrefsCache', PrefsCache.init().timeout(const Duration(seconds: 3))),
        _safeInit('SecurityService', SecurityService.init().timeout(const Duration(seconds: 3))),
        _safeInit('CacheService', CacheService.initialize().timeout(const Duration(seconds: 3))),
        _safeInit('LocalDataService', LocalDataService.init().timeout(const Duration(seconds: 3))),
        _safeInit('LocalCache', LocalCache.init().timeout(const Duration(seconds: 3))),
        _safeInitBool('Firebase', _initFirebase().timeout(const Duration(seconds: 8))),
        _safeInit('DNS', ApiService.preResolveDns().timeout(const Duration(seconds: 3))),
      ]);
      debugPrint('[Perf] Group 1 init: ${perfStopwatch.elapsedMilliseconds}ms (results: $group1Results)');

      // Group 2: depend on Firebase being ready
      // If Firebase auth failed, skip Firebase-dependent services but still launch the app
      final firebaseOk = group1Results.length > 5 && (group1Results[5] == true);
      if (!firebaseOk) {
        debugPrint('[Firebase] WARNING: Firebase auth failed — Firestore/FCM/Analytics will be unavailable');
      }
      debugPrint('[Perf] Starting Group 2 inits...');
      final group2Results = await Future.wait([
        _safeInit('ApiService', ApiService.init().timeout(const Duration(seconds: 5))),
        if (firebaseOk) _safeInit('Analytics', AnalyticsService.instance.init().timeout(const Duration(seconds: 3))) else Future.value(true),
        _safeInit('Socket', SocketService.init().timeout(const Duration(seconds: 5))),
        if (firebaseOk) _safeInit('FeatureFlags', FeatureFlags.initRemoteConfig().timeout(const Duration(seconds: 5))) else Future.value(true),
        _safeInit('BackgroundService', DriverBackgroundService().initialize().timeout(const Duration(seconds: 3))),
      ]);
      debugPrint('[Perf] Group 2 init: ${perfStopwatch.elapsedMilliseconds}ms (results: $group2Results)');
      AccountSessionGuard.init();

      // Limit in-memory image cache to prevent OOM on long sessions
      PaintingBinding.instance.imageCache.maximumSizeBytes = 50 * 1024 * 1024; // 50 MB — prevents OOM on low-end devices
      PaintingBinding.instance.imageCache.maximumSize = 500;

      // Mapbox init with error handling — prevents crash on invalid token.
      // Native only: setAccessToken drops the Pigeon future, so on web the
      // MissingPluginException escapes this try and lands in runZonedGuarded.
      if (kIsWeb) {
        debugPrint('[MapboxInit] web build — using Mapbox GL JS, no native token');
      } else if (MapboxConfig.accessToken.isEmpty) {
        debugPrint('[MapboxInit] CRITICAL: MAPBOX_TOKEN is empty — map will be black');
      } else {
        try {
          MapboxOptions.setAccessToken(MapboxConfig.accessToken);
          debugPrint('[MapboxInit] Token set successfully (length=${MapboxConfig.accessToken.length})');
        } catch (e) {
          debugPrint('[MapboxInit] Failed to set token: $e');
        }
      }
      
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(),
      );
      debugPrint('[Perf] runApp: ${perfStopwatch.elapsedMilliseconds}ms');
      // A ride of this rider changed (socket, real time): the same refresh a
      // foreground push gives — Inicio opens a reservation that started.
      SocketService.rideChanged
          .addListener(() => HomeScreen.scheduledRideRefresh.value++);
      runApp(const UberCloneApp());
      // Patches download while the app is open, so the next launch already
      // runs them (owner 2026-12-14: no closing and reopening twice).
      PatchUpdater.instance.start();
    },
    (error, stack) {
      debugPrint('[ZoneError] $error\n$stack');
      if (kReleaseMode && !_isExpectedNetworkError(error)) {
        FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
      }
    },
  );
}

/// True para errores de red ambientales (túnel, VPN, señal mala, DNS): NO
/// son bugs y no se graban en Crashlytics (2026-10-17: los clusters del
/// build 733 "HTTP request" / "HandshakeException" — 80 fallas entre 3
/// usuarios — eran requests/imágenes fallando en redes malas, grabados
/// como si fueran crashes).
bool _isExpectedNetworkError(Object error) {
  final s = '$error';
  return s.contains('HandshakeException') ||
      s.contains('SocketException') ||
      s.contains('HttpException') ||
      s.contains('HTTP request failed') ||
      s.contains('ClientException') ||
      s.contains('Failed host lookup') ||
      s.contains('Connection closed') ||
      s.contains('Connection reset') ||
      s.contains('Connection refused') ||
      s.contains('Network is unreachable') ||
      s.contains('Connection timed out') ||
      s.contains('TimeoutException');
}

/// Wraps an async init with try/catch so one failure doesn't crash the app.
/// Returns true if init succeeded, false if it failed (but app continues).
Future<bool> _safeInit(String name, Future<void> future) async {
  try {
    await future;
    debugPrint('[InitOK] $name initialized');
    return true;
  } on TimeoutException {
    debugPrint('[InitError] $name timed out — continuing without it');
    return false;
  } catch (e, stack) {
    debugPrint('[InitError] $name failed: $e');
    debugPrint(stack.toString());
    return false;
  }
}

/// Same as _safeInit but for bool-returning futures (e.g. _initFirebase).
Future<bool> _safeInitBool(String name, Future<bool> future) async {
  try {
    final result = await future;
    debugPrint('[InitOK] $name initialized (result=$result)');
    return result;
  } on TimeoutException {
    debugPrint('[InitError] $name timed out — continuing without it');
    return false;
  } catch (e, stack) {
    debugPrint('[InitError] $name failed: $e');
    debugPrint(stack.toString());
    return false;
  }
}

/// Firebase init extracted so it can run in Future.wait with other services.
/// CRITICAL: This must complete with auth established before ANY Firestore call.
Future<bool> _initFirebase() async {
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    firestore.FirebaseFirestore.instance.settings = const firestore.Settings(
      persistenceEnabled: true,
      cacheSizeBytes: 100 * 1024 * 1024, // 100 MB cap — prevents OOM on low-end devices
    );
    // Enable RTDB disk persistence so messages survive restarts & work offline.
    // Web throws UnsupportedError here, synchronously — which used to abort the
    // rest of this method, including the anonymous sign-in right below. Every
    // rule that reads `auth != null` then rejected the whole session.
    if (!kIsWeb) FirebaseDatabase.instance.setPersistenceEnabled(true);

    // ── Ensure Firebase Auth so RTDB/Firestore rules (auth != null) pass ──
    // Anonymous auth is DISABLED in the console (admin-restricted-operation):
    // the old 3-attempt signInAnonymously loop here failed on every boot,
    // left every client without a session, and turned all Firestore/RTDB
    // access into the permission-denied crash groups on Crashlytics. The
    // working path is the backend-minted custom token — and it needs the
    // app JWT, which a signed-out user does not have yet. That is fine:
    // ensureSignedIn() is retried after login and by every recovery path.
    final ok = await FirebaseAuthRecovery.ensureSignedIn();
    if (!ok) {
      debugPrint('[Firebase] no session yet (signed out or mint '
          'unavailable) — realtime mirrors stay off, fallbacks carry');
      return false;
    }

    // Re-establish the session if it expires mid-use.
    unawaited(_fbAuthStateSub?.cancel());
    _fbAuthStateSub = FirebaseAuth.instance.authStateChanges().listen((user) async {
      if (user == null) {
        debugPrint('[Firebase] auth lost — re-establishing via custom token…');
        await FirebaseAuthRecovery.ensureSignedIn();
      }
    });
    return true;
  } catch (e) {
    debugPrint('[Firebase] early init error: $e');
    return false;
  }
}

/// The long-lived stream listeners [heavyInit] and the early Firebase init
/// attach.
///
/// Held so they can be cancelled before being re-attached. Neither function
/// runs only once: SplashScreen is pushed again on every logout (see
/// account_screen, driver_menu_screen, privacy_screen), and each pass used
/// to add another listener to the same stream. After three logout/login
/// cycles in one process a single ride offer produced three notifications
/// and three screen pushes.
StreamSubscription<RemoteMessage>? _fcmOnMessageSub;
StreamSubscription<RemoteMessage>? _fcmOpenedAppSub;
StreamSubscription<User?>? _fbAuthStateSub;

/// Heavy async init that runs while the splash animation plays.
/// Called from SplashScreen.initState().
Future<void> heavyInit() async {
  // Probe + warm up the server in the background — NEVER block splash on this.
  unawaited(ApiService.probeAndSetBestUrl(
    timeout: const Duration(seconds: 2),
  ).timeout(
    const Duration(seconds: 3),
    onTimeout: () {
      debugPrint('[heavyInit] probe timed out — using production URL');
      return null;
    },
  ));

  // Start keep-alive pings to prevent server sleep
  KeepAliveService.instance.start();

  // Pre-resolve DNS for all API domains (non-blocking)
  unawaited(ApiService.preResolveDns());

  // Run remaining init tasks in parallel — none depend on each other
  // Initialize network connectivity listener (sync — no Future)
  NetworkService().init();

  await Future.wait([
    // Initialize Mapbox offline tile cache (native only — TileStore has no web side)
    if (kIsWeb) Future<void>.value() else MapCacheService().init(),

    // Initialize profile photo notifier
    UserSession.initPhotoNotifier(),

    // Absorb any driver-referral code that arrived via the /drive/{code}
    // link or the Play install referrer (native cached it before Dart ran).
    ReferralLinkService.init(),

    // ── Stripe ──
    () async {
      if (!kIsWeb && ApiKeys.stripePublishableKey.isNotEmpty && !ApiKeys.stripePublishableKey.contains('REPLACE')) {
        try {
          Stripe.publishableKey = ApiKeys.stripePublishableKey;
          Stripe.merchantIdentifier = ApiKeys.stripeMerchantId;
          await Stripe.instance.applySettings();
        } catch (e) {
          debugPrint('[Stripe] init failed: $e');
        }
      } else {
        debugPrint('[Stripe] skipped — placeholder key detected');
      }
    }(),

    // ── Notification language + device platform ──
    // The phone's locale decides the language of pushes (doc review, etc.).
    // Reported on every cold start; the backend keeps the last one seen.
    // Platform + OS version ride along (2026-10-14, dispatch install split:
    // "quiero saber todos los que tienen android y todos los que tienen ios").
    // And the build (2026-11-03): the server keeps the pickup code off the
    // Firestore trip doc for a build that reads it from the API — nothing
    // reported it before, so users.app_version was always empty.
    () async {
      try {
        if (!kIsWeb && await ApiService.getToken() != null) {
          final lc = PlatformDispatcher.instance.locale.languageCode;
          String? build;
          try {
            final info = await PackageInfo.fromPlatform();
            build = '${info.version}+${info.buildNumber}';
          } catch (_) {}
          await ApiService.updateMe({
            'locale': lc.startsWith('es') ? 'es' : 'en',
            'platform': Platform.operatingSystem, // 'android' | 'ios'
            'os_version': Platform.operatingSystemVersion,
            if (build != null) 'app_version': build,
          });
        }
      } catch (e) {
        debugPrint('[Locale] report failed: $e');
      }
    }(),

    // ── Firebase + Messaging ──
    // NOTE: Firebase.initializeApp() and anonymous auth are already done
    // in main() Group 1. We only set up FCM handlers here.
    () async {
      if (kIsWeb) return; // no Crashlytics, no service worker, no FCM
      try {
        try {
          await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(kReleaseMode);

          // Register background handler BEFORE any other messaging setup
          FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);

          final messaging = FirebaseMessaging.instance;
          // No session yet = fresh install at the welcome screen: the rider's
          // home sequence owns the asks there (location first, notifications
          // second, after login/signup) instead of a pre-login system dialog
          // at boot. With a session the OS answer is already settled and this
          // just returns it.
          if (await ApiService.getToken() != null) {
            await messaging.requestPermission(alert: true, badge: true, sound: true);
          }

          // iOS: suppress all FCM banner notifications while the app is in
          // the foreground. The foreground handler below already updates the
          // UI silently and plays in-app sounds; showing the system banner
          // on top of the active screen is redundant and annoying.
          await messaging.setForegroundNotificationPresentationOptions(
            alert: false,
            badge: false,
            sound: false,
          );

          final fcmToken = await messaging.getToken();
          if (kDebugMode) debugPrint('[FCM] token: $fcmToken');

          // Register the token with the backend + keep it updated on
          // rotation (covers restarts with an active session).
          unawaited(NotificationService.registerTokenWithBackend());

          unawaited(_fcmOnMessageSub?.cancel());
          _fcmOnMessageSub = FirebaseMessaging.onMessage.listen((RemoteMessage message) {
            final type = message.data['type'] as String? ?? 'general';
            if (type == 'driver_shift_ended') {
              DriverOnlineScreen.shiftEndedNotifier.value++;
              return;
            }
            // Dispatch online/offline switch (2026-10-29): forward to the
            // socket's stream — the screen shows its own notice, no banner.
            if (type == 'dispatch_presence_set') {
              SocketService.injectDispatchPresence(
                  message.data['online']?.toString() == '1');
              return;
            }
            // Dispatch reassigned the trip (owner 2026-11-02): the driver is
            // not told — the trip screen drops it with the cancel sound.
            if (type == 'trip_reassigned') return;
            // For driver ride offers: always use clean title/body — never show price or address
            final bool isOffer = type == 'trip_offer' || type == 'new_offer';
            final title = isOffer
                ? 'New Ride Offer'
                : (message.notification?.title ??
                    message.data['title'] ??
                    _riderNotifTitle(type));
            final body = isOffer
                ? 'A rider needs a ride \u2014 open Cruise to accept.'
                : (message.notification?.body ??
                    message.data['body'] ??
                    _riderNotifBody(type));

            // ── In-app notification policy (owner spec 2026-11-01) ──
            // Every foreground push that carries text is shown as the glass
            // banner (_showPushBanner) and saved to the inbox as before. The
            // exceptions return early: ride offers (the offer card owns the
            // screen), shift-end and dispatch presence (the driver screen
            // shows its own banner), a chat message for the chat already
            // open. The allowlists below now only decide which types also run
            // their in-app side effects (refresh, sounds, approval
            // navigation) and get the fallback copy when the push has no
            // text of its own.

            const riderInAppTypes = {
              'driver_arriving', 'driver_arrived', 'arrived',
              'completed', 'arrived_dropoff',
              'scheduled_claimed', 'scheduled_driver_cancelled',
              // Verification decision — rider must see their account was
              // approved/rejected the second dispatch acts on it.
              'rider_approved', 'rider_rejected',
              // FIX: dispatch cancellation uses 'trip_canceled' (1 l)
              'trip_canceled', 'trip_cancelled',
            };
            const driverInAppTypes = {
              'trip_offer', 'new_offer',
              'rider_cancelled', 'scheduled_cancelled', 'scheduled_available',
              // Driver verification decision from dispatch.
              'driver_approved', 'driver_rejected',
              // FIX: dispatch cancellation uses 'trip_canceled' (1 l)
              'trip_canceled', 'trip_cancelled',
              // Dispatch reassigned the trip to another driver.
              'trip_reassigned',
            };

            if (type == 'dispatch_notification') {
              final notificationId = message.data['notification_id']?.toString();
              LocalDataService.addNotification(
                title: title,
                message: body,
                type: type,
                id: notificationId == null || notificationId.isEmpty
                    ? null
                    : 'server_$notificationId',
              );
              _showPushBanner(message, type: type, title: title, body: body);
              return;
            }

            // Chat messages: the banner, unless that very chat is open —
            // the message is already on screen there.
            if (type == 'chat_message') {
              final tripId = int.tryParse(message.data['trip_id']?.toString() ?? '');
              // Always suppress if user is in that chat screen
              if (tripId != null && ChatScreen.activeTripId == tripId) {
                debugPrint('[FCM] suppressed chat notification — user is in chat');
                return;
              }
              LocalDataService.addNotification(
                title: title,
                message: body,
                type: type,
              );
              _showPushBanner(message, type: type, title: title, body: body);
              return;
            }

            // Support wrote (owner 2026-11-07): for a rider the floating
            // support bubble answers it — its preview, no glass banner on
            // top. Drivers keep the banner exactly as before.
            if (type == 'support_message' ||
                type == 'support_followup' ||
                type == 'support_reopened') {
              LocalDataService.addNotification(
                title: title,
                message: body,
                type: type,
              );
              unawaited(_showSupportPush(message,
                  type: type, title: title, body: body));
              return;
            }

            // New scheduled ride in the marketplace (2026-10-26 report: the
            // reservation broadcast "never arrived" with the app OPEN — this
            // type sat in neither allowlist below). The glass banner on both
            // platforms; its tap opens the ride detail on the browse map
            // (_handleNotificationTap -> _handleScheduledRidePush), the same
            // route the system notification's tap takes.
            if (type == 'scheduled_ride') {
              NotificationService.scheduledRideRefreshNotifier.value++;
              LocalDataService.addNotification(
                title: title,
                message: body,
                type: type,
              );
              _showPushBanner(message, type: type, title: title, body: body);
              return;
            }

            // Screens that show a trip or a reservation re-read it on these
            // (2026-11-17, #833: a ride that started, a driver who arrived,
            // a cancel, a claim). This sits BEFORE the banner-only return
            // below: most of these are not in-app types, so a bump placed
            // after it never ran. Inicio opens a ride that started; the
            // driver's map opens a trip the server assigned to him. With no
            // listener mounted it is a no-op.
            if (_tripRefreshPushTypes.contains(type)) {
              HomeScreen.scheduledRideRefresh.value++;
            }
            if (type == 'driver_assigned') {
              DriverOnlineScreen.assignedTripNotifier.value++;
            }

            // Check if this notification type is allowed in-app
            final isAllowedInApp = riderInAppTypes.contains(type) ||
                driverInAppTypes.contains(type);

            LocalDataService.addNotification(
              title: title,
              message: body,
              type: type,
            );

            // A data-only sync push has no text of its own; with no real
            // fallback copy either it would surface as a bare "Cruise".
            final hasOwnText =
                (message.notification?.title ?? '').trim().isNotEmpty ||
                    (message.notification?.body ?? '').trim().isNotEmpty ||
                    (message.data['title']?.toString() ?? '').trim().isNotEmpty ||
                    (message.data['body']?.toString() ?? '').trim().isNotEmpty;
            final hasText = hasOwnText || _riderNotifBody(type).isNotEmpty;

            if (!isAllowedInApp) {
              // No in-app side effects for this type — only the banner.
              debugPrint('[FCM] foreground push type=$type -> '
                  '${hasText ? 'banner' : 'silent, no text'}');
              if (hasText) {
                _showPushBanner(message, type: type, title: title, body: body);
              }
              return;
            }

            // Ride offers: the in-app offer card owns the screen (and plays
            // its own sound) — never a banner on top of it.
            if (!isOffer && hasText) {
              _showPushBanner(message, type: type, title: title, body: body);
            }

            // Play offer sound for trip offers (foreground only — background
            // offers already play sound via the FCM notification channel)
            if (type == 'trip_offer' || type == 'new_offer') {
              NotificationService.playOfferSound();
            }

            // Scheduled ride reminder — navigate to ride request if 15-min alert
            if (type == 'scheduled_reminder' || type == 'scheduled_trip_starting') {
              // 15-min rider reminder — fetch trip and navigate to tracking
              if (type == 'scheduled_trip_starting') {
                final tripId = int.tryParse(message.data['trip_id'] ?? '');
                if (tripId != null) {
                  _navigateToScheduledTracking(tripId);
                }
              }
            }


            // ── Account approval / rejection (driver + rider) ──
            // When dispatch approves or rejects, navigate the user instantly
            // so they don't stay stuck on "Application Under Review".
            if (type == 'driver_approved' || type == 'rider_approved') {
              LocalDataService.setDriverApprovalStatus('approved').then((_) {
                _handleAccountApproved(type == 'driver_approved');
              });
            }
            if (type == 'driver_rejected' || type == 'rider_rejected') {
              LocalDataService.setDriverApprovalStatus('rejected').then((_) {
                _handleAccountRejected(type == 'driver_rejected');
              });
            }
          });
          // Handle notification tap when app is backgrounded
          unawaited(_fcmOpenedAppSub?.cancel());
          _fcmOpenedAppSub =
              FirebaseMessaging.onMessageOpenedApp.listen(_handleNotificationTap);
          // Handle notification tap when app was fully terminated
          FirebaseMessaging.instance.getInitialMessage().then((msg) {
            if (msg != null) {
              // Use post-frame callback instead of artificial delay
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _handleNotificationTap(msg);
              });
            }
          });
        } catch (e) {
          debugPrint('[FCM] init error: $e');
        }
      } catch (e) {
        debugPrint('[Firebase] init error: $e');
      }
    }(),

    // ── Local Notifications ──
    () async {
      try {
        if (kIsWeb) {
          // flutter_local_notifications has no web package — only arm the
          // offer AudioPlayer (audioplayers works on web) so offers are
          // not silent in the browser.
          await NotificationService.initWebAudio();
          return;
        }
        await NotificationService.init();
        // Listen for Live Activity push tokens from app start, not only when
        // the driver goes online. iOS emits the push-to-start token when the
        // app launches; if nobody is listening (the driver merely RESUMED an
        // online session, so startOnline() never ran), the token is dropped
        // and the backend can never paint the offer on the island.
        LiveActivityService.installPushTokenHook();
        // The third way into the offer: a tap on the notification the
        // background isolate showed, when that tap is what started the app.
        // FCM's own getInitialMessage knows only about the push it received,
        // never about a local notification, so without this the ids of the
        // offer the driver tapped are gone by the time the app is up.
        // Cold launch covers the app that was not running; this covers the
        // one that was — a tap on a local notification with the app warm
        // reaches _onNotificationTapped and nowhere else.
        NotificationService.onOfferTapped = handleOfferNotificationPayload;
        NotificationService.onScheduledRideTapped =
            handleScheduledRideNotificationPayload;

        final launch = await FlutterLocalNotificationsPlugin()
            .getNotificationAppLaunchDetails();
        if (launch?.didNotificationLaunchApp ?? false) {
          final payload = launch?.notificationResponse?.payload;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            handleOfferNotificationPayload(payload);
            handleScheduledRideNotificationPayload(payload);
          });
        }
      } catch (e) {
        debugPrint('[NotificationService] init error: $e');
      }
    }(),
  ]);

  // Deferred cache cleanup — runs 10s after startup, non-blocking
  Future.delayed(const Duration(seconds: 10), () {
    MapCacheService().cleanIfNeeded();
  });

  // Pre-cache map tiles around last known driver location (if available)
  final lastLat = LocalCache.get<double>('last_driver_lat');
  final lastLng = LocalCache.get<double>('last_driver_lng');
  if (lastLat != null && lastLng != null) {
    MapCacheService().precacheArea(
      regionId: 'startup_area',
      lat: lastLat,
      lng: lastLng,
      minZoom: 12,
      maxZoom: 15,
      radiusKm: 3.0,
    );
  }

  _requestRiderPresenceSync();
}

/// Smooth 60 fps scroll everywhere — iOS-style bouncing on all platforms.
class SmoothScrollBehavior extends ScrollBehavior {
  const SmoothScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // Remove the Android glow — we already have bounce
    return child;
  }
}

class UberCloneApp extends StatefulWidget {
  const UberCloneApp({super.key});

  @override
  State<UberCloneApp> createState() => _UberCloneAppState();
}

class _UberCloneAppState extends State<UberCloneApp>
    with WidgetsBindingObserver {
  StreamSubscription<Map<String, dynamic>>? _appUpdateGateSub;

  /// One "session replaced" dialog at a time (2026-10-29): every 401
  /// carrying `session_expired_new_device` used to open ANOTHER dialog on
  /// top, and each extra "Aceptar" did a blind pop — the second one popped
  /// the Splash just pushed by the first, leaving an empty Navigator
  /// (black screen).
  bool _sessionExpiredDialogOpen = false;
  // Clock-skew notice: one at a time, and not more than once a minute —
  // every poll fails with the same 401 while the clock is wrong.
  bool _clockSkewDialogOpen = false;
  DateTime? _clockSkewShownAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Cold start after a trip that ended with the app closed: its card can
    // still be on the lock screen (resume does not fire on a cold start).
    unawaited(LiveActivityService.endOrphanRideCard());
    UserSession.onBeforeLogout = () async {
      SupportBubbleController.instance.clear();
      await RiderPresenceService.instance.stop();
    };
    // M2: auto-logout when JWT is expired and refresh also fails.
    // Guard against re-entry: if already on auth screens, skip.
    // Phone clock >30 min off: the backend refuses every signed call with
    // 401 "Timestamp expired". Not a session problem (the token is fine), so
    // nothing is cleared — the user is told what to fix (2026-10-29).
    ApiService.onClockSkew = () {
      if (_clockSkewDialogOpen) return;
      final last = _clockSkewShownAt;
      if (last != null &&
          DateTime.now().difference(last) < const Duration(seconds: 60)) {
        return;
      }
      final ctx = _navigatorKey.currentState?.overlay?.context;
      if (ctx == null) return;
      _clockSkewDialogOpen = true;
      _clockSkewShownAt = DateTime.now();
      showDialog<void>(
        context: ctx,
        builder: (dialogContext) => AlertDialog(
          title: Text(S.of(dialogContext).clockSkewTitle),
          content: Text(S.of(dialogContext).clockSkewBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(MaterialLocalizations.of(dialogContext).okButtonLabel),
            ),
          ],
        ),
      ).whenComplete(() => _clockSkewDialogOpen = false);
    };

    ApiService.onUnauthorized = () async {
      // Prevent double-fire or firing during login
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      // "Already on auth" = the TOP route is the splash / welcome / a login
      // page (2026-10-29). This used to test the route's isFirst flag — but the
      // splash hands over with pushReplacement, so Home IS the first route:
      // the token got cleared and nobody navigated. The driver sat on Home
      // with every poll answering 401 (dead map) until the next cold start
      // opened on Welcome.
      bool alreadyOnAuth = false;
      nav.popUntil((route) {
        if (isAuthRouteName(route.settings.name)) alreadyOnAuth = true;
        return true; // don't actually pop — just inspect
      });
      await ApiService.clearToken();
      SupportBubbleController.instance.clear();
      if (!alreadyOnAuth) {
        nav.pushAndRemoveUntil(
          PageRouteBuilder(
            settings: const RouteSettings(name: splashRouteName),
            pageBuilder: (_, __, ___) => const SplashScreen(),
            transitionDuration: const Duration(milliseconds: 280),
            reverseTransitionDuration: const Duration(milliseconds: 220),
            transitionsBuilder: (_, anim, __, child) => FadeTransition(
              opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
              child: child,
            ),
          ),
          (_) => false,
        );
      }
    };

    // A fresh JWT just landed (login/signup/refresh). If the socket is not
    // connected, rebuild it with the new token: the boot-time init runs
    // BEFORE a brand-new user has any token, the server rejects that
    // anonymous handshake, and the client gives up — leaving the whole
    // first session without the `user:{id}` room, so the auto-verify
    // approval push (`account_status_changed`) never reached the app and
    // "Verification pending" stuck until an app restart. A healthy
    // connected socket is left alone: routine token refreshes must not
    // drop it mid-trip.
    ApiService.onTokenSaved = () {
      AccountSessionGuard.reset();
      if (!SocketService.isConnected) {
        unawaited(SocketService.reconnectWithFreshToken());
      }
      _requestRiderPresenceSync();
      unawaited(SupportBubbleController.instance.refresh());
    };

    // Driver session replaced on another device — show dialog then force logout
    ApiService.onSessionExpiredNewDevice = () {
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      if (_sessionExpiredDialogOpen) return; // one dialog, however many 401s
      final overlayContext = nav.overlay?.context;
      if (overlayContext == null) return;
      _sessionExpiredDialogOpen = true;
      showDialog(
        context: overlayContext,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Sesion cerrada'),
          content: const Text(
            'Tu cuenta se abrio en otro dispositivo. Solo puedes tener una sesion activa.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                // Close THIS dialog through its own context — a blind
                // `pop()` on the overlay removes whatever is on top, and
                // after the first tap that was the Splash.
                Navigator.of(dialogContext).pop();
                nav.pushAndRemoveUntil(
                  PageRouteBuilder(
                    settings: const RouteSettings(name: splashRouteName),
                    pageBuilder: (_, __, ___) => const SplashScreen(),
                    transitionDuration: const Duration(milliseconds: 280),
                    reverseTransitionDuration: const Duration(milliseconds: 220),
                    transitionsBuilder: (_, anim, __, child) => FadeTransition(
                      opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
                      child: child,
                    ),
                  ),
                  (_) => false,
                );
              },
              child: const Text('Aceptar'),
            ),
          ],
        ),
      ).whenComplete(() => _sessionExpiredDialogOpen = false);
    };

    // Account blocked/deleted while logged in — the session is dead no
    // matter what screen is up; leave to the splash, which lands on welcome
    // with no session. (User report 2026-10-06: a driver whose account was
    // deactivated while logged in kept opening the app as normal.)
    ApiService.onAccountTerminated = () {
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      nav.pushAndRemoveUntil(
        PageRouteBuilder(
          settings: const RouteSettings(name: splashRouteName),
          pageBuilder: (_, __, ___) => const SplashScreen(),
          transitionDuration: const Duration(milliseconds: 280),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          transitionsBuilder: (_, anim, __, child) => FadeTransition(
            opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
            child: child,
          ),
        ),
        (_) => false,
      );
    };

    // Force-update gate flipped while the app is OPEN (dispatch panel →
    // Administración → Actualización App). The socket ping is only a
    // wake-up: re-check the REST endpoint (the truth) and, when really ON,
    // push the blocking store page over whatever is on screen. OFF needs no
    // work here — a shown gate hears the same ping and dismisses itself.
    _appUpdateGateSub = SocketService.appUpdateGateStream.listen((_) async {
      if (UpdateRequiredScreen.showing || MaintenanceScreen.showing) return;
      final gate = await ApiService.getAppUpdateStatus();
      if (gate == null) return;
      final nav = _navigatorKey.currentState;
      if (nav == null) return;
      // Maintenance wins over the update gate — the global kill page.
      if (gate['maintenance'] == true) {
        MaintenanceScreen.showing = true; // beat the push/initState race
        nav.push(PageRouteBuilder(
          pageBuilder: (_, __, ___) => const MaintenanceScreen(),
          transitionDuration: const Duration(milliseconds: 350),
          transitionsBuilder: (_, anim, __, child) => FadeTransition(
            opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
            child: child,
          ),
        ));
        return;
      }
      if (gate['required'] != true) return;
      if (UpdateRequiredScreen.showing) return;
      UpdateRequiredScreen.showing = true; // beat the push/initState race
      nav.push(PageRouteBuilder(
        pageBuilder: (_, __, ___) => UpdateRequiredScreen(
          storeUrl: (gate['storeUrl'] as String?) ?? '',
        ),
        transitionDuration: const Duration(milliseconds: 350),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
          child: child,
        ),
      ));
    });
  }

  @override
  void dispose() {
    unawaited(RiderPresenceService.instance.stop());
    WidgetsBinding.instance.removeObserver(this);
    _appUpdateGateSub?.cancel();
    AccountSessionGuard.dispose();
    super.dispose();
  }

  /// A link opened the app while it was ALREADY running (cruiseapp://,
  /// /open-app, /drive). Flutter's own answer is pushNamed(link), which
  /// onGenerateRoute turns into a NEW SplashScreen on top of whatever is
  /// open — and the splash then builds a second Inicio: it looked like the
  /// app had restarted, and a live trip map ended up buried under it
  /// (owner 2026-12-25). Nothing in the app acts on a link once it is
  /// running (currentDeepLink is only kept), so the link is noted and the
  /// stack stays as it is.
  ///
  /// This State registers as an observer before MaterialApp's own, so it
  /// answers first. A cold start does not come through here: its link is
  /// the initial route, which onGenerateRoute handles as always.
  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    if (_navigatorKey.currentState == null) return false; // no stack yet
    UserSession.currentDeepLink = routeInformation.uri;
    debugPrint('[DeepLink] Link on a running app — kept the open screen');
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_stopRiderPresenceThenGoOffline());
      KeepAliveService.instance.stop();
    } else if (state == AppLifecycleState.resumed) {
      // getMe marks user as online on the backend — and its answer now
      // updates the phone's copy of the profile: a name or photo the panel
      // changed while the app was away shows without a cold start
      // (owner 2026-12-12).
      unawaited(UserSession.refreshProfile());
      unawaited(AccountSessionGuard.check());
      // A trip card left on the lock screen after its trip ended.
      unawaited(LiveActivityService.endOrphanRideCard());
      KeepAliveService.instance.start();
      _requestRiderPresenceSync();
      // The socket gives up after 5 attempts (until the network changes):
      // a phone back from a long background had no live events at all —
      // dispatch lifting a pause, trip updates — until a cold start.
      SocketService.reconnectIfStarted();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([themeNotifier, accessibilityNotifier]),
      builder: (context, _) {
        final a11y = accessibilityNotifier;

        // High contrast theme overrides
        final ThemeData effectiveDark = a11y.highContrast
            ? darkTheme.copyWith(
                colorScheme: darkTheme.colorScheme.copyWith(
                  primary: Colors.white,
                  secondary: const Color(0xFFFFD700),
                  surface: Colors.black,
                ),
                scaffoldBackgroundColor: Colors.black,
              )
            : darkTheme;
        final ThemeData effectiveLight = a11y.highContrast
            ? lightTheme.copyWith(
                colorScheme: lightTheme.colorScheme.copyWith(
                  primary: Colors.black,
                  secondary: const Color(0xFFFFD700),
                  surface: Colors.white,
                ),
              )
            : lightTheme;

        final selectedTheme = themeNotifier.isNightMode ? effectiveDark : effectiveLight;

        Widget app = AnimatedTheme(
          data: selectedTheme,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeInOut,
          child: MaterialApp(
            navigatorKey: _navigatorKey,
            debugShowCheckedModeBanner: false,
            themeMode: themeNotifier.mode,
            theme: effectiveLight,
            darkTheme: effectiveDark,
            scrollBehavior: const SmoothScrollBehavior(),
            // Smooth page transitions for all routes
            onGenerateRoute: (settings) {
              return SmoothTransitions.fadeSlide(
                page: _getPageForRoute(settings),
                fromRight: true,
              );
            },
            localizationsDelegates: const [
              S.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [Locale('en'), Locale('es')],
            localeResolutionCallback: (deviceLocale, supported) {
              // Match any Spanish variant (es_MX, es_US, etc.) to 'es'
              if (deviceLocale?.languageCode == 'es') {
                return const Locale('es');
              }
              return const Locale('en');
            },
            navigatorObservers: [
              AnalyticsService.instance.observer,
              // Lets a screen underneath the stack drop its native Mapbox
              // surface while something else is on top — see
              // lib/config/route_observers.dart.
              mapRouteObserver,
              // The rider's support bubble: what is on top (splash, a
              // dialog or sheet) — see support_bubble_controller.dart.
              _supportBubbleRouteObserver,
            ],
            home: const SplashScreen(),
            builder: (context, child) {
              Responsive.init(context);
              final scale = a11y.textScale;
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scale),
                ),
                // The rider's floating support bubble sits above every
                // route (owner 2026-11-07); riders only — the controller
                // keeps it off in driver mode.
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ScrollConfiguration(
                      behavior: const SmoothScrollBehavior(),
                      child: child!,
                    ),
                    Positioned.fill(
                      child: SupportBubbleOverlay(
                        controller: SupportBubbleController.instance,
                        onOpen: (chatId) =>
                            _navigateToSupportChat(chatId: chatId),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );

        // Color blind filter wrapping
        if (a11y.colorBlindMode != 'none') {
          app = ColorFiltered(
            colorFilter: _colorBlindFilter(a11y.colorBlindMode),
            child: app,
          );
        }

        return app;
      },
    );
  }
}

/// Route generator for smooth transitions
Widget _getPageForRoute(RouteSettings settings) {
  // Deep link handling: store deep link data in UserSession for later processing
  // Format examples:
  // - cruiseapp://trips/{trip_id}/split/{split_id} (fare-split accept)
  // - cruiseapp://promo?code=SUMMER20 (promo code)
  // - cruiseapp://referral?ref={code} (referral)
  if (settings.name != null && settings.name!.isNotEmpty) {
    try {
      final uri = Uri.parse(settings.name ?? '');
      // Store deep link for splash screen to process
      UserSession.currentDeepLink = uri;
    } catch (e) {
      debugPrint('[DeepLink] Parse error: $e');
    }
  }
  // Always go through splash - it will check and process deep links
  return const SplashScreen();
}

/// Color blind simulation filter matrices.
ColorFilter _colorBlindFilter(String mode) {
  switch (mode) {
    case 'protanopia':
      return const ColorFilter.matrix(<double>[
        0.567, 0.433, 0, 0, 0,
        0.558, 0.442, 0, 0, 0,
        0, 0.242, 0.758, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    case 'deuteranopia':
      return const ColorFilter.matrix(<double>[
        0.625, 0.375, 0, 0, 0,
        0.7, 0.3, 0, 0, 0,
        0, 0.3, 0.7, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    case 'tritanopia':
      return const ColorFilter.matrix(<double>[
        0.95, 0.05, 0, 0, 0,
        0, 0.433, 0.567, 0, 0,
        0, 0.475, 0.525, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    default:
      return const ColorFilter.matrix(<double>[
        1, 0, 0, 0, 0,
        0, 1, 0, 0, 0,
        0, 0, 1, 0, 0,
        0, 0, 0, 1, 0,
      ]);
  }
}
