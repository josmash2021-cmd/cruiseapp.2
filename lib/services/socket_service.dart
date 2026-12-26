import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'api_service.dart';
import 'user_session.dart';
import 'analytics_service.dart';
import 'network_service.dart';

/// Socket.io service for real-time communication.
///
/// Primary channel for:
///   - driver GPS updates  (driver → server → rider)
///   - trip status updates (driver/rider → server → all parties)
///
/// Firebase RTDB remains as passive backup (written to but not read from
/// when Socket.io is healthy).
///
/// Usage:
///   await SocketService.init();
///   SocketService.joinTrip(tripId);
///   SocketService.driverLocationStream.listen((data) => ...);
///   SocketService.tripStatusStream.listen((data) => ...);
class SocketService {
  /// The server says one of this rider's rides changed (2026-12-13, owner:
  /// "debe actualizarse en tiempo real sin necesidad de cerrar y abrir la
  /// aplicación"): a reservation started, a driver took it or let it go.
  /// main.dart forwards it to HomeScreen.scheduledRideRefresh, the signal
  /// Inicio, the reservation page and Programar already obey — so it lands
  /// at once even when the push is late or never arrives.
  static final rideChanged = ValueNotifier<int>(0);

  static io.Socket? _socket;
  static bool _initialized = false;
  static bool _connected = false;
  static bool _connecting = false;
  static bool _disposed = false;
  static String? _currentTripRoom;

  /// A build currently running inside [init]. Concurrent callers (several
  /// screens call init(); onTokenSaved can fire DURING init via its own
  /// refreshAccessToken) join this future instead of racing it — two
  /// concurrent io.io() builds would leak a socket with live listeners
  /// duplicating every event.
  static Future<void>? _initInFlight;

  // ── Connection health ───────────────────────────────────────────────
  // No app-level heartbeat. engine.io already pings (the server every 10 s)
  // and closes a dead transport by itself, which starts the reconnection.
  // The old one emitted 'ping' and waited for 'pong': in socket_io_client
  // 2.x both are reserved LOCAL events — nothing went to the server and no
  // 'pong' ever came back — so every ~60 s it declared a healthy socket
  // stale and disconnected it. Events sent in that gap were lost, and the
  // trip room was never rejoined (owner 2026-12-25: "no se actualiza sin
  // cerrar y abrir la app").
  /// One more try after socket_io gave up — see onReconnectFailed.
  static Timer? _giveUpRetryTimer;
  static var _connectionHealthController = StreamController<bool>.broadcast();
  static Stream<bool> get connectionHealthStream =>
      _connectionHealthController.stream;

  // ── Event streams ───────────────────────────────────────────────────
  static var _driverLocationController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _riderLocationController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _tripStatusController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _driverAssignedController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _chatMessageController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _accountStatusController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _onboardingItemController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _appUpdateGateController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _zonesUpdatedController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _goOnlineGateController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _faceCheckReviewController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _dispatchPresenceController =
      StreamController<Map<String, dynamic>>.broadcast();
  static var _pricingUpdatedController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Stream of driver location updates.
  /// Payload: {trip_id, lat, lng, heading, speed, timestamp}
  static Stream<Map<String, dynamic>> get driverLocationStream =>
      _driverLocationController.stream;

  /// Stream of rider location updates (relay `rider_location_update`).
  /// Payload: {trip_id, lat, lng, heading, speed, timestamp, captured_at?}
  static Stream<Map<String, dynamic>> get riderLocationStream =>
      _riderLocationController.stream;

  /// Stream of trip status updates.
  /// Payload: {trip_id, status, timestamp, ...}
  static Stream<Map<String, dynamic>> get tripStatusStream =>
      _tripStatusController.stream;

  /// Stream of driver assignment events.
  /// Payload: {trip_id, driver_id, ...}
  static Stream<Map<String, dynamic>> get driverAssignedStream =>
      _driverAssignedController.stream;

  /// Stream of chat message events.
  /// Payload: {trip_id, sender_id, sender_role, message, timestamp}
  static Stream<Map<String, dynamic>> get chatMessageStream =>
      _chatMessageController.stream;

  /// Stream of account status changes pushed by the server.
  /// Payload: {status: 'blocked'|'deleted'|'deactivated'|'approved', ...}
  /// The 300 s REST poll on the home screen stays as the fallback.
  static Stream<Map<String, dynamic>> get accountStatusStream =>
      _accountStatusController.stream;

  /// Stream of per-document review decisions pushed by the server.
  /// Payload: {item: 'license'|'insurance'|..., status: 'approved'|'rejected',
  /// reason: ''}. The driver's To-do hub reloads on this instead of the
  /// rider finding out on the next app open.
  static Stream<Map<String, dynamic>> get onboardingItemStream =>
      _onboardingItemController.stream;

  /// Ping pushed when dispatch flips the force-update switch.
  /// Payload: {required: bool}. Listeners RE-CHECK via
  /// ApiService.getAppUpdateStatus() instead of trusting the payload —
  /// the event is only a wake-up, the REST answer is the truth.
  static Stream<Map<String, dynamic>> get appUpdateGateStream =>
      _appUpdateGateController.stream;

  /// Wake-up pushed when dispatch edits the sector boundaries.
  /// Payload: {version: int}. Listeners RE-DOWNLOAD via
  /// ZoneService.refreshSectorsFromServer() instead of trusting the
  /// payload — the event is only a wake-up, the REST answer is the truth.
  static Stream<Map<String, dynamic>> get zonesUpdatedStream =>
      _zonesUpdatedController.stream;

  /// Ping pushed when dispatch pauses/resumes a driver's GO (2026-10-23,
  /// owner spec "que funcione instantáneo").
  /// Payload: {disabled: bool} — directed at the single user, same channel
  /// as `account_status_changed`. The DriverOnlineScreen flips its GO state
  /// on this; the can_go_online payload stays the truth on boot/GO tap.
  static Stream<Map<String, dynamic>> get goOnlineGateStream =>
      _goOnlineGateController.stream;

  /// Dispatch online/offline switch for THIS driver (owner spec 2026-10-29).
  /// Payload: {online: bool}. Fed by the socket event
  /// `dispatch_presence_set` and by the FCM push of the same type
  /// ([injectDispatchPresence]); DriverOnlineScreen runs its own GO /
  /// offline flow on it.
  static Stream<Map<String, dynamic>> get dispatchPresenceStream =>
      _dispatchPresenceController.stream;

  /// Forward a `dispatch_presence_set` push (foreground or tap) into the
  /// same stream the socket feeds — one handler for both channels.
  static void injectDispatchPresence(bool online) {
    if (_dispatchPresenceController.isClosed) {
      _dispatchPresenceController =
          StreamController<Map<String, dynamic>>.broadcast();
    }
    _dispatchPresenceController.add({'online': online});
  }

  /// Ping pushed when dispatch approves/rejects a driver's dress-code selfie
  /// (2026-10-23, owner report: the reject did NOT disconnect a connected
  /// driver — the FCM only acted on banner TAP).
  /// Payload: {approved: bool, deferred: bool?} — rejected && !deferred
  /// means the shift ends NOW (the DriverOnlineScreen exits online mode and
  /// re-reads the gate flags: GO goes red "Verificar"); deferred = rider
  /// aboard, the cut lands at trip close. The can_go_online payload stays
  /// the truth; this event is the instant wake-up.
  static Stream<Map<String, dynamic>> get faceCheckReviewStream =>
      _faceCheckReviewController.stream;

  /// Wake-up for global pricing edits or a promotion assigned to this rider.
  /// Listeners re-quote through REST; the payload is not a fare authority.
  static Stream<Map<String, dynamic>> get pricingUpdatedStream =>
      _pricingUpdatedController.stream;

  // ── Public API ──────────────────────────────────────────────────────

  static bool get isConnected => _connected;
  static bool get isConnecting => _connecting;
  static String? get currentTripRoom => _currentTripRoom;

  /// Initialize Socket.io connection.
  static Future<void> init() async {
    if (_initialized || _disposed) return;
    final joined = _initInFlight;
    if (joined != null) return joined;
    final completer = Completer<void>();
    _initInFlight = completer.future;
    try {
      await _initInner();
    } finally {
      completer.complete();
      _initInFlight = null;
    }
  }

  static Future<void> _initInner() async {
    if (_initialized || _disposed) return;

    final serverUrl = ApiService.activeServerUrl;
    var token = await ApiService.getToken();

    // If token looks stale, try to refresh before connecting
    // This prevents auth_error → disconnect → reconnect loops
    if (token == null ||
        token.isEmpty ||
        token == 'null' ||
        _isTokenLikelyExpired(token)) {
      debugPrint(
          '[Socket.io] Token missing or likely expired — attempting refresh');
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed == true) {
        token = await ApiService.getToken();
        debugPrint('[Socket.io] Token refreshed successfully');
      }
    }

    debugPrint('[Socket.io] Connecting to $serverUrl');

    // Only send token if it's valid — sending 'null' causes 400 errors.
    //
    // Sent in the handshake AUTH payload, not the query string. A query
    // string is part of the request line, so uvicorn's access log printed
    // the whole JWT in clear text on every connect:
    //   "WebSocket /socket.io/?token=eyJhbGciOi... [accepted]
    // Anyone who could read the logs — or anyone the logs were pasted to
    // while debugging — held a working driver session until it expired.
    // The auth payload travels in the handshake body and is never logged.
    // The backend already reads auth.token first (socketio_service.connect).
    final authPayload = token != null && token.isNotEmpty && token != 'null'
        ? {'token': token}
        : <String, String>{};

    // parseqs.decode (socket_io_common) throws RangeError on query keys
    // without a value. The JWT already travels via setAuth (handshake
    // body), so a stray query/fragment carries nothing — strip it.
    final parsedUrl = Uri.parse(serverUrl);
    final sanitizedUrl = (parsedUrl.hasQuery || parsedUrl.hasFragment)
        ? parsedUrl.replace(query: '', fragment: '').toString()
        : serverUrl;

    _socket = io.io(
      sanitizedUrl,
      io.OptionBuilder()
          // FIX: Use both websocket AND polling for maximum compatibility
          // Some devices/networks block WebSocket but allow HTTP polling
          .setTransports(['websocket', 'polling'])
          .setAuth(authPayload)          // Handshake body — kept out of logs
          .enableForceNew()
          .enableReconnection()
          .setReconnectionAttempts(5)    // Reduced from 10 to prevent log spam
          .setReconnectionDelay(2000)    // Start at 2s (was 1s)
          .setReconnectionDelayMax(15000) // Cap at 15s (was 10s)
          .setRandomizationFactor(0.5)   // More jitter to prevent thundering herd
          .setTimeout(15000)             // 15s connection timeout (was 10s)
          .build(),
    );

    _socket!.onConnect((_) {
      _connected = true;
      _connecting = false;
      debugPrint('[Socket.io] ✅ Connected');
      _authenticate();
      // EVERY connect — first, automatic reconnect or a manual connect() —
      // is a new session on the server with no rooms: rejoin the trip.
      _rejoinTripRoom();
      AnalyticsService.instance.logEvent('socket_connected');
      if (!_connectionHealthController.isClosed) {
        _connectionHealthController.add(true);
      }
    });

    _socket!.onDisconnect((_) {
      _connected = false;
      debugPrint('[Socket.io] ❌ Disconnected');
      AnalyticsService.instance.logEvent('socket_disconnected');
      if (!_connectionHealthController.isClosed) {
        _connectionHealthController.add(false);
      }
    });

    _socket!.onConnecting((_) {
      _connecting = true;
      debugPrint('[Socket.io] ⏳ Connecting...');
    });

    _socket!.onConnectError((error) {
      _connecting = false;
      debugPrint('[Socket.io] ❌ Connection error: $error');
      AnalyticsService.instance
          .logEvent('socket_error', parameters: {'error': error.toString()});
    });

    _socket!.onReconnect((_) {
      // The transport is back; the namespace 'connect' that follows is
      // where authenticate + the room rejoin happen (onConnect). Here the
      // socket is not connected yet, so anything emitted was dropped.
      debugPrint('[Socket.io] 🔄 Reconnected — onConnect rejoins the rooms');
    });

    _socket!.onReconnectAttempt((attempt) {
      debugPrint('[Socket.io] 🔄 Reconnect attempt #$attempt');
    });

    _socket!.onReconnectError((error) {
      debugPrint('[Socket.io] ❌ Reconnect error: $error');
    });

    _socket!.onReconnectFailed((_) {
      // socket_io stops after its 5 attempts, and nothing asked again while
      // the app stayed open: a server restart longer than a minute left the
      // app without live events until it went to the background and back.
      debugPrint('[Socket.io] ❌ Reconnect failed — trying again in 20 s');
      _giveUpRetryTimer?.cancel();
      _giveUpRetryTimer =
          Timer(const Duration(seconds: 20), reconnectIfStarted);
    });

    // ── Event listeners ─────────────────────────────────────────────
    _socket!.on('authenticated', (data) {
      debugPrint('[Socket.io] Authenticated: $data');
    });

    _socket!.on('auth_error', (data) async {
      debugPrint(
          '[Socket.io] Auth error: $data — refreshing token and re-authenticating');
      // Token rejected by server — refresh and try again
      final refreshed = await ApiService.refreshAccessToken();
      if (refreshed == true) {
        _authenticate();
      } else {
        debugPrint(
            '[Socket.io] Token refresh failed — will retry on next reconnect');
      }
    });

    _socket!.on('trip_joined', (data) {
      debugPrint('[Socket.io] Joined trip: ${data['trip_id']}');
    });

    _socket!.on('driver_location_update', (data) {
      final map = _toMap(data);
      _driverLocationController.add(map);
      _logLatency(map['timestamp'], 'driver_location');
    });

    _socket!.on('rider_location_update', (data) {
      final map = _toMap(data);
      _riderLocationController.add(map);
      _logLatency(map['timestamp'], 'rider_location');
    });

    _socket!.on('trip_status_update', (data) {
      final map = _toMap(data);
      _tripStatusController.add(map);
      _logLatency(map['timestamp'], 'trip_status');
      debugPrint('[Socket.io] Trip status: ${map['status']}');
    });

    _socket!.on('ride_changed', (data) {
      debugPrint('[Socket.io] ride_changed: ${_toMap(data)['status']}');
      rideChanged.value++;
    });

    _socket!.on('driver_assigned', (data) {
      final map = _toMap(data);
      _driverAssignedController.add(map);
      debugPrint('[Socket.io] Driver assigned: ${map['driver_id']}');
    });

    _socket!.on('chat_message', (data) {
      final map = _toMap(data);
      _chatMessageController.add(map);
      debugPrint(
          '[Socket.io] Chat message from ${map['sender_role']}: ${map['message']?.toString().substring(0, math.min(30, (map['message']?.toString().length ?? 0)))}...');
    });

    _socket!.on('account_status_changed', (data) {
      final map = _toMap(data);
      _accountStatusController.add(map);
      debugPrint('[Socket.io] Account status changed: ${map['status']}');
    });

    _socket!.on('onboarding_item_changed', (data) {
      final map = _toMap(data);
      _onboardingItemController.add(map);
      debugPrint(
          '[Socket.io] Onboarding item changed: ${map['item']} → ${map['status']}');
    });

    _socket!.on('app_update_gate_changed', (data) {
      final map = _toMap(data);
      _appUpdateGateController.add(map);
      debugPrint('[Socket.io] App-update gate changed: ${map['required']}');
    });

    _socket!.on('zones_updated', (data) {
      final map = _toMap(data);
      _zonesUpdatedController.add(map);
      debugPrint('[Socket.io] Zones updated: v${map['version']}');
    });

    _socket!.on('go_online_gate_changed', (data) {
      final map = _toMap(data);
      _goOnlineGateController.add(map);
      debugPrint('[Socket.io] GO gate changed: ${map['disabled']}');
    });

    _socket!.on('dispatch_presence_set', (data) {
      final map = _toMap(data);
      _dispatchPresenceController.add(map);
      debugPrint('[Socket.io] Dispatch presence set: ${map['online']}');
    });

    _socket!.on('face_check_reviewed', (data) {
      final map = _toMap(data);
      _faceCheckReviewController.add(map);
      debugPrint(
          '[Socket.io] Face check reviewed: approved=${map['approved']}');
    });

    // The panel changed this person's name, email, phone or photo (owner
    // 2026-12-12): re-read it now instead of after a cold start.
    _socket!.on('profile_updated', (_) {
      debugPrint('[Socket.io] profile_updated — refreshing the profile');
      unawaited(UserSession.refreshProfile());
    });

    _socket!.on('pricing_updated', (data) {
      final map = _toMap(data);
      if (!_pricingUpdatedController.isClosed) {
        _pricingUpdatedController.add(map);
      }
    });

    // Listen to network recovery to proactively reconnect.
    // remove-then-add: reconnectWithFreshToken() re-runs init() on a live
    // service, and a duplicated listener would fire this twice per event.
    NetworkService().onlineNotifier.removeListener(_onNetworkChange);
    NetworkService().onlineNotifier.addListener(_onNetworkChange);

    _initialized = true;
  }

  /// Rebuild the socket with the freshest JWT — call after login/signup.
  ///
  /// The boot-time [init] runs before a brand-new user has any token, so
  /// the handshake goes out anonymous and the server REJECTS it ("Rejected
  /// anonymous connection"). The client burns its 5 reconnect attempts on
  /// the same tokenless handshake and gives up — and `_initialized` makes
  /// [init] a no-op forever after. Net effect: a rider's first session has
  /// no socket, so `account_status_changed` (the auto-verify approval push)
  /// lands in an empty `user:{id}` room and the home screen stays on
  /// "Verification pending" until the app is killed and reopened.
  ///
  /// Only the socket is torn down; the static stream controllers survive,
  /// so every existing `.listen` on the streams keeps working.
  static Future<void> reconnectWithFreshToken() async {
    if (_disposed) {
      reconnect(); // handles the disposed path (recreates controllers)
      return;
    }
    // A build is mid-flight (this callback can fire from init's own token
    // refresh): wait for it rather than tearing down under it. If it came
    // up connected it already carried the fresh token — done. If it was
    // rejected (built with the pre-login token), fall through and rebuild.
    final inFlight = _initInFlight;
    if (inFlight != null) {
      await inFlight;
      if (_connected || _disposed) return;
    }
    debugPrint('[Socket.io] Rebuilding socket with fresh token');
    _socket?.dispose();
    _socket = null;
    _connected = false;
    _connecting = false;
    _initialized = false;
    await init();
  }

  /// Proactively reconnect when network comes back online
  static void _onNetworkChange() {
    if (NetworkService().isOnline &&
        !_connected &&
        !_connecting &&
        _socket != null) {
      debugPrint('[Socket.io] 🌐 Network recovered — forcing reconnect');
      _socket!.connect();
    }
  }

  /// Authenticate with the server using JWT.
  static void _authenticate() {
    if (_socket == null || !_connected) return;

    ApiService.getToken().then((token) {
      return UserSession.getUser().then((user) {
        final userType = user?['role'] ?? 'rider';
        final userId = user?['id'];
        _socket!.emit('authenticate', {
          'token': token,
          'user_type': userType,
          'user_id': userId,
        });
      });
    }).catchError((e) {
      debugPrint('[Socket.io] Auth failed: $e');
    });
  }

  /// Join a trip room to receive real-time updates.
  static void joinTrip(int tripId) {
    // FIX: set _currentTripRoom BEFORE checking connection so that
    // onReconnect can rejoin even if the first call happened while
    // the socket was still connecting.
    _currentTripRoom = tripId.toString();
    if (_socket == null || !_connected) {
      debugPrint(
          '[Socket.io] Cannot join trip — not connected (will auto-join on reconnect)');
      return;
    }
    _socket!.emit('join_trip', {'trip_id': tripId});
    debugPrint('[Socket.io] Joining trip room: $tripId');
  }

  /// Back in the trip room after any (re)connect. A server session never
  /// keeps its rooms across a disconnect.
  static void _rejoinTripRoom() {
    final room = _currentTripRoom;
    if (room == null) return;
    final tripId = int.tryParse(room);
    if (tripId != null) joinTrip(tripId);
  }

  /// Leave the current trip room.
  static void leaveTrip(int tripId) {
    // Forget the room BEFORE the connection check: a leave while offline
    // must not be undone by the rejoin of the next connect.
    if (_currentTripRoom == tripId.toString()) {
      _currentTripRoom = null;
    }
    if (_socket == null || !_connected) return;
    _socket!.emit('leave_trip', {'trip_id': tripId});
    debugPrint('[Socket.io] Left trip room: $tripId');
  }

  /// Send driver GPS update to the server.
  static void sendDriverLocation({
    required int tripId,
    required double lat,
    required double lng,
    double heading = 0,
    double speed = 0,
    int? capturedAtMs,
  }) {
    if (_socket == null || !_connected) return;

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    _socket!.emit('driver_location', {
      'trip_id': tripId,
      'lat': lat,
      'lng': lng,
      'heading': heading,
      'speed': speed,
      // Send time (kept for the latency log on the rider side).
      'timestamp': timestamp,
      // When the GPS fix was CAPTURED. The rider's SmoothMotion paces its
      // velocity estimate by this, not by send time: re-sends of the same
      // fix share one captured_at, so the rider dedups them instead of
      // measuring a 0 m/s "fix" that poisons the glide.
      'captured_at': capturedAtMs ?? timestamp,
    });
  }

  /// Send rider GPS update to the server (mirror of [sendDriverLocation]).
  ///
  /// The rider only publishes during the pre-pickup window (driver_en_route /
  /// arrived) so the driver can see them walking to the car; the backend
  /// relays it to the trip room as `rider_location_update`.
  static void sendRiderLocation({
    required int tripId,
    required double lat,
    required double lng,
    double heading = 0,
    double speed = 0,
    int? capturedAtMs,
  }) {
    if (_socket == null || !_connected) return;

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    _socket!.emit('rider_location', {
      'trip_id': tripId,
      'lat': lat,
      'lng': lng,
      'heading': heading,
      'speed': speed,
      'timestamp': timestamp,
      // Capture time of the fix, same contract as the driver feed: the
      // driver's SmoothMotion paces the glide by this, not by send time.
      'captured_at': capturedAtMs ?? timestamp,
    });
  }

  /// Send trip status update to the server.
  static void sendTripStatus({
    required int tripId,
    required String status,
  }) {
    if (_socket == null || !_connected) return;

    _socket!.emit('trip_status', {
      'trip_id': tripId,
      'status': status,
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// App back in the foreground: reconnect a socket this session already
  /// started that is no longer connected. socket_io stops retrying after
  /// 5 attempts and only a network change revived it, so a phone back from
  /// a long background had no live events until a cold start (2026-11-17).
  /// No socket yet (signed out, never started) → nothing: [init] is the
  /// session's job, not the resume's.
  static void reconnectIfStarted() {
    if (_disposed || _socket == null || _connected) return;
    debugPrint('[Socket.io] 🔄 Reconnect on resume');
    _socket!.connect();
  }

  /// Force a reconnection (useful when app comes to foreground)
  static void reconnect() {
    if (_disposed) {
      debugPrint(
          '[Socket.io] Reconnect called after dispose — re-initializing');
      _disposed = false;
      // FIX: actually recreate stream controllers if they were closed.
      // Previously .isClosed was read but never acted upon, leaving
      // dead controllers after dispose() → reconnect().
      if (_driverLocationController.isClosed) {
        _driverLocationController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_riderLocationController.isClosed) {
        _riderLocationController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_tripStatusController.isClosed) {
        _tripStatusController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_driverAssignedController.isClosed) {
        _driverAssignedController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_chatMessageController.isClosed) {
        _chatMessageController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_accountStatusController.isClosed) {
        _accountStatusController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_appUpdateGateController.isClosed) {
        _appUpdateGateController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_zonesUpdatedController.isClosed) {
        _zonesUpdatedController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_goOnlineGateController.isClosed) {
        _goOnlineGateController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_faceCheckReviewController.isClosed) {
        _faceCheckReviewController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_dispatchPresenceController.isClosed) {
        _dispatchPresenceController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_pricingUpdatedController.isClosed) {
        _pricingUpdatedController =
            StreamController<Map<String, dynamic>>.broadcast();
      }
      if (_connectionHealthController.isClosed) {
        _connectionHealthController = StreamController<bool>.broadcast();
      }
    }
    if (_socket == null) {
      init();
      return;
    }
    if (_connected) {
      debugPrint('[Socket.io] Already connected');
      return;
    }
    debugPrint('[Socket.io] 🔄 Forcing reconnect');
    _socket!.connect();
  }

  /// Disconnect and clean up.
  static void dispose() {
    if (_disposed) return;
    _disposed = true;
    NetworkService().onlineNotifier.removeListener(_onNetworkChange);
    _giveUpRetryTimer?.cancel();
    _giveUpRetryTimer = null;
    if (_currentTripRoom != null) {
      try {
        leaveTrip(int.parse(_currentTripRoom!));
      } catch (_) {}
    }
    _socket?.dispose();
    _socket = null;
    _initialized = false;
    _connected = false;
    _connecting = false;
    _currentTripRoom = null;
    // Close stream controllers to prevent memory leaks
    if (!_driverLocationController.isClosed) {
      _driverLocationController.close();
    }
    if (!_riderLocationController.isClosed) {
      _riderLocationController.close();
    }
    if (!_tripStatusController.isClosed) {
      _tripStatusController.close();
    }
    if (!_driverAssignedController.isClosed) {
      _driverAssignedController.close();
    }
    if (!_chatMessageController.isClosed) {
      _chatMessageController.close();
    }
    if (!_accountStatusController.isClosed) {
      _accountStatusController.close();
    }
    if (!_goOnlineGateController.isClosed) {
      _goOnlineGateController.close();
    }
    if (!_faceCheckReviewController.isClosed) {
      _faceCheckReviewController.close();
    }
    if (!_dispatchPresenceController.isClosed) {
      _dispatchPresenceController.close();
    }
    if (!_pricingUpdatedController.isClosed) {
      _pricingUpdatedController.close();
    }
    if (!_connectionHealthController.isClosed) {
      _connectionHealthController.close();
    }
  }

  // ── Helpers ─────────────────────────────────────────────────────────

  static Map<String, dynamic> _toMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
    return <String, dynamic>{};
  }

  static void _logLatency(dynamic timestamp, String source) {
    if (timestamp is int) {
      final latency = DateTime.now().millisecondsSinceEpoch - timestamp;
      if (latency > 0) {
        debugPrint('[Socket.io] $source latency: ${latency}ms');
        AnalyticsService.instance.logEvent('socketio_latency', parameters: {
          'latency_ms': latency,
          'source': source,
        });
      }
    }
  }

  /// Check if a JWT token is likely expired by decoding its payload.
  /// Returns true if the token expires within the next 5 minutes or is already expired.
  static bool _isTokenLikelyExpired(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true; // malformed
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = payload['exp'] as int?;
      if (exp == null) return false; // no expiry = assume valid
      final expiry = DateTime.fromMillisecondsSinceEpoch(exp * 1000);
      // Consider expired if it expires in < 5 minutes (gives buffer for connection)
      return expiry.isBefore(DateTime.now().add(const Duration(minutes: 5)));
    } catch (e) {
      debugPrint('[Socket.io] Token decode error: $e');
      return true; // malformed token = treat as expired
    }
  }
}
