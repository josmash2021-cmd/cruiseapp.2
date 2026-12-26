import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/io_client.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'security_service.dart';
import 'firebase_storage_service.dart';
import 'photo_recovery_service.dart';
import 'user_session.dart';
import '../config/env.dart';

/// Simple in-memory cache entry with TTL
class _CacheEntry {
  final dynamic data;
  final DateTime timestamp;
  final Duration ttl;

  _CacheEntry(this.data, this.ttl) : timestamp = DateTime.now();

  bool get isExpired => DateTime.now().difference(timestamp) > ttl;
}

/// ─── Circuit breaker for backend HTTP calls ──────────────────────────
///
/// Prevents the app from hammering a backend that is clearly down.
/// After [failureThreshold] consecutive failures, the breaker trips
/// OPEN and rejects further calls for [openDuration]. It then enters
/// HALF_OPEN state and allows a single probe — if that succeeds the
/// breaker closes, otherwise it re-opens for another cycle.
///
/// Failure modes detected:
///  - HTTP 5xx response
///  - Thrown exception (timeout, socket, TLS, etc.)
///
/// Success = HTTP < 500 from the underlying request (even 4xx counts
/// as "the server is alive and answered us, just rejected the call").
///
/// This is a singleton keyed by host, so one breaker per backend URL.
enum _CircuitState { closed, open, halfOpen }

class _CircuitBreaker {
  _CircuitBreaker();

  // Tunables — not exposed via the constructor because there's only one
  // breaker (per backend URL) and these defaults have shipped unchanged
  // for months. If a future flow needs to override them, switch back to
  // named params and pass them in at the singleton init site.
  static const int failureThreshold = 4;
  static const Duration openDuration = Duration(seconds: 30);
  static const Duration halfOpenRetryDelay = Duration(seconds: 60);

  _CircuitState _state = _CircuitState.closed;
  int _consecutiveFailures = 0;
  DateTime? _openedAt;

  _CircuitState get state => _state;

  /// True while the breaker is rejecting calls. The UI can show a
  /// "connection issues" banner while this returns true.
  bool get isOpen {
    _maybeTransitionFromOpen();
    return _state == _CircuitState.open;
  }

  /// Call before attempting an HTTP request. Returns true if the
  /// request is allowed to proceed, false if the breaker is open.
  /// If false, the caller should fail fast without hitting the network.
  bool allowRequest() {
    _maybeTransitionFromOpen();
    switch (_state) {
      case _CircuitState.closed:
        return true;
      case _CircuitState.halfOpen:
        // Let one request through as a probe.
        return true;
      case _CircuitState.open:
        return false;
    }
  }

  /// Report the outcome of an HTTP attempt back to the breaker.
  /// [statusCode] is null when the call threw before receiving a
  /// response (timeout, socket, DNS, etc.) — counts as failure.
  void recordResult({int? statusCode, Object? error}) {
    final isFailure =
        error != null || (statusCode != null && statusCode >= 500);
    if (isFailure) {
      _consecutiveFailures++;
      if (_consecutiveFailures >= failureThreshold) {
        _state = _CircuitState.open;
        _openedAt = DateTime.now();
        debugPrint(
          '[CircuitBreaker] OPEN — $_consecutiveFailures consecutive failures '
          'statusCode=$statusCode error=$error',
        );
      }
    } else {
      // Success — fully close regardless of previous state.
      if (_state != _CircuitState.closed || _consecutiveFailures > 0) {
        debugPrint('[CircuitBreaker] CLOSED after success');
      }
      _state = _CircuitState.closed;
      _consecutiveFailures = 0;
      _openedAt = null;
    }
  }

  /// If the breaker has been OPEN for [openDuration] seconds, move it
  /// to HALF_OPEN so the next call can probe the backend.
  void _maybeTransitionFromOpen() {
    if (_state != _CircuitState.open || _openedAt == null) return;
    final elapsed = DateTime.now().difference(_openedAt!);
    if (elapsed >= openDuration) {
      _state = _CircuitState.halfOpen;
      debugPrint('[CircuitBreaker] HALF_OPEN — probing backend');
    }
  }

  /// Test hook / manual reset.
  void reset() {
    _state = _CircuitState.closed;
    _consecutiveFailures = 0;
    _openedAt = null;
  }
}

/// Thrown when the circuit breaker is OPEN and the request is
/// rejected before hitting the network. Callers that are polling
/// (rider tracking, driver heartbeat) can catch this specifically
/// and simply skip the poll without logging a scary error.
class _CircuitOpenException implements Exception {
  _CircuitOpenException(this.url);
  final String url;
  @override
  String toString() =>
      'CircuitOpenException: backend degraded, request to $url skipped';
}

/// Communicates with the Cruise Ride backend (FastAPI + PostgreSQL).
///
/// The active server URL is loaded from SharedPreferences on startup so it
/// can be updated at runtime (e.g. after starting a new Cloudflare tunnel)
/// without rebuilding the app.  Use [setServerUrl] to persist a new URL and
/// [probeAndSetBestUrl] to auto-detect which endpoint is reachable.
class ApiService {
  // ── Known endpoints ────────────────────────────────────────────────────────

  /// Production Railway URL — works from any network (cellular, WiFi, etc.)
  /// Production backend URL — Railway direct (fastest path)
  static const String _productionUrl =
      'https://cruiseapp2-production.up.railway.app';

  static const String _serverUrlPrefKey = 'cruise_server_url';

  // ── In-memory response cache for GET requests ────────────────────────
  static final Map<String, _CacheEntry> _responseCache = {};
  static final Map<String, Future<http.Response>> _inFlightRequests = {};

  /// Clear the response cache - call when user logs out or data changes
  static void clearCache() {
    _responseCache.clear();
    _inFlightRequests.clear();
    debugPrint('[ApiService] Response cache cleared');
  }

  // ── Circuit breaker ────────────────────────────────────────────
  /// Protects the client from hammering a backend that is clearly down.
  /// Trips after 4 consecutive failures and stays open for 30 seconds,
  /// then half-opens for a probe. See `_CircuitBreaker` above for the
  /// full semantics.
  static final _CircuitBreaker _breaker = _CircuitBreaker();

  /// Exposed for UI banners (e.g. "connection issues") and tests.
  /// The rider tracking controller polls this to decide when to show
  /// the offline banner without having to catch exceptions everywhere.
  static bool get backendDegraded => _breaker.isOpen;

  /// Manual reset — primarily for tests and for pull-to-refresh gestures
  /// that should give the breaker one more chance right away.
  static void resetCircuitBreaker() => _breaker.reset();

  /// Exception thrown when the circuit breaker is OPEN and a request
  /// is rejected without hitting the network. Callers can catch this
  /// specifically to avoid logging it as a real error.
  static bool isCircuitOpenError(Object err) => err is _CircuitOpenException;

  /// SMART CACHE for GET requests.
  ///
  /// - If [useCache] is false (default): ALWAYS hits the backend (safe for critical data)
  /// - If [useCache] is true AND we have a fresh cached entry: return cached response
  /// - If [useCache] is true AND cache expired: hit backend, then cache result
  /// - Deduplicates in-flight requests: same URL = single backend call
  ///
  /// CRITICAL data (verification, account status, active trips): useCache = false
  /// NON-CRITICAL data (profile, earnings, stats): useCache = true, short TTL (10s)
  static Future<http.Response> _cachedGet(
    Uri url, {
    Map<String, String>? headers,
    Duration cacheTtl = Duration.zero,
    bool useCache = false,
  }) async {
    // Circuit breaker: if the backend is currently considered dead,
    // fail fast WITHOUT touching the network.
    if (!_breaker.allowRequest()) {
      throw _CircuitOpenException(url.toString());
    }

    final cacheKey = '${url.toString()}|${headers?['Authorization'] ?? ''}';

    // ── 1. Check cache (only if useCache=true and TTL > 0) ───────────
    if (useCache && cacheTtl > Duration.zero) {
      final cached = _responseCache[cacheKey];
      if (cached != null && !cached.isExpired) {
        debugPrint('[ApiService] CACHE HIT: ${url.path}');
        // Return a synthetic Response with cached body
        final cachedBody = cached.data is String
            ? cached.data as String
            : jsonEncode(cached.data);
        return http.Response(cachedBody, 200, headers: {
          'content-type': 'application/json',
          'x-cache': 'HIT',
        });
      }
    }

    // ── 2. Deduplicate in-flight requests ─────────────────────────────
    final existing = _inFlightRequests[cacheKey];
    if (existing != null) {
      debugPrint('[ApiService] DEDUP: ${url.path}');
      return existing;
    }

    // ── 3. Execute request ────────────────────────────────────────────
    final future = _executeGet(url, headers: headers);
    _inFlightRequests[cacheKey] = future;

    try {
      final response = await future;

      // ── 4. Cache successful responses ──────────────────────────────
      if (useCache && cacheTtl > Duration.zero && response.statusCode == 200) {
        _responseCache[cacheKey] = _CacheEntry(response.body, cacheTtl);
        debugPrint(
            '[ApiService] CACHE SET: ${url.path} (TTL=${cacheTtl.inSeconds}s)');
      }

      return response;
    } finally {
      _inFlightRequests.remove(cacheKey);
    }
  }

  static Future<http.Response> _executeGet(Uri url,
      {Map<String, String>? headers}) async {
    try {
      final response = await _client.get(url, headers: headers).timeout(
        const Duration(seconds: 4),
        onTimeout: () {
          throw TimeoutException('Request to \${url.path} timed out');
        },
      );
      _breaker.recordResult(statusCode: response.statusCode);
      return response;
    } catch (e) {
      _breaker.recordResult(error: e);
      rethrow;
    }
  }

  /// Persistent IOClient backed by a tuned HttpClient.
  /// - autoUncompress: auto-decompresses gzip/deflate responses
  /// - connectionTimeout: 8 s — fail fast instead of hanging
  /// - idleTimeout: 60 s — keep TCP/TLS alive between calls
  /// - maxConnectionsPerHost: 10 — increased for parallel API calls
  static final http.Client _client = () {
    // dart:io HttpClient throws UnsupportedError on web — use the browser client.
    if (kIsWeb) return http.Client();
    final inner = HttpClient()
      ..autoUncompress = true
      ..connectionTimeout = const Duration(seconds: 3)
      ..idleTimeout = const Duration(seconds: 60)
      ..maxConnectionsPerHost = 14;
    return IOClient(inner);
  }();

  /// In-memory active URL. Always Railway direct.
  static String _activeUrl = _productionUrl;

  /// The base URL the app is actually talking to (public read for screens
  /// that need backend-hosted statics, e.g. the force-update hero).
  static String get currentBaseUrl => _activeUrl;

  /// Returns the URL currently in use by all API calls.
  static String get activeServerUrl => _activeUrl;

  /// Pre-resolve DNS for all API domains to eliminate lookup latency on first request.
  static Future<void> preResolveDns() async {
    if (kIsWeb) return; // dart:io InternetAddress is unsupported on web
    await Future.wait([
      InternetAddress.lookup('cruiseapp2-production.up.railway.app')
          .catchError((_) => <InternetAddress>[]),
      InternetAddress.lookup('api.mapbox.com')
          .catchError((_) => <InternetAddress>[]),
      InternetAddress.lookup('maps.googleapis.com')
          .catchError((_) => <InternetAddress>[]),
      InternetAddress.lookup('router.project-osrm.org')
          .catchError((_) => <InternetAddress>[]),
    ]).timeout(const Duration(seconds: 3), onTimeout: () => []);
    debugPrint('[ApiService] DNS pre-resolution complete');
  }

  /// Lightweight connectivity check — pings DNS without adding dependencies.
  /// Uses dart:io InternetAddress.lookup with a 3-second timeout.
  static Future<bool> isOnline() async {
    if (kIsWeb)
      return true; // no dart:io DNS lookup on web; browser handles connectivity
    try {
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 3));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Returns true if [url] is a private/local network address that only
  /// works on the same WiFi — these must not be used on cellular.
  static bool _isLocalUrl(String url) {
    return url.startsWith('http://10.') ||
        url.startsWith('http://172.') ||
        url.startsWith('http://192.168.') ||
        url.startsWith('http://localhost') ||
        url.startsWith('http://127.');
  }

  /// Load persisted server URL from SharedPreferences, then check Firestore
  /// for a dynamically-updated tunnel URL.
  /// Call once in main() before runApp().
  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_serverUrlPrefKey);
    if (saved != null && _isLocalUrl(saved)) {
      await prefs.remove(_serverUrlPrefKey);
    }
    if (saved != null && saved.isNotEmpty && !_isLocalUrl(saved)) {
      _activeUrl = saved;
    } else {
      _activeUrl = _productionUrl;
    }

    // Try to read the latest tunnel URL from Firestore (written by startup
    // script).  Cache-first for instant reads, then refresh from server.
    try {
      // Try cache first (instant, no network)
      DocumentSnapshot<Map<String, dynamic>>? doc;
      try {
        doc = await FirebaseFirestore.instance
            .collection('config')
            .doc('server')
            .get(const GetOptions(source: Source.cache))
            .timeout(const Duration(seconds: 1));
      } catch (_) {}

      // Then try server for freshest data (2s max — don't block startup)
      try {
        doc = await FirebaseFirestore.instance
            .collection('config')
            .doc('server')
            .get(const GetOptions(source: Source.server))
            .timeout(const Duration(seconds: 2));
      } catch (_) {
        // Cache version is fine
      }

      if (doc != null && doc.exists) {
        final raw = doc.data()?['tunnel_url'] as String? ??
            doc.data()?['url'] as String?;
        if (raw != null && raw.isNotEmpty && raw.startsWith('http')) {
          _dynamicTunnelUrl = raw;
          _activeUrl = raw.trimRight().replaceAll(RegExp(r'/+$'), '');
          debugPrint('[ApiService] Firestore active URL: $_activeUrl');
        }
      }
    } catch (e) {
      debugPrint('[ApiService] Firestore config read failed: $e');
    }

    debugPrint('[ApiService] active URL: $_activeUrl');
  }

  /// Dynamic tunnel URL fetched from Firestore at init.
  static String? _dynamicTunnelUrl;

  /// Update the active server URL.
  /// Local/private-network URLs are kept in memory only — never persisted —
  /// so the app always boots with the production URL on the next launch.
  static Future<void> setServerUrl(String url) async {
    _activeUrl = url.trimRight().replaceAll(RegExp(r'/+$'), '');
    if (!_isLocalUrl(_activeUrl)) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_serverUrlPrefKey, _activeUrl);
    }
    debugPrint(
        '[ApiService] server URL updated → $_activeUrl (persisted: ${!_isLocalUrl(_activeUrl)})');
  }

  /// Try each candidate URL with a lightweight health-check (`GET /health`).
  ///
  /// Strategy: probe ALL URLs in parallel — first 200 wins.
  /// This avoids the 5-second wait when production is down (cellular users
  /// hit the tunnel URL in <1 s instead of waiting for production to timeout).
  static Future<String?> probeAndSetBestUrl({
    List<String>? candidates,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    // Same reason as _authHeaders: the ngrok header is unlisted upstream, so
    // on web it turns this probe — the app's own "is the server reachable"
    // check — into a guaranteed failure.
    final probeHeaders = <String, String>{
      'Accept': 'application/json',
      if (!kIsWeb) 'ngrok-skip-browser-warning': 'true',
    };

    // Build the full list of URLs to try — all at once, in parallel.
    final allCandidates = candidates ??
        (_dynamicTunnelUrl != null
            ? [_dynamicTunnelUrl!]
            : [_productionUrl, _activeUrl]);
    final urls = allCandidates.where((u) => u.isNotEmpty).toSet().toList();

    if (urls.isNotEmpty) {
      final completer = Completer<String?>();
      var pending = urls.length;

      for (final url in urls) {
        _client
            .get(Uri.parse('$url/ping'), headers: probeHeaders)
            .timeout(timeout)
            .then((res) {
              if (!completer.isCompleted && res.statusCode == 200) {
                completer.complete(url);
              }
            })
            .catchError((_) {})
            .whenComplete(() {
              pending--;
              if (pending == 0 && !completer.isCompleted) {
                completer.complete(null);
              }
            });
      }

      final winner = await completer.future
          .timeout(timeout + const Duration(seconds: 1), onTimeout: () => null);

      if (winner != null) {
        await setServerUrl(winner);
        debugPrint('[ApiService] probe → $winner');
        return winner;
      }
    }

    // Last resort: use Railway direct
    await setServerUrl(_productionUrl);
    debugPrint('[ApiService] probe → fallback to $_productionUrl');
    return _productionUrl;
  }

  // ── Internal helper ────────────────────────────────────────────────────────

  static String get _baseUrl => _activeUrl;
  static String get publicBaseUrl => _activeUrl;

  /// API Key — must match the server's API_KEY in .env
  static const String _apiKey = Env.apiKey;

  /// HMAC Signing Secret — signs every request to prevent spoofing.
  static const String _hmacSecret = Env.hmacSecret;

  // ── Token persistence (encrypted via Keystore/Keychain) ──

  static const String _tokenKey = 'cruise_jwt_token';
  static const String _refreshTokenKey = 'cruise_refresh_token';
  static String? _cachedToken;
  static String? _cachedRefreshToken;
  // Removed _isRefreshing flag — the _refreshCompleter alone is sufficient
  // for atomic coordination. The old two-flag pattern had a race condition
  // where two concurrent callers could both pass the null check before
  // either set _refreshCompleter.
  static bool _isHandlingUnauthorized = false;
  static bool _loginInProgress = false;
  static Completer<bool?>? _refreshCompleter;

  /// M2: Set this callback to navigate to login when JWT expires and refresh fails.
  static void Function()? onUnauthorized;

  /// The backend refused a signed request because this phone's clock is
  /// more than 30 min off ("Timestamp expired"). Not an auth failure: the
  /// token is fine, the user has to turn automatic time back on. Wired by
  /// main.dart to a one-shot notice.
  static void Function()? onClockSkew;

  /// Called when the backend returns 401 with detail "session_expired_new_device",
  /// meaning the driver logged in on another device and this session is invalid.
  static void Function()? onSessionExpiredNewDevice;

  /// Account blocked/deleted server-side while the session was alive — the
  /// app must leave immediately (main.dart wires the navigation).
  static void Function()? onAccountTerminated;

  /// Fired after every successful [_saveToken]. Wired in main.dart to
  /// SocketService: the boot-time socket init runs before a brand-new user
  /// has any token, the server rejects the anonymous handshake, and nothing
  /// ever retried with the fresh JWT — so first-session pushes (e.g. the
  /// auto-verify approval) were lost until an app restart.
  static void Function()? onTokenSaved;

  /// Public wrapper for saving auth tokens (used by demo account direct login).
  static Future<void> saveToken(String token) => _saveToken(token);
  static Future<void> saveRefreshToken(String token) =>
      _saveRefreshToken(token);

  static Future<void> _saveToken(String token) async {
    _cachedToken = token;
    await SecurityService.storeCredential('jwt', token);
    final fp = SecurityService.createTokenFingerprint(token);
    await SecurityService.storeCredential('token_fp', fp);
    // SECURITY: Never store JWT in SharedPreferences (plaintext on rooted devices).
    // Only use Keystore/Keychain via SecurityService (flutter_secure_storage).
    SecurityService.logSecurityEvent('token_stored');
    try {
      onTokenSaved?.call();
    } catch (e) {
      debugPrint('[Api] onTokenSaved callback failed: $e');
    }
  }

  static Future<void> _saveRefreshToken(String token) async {
    _cachedRefreshToken = token;
    await SecurityService.storeCredential('refresh_jwt', token);
  }

  static Future<String?> getToken() async {
    if (_cachedToken != null) return _cachedToken;
    final secureToken = await SecurityService.readCredential('jwt');
    if (secureToken != null && secureToken.isNotEmpty) {
      _cachedToken = secureToken;
      return _cachedToken;
    }
    // SECURITY: No fallback to SharedPreferences. If secure storage fails,
    // the user must log in again. This prevents JWT theft on rooted devices.
    return null;
  }

  static Future<String?> _getRefreshToken() async {
    if (_cachedRefreshToken != null) return _cachedRefreshToken;
    _cachedRefreshToken = await SecurityService.readCredential('refresh_jwt');
    return _cachedRefreshToken;
  }

  /// M2: Called on 401 — attempts refresh, clears token and fires [onUnauthorized] if refresh fails.
  /// Suppressed during login flow to prevent false logout on auth-related 401s.
  static Future<void> _handleUnauthorized() async {
    if (_isHandlingUnauthorized || _loginInProgress) return;
    _isHandlingUnauthorized = true;
    try {
      final refreshed = await refreshAccessToken();
      // Tri-state (2026-10-29): only a DEFINITIVE rejection of the refresh
      // token (401/403 from /auth/refresh) ends the session. A timeout, a
      // 429 from the shared per-IP auth bucket or a 5xx is the server's
      // problem — the token stays put and the caller just sees its own
      // error. Before this, every one of those signed the driver out.
      if (refreshed == false) {
        await _endSession();
      } else if (refreshed == null) {
        debugPrint('[Api] 401 but refresh inconclusive — keeping session');
      }
    } finally {
      _isHandlingUnauthorized = false;
    }
  }

  /// The session is definitively over (the refresh token was rejected or
  /// there is none to send): drop the tokens and let main.dart navigate.
  static Future<void> _endSession() async {
    if (_loginInProgress) return;
    await clearToken();
    onUnauthorized?.call();
  }

  /// Whether a 401/403 judges the SESSION (token or account) rather than
  /// the request around it (2026-10-29). The signed-request gate answers
  /// 401 to a skewed clock, a replayed nonce or a bad signature, and the IP
  /// blacklist answers 403 "Access denied" to EVERY call from a banned
  /// carrier-NAT address — one Android 747 driver got exactly that on
  /// /auth/me right after a 200 phone-login. None of those says anything
  /// about the token; reading them as a verdict signed drivers out.
  static bool isSessionVerdict(int statusCode, String body) {
    if (statusCode != 401 && statusCode != 403) return false;
    var detail = '';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        detail = (decoded['detail'] ?? decoded['error'] ?? '').toString();
      }
    } catch (_) {}
    if (statusCode == 403) {
      // Only the account-state answers end a session on 403.
      return detail.startsWith('account_') || detail.startsWith('Account ');
    }
    return !_requestLevel401.contains(detail);
  }

  static const Set<String> _requestLevel401 = {
    'Timestamp expired',
    'Invalid timestamp',
    'Replay detected',
    'Invalid signature',
    'Invalid API key',
  };

  /// 401 from an endpoint that reads its own status code instead of going
  /// through [_parse] — the pollers that fall back to null / an empty list
  /// (dashboard, unclaimed trips, scheduled marketplace, notifications).
  /// Until 2026-10-29 they swallowed the 401: Android 747 drivers looped on
  /// those GETs with 401 for an hour and the app never once called
  /// /auth/refresh. Same classification as [_parse]'s 401 branch. A request
  /// sent without a token is not a session signal (nothing to refresh).
  static void _signal401(http.Response res) {
    if (res.statusCode != 401) return;
    final auth = res.request?.headers['Authorization'] ?? '';
    if (auth.isEmpty) return;
    dynamic body;
    try {
      body = jsonDecode(res.body);
    } catch (_) {
      body = null;
    }
    final detail = body is Map ? body['detail']?.toString() : null;
    if (detail == 'Timestamp expired') {
      onClockSkew?.call();
      return;
    }
    if (detail == 'session_expired_new_device') {
      clearToken().ignore();
      onSessionExpiredNewDevice?.call();
      return;
    }
    _handleUnauthorized().ignore();
  }

  /// Attempt to refresh the access token using the refresh token.
  ///
  /// Tri-state (2026-10-29): `true` = refreshed, `false` = the refresh
  /// token was REJECTED (401/403 from /auth/refresh, or there is none to
  /// send) — the only answer that may end a session — and `null` =
  /// inconclusive (timeout, no network, 429 from the per-IP auth bucket,
  /// 5xx during a Railway redeploy). Callers that validate a session must
  /// treat `null` like CLAUDE.md #21's `null`: keep the token.
  /// If another refresh is in progress, awaits and returns its result.
  static Future<bool?> refreshAccessToken() async {
    // SINGLE ATOMIC CHECK: If a refresh is already in progress, wait for it
    // and return its result. This prevents duplicate refresh requests when
    // multiple concurrent 401s arrive.
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }
    _refreshCompleter = Completer<bool?>();
    try {
      final refreshToken = await _getRefreshToken();
      if (refreshToken == null) {
        _refreshCompleter!.complete(false);
        return false;
      }
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/refresh'),
            headers: _jsonHeaders(refreshToken),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        await _saveToken(data['access_token'] as String);
        if (data['refresh_token'] != null) {
          await _saveRefreshToken(data['refresh_token'] as String);
        }
        SecurityService.logSecurityEvent('token_refreshed');
        _refreshCompleter!.complete(true);
        return true;
      }
      if ((res.statusCode == 401 || res.statusCode == 403) &&
          isSessionVerdict(res.statusCode, res.body)) {
        debugPrint('[Api] refresh rejected (${res.statusCode}) — session over');
        _refreshCompleter!.complete(false);
        return false;
      }
      // 429 / 5xx / anything else: the server could not answer, the
      // refresh token was never judged.
      debugPrint('[Api] refresh inconclusive (HTTP ${res.statusCode})');
      _refreshCompleter!.complete(null);
      return null;
    } catch (e) {
      debugPrint('[Api] refresh inconclusive (${e.runtimeType}: $e)');
      _refreshCompleter!.complete(null);
      return null;
    } finally {
      // Clear the completer so the next refresh attempt can proceed.
      // Use a microtask to ensure any awaiters on .future receive the result
      // before the completer is nulled.
      Future.microtask(() => _refreshCompleter = null);
    }
  }

  static Future<void> clearToken() async {
    _cachedToken = null;
    _cachedRefreshToken = null;
    await SecurityService.deleteCredential('jwt');
    await SecurityService.deleteCredential('token_fp');
    await SecurityService.deleteCredential('refresh_jwt');
    // SECURITY: Also clear any legacy JWT from SharedPreferences (migration cleanup).
    // This ensures old plaintext tokens are removed from previous app versions.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
      await prefs.remove(_refreshTokenKey);
    } catch (_) {}
    // Clear all caches on logout
    clearCache();
    clearUserCache();
    SecurityService.logSecurityEvent('token_cleared');
  }

  // ── Helpers ──────────────────────────────────────────

  /// Generate a cryptographically secure 32-char hex nonce (L2: anti-replay).
  static String _generateNonce() => SecurityService.generateNonce();

  /// Compute HMAC-SHA256 signature: HMAC(secret, "{apiKey}:{timestamp}:{nonce}:{fingerprint}")
  /// Uses the truncated fingerprint (first 16 chars) to match X-Device-FP header.
  static String _computeSignature(String timestamp, String nonce) {
    final key = utf8.encode(_hmacSecret);
    final fp = SecurityService.deviceFingerprint;
    final truncatedFp = fp.length >= 16 ? fp.substring(0, 16) : fp;
    final data = utf8.encode('$_apiKey:$timestamp:$nonce:$truncatedFp');
    final hmacSha256 = Hmac(sha256, key);
    return hmacSha256.convert(data).toString();
  }

  /// Public accessor so PlacesService and other standalone services can
  /// include the same auth headers (X-API-Key, HMAC signature, etc.).
  static Map<String, String> jsonHeaders([String? token]) =>
      _jsonHeaders(token);

  static Map<String, String> _jsonHeaders([String? token]) {
    final timestamp =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final nonce = _generateNonce();
    final signature = _computeSignature(timestamp, nonce);
    // Enable compression and keep-alive for all requests
    final requestHeaders = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      // Accept-Encoding and Connection are forbidden header names in a
      // browser: the fetch spec makes them the user agent's business and
      // silently drops whatever we set. Sending them on web is noise.
      if (!kIsWeb) 'Accept-Encoding': 'gzip, deflate',
      if (!kIsWeb) 'Connection': 'keep-alive',
      if (token != null) 'Authorization': 'Bearer $token',
      'X-API-Key': _apiKey,
      'X-Timestamp': timestamp,
      'X-Nonce': nonce,
      'X-Signature': signature,
      'X-Device-FP': SecurityService.deviceFingerprint.length >= 16
          ? SecurityService.deviceFingerprint.substring(0, 16)
          : SecurityService.deviceFingerprint,
      'X-Client-Version': '1.0.0',
      // Native debug builds only.
      //
      // This skips ngrok's interstitial page, which is a native-client
      // problem — a browser never sees it. What a browser DOES see is a
      // header outside the API's Access-Control-Allow-Headers list, which
      // makes the preflight fail with 400 before the real request is ever
      // sent. Every call from the web build died there, and the app
      // reported it as "Connection error — is the server running?".
      if (kDebugMode && !kIsWeb) 'ngrok-skip-browser-warning': 'true',
    };
    return requestHeaders;
  }

  /// Headers with the current JWT attached (for authenticated endpoints).
  static Future<Map<String, String>> _authHeaders() async {
    final token = await getToken();
    return _jsonHeaders(token);
  }

  // ── Retry + auto-reconnect ────────────────────────────────────────────────

  static int _consecutiveFailures = 0;

  /// Wraps an HTTP call with exponential backoff (up to [maxAttempts]).
  /// On connection errors, triggers [probeAndSetBestUrl] to find a live server.
  static Future<http.Response> _withRetry(
    Future<http.Response> Function() request, {
    int maxAttempts = 3,
    Duration baseDelay = const Duration(seconds: 1),
  }) async {
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final res = await request();
        _consecutiveFailures = 0;
        return res;
      } on SocketException catch (e) {
        _consecutiveFailures++;
        debugPrint(
            '[ApiService] SocketException attempt $attempt/$maxAttempts: $e');
        if (attempt < maxAttempts) {
          if (_consecutiveFailures >= 2) {
            debugPrint('[ApiService] Probing for best URL...');
            await probeAndSetBestUrl();
          }
          await Future.delayed(baseDelay * pow(2, attempt - 1).toInt());
        } else {
          rethrow;
        }
      } on TimeoutException catch (e) {
        _consecutiveFailures++;
        debugPrint('[ApiService] Timeout attempt $attempt/$maxAttempts: $e');
        if (attempt < maxAttempts) {
          await probeAndSetBestUrl();
          await Future.delayed(baseDelay * pow(2, attempt - 1).toInt());
        } else {
          rethrow;
        }
      } on HandshakeException catch (e) {
        debugPrint('[ApiService] TLS error: $e');
        rethrow;
      }
    }
    throw ApiException(503, 'Server unreachable after $maxAttempts attempts');
  }

  /// Parse response — returns decoded JSON map.
  /// Throws [ApiException] on non-2xx.
  static Map<String, dynamic> _parse(http.Response res) {
    // Guard against non-JSON responses (e.g. Cloudflare HTML error pages)
    dynamic body;
    try {
      body = jsonDecode(res.body);
    } on FormatException {
      debugPrint(
        '[ApiService] Non-JSON response (${res.statusCode}): ${res.body.length > 200 ? res.body.substring(0, 200) : res.body}',
      );
      throw ApiException(
        res.statusCode,
        'Server unreachable (error ${res.statusCode})',
      );
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return body is Map<String, dynamic> ? body : {'data': body};
    }
    // Phone clock off by >30 min: every signed call dies with this 401. It
    // must never reach the generic 401 path (refresh / clearToken) — the
    // session is valid, the clock is not. Tell the user what to fix.
    if (res.statusCode == 401 &&
        body is Map &&
        body['detail'] == 'Timestamp expired') {
      onClockSkew?.call();
      throw ApiException(401, 'clock_skew');
    }
    // Session replaced by login on another device — force logout with dialog
    if (res.statusCode == 401 &&
        body is Map &&
        body['detail'] == 'session_expired_new_device') {
      clearToken().ignore();
      onSessionExpiredNewDevice?.call();
      throw ApiException(401, 'session_expired_new_device');
    }
    // Terminal account state or revocation while a session is alive: every
    // endpoint carrying one of these codes ends the session locally too.
    if (res.statusCode == 403 && body is Map) {
      final d = body['detail']?.toString();
      if (d == 'account_blocked' ||
          d == 'account_deleted' ||
          d == 'account_deactivated' ||
          d == 'account_revoked') {
        clearToken().ignore();
        onAccountTerminated?.call();
        throw ApiException(403, d!);
      }
    }
    // M2: on 401, attempt token refresh in background; signal logout if refresh fails
    if (res.statusCode == 401) {
      _handleUnauthorized().ignore();
    }
    final detail = body is Map ? body['detail'] ?? 'Unknown error' : body;
    throw ApiException(res.statusCode, detail.toString());
  }

  // ═══════════════════════════════════════════════════════
  //  AUTH  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Register a new account.
  /// Returns `{ access_token, token_type, user: { id, first_name, … } }`.
  static Future<Map<String, dynamic>> register({
    required String firstName,
    required String lastName,
    String? email,
    String? phone,
    required String password,
    String? photoUrl,
    String role = 'rider',
    String? dateOfBirth,
    String? gender,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/register'),
          headers: _jsonHeaders(),
          body: jsonEncode({
            'first_name': firstName,
            'last_name': lastName,
            if (email != null && email.isNotEmpty) 'email': email,
            if (phone != null && phone.isNotEmpty) 'phone': phone,
            'password': password,
            // ignore: use_null_aware_elements
            if (photoUrl != null) 'photo_url': photoUrl,
            'role': role,
            if (dateOfBirth != null && dateOfBirth.isNotEmpty)
              'date_of_birth': dateOfBirth,
            if (gender != null && gender.isNotEmpty) 'gender': gender,
          }),
        )
        .timeout(const Duration(seconds: 10));

    final data = _parse(res);

    // Persist session token — AND the refresh token the backend has always
    // returned here (auth.py /auth/register). Without it a driver who signed
    // up through this path had nothing to refresh with: the first rejected
    // access token was a dead session (2026-10-29).
    final token = data['access_token'] as String;
    await _saveToken(token);
    if (data['refresh_token'] != null) {
      await _saveRefreshToken(data['refresh_token'] as String);
    }

    debugPrint('✅ Registered user ${data['user']?['id']}');
    return data;
  }

  /// Send OTP verification code via backend (supports both email and phone).
  /// Returns `{ ok, method, code? }` — `code` is present when email/SMS fails
  /// and the backend returns the code directly for display.
  static Future<Map<String, dynamic>> sendOtp({
    String? email,
    String? phone,

    /// Delivery channel for phone OTPs — 'sms' (default) or 'call'.
    String channel = 'sms',
  }) async {
    final body = <String, dynamic>{};
    if (email != null && email.isNotEmpty) body['email'] = email;
    if (phone != null && phone.isNotEmpty) {
      body['phone'] = phone;
      body['channel'] = channel;
    }
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/send-otp'),
            headers: _jsonHeaders(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
      return {'ok': false};
    } catch (e) {
      debugPrint('⚠️  sendOtp failed: $e');
      return {'ok': false};
    }
  }

  /// Verify OTP code submitted by user.
  /// Returns `{ valid: true/false }`.
  static Future<bool> verifyOtp(
      {String? email, String? phone, required String code}) async {
    final body = <String, dynamic>{'code': code};
    if (email != null && email.isNotEmpty) body['email'] = email;
    if (phone != null && phone.isNotEmpty) body['phone'] = phone;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/verify-otp'),
            headers: _jsonHeaders(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        return data['valid'] == true;
      }
      return false;
    } catch (e) {
      debugPrint('⚠️  verifyOtp failed: $e');
      return false;
    }
  }

  /// Resend email verification code for the current user.
  static Future<Map<String, dynamic>> resendEmailVerification() async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/resend-email-verification'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Verify email with a code.
  static Future<Map<String, dynamic>> verifyEmail(String code) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/verify-email'),
          headers: h,
          body: jsonEncode({'code': code}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ── Saved Addresses CRUD ──

  /// ✅ QUICK WIN #3: Added 30s cache to reduce redundant API calls
  /// Saved addresses rarely change, safe to cache for UI responsiveness
  static Future<List<dynamic>> getSavedAddresses() async {
    final h = await _authHeaders();
    final res = await _cachedGet(
      Uri.parse('$_baseUrl/favorites'),
      headers: h,
      cacheTtl: const Duration(seconds: 300), // 5 min — addresses rarely change
      useCache: true,
    );
    final parsed = _parse(res);
    if (parsed['list'] != null) return parsed['list'] as List;
    // The endpoint returns a JSON array directly
    return jsonDecode(res.body) as List? ?? [];
  }

  static Future<Map<String, dynamic>> addSavedAddress({
    required String label,
    required String address,
    required double lat,
    required double lng,
    String icon = 'star',
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/favorites'),
          headers: h,
          body: jsonEncode({
            'label': label,
            'address': address,
            'lat': lat,
            'lng': lng,
            'icon': icon
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  static Future<Map<String, dynamic>> updateSavedAddress({
    required int id,
    String? label,
    String? address,
    double? lat,
    double? lng,
    String? icon,
  }) async {
    final h = await _authHeaders();
    final body = <String, dynamic>{};
    if (label != null) body['label'] = label;
    if (address != null) body['address'] = address;
    if (lat != null) body['lat'] = lat;
    if (lng != null) body['lng'] = lng;
    if (icon != null) body['icon'] = icon;
    final res = await _client
        .put(
          Uri.parse('$_baseUrl/favorites/$id'),
          headers: h,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  static Future<Map<String, dynamic>> deleteSavedAddress(int id) async {
    final h = await _authHeaders();
    final res = await _client
        .delete(Uri.parse('$_baseUrl/favorites/$id'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ── Driver destination filter ("heading to") ──

  /// Set the driver's destination filter. While it is active the backend
  /// only offers trips whose dropoff lies on the way there.
  static Future<Map<String, dynamic>> setDriverDestination({
    required double lat,
    required double lng,
    required String address,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/destination'),
          headers: h,
          body: jsonEncode({'lat': lat, 'lng': lng, 'address': address}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Clear the driver's destination filter.
  static Future<Map<String, dynamic>> clearDriverDestination() async {
    final h = await _authHeaders();
    final res = await _client
        .delete(Uri.parse('$_baseUrl/drivers/destination'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ── Wait Time for Drivers ──

  /// Start wait timer when driver arrives at pickup.
  static Future<Map<String, dynamic>> startWaitTime(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/trips/$tripId/wait-time/start'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// End wait timer and calculate charges.
  static Future<Map<String, dynamic>> endWaitTime(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/trips/$tripId/wait-time/end'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Check whether an email or phone is already registered.
  /// Returns `true` if the account exists.
  static Future<bool> checkExists(String identifier, {String? role}) async {
    try {
      final payload = <String, dynamic>{'identifier': identifier.trim()};
      if (role != null) payload['role'] = role;
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/check-exists'),
            headers: _jsonHeaders(),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        return body['exists'] == true;
      }
      return false;
    } catch (e) {
      debugPrint('⚠️  checkExists failed: $e');
      return false; // Fail open — let the user continue
    }
  }

  /// Validate email-or-phone + password.
  /// Returns `{ login_token, method, email, phone }`.
  static Future<Map<String, dynamic>> login({
    required String identifier,
    required String password,
    String? role,
  }) async {
    _loginInProgress = true;
    try {
      final body = <String, dynamic>{
        'identifier': identifier,
        'password': password,
      };
      if (role != null) body['role'] = role;
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/login'),
            headers: _jsonHeaders(),
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      return _parse(res);
    } catch (e) {
      _loginInProgress = false; // clear on failure so flag doesn't stick
      rethrow;
    }
  }

  /// Exchange the temporary login_token for a full JWT.
  /// Call this after the verification code has been confirmed.
  /// Returns `{ access_token, token_type, user: { … } }`.
  static Future<Map<String, dynamic>> completeLogin({
    required String loginToken,
  }) async {
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/complete-login'),
            headers: _jsonHeaders(),
            body: jsonEncode({'login_token': loginToken}),
          )
          .timeout(const Duration(seconds: 10));

      final data = _parse(res);
      final token = data['access_token'] as String;
      await _saveToken(token);
      if (data['refresh_token'] != null) {
        await _saveRefreshToken(data['refresh_token'] as String);
      }
      // Clear stale user cache so getCurrentUserId fetches fresh data
      _cachedUser = data['user'] as Map<String, dynamic>?;
      debugPrint('✅ Login complete — user ${data['user']?['id']}');
      return data;
    } finally {
      _loginInProgress = false;
    }
  }

  /// Authenticate via Google or Apple OAuth token.
  ///
  /// Sets [_loginInProgress] so that [_parse]'s 401 handler does NOT treat
  /// a legitimate social-login failure (bad token, account-not-found in
  /// loginOnly mode, etc.) as a "session expired" event. Without this
  /// guard, a 401 here fires _handleUnauthorized → clearToken →
  /// onUnauthorized callback, which bounces the app back to the
  /// welcome screen and looks like a crash/restart.
  static Future<Map<String, dynamic>> socialAuth({
    required String provider,
    required String idToken,
    String? firstName,
    String? lastName,
    String? photoUrl,
    String role = 'rider',
    bool loginOnly = false,
  }) async {
    _loginInProgress = true;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/social'),
            headers: _jsonHeaders(),
            body: jsonEncode({
              'provider': provider,
              'id_token': idToken,
              if (firstName != null) 'first_name': firstName,
              if (lastName != null) 'last_name': lastName,
              if (photoUrl != null) 'photo_url': photoUrl,
              'role': role,
              'login_only': loginOnly,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final data = _parse(res);
      final token = data['access_token'] as String?;
      if (token == null) {
        throw ApiException(500, 'Social auth response missing access_token');
      }
      await _saveToken(token);
      if (data['refresh_token'] != null) {
        await _saveRefreshToken(data['refresh_token'] as String);
      }
      _cachedUser = data['user'] as Map<String, dynamic>?;
      return data;
    } finally {
      _loginInProgress = false;
    }
  }

  /// Phone + SMS-code login/signup (driver onboarding, Lyft-style).
  ///
  /// The backend verifies the OTP and either logs the user in or creates
  /// the account, returning `{ access_token, refresh_token, user, is_new_user }`.
  /// Sets [_loginInProgress] for the same reason as [socialAuth]: a 401 here
  /// means a wrong code, NOT an expired session, and must not fire the
  /// global logout handler. Throws [ApiException] with 401 (bad code) or
  /// 429 (rate limited) for the caller to render.
  static Future<Map<String, dynamic>> phoneLogin({
    required String phone,
    required String code,
    String role = 'driver',
  }) async {
    _loginInProgress = true;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/phone-login'),
            headers: _jsonHeaders(),
            body: jsonEncode({'phone': phone, 'code': code, 'role': role}),
          )
          .timeout(const Duration(seconds: 15));

      final data = _parse(res);
      final token = data['access_token'] as String?;
      if (token == null) {
        throw ApiException(500, 'phone-login response missing access_token');
      }
      await _saveToken(token);
      if (data['refresh_token'] != null) {
        await _saveRefreshToken(data['refresh_token'] as String);
      }
      _cachedUser = data['user'] as Map<String, dynamic>?;
      debugPrint(
          '✅ phone-login ok — user ${data['user']?['id']} (new: ${data['is_new_user']})');
      return data;
    } finally {
      _loginInProgress = false;
    }
  }

  /// Email + OTP-code login — the "Find your account" recovery path.
  ///
  /// The backend verifies the code against the email-channel OTP store and
  /// logs the user in, returning `{ access_token, refresh_token, user }`.
  /// It NEVER creates an account — unknown email throws 404. Same
  /// [_loginInProgress] contract as [phoneLogin]: 401 = wrong code.
  static Future<Map<String, dynamic>> emailLogin({
    required String email,
    required String code,
    String role = 'rider',
  }) async {
    _loginInProgress = true;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/email-login'),
            headers: _jsonHeaders(),
            body: jsonEncode({'email': email, 'code': code, 'role': role}),
          )
          .timeout(const Duration(seconds: 15));

      final data = _parse(res);
      final token = data['access_token'] as String?;
      if (token == null) {
        throw ApiException(500, 'email-login response missing access_token');
      }
      await _saveToken(token);
      if (data['refresh_token'] != null) {
        await _saveRefreshToken(data['refresh_token'] as String);
      }
      _cachedUser = data['user'] as Map<String, dynamic>?;
      debugPrint('✅ email-login ok — user ${data['user']?['id']}');
      return data;
    } finally {
      _loginInProgress = false;
    }
  }

  /// Get the current user's profile (requires valid JWT).
  /// Returns user map or `null` if the token is invalid/expired.
  ///
  /// Uses 10s smart cache — profile data is non-critical and rarely changes
  /// within a single session. Cache is invalidated on profile updates.
  /// [fresh]: skip the 10 s answer cache — the panel just changed the
  /// profile and the copy from a moment ago is the old one.
  static Future<Map<String, dynamic>?> getMe({bool fresh = false}) async {
    final token = await getToken();
    if (token == null) return null;

    try {
      final res = await _cachedGet(
        Uri.parse('$_baseUrl/auth/me'),
        headers: _jsonHeaders(token),
        cacheTtl: const Duration(seconds: 10),
        useCache: !fresh,
      );
      if (res.statusCode == 200) return jsonDecode(res.body);
      // Auto-refresh on 401
      if (res.statusCode == 401) {
        final refreshed = await refreshAccessToken();
        if (refreshed == true) {
          final newToken = await getToken();
          final retry = await _cachedGet(
            Uri.parse('$_baseUrl/auth/me'),
            headers: _jsonHeaders(newToken),
            cacheTtl: const Duration(seconds: 10),
            useCache: true,
          );
          if (retry.statusCode == 200) return jsonDecode(retry.body);
        }
      }
      return null;
    } catch (e) {
      debugPrint('\u26a0\ufe0f  getMe failed (offline?): $e');
      return null;
    }
  }

  /// Fire-and-forget diag breadcrumb → server log (2026-10-11: a dead
  /// button on a user's phone becomes visible in the Railway logs without
  /// needing the device). Never throws, never blocks UI.
  static void logClientEvent(String event, [String detail = '']) {
    unawaited(() async {
      try {
        await http
            .post(
              Uri.parse('$_baseUrl/diag/client-event'),
              headers: _jsonHeaders(),
              body: jsonEncode({'event': event, 'detail': detail}),
            )
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }());
  }

  /// Boot gate for the dispatch-controlled force-update switch.
  ///
  /// Returns `{required: bool, storeUrl: String}` or `null` when the check
  /// couldn't run (offline, timeout, server down). `null` MUST be treated
  /// as "no update": the gate is fail-open so a backend blip never locks
  /// every user out of the app. The current build number rides along so the
  /// server lets users who ALREADY updated straight in.
  static Future<Map<String, dynamic>?> getAppUpdateStatus() async {
    if (kIsWeb) return null; // web has no store to send anyone to
    try {
      final platform = Platform.isIOS ? 'ios' : 'android';
      var build = 0;
      try {
        build =
            int.tryParse((await PackageInfo.fromPlatform()).buildNumber) ?? 0;
      } catch (_) {}
      // Role decides WHICH switch applies (2026-10-11: dispatch gates
      // drivers and riders independently). Unknown role = server gates on
      // either switch — a logged-out user on a forced build still updates.
      var role = '';
      try {
        role = await UserSession.getMode();
      } catch (_) {}
      final res = await http
          .get(
            Uri.parse(
                '$_baseUrl/app-update-status?platform=$platform&build=$build&role=$role'),
            headers: _jsonHeaders(),
          )
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      final storeUrl = (data['store_url'] as String?)?.trim();
      return {
        'required': data['update_required'] == true,
        // The maintenance kill page rides the same response (2026-10-11) —
        // missing the field here meant the page could NEVER show even with
        // the switch ON (user report: "la página de mantenimiento no
        // funciona cuando la activo").
        'maintenance': data['maintenance'] == true,
        'storeUrl': (storeUrl != null && storeUrl.isNotEmpty)
            ? storeUrl
            : Platform.isIOS
                ? 'https://apps.apple.com/app/id6760517086'
                : 'https://play.google.com/store/apps/details?id=com.cruiseinride.app',
      };
    } catch (e) {
      debugPrint('getAppUpdateStatus failed (fail-open): $e');
      return null;
    }
  }

  /// Whether the stored session token is still good.
  ///
  ///   * `true`  — the server accepted it.
  ///   * `false` — the server *rejected* it (401 and the refresh token
  ///     couldn't renew it, or there is no token at all). Only this
  ///     warrants signing the user out.
  ///   * `null`  — couldn't tell. Server error, timeout, no connectivity.
  ///
  /// The distinction matters: [getMe] collapses all three into `null`, so
  /// callers using it to validate a session log people out during any
  /// backend blip — including the seconds a Railway redeploy spends
  /// returning 502 while it swaps containers. A deploy must not sign
  /// anyone out.
  static Future<bool?> isTokenValid() async {
    final token = await getToken();
    if (token == null) return false;
    try {
      final res = await _client
          .get(Uri.parse('$_baseUrl/auth/me'), headers: _jsonHeaders(token))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) return true;
      if (res.statusCode == 401 || res.statusCode == 403) {
        // A request-level refusal (IP ban 403 "Access denied", skewed
        // clock, replayed nonce) is not a verdict on the token.
        if (!isSessionVerdict(res.statusCode, res.body)) return null;
        // Give the refresh token its chance before condemning the session.
        // The refresh itself is tri-state: `null` (timeout, 429, 5xx) is
        // NOT a verdict on the session — before 2026-10-29 it was read as
        // `false` and the splash signed the driver out in the background.
        final refreshed = await refreshAccessToken();
        if (refreshed == null) return null;
        if (!refreshed) return false;
        final newToken = await getToken();
        if (newToken == null) return false;
        final retry = await _client
            .get(Uri.parse('$_baseUrl/auth/me'),
                headers: _jsonHeaders(newToken))
            .timeout(const Duration(seconds: 8));
        if (retry.statusCode == 200) return true;
        if (retry.statusCode == 401 || retry.statusCode == 403) {
          return isSessionVerdict(retry.statusCode, retry.body) ? false : null;
        }
        return null; // refreshed fine, server then misbehaved — inconclusive
      }
      return null; // 5xx, 429, anything else — server's problem, not the token's
    } catch (e) {
      debugPrint('[Auth] Token validation inconclusive (offline/deploy?): $e');
      return null;
    }
  }

  /// Get dashboard data — combines user, verification, account status,
  /// active ride, etc. in a single request. Cached for 10s.
  static Map<String, dynamic>? _dashboardCache;
  static DateTime? _dashboardCacheTime;
  static const Duration _dashboardCacheTtl = Duration(seconds: 10);

  /// Exchange the app JWT for a Firebase custom token.
  ///
  /// Null when signed out or when the backend cannot mint (503) — the
  /// caller (FirebaseAuthRecovery) treats that as "no Firebase session
  /// today" and the app stays on its backend polling/SSE paths.
  static Future<String?> getFirebaseToken() async {
    final token = await getToken();
    if (token == null) return null;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/auth/firebase-token'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final t = body['token'] as String?;
      return (t != null && t.isNotEmpty) ? t : null;
    } catch (e) {
      debugPrint('[ApiService] getFirebaseToken failed: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> getDashboard() async {
    // Return cache if fresh
    if (_dashboardCache != null && _dashboardCacheTime != null) {
      if (DateTime.now().difference(_dashboardCacheTime!) <
          _dashboardCacheTtl) {
        return _dashboardCache;
      }
    }

    final token = await getToken();
    if (token == null) return null;

    try {
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/auth/dashboard'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        _dashboardCache = jsonDecode(res.body);
        _dashboardCacheTime = DateTime.now();
        return _dashboardCache;
      }
      _signal401(res);
      return null;
    } catch (e) {
      debugPrint('\u26a0\ufe0f  getDashboard failed: $e');
      return _dashboardCache; // Return stale cache on error
    }
  }

  static void clearDashboardCache() {
    _dashboardCache = null;
    _dashboardCacheTime = null;
  }

  /// Update profile fields (e.g. photo_url, first_name, …).
  static Future<Map<String, dynamic>> updateMe(
    Map<String, dynamic> updates,
  ) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');

    final res = await _client
        .patch(
          Uri.parse('$_baseUrl/auth/me'),
          headers: _jsonHeaders(token),
          body: jsonEncode(updates),
        )
        .timeout(const Duration(seconds: 10));
    final data = _parse(res);
    // Update cached user so subsequent reads see the fresh data
    _cachedUser = data;
    return data;
  }

  /// Mail a six-digit code to the signed-in user's own address.
  ///
  /// Returns the masked address it went to, so the screen can say where to
  /// look without the app having to trust its own cached copy of the email.
  static Future<String> sendPasswordResetCode() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/password-reset/send-code'),
          headers: _jsonHeaders(token),
        )
        // Longer than the usual 10s: this waits on an SMTP round trip.
        .timeout(const Duration(seconds: 25));
    final data = _parse(res);
    return (data['email'] as String?) ?? '';
  }

  /// Set a new password using the code that was mailed.
  ///
  /// Throws [ApiException] with the server's own message for a wrong or
  /// expired code, and for a password that fails the strength rules — all
  /// of those are worth showing verbatim.
  static Future<void> confirmPasswordReset({
    required String code,
    required String newPassword,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/password-reset/confirm'),
          headers: _jsonHeaders(token),
          body: jsonEncode({'code': code, 'new_password': newPassword}),
        )
        .timeout(const Duration(seconds: 15));
    _parse(res);
  }

  /// Public (signed-out) forgot-password: send a six-digit code to the
  /// email or phone the identifier belongs to.
  ///
  /// Returns `{status, method: "email"|"sms"|"none", masked}` — "none" is
  /// the anti-enumeration answer for an identifier with no account, and the
  /// screen decides how much to say. Longer timeout: waits on SMTP/Twilio.
  static Future<Map<String, dynamic>> sendPasswordResetCodePublic(
    String identifier,
  ) async {
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/password-reset/send-code-public'),
          headers: _jsonHeaders(),
          body: jsonEncode({'identifier': identifier}),
        )
        .timeout(const Duration(seconds: 25));
    return _parse(res);
  }

  /// Check a reset code without spending it, so the app can say "that code
  /// is not right" on the screen where it was typed instead of two screens
  /// later, under the new password.
  ///
  /// Throws [ApiException] carrying the server's own sentence. A wrong code
  /// costs an attempt here exactly as it would at confirm time.
  static Future<void> verifyPasswordResetCodePublic({
    required String identifier,
    required String code,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/password-reset/verify-code-public'),
          headers: _jsonHeaders(),
          body: jsonEncode({'identifier': identifier, 'code': code}),
        )
        .timeout(const Duration(seconds: 15));
    _parse(res);
  }

  /// Public counterpart of [confirmPasswordReset]: set a new password with
  /// the code that was emailed or texted. Throws [ApiException] with the
  /// server's own message for wrong/expired codes and weak passwords.
  static Future<void> confirmPasswordResetPublic({
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/password-reset/confirm-public'),
          headers: _jsonHeaders(),
          body: jsonEncode({
            'identifier': identifier,
            'code': code,
            'new_password': newPassword,
          }),
        )
        .timeout(const Duration(seconds: 15));
    _parse(res);
  }

  static Future<void> deleteAccount() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .delete(Uri.parse('$_baseUrl/auth/me'), headers: _jsonHeaders(token))
        .timeout(const Duration(seconds: 10));
    _parse(res);
    _cachedUser = null;
  }

  static Future<bool> updateRiderPresence({
    required bool active,
    double? lat,
    double? lng,
  }) async {
    final headers = await _authHeaders();
    if (!headers.containsKey('Authorization')) return false;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/riders/presence'),
            headers: headers,
            body: jsonEncode({
              'active': active,
              if (active && lat != null && lng != null) ...{
                'lat': lat,
                'lng': lng,
              },
            }),
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (error) {
      debugPrint('[ApiService] rider presence failed: ${error.runtimeType}');
      return false;
    }
  }

  /// The rider typed a pickup (`step: 'pickup'`) or a dropoff
  /// (`step: 'dropoff'`): their heat moves to [lat]/[lng] — the pickup — on
  /// the drivers' map (owner 2026-11-05, heat zones). Best-effort.
  ///
  /// [address] is the pickup text the rider sees; with `step: 'dropoff'`
  /// the chosen dropoff rides along ([dropoffLat]/[dropoffLng] both or
  /// neither, [dropoffAddress]) so the live "booking now" list on the panel
  /// shows where they are going. [when] ('now' / 'scheduled') and the
  /// reservation's [scheduledAt] tell the panel which one it is.
  /// Null keys are left out, never sent as null.
  static Future<bool> reportTripIntent({
    required String step,
    required double lat,
    required double lng,
    String? address,
    double? dropoffLat,
    double? dropoffLng,
    String? dropoffAddress,
    String? when,
    DateTime? scheduledAt,
  }) async {
    final headers = await _authHeaders();
    if (!headers.containsKey('Authorization')) return false;
    final withDropoff = step == 'dropoff';
    // Now or a reservation (owner 2026-11-15); the time only with 'scheduled'.
    final whenValue = (when == 'now' || when == 'scheduled') ? when : null;
    final hasDropoffPoint = withDropoff &&
        dropoffLat != null &&
        dropoffLng != null &&
        dropoffLat.isFinite &&
        dropoffLng.isFinite;
    final pickupText = _intentText(address);
    final dropoffText = withDropoff ? _intentText(dropoffAddress) : null;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/demand/intent'),
            headers: headers,
            body: jsonEncode({
              'step': step,
              'lat': lat,
              'lng': lng,
              if (pickupText != null) 'address': pickupText,
              if (hasDropoffPoint) ...{
                'dropoff_lat': dropoffLat,
                'dropoff_lng': dropoffLng,
              },
              if (dropoffText != null) 'dropoff_address': dropoffText,
              if (whenValue != null) 'when': whenValue,
              if (whenValue == 'scheduled' && scheduledAt != null)
                'scheduled_at': scheduledAt.toUtc().toIso8601String(),
            }),
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (error) {
      debugPrint('[ApiService] trip intent failed: ${error.runtimeType}');
      return false;
    }
  }

  /// An address for /demand/intent: trimmed, empty = none, at most 300
  /// characters (the server's limit).
  static String? _intentText(String? text) {
    final t = text?.trim() ?? '';
    if (t.isEmpty) return null;
    return t.length > 300 ? t.substring(0, 300) : t;
  }

  /// The rider is typing in the pickup or the dropoff search field
  /// ([field] `'pickup'` / `'dropoff'`): the panel's live list shows them
  /// as "typing an address". Fire-and-forget — the caller throttles it
  /// (RiderHeatReporter.typing) and no failure ever reaches the rider.
  static Future<bool> reportTyping({required String field}) async {
    final headers = await _authHeaders();
    if (!headers.containsKey('Authorization')) return false;
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/demand/typing'),
            headers: headers,
            body: jsonEncode({'field': field}),
          )
          .timeout(const Duration(seconds: 5));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (error) {
      debugPrint('[ApiService] typing signal failed: ${error.runtimeType}');
      return false;
    }
  }

  /// The heat cells, when the driver's Firestore listen is down — the raw
  /// `cells` list (`[{lat, lng, w}]`), or null on any failure.
  static Future<List<dynamic>?> getRiderHeat() async {
    final headers = await _authHeaders();
    if (!headers.containsKey('Authorization')) return null;
    try {
      final res = await _client
          .get(Uri.parse('$_baseUrl/zones/heat'), headers: headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = jsonDecode(res.body);
      return body is Map && body['cells'] is List
          ? body['cells'] as List
          : null;
    } catch (error) {
      debugPrint('[ApiService] rider heat failed: ${error.runtimeType}');
      return null;
    }
  }

  /// Mark user as offline (called when app goes to background).
  static Future<void> goOffline() async {
    final token = await getToken();
    if (token == null) return;
    try {
      await _client
          .post(
            Uri.parse('$_baseUrl/auth/offline'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Best-effort, don't block app lifecycle
    }
  }

  // ═══════════════════════════════════════════════════════
  //  SUPPORT CHAT
  // ═══════════════════════════════════════════════════════

  /// Create or get existing open support chat.
  /// Uses retry logic to survive transient failures.
  /// Open the user's support chat.
  ///
  /// [fresh] closes whatever chat is still open for this user and starts an
  /// empty one. The caller decides when that is right — the trip screen does
  /// it once per trip; the menu never does, so "resume where I left off"
  /// still works from there.
  static Future<Map<String, dynamic>> createSupportChat({
    String subject = '',
    String locale = 'en',
    bool fresh = false,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _withRetry(
      () => _client
          .post(
            Uri.parse('$_baseUrl/support/chats'),
            headers: _jsonHeaders(token),
            body: jsonEncode({
              'subject': subject,
              'locale': locale,
              if (fresh) 'fresh': true,
            }),
          )
          .timeout(const Duration(seconds: 12)),
      maxAttempts: 3,
    );
    return _parse(res);
  }

  /// Submit a bug report from the driver menu Bug Reporter screen.
  /// The backend posts it into the user's support chat and emails the owner.
  static Future<Map<String, dynamic>> submitBugReport({
    required String category,
    required String description,
    String platform = '',
    String appVersion = '',
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _withRetry(
      () => _client
          .post(
            Uri.parse('$_baseUrl/support/bug-report'),
            headers: _jsonHeaders(token),
            body: jsonEncode({
              'category': category,
              'description': description,
              'platform': platform,
              'app_version': appVersion,
            }),
          )
          .timeout(const Duration(seconds: 12)),
      maxAttempts: 2,
    );
    return _parse(res);
  }

  /// List all support chats for the current user.
  static Future<List<Map<String, dynamic>>> getSupportChats() async {
    final token = await getToken();
    if (token == null) return [];
    final res = await _withRetry(
      () => _client
          .get(Uri.parse('$_baseUrl/support/chats'),
              headers: _jsonHeaders(token))
          .timeout(const Duration(seconds: 10)),
      maxAttempts: 2,
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final data = jsonDecode(res.body);
      if (data is List) return List<Map<String, dynamic>>.from(data);
    }
    return [];
  }

  /// Get support chat messages.
  static Future<List<dynamic>> getSupportMessages(int chatId) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _withRetry(
      () => _client
          .get(
            Uri.parse('$_baseUrl/support/chats/$chatId/messages'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 10)),
      maxAttempts: 2,
    );
    final data = _parse(res);
    final list = data['data'];
    return list is List ? List<dynamic>.from(list) : [];
  }

  /// Send a support chat message.
  /// Uses retry logic so messages are not lost on transient failures.
  /// Attach a photo or a PDF to a support chat.
  ///
  /// Multipart, not base64-in-JSON: base64 inflates the body by a third and
  /// the backend already speaks multipart for driver documents.
  ///
  /// [filename] matters — the server sniffs the real type from the bytes, but
  /// the extension is what the chat bubble reads to decide between showing an
  /// image and showing a document chip.
  static Future<Map<String, dynamic>> sendSupportAttachment({
    required int chatId,
    required String path,
    required String filename,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$_baseUrl/support/chats/$chatId/attachments'),
    );
    // Copy auth headers but skip content-type — MultipartRequest writes its
    // own, with the boundary. Same handling as the driver document upload.
    _jsonHeaders(token).forEach((k, v) {
      if (k.toLowerCase() != 'content-type') req.headers[k] = v;
    });
    req.files.add(await http.MultipartFile.fromPath(
      'file',
      path,
      filename: filename,
    ));
    // Longer than a text send: this is bytes over a driver's mobile signal.
    final streamed = await req.send().timeout(const Duration(seconds: 45));
    final res = await http.Response.fromStream(streamed);
    return _parse(res);
  }

  /// A recorded voice note (AAC/m4a) → POST /support/chats/{id}/voice
  /// (owner 2026-12-14, CLAUDE.md #132e). The server sniffs the bytes,
  /// reads the length (≤ 120 s, ≤ 5 MB), transcribes it and answers the
  /// message dict with `voice` {url, duration, transcript} — the bubble
  /// reads it as is. [seconds] is the app's own measure, used only when
  /// the file does not say.
  ///
  /// Like the attachment upload: multipart, 45 s+ for bytes over a mobile
  /// signal, never retried (a retry could post the note twice). It checks
  /// the circuit breaker first (rule 7: an open breaker fails fast without
  /// touching the network) but does not feed it, as the attachment upload
  /// does not: a slow upload must not open the breaker that status,
  /// location and accept go through.
  static Future<Map<String, dynamic>> sendSupportVoice({
    required int chatId,
    required String path,
    double? seconds,
  }) async {
    final res = await _postSupportVoice('/support/chats/$chatId/voice',
        path: path, seconds: seconds);
    return _parse(res);
  }

  /// "Pasar a texto": POST /support/chats/{id}/voice/transcribe. Same file
  /// and checks as [sendSupportVoice], but the server stores and sends
  /// nothing — the text goes into the field for the person to fix.
  static Future<({String transcript, double? duration})>
      transcribeSupportVoice({
    required int chatId,
    required String path,
    double? seconds,
  }) async {
    final res = await _postSupportVoice(
        '/support/chats/$chatId/voice/transcribe',
        path: path,
        seconds: seconds);
    final data = _parse(res);
    final d = data['duration'];
    return (
      transcript: (data['transcript'] ?? '').toString(),
      duration: d is num ? d.toDouble() : null,
    );
  }

  static Future<http.Response> _postSupportVoice(
    String endpoint, {
    required String path,
    double? seconds,
  }) async {
    if (!_breaker.allowRequest()) {
      throw _CircuitOpenException(endpoint);
    }
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final req = http.MultipartRequest('POST', Uri.parse('$_baseUrl$endpoint'));
    // Auth headers without content-type: MultipartRequest writes its own,
    // with the boundary (same as sendSupportAttachment).
    _jsonHeaders(token).forEach((k, v) {
      if (k.toLowerCase() != 'content-type') req.headers[k] = v;
    });
    if (seconds != null && seconds > 0) {
      req.fields['duration'] = seconds.toStringAsFixed(1);
    }
    req.files.add(await http.MultipartFile.fromPath(
      'file',
      path,
      filename: 'voice.m4a',
    ));
    // Upload + the server's transcription (a few seconds) on mobile data.
    final streamed = await req.send().timeout(const Duration(seconds: 60));
    return http.Response.fromStream(streamed);
  }

  static Future<Map<String, dynamic>> sendSupportMessage(
    int chatId,
    String message,
  ) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _withRetry(
      () => _client
          .post(
            Uri.parse('$_baseUrl/support/chats/$chatId/messages'),
            headers: _jsonHeaders(token),
            body: jsonEncode({'message': message}),
          )
          .timeout(const Duration(seconds: 12)),
      maxAttempts: 3,
    );
    return _parse(res);
  }

  /// Close a support chat (user-facing).
  static Future<void> closeSupportChat(int chatId) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    await _withRetry(
      () => _client
          .patch(
            Uri.parse('$_baseUrl/support/chats/$chatId/close-user'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 10)),
      maxAttempts: 2,
    );
  }

  /// Set typing status for a support chat.
  static Future<void> setSupportTypingStatus(int chatId, bool typing) async {
    final token = await getToken();
    if (token == null) return;
    try {
      await _client
          .post(
            Uri.parse('$_baseUrl/support/chats/$chatId/typing'),
            headers: _jsonHeaders(token),
            body: jsonEncode({'typing': typing}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Non-critical — ignore errors
    }
  }

  /// Whether a human dispatch agent is typing in this chat right now
  /// (written by the panel through the backend). Non-critical: any failure
  /// reads as "not typing".
  static Future<bool> getSupportTyping(int chatId) async {
    final token = await getToken();
    if (token == null) return false;
    try {
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/support/chats/$chatId/typing'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 5));
      final data = _parse(res);
      return data['dispatch_typing'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Get the support voice call phone number.
  static Future<String?> getSupportPhoneNumber() async {
    try {
      final res = await _client
          .get(Uri.parse('$_baseUrl/voice/phone-number'))
          .timeout(const Duration(seconds: 10));
      final data = _parse(res);
      final phone = data['phone_number'] as String?;
      return (phone != null && phone.isNotEmpty) ? phone : null;
    } catch (_) {
      return null;
    }
  }

  /// Get a masked contact (Twilio bridge number + short-lived extension) for
  /// calling the counterparty of [tripId] without exposing real phone numbers.
  /// [role] is the CALLER's role: 'rider' or 'driver'.
  /// Returns {'phone_number': ..., 'extension': ..., 'expires_in': ...} on
  /// success, or a map with 'error' set on failure.
  static Future<Map<String, dynamic>> getMaskedContact(
    int tripId, {
    required String role,
  }) async {
    final h = await _authHeaders();
    try {
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/trips/$tripId/masked-contact?role=$role'),
            headers: h,
          )
          .timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic>) return body;
        return {'error': 'unexpected_body'};
      }
      debugPrint(
        '[ApiService] getMaskedContact($tripId) status=${res.statusCode}',
      );
      return {'error': 'http_${res.statusCode}'};
    } catch (e) {
      debugPrint('[ApiService] getMaskedContact($tripId) exception: $e');
      return {'error': 'exception'};
    }
  }

  /// Callback calling ("we call you"): ask the backend to ring the caller's
  /// registered phone via Twilio and bridge to the counterparty on answer.
  /// [role] is the CALLER's role: 'rider' or 'driver'.
  /// Returns true when the call was placed. Replaces the old
  /// `tel:proxy,,,extension` dialer flow (ugly raw dial string on iOS).
  static Future<bool> startCallbackCall(
    int tripId, {
    required String role,
  }) async {
    final h = await _authHeaders();
    try {
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/trips/$tripId/callback-call?role=$role'),
            headers: h,
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) return true;
      debugPrint(
        '[ApiService] startCallbackCall($tripId) status=${res.statusCode}',
      );
      return false;
    } catch (e) {
      debugPrint('[ApiService] startCallbackCall($tripId) exception: $e');
      return false;
    }
  }

  /// Submit identity verification for dispatch review.
  /// [idOcrText] is the full OCR text read off the ID at capture — the
  /// backend matches the document name against the account name.
  static Future<Map<String, dynamic>> submitVerification(
    Map<String, dynamic> data, {
    String? idOcrText,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/verify-request'),
          headers: _jsonHeaders(token),
          body: jsonEncode({
            ...data,
            if (idOcrText != null && idOcrText.isNotEmpty)
              'id_ocr_text': idOcrText,
          }),
        )
        .timeout(const Duration(seconds: 60));
    return _parse(res);
  }

  /// Check verification status (dispatch may have approved/rejected).
  static Future<Map<String, dynamic>> getVerificationStatus() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    // NEVER cache verification status — it determines if user can use the app
    final res = await _client
        .get(Uri.parse('$_baseUrl/auth/verification-status'),
            headers: _jsonHeaders(token))
        .timeout(const Duration(seconds: 5));
    return _parse(res);
  }

  /// Driver approval status from dispatch (pending/approved/rejected).
  static Future<Map<String, dynamic>> getDriverApprovalStatus() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    // NEVER cache approval status — it determines if driver can go online
    final res = await _client
        .get(Uri.parse('$_baseUrl/auth/driver-approval-status'),
            headers: _jsonHeaders(token))
        .timeout(const Duration(seconds: 5));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  DRIVER  ONBOARDING  ITEMS  (Lyft-style to-do flow)
  // ═══════════════════════════════════════════════════════

  /// Get the status of every onboarding item for the current driver.
  /// Shape: `{"items": {"plate"|"ssn"|"license"|"photo"|"background"|"vehicle":
  ///   {"status": "pending"|"submitted"|"approved"|"rejected", "reason": str|null}}}`
  static Future<Map<String, dynamic>> getOnboardingItems() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/auth/onboarding-items'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  static Future<Map<String, dynamic>> _postOnboardingItem(
    String item,
    Map<String, dynamic> body,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/onboarding-items/$item'),
          headers: h,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  static Future<Map<String, dynamic>> submitOnboardingPlate({
    required String plate,
    required String state,
  }) =>
      _postOnboardingItem('plate', {'plate': plate, 'state': state});

  static Future<Map<String, dynamic>> submitOnboardingSsn({
    required String ssn,
  }) =>
      _postOnboardingItem('ssn', {'ssn': ssn});

  static Future<Map<String, dynamic>> submitOnboardingVehicle({
    required int year,
    required String make,
    required String model,
    required String color,
    required int seats,
    required int seatbelts,
  }) =>
      _postOnboardingItem('vehicle', {
        'year': year,
        'make': make,
        'model': model,
        'color': color,
        'seats': seats,
        'seatbelts': seatbelts,
      });

  static Future<Map<String, dynamic>> submitOnboardingBackground() =>
      _postOnboardingItem('background', {'accepted': true});

  /// Mirror an uploaded document URL (registration / insurance / inspection)
  /// onto the user column the GET derives from and mark the item submitted.
  static Future<Map<String, dynamic>> submitOnboardingDoc({
    required String item,
    required String url,
  }) =>
      _postOnboardingItem('$item/doc', {'url': url});

  /// Mark an onboarding item for resubmission (rejected/stale data) —
  /// returns the item to `pending` so the capture flow can replace it.
  static Future<Map<String, dynamic>> resubmitOnboardingItem(
    String item,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/onboarding-items/$item/resubmit'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Check account status (dispatch may have blocked/deleted).
  /// NEVER cached — this is critical security data.
  static Future<String> getAccountStatus() async {
    final token = await getToken();
    if (token == null) return 'unknown';
    // No cache — always hit backend fresh for account status
    final res = await _client
        .get(Uri.parse('$_baseUrl/auth/account-status'),
            headers: _jsonHeaders(token))
        .timeout(const Duration(seconds: 4));
    if (res.statusCode == 401 ||
        res.statusCode == 403 ||
        res.statusCode == 404) {
      dynamic body;
      try {
        body = jsonDecode(res.body);
      } on FormatException {
        body = null;
      }
      final detail = body is Map ? body['detail']?.toString() : null;
      if (detail == 'User not found') return 'deleted';
      if (res.statusCode == 403 &&
          detail != null &&
          detail.startsWith('account_')) {
        return detail;
      }
    }
    // Handle 401 gracefully
    if (res.statusCode == 401) {
      if (!isSessionVerdict(401, res.body)) return 'unknown';
      final refreshed = await refreshAccessToken();
      if (refreshed == false) {
        // Refresh token rejected or missing — the session is over. This
        // path used to return 'unknown' and leave the driver home polling
        // 401s forever (Android 747, 2026-10-29).
        await _endSession();
        return 'unknown';
      }
      if (refreshed == true) {
        final newToken = await getToken();
        final retry = await _client
            .get(Uri.parse('$_baseUrl/auth/account-status'),
                headers: _jsonHeaders(newToken))
            .timeout(const Duration(seconds: 4));
        if (retry.statusCode == 200) {
          final d = jsonDecode(retry.body);
          return (d is Map ? d['status'] as String? : null) ?? 'unknown';
        }
      }
      return 'unknown';
    }
    if (res.statusCode >= 500) {
      return 'unknown';
    }
    if (res.statusCode == 200) {
      final d = jsonDecode(res.body);
      return (d is Map ? d['status'] as String? : null) ?? 'unknown';
    }
    return 'unknown';
  }

  // ═══════════════════════════════════════════════════════
  //  PHOTO  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Upload a profile photo to Firebase Storage (permanent URL).
  /// Falls back to base64 backend upload if Firebase Storage fails.
  static Future<String> uploadPhoto(String filePath) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');

    // Primary: Firebase Storage — permanent URL, survives server restarts
    try {
      final me = await getMe();
      final userId = int.tryParse(me?['id']?.toString() ?? '') ?? 0;
      final role = (me?['role']?.toString() ?? '').toLowerCase();
      // /auth/me failed (null on 401/502/timeout): we do not know whose
      // photo this is. Never guess id 0 / "rider" — that path is shared by
      // everyone who hits this, and the last upload wins. Use the server
      // upload below, which identifies the user from the token.
      if (userId <= 0 || (role != 'rider' && role != 'driver')) {
        throw StateError('owner unknown — server upload instead');
      }
      final userUid =
          FirebaseAuth.instance.currentUser?.uid ?? userId.toString();
      final url = await FirebaseStorageService.uploadProfilePhoto(
          filePath, userId, role);

      // Update Firestore so Dispatch shows the photo immediately
      unawaited(
        FirebaseStorageService.updateFirestorePhotoUrl(userId, url, role),
      );

      // Also update Firebase Auth photoURL for cross-device consistency
      unawaited(Future(() async {
        try {
          await FirebaseAuth.instance.currentUser?.updatePhotoURL(url);
        } catch (_) {}
      }));

      // Sync URL back to backend DB so /auth/me returns the correct photo_url
      // MUST await — fire-and-forget causes race conditions where photo_url stays NULL
      try {
        await _syncPhotoUrlToBackend(url, token);
      } catch (_) {
        debugPrint('[ApiService] photo sync to backend failed, retrying...');
        unawaited(
            _syncPhotoUrlToBackend(url, token)); // one retry, fire-and-forget
      }

      // Save to all 4 tiers: SharedPreferences, Firebase Auth, Firestore, Storage
      // This ensures photos survive logouts, app updates, and device changes
      // Include role to prevent rider/driver photo cross-contamination
      unawaited(PhotoRecoveryService.savePhotoEveryWhere(userUid, role, url));

      // Legacy: also save through UserSession
      unawaited(UserSession.savePhotoUrl(url));

      return url;
    } catch (e) {
      debugPrint(
          '[ApiService] Firebase Storage upload failed, using backend: $e');
    }

    // Fallback: base64 upload to backend
    final bytes = await File(filePath).readAsBytes();
    final b64 = base64Encode(bytes);
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/photo'),
          headers: _jsonHeaders(token),
          body: jsonEncode({'photo': b64}),
        )
        .timeout(const Duration(seconds: 30));
    final data = _parse(res);
    return data['photo_url'] as String? ?? '';
  }

  /// Notify the backend of a Firebase Storage photo URL so the DB stays in sync.
  /// Rethrows on failure so callers can decide to retry.
  static Future<void> _syncPhotoUrlToBackend(String url, String token) async {
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/auth/photo-url'),
          headers: _jsonHeaders(token),
          body: jsonEncode({'photo_url': url}),
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode >= 400) {
      throw Exception('Backend photo sync returned ${response.statusCode}');
    }
  }

  /// Download a profile photo from the server and save to local file.
  /// [photoUrl] may be a relative path like "/photos/user_1.jpg" or a full URL
  /// like "https://firebasestorage.googleapis.com/...".
  /// Returns the local file path, or empty string on failure.
  static Future<String> downloadPhoto(String photoUrl) async {
    try {
      final url = photoUrl.startsWith('http') ? photoUrl : '$_baseUrl$photoUrl';
      final res = await _client
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return '';
      final dir = await getApplicationDocumentsDirectory();
      // Use Uri.parse so pathSegments strips query params automatically,
      // then URL-decode (handles Firebase Storage %2F-encoded paths).
      final segments = Uri.parse(url).pathSegments;
      String rawName = segments.isNotEmpty ? segments.last : 'profile_photo';
      rawName = Uri.decodeComponent(rawName);
      // Sanitize: keep only safe filename chars (alphanumeric, dot, underscore, hyphen)
      final safeName = rawName.replaceAll(RegExp(r'[^\w.\-]'), '_');
      final ext = safeName.toLowerCase().endsWith('.png') ? 'png' : 'jpg';
      final filename = safeName.isNotEmpty ? safeName : 'profile_photo.$ext';
      final file = File('${dir.path}/$filename');
      await file.writeAsBytes(res.bodyBytes);
      return file.path;
    } catch (e) {
      debugPrint('[ApiService] downloadPhoto failed: $e');
      return '';
    }
  }

  // ═══════════════════════════════════════════════════════
  //  RIDER PRICING
  // ═══════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> createRideQuote(
    Map<String, dynamic> body,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/pricing/quote'),
          headers: h,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  static Future<Map<String, dynamic>> getPricingRevision() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/pricing/revision'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  static Future<Map<String, dynamic>> getMyPromotions() async {
    final h = await _authHeaders();
    // amounts=true: this build titles a dollars-off grant "$10 OFF"; older
    // builds don't ask and the server leaves it out (they'd print "0% OFF").
    final res = await _client
        .get(Uri.parse('$_baseUrl/promotions/me?amounts=true'), headers: h)
        .timeout(const Duration(seconds: 12));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  TRIP  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Rider creates a new trip request.
  /// Returns the created trip (status: requested or scheduled).
  static Future<Map<String, dynamic>> createTrip({
    required int riderId,
    required String pickupAddress,
    required String dropoffAddress,
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    double? fare,
    String? vehicleType,
    DateTime? scheduledAt,
    bool isAirport = false,
    String? airportCode,
    String? terminal,
    String? pickupZone,
    String? notes,
    String? paymentIntentId,
    String? quoteId,
    bool meetInside = false,
    // Booking-time stop ("+"): the backend folds them into trips.stops.
    double? stopLat,
    double? stopLng,
    String? stopAddress,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips'),
          headers: h,
          body: jsonEncode({
            'rider_id': riderId,
            'pickup_address': pickupAddress,
            'dropoff_address': dropoffAddress,
            'pickup_lat': pickupLat,
            'pickup_lng': pickupLng,
            'dropoff_lat': dropoffLat,
            'dropoff_lng': dropoffLng,
            if (fare != null) 'fare': fare,
            if (vehicleType != null) 'vehicle_type': vehicleType,
            if (scheduledAt != null)
              'scheduled_at': scheduledAt.toUtc().toIso8601String(),
            'is_airport': isAirport,
            'meet_inside': meetInside,
            if (quoteId != null) 'quote_id': quoteId,
            if (airportCode != null) 'airport_code': airportCode,
            if (terminal != null) 'terminal': terminal,
            if (pickupZone != null) 'pickup_zone': pickupZone,
            if (notes != null) 'notes': notes,
            if (paymentIntentId != null)
              'stripe_payment_intent_id': paymentIntentId,
            if (stopLat != null && stopLng != null) ...{
              'stop_lat': stopLat,
              'stop_lng': stopLng,
              if (stopAddress != null) 'stop_address': stopAddress,
            },
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Get scheduled trips for a rider.
  static Future<List<Map<String, dynamic>>> getScheduledTrips(
    int riderId,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/trips/scheduled/rider/$riderId'), headers: h)
        // 8 s was tighter than a cold start. The first request after a deploy
        // hits a container that is still waking up, and this screen answered
        // that with an error and a Retry button — for a list that was on its
        // way. Long enough to cover the wake-up, short enough that a genuinely
        // dead server is still reported rather than hung on.
        .timeout(const Duration(seconds: 20));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    throw ApiException(res.statusCode, 'Failed to load scheduled trips');
  }

  /// Get scheduled trips assigned to a driver.
  static Future<List<Map<String, dynamic>>> getDriverScheduledTrips(
    int driverId,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/trips/scheduled/driver/$driverId'),
          headers: h,
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      // scheduled_at here is the pickup's wall clock (for builds <= 750,
      // which print it as-is); the real instant is scheduled_at_utc.
      return list.cast<Map<String, dynamic>>().map((t) {
        final utc = t['scheduled_at_utc'];
        return utc == null ? t : {...t, 'scheduled_at': utc};
      }).toList();
    }
    throw ApiException(res.statusCode, 'Failed to load scheduled trips');
  }

  // ── Scheduled rides marketplace ──────────────────────────────

  /// Get available scheduled rides that the driver can claim.
  static Future<List<Map<String, dynamic>>> getAvailableScheduledTrips({
    double lat = 0,
    double lng = 0,
    double radiusKm = 50,
    double? minLat,
    double? minLng,
    double? maxLat,
    double? maxLng,
  }) async {
    final h = await _authHeaders();
    var qs = 'lat=$lat&lng=$lng&radius_km=$radiusKm';
    // "Search this area": all four or none — a partial bbox is a client bug.
    if (minLat != null && minLng != null && maxLat != null && maxLng != null) {
      qs += '&min_lat=$minLat&min_lng=$minLng&max_lat=$maxLat&max_lng=$maxLng';
    }
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/scheduled-trips/available?$qs'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    _signal401(res);
    throw ApiException(res.statusCode, 'Failed to load scheduled trips');
  }

  /// Driver claims a scheduled ride from the marketplace.
  static Future<Map<String, dynamic>> claimScheduledTrip(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/scheduled-trips/$tripId/claim'), headers: h)
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Check if driver has an active scheduled ride (called on app open).
  static Future<Map<String, dynamic>> getActiveScheduledTrip() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/driver/active-scheduled-trip'), headers: h)
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Start a scheduled ride (transitions to driver_en_route).
  static Future<Map<String, dynamic>> startScheduledTrip(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/scheduled-trips/$tripId/start'), headers: h)
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  /// Driver drops a previously-claimed scheduled ride.
  static Future<Map<String, dynamic>> cancelScheduledTrip(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/scheduled-trips/$tripId/cancel'), headers: h)
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Cancel a trip (scheduled or active). [cancelReason] is the machine
  /// string picked in the cancel-reasons sheet (optional — stored for the
  /// audit trail when present).
  ///
  /// [quoteToken] is the `token` of [cancelQuote]: with it the server charges
  /// exactly the amount the dialog showed (owner 2026-12-25). Without it the
  /// server keeps the flat fee of the older dialog.
  static Future<Map<String, dynamic>> cancelTrip(int tripId,
      {String? cancelReason, String? quoteToken}) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final body = <String, dynamic>{
      if (cancelReason != null) 'cancel_reason': cancelReason,
      if (quoteToken != null) 'quote_token': quoteToken,
    };
    final res = await _client
        .post(Uri.parse('$_baseUrl/trips/$tripId/cancel'),
            headers: h, body: body.isEmpty ? null : jsonEncode(body))
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// What cancelling this trip costs right now (owner 2026-12-25): the road
  /// the driver has driven towards the pickup, 60 % of the price on a VIP
  /// whose driver already waits, the full price aboard. `{fee, rule, miles,
  /// minutes, free_seconds_left, token}`; the driver also gets `driver_gets`
  /// and, at the pickup, `no_show_fee` / `no_show_driver_gets`.
  static Future<Map<String, dynamic>> cancelQuote(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/trips/$tripId/cancel-quote'), headers: h)
        .timeout(const Duration(seconds: 6));
    return _parse(res);
  }

  /// The rider sets (empty = removes) the note the driver reads, until the
  /// pickup — a reservation's page (owner 2026-12-11). The server keeps the
  /// booking's own lines (`Stop:`, `Flight:`…) and answers `{note, notes}`.
  static Future<Map<String, dynamic>> setRiderNote(
      int tripId, String note) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final res = await _client
        .put(Uri.parse('$_baseUrl/trips/$tripId/rider-note'),
            headers: h, body: jsonEncode({'note': note}))
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Driver cancels an accepted trip BEFORE pickup — no dispatch approval.
  /// Requires a [reason]; optional [lat]/[lng] for the audit trail.
  /// Returns `{status, trip_id, rematch, rematch_offer_id, rematch_driver_id}`.
  static Future<Map<String, dynamic>> driverCancelTrip({
    required int tripId,
    required String reason,
    double? lat,
    double? lng,
  }) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/driver-cancel'),
          headers: h,
          body: jsonEncode({
            'reason': reason,
            if (lat != null) 'lat': lat,
            if (lng != null) 'lng': lng,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Request cancellation via an action request (rider / driver cannot
  /// directly cancel once a driver is assigned — dispatch must approve).
  /// Returns `{ok, action_request_id, message}`.
  static Future<Map<String, dynamic>> requestTripCancel({
    required int tripId,
    String reason = '',
    String urgency = 'normal',
  }) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/request-cancel'),
          headers: h,
          body: jsonEncode({'reason': reason, 'urgency': urgency}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Driver releases a previously-accepted scheduled ride back to the
  /// marketplace. Only allowed before the driver has started the pickup.
  static Future<Map<String, dynamic>> dropScheduledTrip(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/scheduled-trips/$tripId/drop'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Get a trip by ID (for polling status). [riderStats] adds the rider's
  /// completed rides, rating, days on Cruise and verified flag — the
  /// driver's navigation asks once when the trip opens, never in the poll.
  static Future<Map<String, dynamic>> getTrip(int tripId,
      {bool riderStats = false}) async {
    final h = await _authHeaders();
    final q = riderStats ? '?rider_stats=true' : '';
    final res = await _client
        .get(Uri.parse('$_baseUrl/trips/$tripId$q'), headers: h)
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Unread support messages (last 12 h, open chats) and the chat that has
  /// the newest one — the badge on the support button in navigation.
  /// Null when the call failed.
  static Future<({int count, int? chatId})?> getSupportUnread() async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .get(Uri.parse('$_baseUrl/support/unread'), headers: h)
          .timeout(const Duration(seconds: 8));
      final m = _parse(res);
      return (
        count: (m['count'] as num?)?.toInt() ?? 0,
        chatId: (m['chat_id'] as num?)?.toInt(),
      );
    } catch (e) {
      debugPrint('[ApiService] getSupportUnread failed: $e');
      return null;
    }
  }

  /// The rider's live support conversation, for the floating support
  /// bubble: `chatId` null = no live conversation (no bubble). `lastId` /
  /// `lastFromSupport` describe the newest message — never its text (owner
  /// rule: a support notice only says "open the chat"). Null when the call
  /// failed.
  static Future<
      ({
        int? chatId,
        int unread,
        int? lastId,
        bool lastFromSupport,
      })?> getSupportActive() async {
    try {
      final h = await _authHeaders();
      if (!h.containsKey('Authorization')) return null;
      final res = await _client
          .get(Uri.parse('$_baseUrl/support/active'), headers: h)
          .timeout(const Duration(seconds: 6));
      final m = _parse(res);
      final last = m['last'];
      return (
        chatId: (m['chat_id'] as num?)?.toInt(),
        unread: (m['unread'] as num?)?.toInt() ?? 0,
        lastId: last is Map ? (last['id'] as num?)?.toInt() : null,
        lastFromSupport: last is Map && last['from_support'] == true,
      );
    } catch (e) {
      debugPrint('[ApiService] getSupportActive failed: ${e.runtimeType}');
      return null;
    }
  }

  /// The red no-show slider after the free wait — at the pickup or at the
  /// stop; the server checks the wait and charges the rider. Throws on a
  /// refusal so the slider can say so.
  static Future<void> reportNoShow(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/trips/$tripId/no-show'), headers: h)
        // The server settles the payment inside this call.
        .timeout(const Duration(seconds: 35));
    _parse(res);
  }

  /// "Llegué" at the rider's stop ([departed] false) or "Desliza para ir al
  /// destino" ([departed] true). Returns the stop as the server keeps it
  /// (`arrived_at` / `departed_at`), or null when the call failed.
  static Future<Map<String, dynamic>?> markStop(int tripId,
      {required bool departed}) async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .post(
            Uri.parse(
                '$_baseUrl/trips/$tripId/${departed ? 'stop-departed' : 'stop-arrived'}'),
            headers: h,
          )
          .timeout(const Duration(seconds: 8));
      final m = _parse(res);
      final stop = m['stop'];
      return stop is Map ? Map<String, dynamic>.from(stop) : <String, dynamic>{};
    } catch (e) {
      debugPrint('[ApiService] markStop(departed: $departed) failed: $e');
      return null;
    }
  }

  /// The navigation panel's switches for one trip (owner 2026-11-02):
  /// "Recibiendo viajes" and "Último viaje". Returns the state the server
  /// kept, or null when the call failed.
  static Future<Map<String, dynamic>?> setDriverAvailability(int tripId,
      {required bool receiving, required bool lastTrip}) async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/trips/$tripId/driver-availability'),
            headers: h,
            body: jsonEncode({'receiving': receiving, 'last_trip': lastTrip}),
          )
          .timeout(const Duration(seconds: 8));
      return _parse(res);
    } catch (e) {
      debugPrint('[ApiService] setDriverAvailability failed: $e');
      return null;
    }
  }

  /// Driver polls for available ride requests near their location.
  static Future<List<Map<String, dynamic>>> getAvailableTrips({
    required double lat,
    required double lng,
    double radiusKm = 15.0,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse(
            '$_baseUrl/trips/available?lat=$lat&lng=$lng&radius_km=$radiusKm',
          ),
          headers: h,
        )
        .timeout(const Duration(seconds: 8));

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    return [];
  }

  /// Driver accepts a trip request.
  /// Timeout bumped to 30s — see acceptRideOffer comment for reasoning.
  static Future<Map<String, dynamic>> acceptTrip({
    required int tripId,
    required int driverId,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/accept'),
          headers: h,
          body: jsonEncode({'driver_id': driverId}),
        )
        .timeout(const Duration(seconds: 30));
    return _parse(res);
  }

  /// Update trip status (driver_en_route, arrived, in_trip, completed, canceled).
  static Future<Map<String, dynamic>> updateTripStatus({
    required int tripId,
    required String status,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .patch(
          Uri.parse('$_baseUrl/trips/$tripId/status?status=$status'),
          headers: h,
        )
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Confirm the rider's 4-digit pickup PIN (driver arrived stage).
  /// 200 = correct code (trip unlocked; body may carry "already": true when
  /// the trip is already in_trip — still a success). Non-2xx surfaces as
  /// [ApiException.statusCode]: 403 invalid code, 409 not confirmable,
  /// 422 bad format, 429 locked out, 503 retryable write failure.
  static Future<Map<String, dynamic>> confirmPickupPin(
      int tripId, String pin) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/pickup-pin/confirm'),
          headers: h,
          body: jsonEncode({'pin': pin}),
        )
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// The line the driver's navigation shows now, for the panel's trip map
  /// (owner 2026-12-14). Only NavRouteReporter calls it, fire-and-forget.
  /// [body] = `{leg, coords: [[lng, lat]…], eta_s?, meters?}`. Respects the
  /// circuit breaker (rule 7): an open breaker throws without touching the
  /// network. It never FEEDS the breaker, though: this is a panel-only
  /// extra, and its failures must not open the breaker that the driver's
  /// status, location and accept calls go through. Returns the HTTP status
  /// and whether the server kept the route; throws only when no answer came.
  static Future<({int status, bool stored})> postNavRoute(
      int tripId, Map<String, dynamic> body) async {
    if (!_breaker.allowRequest()) {
      throw _CircuitOpenException('/trips/$tripId/nav-route');
    }
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/nav-route'),
          headers: h,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      _signal401(res);
      return (status: res.statusCode, stored: false);
    }
    var stored = false;
    try {
      final m = jsonDecode(res.body);
      stored = m is Map && m['stored'] == true;
    } catch (_) {}
    return (status: res.statusCode, stored: stored);
  }

  /// Google's fastest-with-traffic corridor for the driver navigation (owner
  /// 2026-12-15): `POST /routing/traffic-corridor` → the server's JSON
  /// (`available`, `via`, `duration_s`, `distance_m` or `reason`), null when
  /// no answer came within [timeout]. Same breaker rule as [postNavRoute]:
  /// respects an open breaker, never feeds it — a navigation extra must not
  /// open the breaker that status, location and accept go through.
  static Future<Map<String, dynamic>?> trafficCorridor(
    Map<String, dynamic> body, {
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    try {
      if (!_breaker.allowRequest()) return null;
      final h = await _authHeaders();
      h['Content-Type'] = 'application/json';
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/routing/traffic-corridor'),
            headers: h,
            body: jsonEncode(body),
          )
          .timeout(timeout);
      if (res.statusCode != 200) {
        _signal401(res);
        return null;
      }
      final m = jsonDecode(res.body);
      return m is Map<String, dynamic> ? m : null;
    } catch (_) {
      return null;
    }
  }

  /// Update driver's location and online status.
  ///
  /// [explicit] marks the driver's OWN GO tap (owner spec 2026-10-29): it is
  /// the only is_online=true write that lifts a Dispatch/maintenance
  /// forced-offline latch. Heartbeats, streams and polls must leave it
  /// false — the backend answers them 403 `dispatch_offline` while latched.
  static Future<Map<String, dynamic>> updateDriverLocation({
    required int driverId,
    required double lat,
    required double lng,
    bool isOnline = true,
    bool explicit = false,
    int? etaSeconds,
    double? heading,
    double? speedMps,
    DateTime? capturedAt,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .patch(
          Uri.parse('$_baseUrl/drivers/$driverId/location'),
          headers: h,
          body: jsonEncode({
            'lat': lat,
            'lng': lng,
            'is_online': isOnline,
            if (explicit) 'explicit': true,
            if (etaSeconds != null) 'eta_seconds': etaSeconds,
            if (heading != null) 'heading': heading,
            if (speedMps != null) 'speed': speedMps,
            if (capturedAt != null)
              'captured_at': capturedAt.toUtc().toIso8601String(),
          }),
        )
        .timeout(const Duration(seconds: 3));
    return _parse(res);
  }

  /// Get rider's trip history.
  static Future<List<Map<String, dynamic>>> getRiderTrips(int riderId) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/riders/$riderId/trips'), headers: h)
        .timeout(const Duration(seconds: 8));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    return [];
  }

  /// Get driver's trip history.
  static Future<List<Map<String, dynamic>>> getDriverTrips(int driverId) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/drivers/$driverId/trips'), headers: h)
        .timeout(const Duration(seconds: 8));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    return [];
  }

  /// Get driver stats (acceptance rate, on-time rate, etc.) from backend.
  static Future<Map<String, dynamic>> getDriverStats(int driverId) async {
    final h = await _authHeaders();
    final res = await _cachedGet(
      Uri.parse('$_baseUrl/drivers/$driverId/stats'),
      headers: h,
      cacheTtl: const Duration(seconds: 10), // 10s — stats are non-critical
      useCache: true,
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    return {};
  }

  /// The driver's monthly level for the Levels page (GET /levels/me,
  /// backend/services/driver_levels.py). Null when it could not be read.
  static Future<Map<String, dynamic>?> getDriverLevel() async {
    try {
      final h = await _authHeaders();
      final res = await _cachedGet(Uri.parse('$_baseUrl/levels/me'), headers: h)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map<String, dynamic> ? body : null;
      }
    } catch (e) {
      debugPrint('[ApiService] getDriverLevel failed: $e');
    }
    return null;
  }

  /// The driver's own profile pages (GET /driver-profile/me,
  /// backend/services/driver_profile.py). Null when it could not be read.
  static Future<Map<String, dynamic>?> getDriverProfile() async {
    try {
      final h = await _authHeaders();
      final res = await _cachedGet(Uri.parse('$_baseUrl/driver-profile/me'), headers: h)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map<String, dynamic> ? body : null;
      }
    } catch (e) {
      debugPrint('[ApiService] getDriverProfile failed: $e');
    }
    return null;
  }

  /// The driver's Waybill (backend services/driver_waybill.py): the trip on
  /// the road or the last completed one. `enabled: false` = not a Florida
  /// driver (no Waybill for now). Null = no answer (no network, 5xx).
  /// Never cached: an officer is looking at it.
  static Future<Map<String, dynamic>?> getDriverWaybill() async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .get(Uri.parse('$_baseUrl/driver-waybill/me'), headers: h)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map<String, dynamic> ? body : null;
      }
    } catch (e) {
      debugPrint('[ApiService] getDriverWaybill failed: $e');
    }
    return null;
  }

  /// When the driver has to be online and leave for each reservation he
  /// holds, measured from where he is (GET /driver-reservations/times, owner
  /// 2026-12-26). Null when it could not be read: the caller keeps what it
  /// had. Never feeds the circuit breaker — an extra, not a trip call.
  static Future<Map<String, dynamic>?> getReservationTimes(
      {double? lat, double? lng}) async {
    try {
      final h = await _authHeaders();
      final q = lat != null && lng != null
          ? '?lat=${lat.toStringAsFixed(5)}&lng=${lng.toStringAsFixed(5)}'
          : '';
      final res = await _client
          .get(Uri.parse('$_baseUrl/driver-reservations/times$q'), headers: h)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map<String, dynamic> ? body : null;
      }
    } catch (e) {
      debugPrint('[ApiService] getReservationTimes failed: $e');
    }
    return null;
  }

  /// One trip's waybill (GET /trips/{id}/waybill, owner 2026-12-14: every
  /// trip has one). The trip's driver gets the licence on file; the rider's
  /// copy never carries it. Null when it could not be read.
  static Future<Map<String, dynamic>?> getTripWaybill(int tripId) async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .get(Uri.parse('$_baseUrl/trips/$tripId/waybill'), headers: h)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map<String, dynamic> ? body : null;
      }
      debugPrint('[ApiService] getTripWaybill $tripId: HTTP ${res.statusCode}');
    } catch (e) {
      debugPrint('[ApiService] getTripWaybill failed: $e');
    }
    return null;
  }

  /// The rider's receipt as a PDF (GET /trips/{id}/receipt.pdf, once the
  /// trip has ended), raw bytes for the share sheet. Throws on failure.
  static Future<Uint8List> downloadTripReceiptPdf(int tripId, {required String lang}) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/trips/$tripId/receipt.pdf?lang=$lang'), headers: h)
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw ApiException(res.statusCode, 'receipt pdf failed');
    }
    return res.bodyBytes;
  }

  /// Emails the rider's receipt to the account's own address
  /// (POST /trips/{id}/receipt/email). Returns the masked address it went
  /// to ("maria•••@gmail.com"). Throws on failure.
  static Future<String> emailTripReceipt(int tripId, {required String lang}) async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/trips/$tripId/receipt/email?lang=$lang'), headers: h)
        .timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.statusCode, 'receipt email failed');
    }
    final body = jsonDecode(res.body);
    return body is Map ? '${body['to'] ?? ''}' : '';
  }

  /// Saves the driver's "About you". Returns the saved value, or null with
  /// [rejected] true when the server refused the text (a phone, a link…).
  static Future<({Map<String, dynamic>? about, bool rejected})> saveDriverAbout(Map<String, dynamic> about) async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .put(Uri.parse('$_baseUrl/driver-profile/me/about'), headers: h, body: jsonEncode(about))
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return (about: body is Map && body['about'] is Map ? Map<String, dynamic>.from(body['about'] as Map) : null, rejected: false);
      }
      return (about: null, rejected: res.statusCode == 400);
    } catch (e) {
      debugPrint('[ApiService] saveDriverAbout failed: $e');
      return (about: null, rejected: false);
    }
  }

  /// The compliments a rider gives with a 5-star rating (after rateTrip).
  static Future<bool> sendTripCompliments(int tripId, List<String> keys) async {
    if (keys.isEmpty) return true;
    try {
      final h = await _authHeaders();
      final res = await _client
          .post(Uri.parse('$_baseUrl/trips/$tripId/compliments'), headers: h,
              body: jsonEncode({'compliments': keys}))
          .timeout(const Duration(seconds: 10));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (e) {
      debugPrint('[ApiService] sendTripCompliments failed: $e');
      return false;
    }
  }

  /// One call of the favorite-drivers feature (owner 2026-12-26; the
  /// endpoints live in backend/routers/favorite_drivers.py and the app's
  /// side in services/favorite_drivers_service.dart). Never throws: status 0
  /// = no answer. Respects an open breaker and never feeds it — an extra
  /// must not open the breaker that reserving goes through.
  static Future<({int status, dynamic body})> favoriteDriversCall(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      if (!_breaker.allowRequest()) return (status: 0, body: null);
      final h = await _authHeaders();
      final uri = Uri.parse('$_baseUrl$path');
      final payload = body == null ? null : jsonEncode(body);
      final http.Response res;
      switch (method) {
        case 'POST':
          res = await _client.post(uri, headers: h, body: payload).timeout(timeout);
        case 'DELETE':
          res = await _client.delete(uri, headers: h).timeout(timeout);
        default:
          res = await _client.get(uri, headers: h).timeout(timeout);
      }
      _signal401(res);
      dynamic decoded;
      try {
        decoded = jsonDecode(res.body);
      } catch (_) {}
      return (status: res.statusCode, body: decoded);
    } catch (e) {
      debugPrint('[ApiService] favoriteDriversCall $method $path failed: $e');
      return (status: 0, body: null);
    }
  }

  /// What the rider sees about the driver of [tripId].
  static Future<Map<String, dynamic>?> getTripDriverProfile(int tripId) async {
    try {
      final h = await _authHeaders();
      final res = await _cachedGet(Uri.parse('$_baseUrl/trips/$tripId/driver-profile'), headers: h,
              cacheTtl: const Duration(seconds: 60), useCache: true)
          .timeout(const Duration(seconds: 12));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        return body is Map<String, dynamic> ? body : null;
      }
    } catch (e) {
      debugPrint('[ApiService] getTripDriverProfile failed: $e');
    }
    return null;
  }

  // ═══════════════════════════════════════════════════════
  //  USER ID HELPERS
  // ═══════════════════════════════════════════════════════

  /// Cache for current user data.
  static Map<String, dynamic>? _cachedUser;

  /// Get the current logged-in user's ID (from cache or API).
  /// Handles int, double, and String-numeric values safely.
  static Future<int?> getCurrentUserId() async {
    int? toInt(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      if (v is double) return v.toInt();
      if (v is String) return int.tryParse(v);
      return null;
    }

    if (_cachedUser != null) return toInt(_cachedUser!['id']);
    final me = await getMe();
    if (me != null) {
      _cachedUser = me;
      return toInt(me['id']);
    }
    return null;
  }

  /// Get the current user profile (cached).
  static Future<Map<String, dynamic>?> getCurrentUser() async {
    if (_cachedUser != null) return _cachedUser;
    final me = await getMe();
    if (me != null) _cachedUser = me;
    return me;
  }

  /// Clear the user cache (on logout).
  static void clearUserCache() {
    _cachedUser = null;
  }

  // ═══════════════════════════════════════════════════════
  //  DRIVER EARNINGS  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Get driver earnings summary for a period (today, week, month).
  static Future<Map<String, dynamic>> getDriverEarnings({
    String period = 'week',
    DateTime? month,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');

    // Send the device's UTC offset so the server buckets "today" and its
    // hourly breakdown in the driver's own day. Without it a driver in Alabama
    // gets a day that started at 6pm yesterday and a 6pm rush that lands in
    // the 11pm column.
    final tzOffset = DateTime.now().timeZoneOffset.inMinutes;
    final query = <String, String>{
      'period': period,
      'tz_offset': tzOffset.toString(),
    };
    if (month != null) {
      query['month'] =
          '${month.year}-${month.month.toString().padLeft(2, '0')}';
    }
    final res = await _cachedGet(
      Uri.parse(
        '$_baseUrl/drivers/earnings?${query.entries.map((e) => '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}').join('&')}',
      ),
      headers: _jsonHeaders(token),
      cacheTtl: const Duration(seconds: 10), // 10s — earnings are non-critical
      useCache: true,
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    // Return empty data on error instead of crashing
    return {
      'total': 0.0,
      'trips_count': 0,
      'online_hours': 0.0,
      'tips_total': 0.0,
      'daily_earnings': [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      'day_labels': ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      'transactions': [],
    };
  }

  /// Save FCM device token for push notifications.
  /// Register the device's FCM token with the backend. Returns whether it
  /// actually landed.
  ///
  /// This used to return void and swallow every failure, including the
  /// silent `return` below when no session token exists yet. Production has
  /// every driver row holding fcm_token NULL — no push can reach any phone —
  /// and nothing anywhere said why. The bool lets callers retry; the
  /// distinct log lines say which of the three failure modes happened.
  /// Register the iOS Live Activity push channel with the backend.
  /// kind: 'push_to_start' (starts the island on a killed app) or 'activity'
  /// (updates the running one). Empty token clears the field server-side.
  ///
  /// A single failure used to leave the island unpainted for the whole
  /// session, so a non-2xx or a network error gets ONE delayed retry —
  /// [_isRetry] keeps the retry from scheduling another one.
  static Future<void> registerLiveActivityToken({
    required String kind,
    required String token,
    bool isRetry = false,
  }) async {
    void scheduleRetry() {
      if (isRetry) return;
      unawaited(Future.delayed(const Duration(seconds: 10), () {
        registerLiveActivityToken(kind: kind, token: token, isRetry: true);
      }));
    }

    try {
      final authToken = await getToken();
      if (authToken == null) {
        debugPrint(
            '[LiveActivity] token save SKIPPED ($kind) — no session JWT');
        // Retry too (2026-09-23): the token replay fires seconds after
        // process start, often before the session restore — and LA tokens
        // essentially never re-emit within a session, so dropping the only
        // emission is how prod ended with every LA column NULL.
        scheduleRetry();
        return;
      }
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/drivers/live-activity-token'),
            headers: _jsonHeaders(authToken),
            body: jsonEncode({'kind': kind, 'token': token}),
          )
          .timeout(const Duration(seconds: 8));
      debugPrint('[LiveActivity] token save $kind → HTTP ${res.statusCode}');
      if (res.statusCode < 200 || res.statusCode >= 300) scheduleRetry();
    } catch (e) {
      debugPrint('[ApiService] live-activity token save failed: $e');
      scheduleRetry();
    }
  }

  static Future<bool> saveFcmToken(String fcmToken) async {
    try {
      final token = await getToken();
      if (token == null) {
        // Not logged in yet. The caller has to try again once auth lands,
        // otherwise this device never registers at all.
        debugPrint('[ApiService] FCM token NOT saved — no session token yet');
        return false;
      }
      final res = await _withRetry(() => _client
          .post(
            Uri.parse('$_baseUrl/auth/fcm-token'),
            headers: _jsonHeaders(token),
            body: jsonEncode({'token': fcmToken}),
          )
          .timeout(const Duration(seconds: 8)));
      final ok = res.statusCode >= 200 && res.statusCode < 300;
      if (!ok) {
        debugPrint(
            '[ApiService] FCM token save rejected: HTTP ${res.statusCode} ${res.body}');
      } else {
        debugPrint('[ApiService] FCM token registered ✓');
      }
      return ok;
    } catch (e) {
      debugPrint('[ApiService] FCM token save failed: $e');
      return false;
    }
  }

  /// Start Stripe Connect onboarding — returns the onboarding URL.
  static Future<String> getStripeConnectLink() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/stripe-connect'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 15));
    final data = _parse(res);
    return data['url'] as String;
  }

  /// Check if driver has completed Stripe Connect onboarding.
  static Future<Map<String, dynamic>> getStripeConnectStatus() async {
    final token = await getToken();
    if (token == null) return {'connected': false};
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/drivers/stripe-connect/status'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 200)
      return jsonDecode(res.body) as Map<String, dynamic>;
    return {'connected': false};
  }

  /// Create a Stripe Financial Connections session for driver bank linking.
  /// Returns {url, client_secret, stripe_account_id}.
  static Future<Map<String, dynamic>>
      createDriverFinancialConnectionsSession() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/financial-connections'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Request a cashout of driver earnings.
  ///
  /// "instant" is the only method — 1.5% fee, arrives in minutes, needs a
  /// debit card linked >=7 days and a minimum of $50. The backend enforces
  /// all three and rejects the retired "standard" ACH method outright.
  static Future<Map<String, dynamic>> requestCashout({
    required double amount,
    String method = 'instant',
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');

    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/cashout'),
          headers: _jsonHeaders(token),
          body: jsonEncode({'amount': amount, 'method': method}),
        )
        // 45s, not the 12 this used to carry. The endpoint makes TWO
        // synchronous Stripe round-trips (fund the Connect account, then the
        // instant payout) and only then answers. At 12s the client gave up
        // while the money was still moving, and the driver was shown a
        // failure for a cash-out that had in fact gone through — with their
        // balance already down, because the backend claims it up front.
        .timeout(const Duration(seconds: 45));
    return _parse(res);
  }

  /// Check whether the driver can use Instant Cashout right now.
  /// Returns ``{instant_enabled, reason?, days_remaining?, min_amount,
  /// fee_rate, fee_min, cooldown_days}``.
  static Future<Map<String, dynamic>> getCashoutEligibility() async {
    final token = await getToken();
    if (token == null) {
      return {'instant_enabled': false, 'reason': 'not_logged_in'};
    }
    try {
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/drivers/cashout/eligibility'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return {'instant_enabled': false, 'reason': 'error'};
  }

  /// Get list of driver's cashout history.
  static Future<List<Map<String, dynamic>>> getDriverCashouts() async {
    final token = await getToken();
    if (token == null) return [];

    final res = await _client
        .get(
          Uri.parse('$_baseUrl/drivers/cashouts'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 8));

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    // Throw, like getPayoutMethods does. Returning [] made a 500 or an
    // expired token indistinguishable from a driver who has never been
    // paid — and the cash-out page said exactly that to someone with a
    // year of payouts behind them.
    throw ApiException(res.statusCode, 'Could not load payout history');
  }

  // ═══════════════════════════════════════════════════════
  //  REFERRAL ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Combined fetch for the Invite Friends screen: rider's permanent
  /// referral code, current Cruise Cash balance, and the list of
  /// referees with their per-row 0/2 -> 2/2 progress.
  /// Backed by GET /referrals/me.
  static Future<Map<String, dynamic>> getMyReferralInfo() async {
    final token = await getToken();
    if (token == null) {
      return {
        'referral_code': '',
        'balance_cents': 0,
        'lifetime_earned_cents': 0,
        'lifetime_spent_cents': 0,
        'referees': <Map<String, dynamic>>[],
      };
    }
    final res = await _client
        .get(Uri.parse('$_baseUrl/referrals/me'), headers: _jsonHeaders(token))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    return {
      'referral_code': '',
      'balance_cents': 0,
      'lifetime_earned_cents': 0,
      'lifetime_spent_cents': 0,
      'referees': <Map<String, dynamic>>[],
    };
  }

  /// Driver-only: combined fetch for the Refer Friends screen — code,
  /// settings (amount/rides/expiry), aggregated totals, and the list of
  /// referred drivers with their per-row 0/50 ride progress.
  /// Backed by GET /driver-referrals/me.
  static Future<Map<String, dynamic>> getMyDriverReferralInfo() async {
    final token = await getToken();
    if (token == null) {
      return {
        'code': '',
        'settings': {
          'amount_cents': 20000,
          'rides_required': 50,
          'expiry_days': 60,
        },
        'total_earned_cents': 0,
        'pending_cents': 0,
        'referees_count': 0,
        'referees': <Map<String, dynamic>>[],
      };
    }
    final res = await _client
        .get(Uri.parse('$_baseUrl/driver-referrals/me'),
            headers: _jsonHeaders(token))
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    return {
      'code': '',
      'settings': {
        'amount_cents': 20000,
        'rides_required': 50,
        'expiry_days': 60,
      },
      'total_earned_cents': 0,
      'pending_cents': 0,
      'referees_count': 0,
      'referees': <Map<String, dynamic>>[],
    };
  }

  /// Driver-only: apply a referrer's code at onboarding. Server ensures
  /// one-redemption-per-driver, no self-referral, and starts the 60-day
  /// expiry clock.
  static Future<Map<String, dynamic>> redeemDriverReferralCode(
      String code) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/driver-referrals/redeem'),
          headers: _jsonHeaders(token),
          body: jsonEncode({'code': code}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Public pre-signup check: does this driver referral code exist?
  /// No JWT — the person holding the code has no account yet (they got it
  /// from the /drive/{code} invite link). Returns {valid, code,
  /// referrer_name}; never throws on an unknown code, just valid=false.
  static Future<bool> validateDriverReferralCode(String code) async {
    final res = await _client
        .get(
          Uri.parse(
              '$_baseUrl/driver-referrals/validate?code=${Uri.encodeQueryComponent(code)}'),
          headers: _jsonHeaders(),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return false;
    try {
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      return body['valid'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Redeem someone else's referral code (one-time, at signup).
  /// Backend rejects self-referral, repeat-redemption, and same-
  /// email/phone as the inviter.
  static Future<Map<String, dynamic>> redeemReferralCode(String code) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/referrals/redeem'),
          headers: _jsonHeaders(token),
          body: jsonEncode({'code': code}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Transfer Cruise Cash to another rider by their referral code.
  /// Amount is in dollars on the wire.
  static Future<Map<String, dynamic>> transferCruiseCash({
    required String recipientCode,
    required double amount,
    String? note,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/cruise-cash/transfer'),
          headers: _jsonHeaders(token),
          body: jsonEncode({
            'recipient_code': recipientCode,
            'amount': amount,
            if (note != null && note.isNotEmpty) 'note': note,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Cruise Cash transactions log for the wallet detail view.
  static Future<Map<String, dynamic>> getCruiseCashHistory(
      {int limit = 50}) async {
    final token = await getToken();
    if (token == null) {
      return {
        'balance_cents': 0,
        'transactions': <Map<String, dynamic>>[],
      };
    }
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/cruise-cash/history?limit=$limit'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 200) {
      return jsonDecode(res.body) as Map<String, dynamic>;
    }
    return {
      'balance_cents': 0,
      'transactions': <Map<String, dynamic>>[],
    };
  }

  /// Get next scheduled auto-payout date and pending balance.
  static Future<Map<String, dynamic>> getNextPayoutDate() async {
    final token = await getToken();
    if (token == null) return {};
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/drivers/payouts/next-date'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode == 200)
      return jsonDecode(res.body) as Map<String, dynamic>;
    return {};
  }

  /// Get driver's payout methods.
  /// The driver's payout destinations.
  ///
  /// Throws on anything that is not a successful answer, rather than
  /// returning an empty list. An empty list is a claim — "you have no
  /// accounts linked" — and this used to make that claim for a 401, a 500,
  /// and a Cloudflare error page alike. A driver whose session had expired
  /// was told their bank was gone, and the screen showed a confident
  /// "Linked accounts 0" over it. Both callers already catch.
  static Future<List<Map<String, dynamic>>> getPayoutMethods() async {
    final token = await getToken();
    if (token == null) return [];

    // Retried, and given longer than eight seconds.
    //
    // Railway cold-starts a sleeping container, and the first request after
    // that regularly takes more than eight. This is the only screen that
    // asked for its data once and gave up — everything else goes through
    // _withRetry — and a timeout here is what puts "could not load payment
    // methods" in front of a driver whose methods are perfectly fine.
    final res = await _withRetry(
      () => _client
          .get(
            Uri.parse('$_baseUrl/drivers/payout-methods'),
            headers: _jsonHeaders(token),
          )
          .timeout(const Duration(seconds: 15)),
    );

    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      if (body is! List) {
        throw ApiException(res.statusCode, 'Unexpected payout-methods body');
      }
      return body.cast<Map<String, dynamic>>();
    }
    throw ApiException(res.statusCode, 'Could not load payout methods');
  }

  /// Add a payout method for the driver.
  static Future<Map<String, dynamic>> addPayoutMethod({
    required String methodType,
    required String displayName,
    bool setDefault = false,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');

    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/payout-methods'),
          headers: _jsonHeaders(token),
          body: jsonEncode({
            'method_type': methodType,
            'display_name': displayName,
            'set_default': setDefault,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Delete a payout method.
  static Future<void> deletePayoutMethod(int payoutId) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');

    final res = await _client
        .delete(
          Uri.parse('$_baseUrl/drivers/payout-methods/$payoutId'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 8));
    // The status code was never read: a 409 ("this bank is the default
    // payout destination") came back, nobody threw, and the screen showed
    // "Payout method removed" over a bank that was never removed.
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    String detail = 'Could not remove the payout method';
    try {
      final body = jsonDecode(res.body);
      if (body is Map && body['detail'] != null) {
        detail = body['detail'].toString();
      }
    } catch (_) {}
    throw ApiException(res.statusCode, detail);
  }

  /// Promote one payout method to default. Backend atomically demotes
  /// every other method for this driver so there is always exactly one
  /// default for the cashout flow to pick.
  static Future<Map<String, dynamic>> setDefaultPayoutMethod(
      int payoutId) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/payout-methods/$payoutId/default'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Attach a debit card as a Stripe Connect external_account so the
  /// driver can do instant cashouts to it. PAN MUST be tokenized
  /// client-side via the Stripe SDK first — we send only the resulting
  /// ``card_token`` (e.g. ``tok_visa``). The raw PAN must never reach
  /// our backend.
  static Future<Map<String, dynamic>> addDebitCardPayout({
    required String cardToken,
    bool setDefault = false,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/payout-methods/debit-card'),
          headers: _jsonHeaders(token),
          body: jsonEncode({
            'card_token': cardToken,
            'set_default': setDefault,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Attach a bank account (collected via the Stripe Financial Connections
  /// sheet) as a Connect external_account — the destination for the weekly
  /// Tuesday ACH payout. Only the `btok_...` reaches us, never the
  /// account/routing numbers.
  static Future<Map<String, dynamic>> addBankAccountPayout({
    String bankToken = '',
    // Server-side tokenization (2026-10-26): on Android the Stripe SDK fails
    // to mint bank tokens on real devices — the backend mints it instead.
    // Digits travel over TLS only; they are never stored or logged there.
    String? routingNumber,
    String? accountNumber,
    String? accountHolderName,
    bool setDefault = false,
    String? firstName,
    String? lastName,
    Map<String, int>? dob,
    Map<String, String>? address,
    bool tosAccepted = false,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/payout-methods/bank-account'),
          headers: _jsonHeaders(token),
          body: jsonEncode({
            if (bankToken.isNotEmpty) 'bank_token': bankToken,
            if (routingNumber != null) 'routing_number': routingNumber,
            if (accountNumber != null) 'account_number': accountNumber,
            if (accountHolderName != null)
              'account_holder_name': accountHolderName,
            'set_default': setDefault,
            // KYC + TOS for platform-collected (Custom-style) accounts —
            // the backend pushes these before attaching the bank, because
            // Stripe refuses the attach while requirements are missing.
            if (firstName != null) 'first_name': firstName,
            if (lastName != null) 'last_name': lastName,
            if (dob != null) 'dob': dob,
            if (address != null) 'address': address,
            if (tosAccepted) 'tos_accepted': true,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Mirror whatever banks Stripe holds on the driver's Connect account
  /// into our payout-method list. Called after any Stripe-hosted window
  /// closes — those windows attach banks to the account without telling
  /// us, and on our Stripe-hosted accounts the API attach is refused
  /// outright (oauth_not_supported), so mirroring is the only way the
  /// driver ever sees their bank in the app.
  static Future<List<Map<String, dynamic>>>
      syncPayoutMethodsFromStripe() async {
    final token = await getToken();
    if (token == null) return [];
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/payout-methods/sync-from-stripe'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return [];
    return (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
  }

  /// Deep link into the driver's Express dashboard — the only surface
  /// Stripe allows for adding, changing or removing a payout bank on our
  /// Stripe-hosted connected accounts once onboarding is done.
  static Future<String> getStripeConnectDashboardLink() async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/stripe-connect/login-link'),
          headers: _jsonHeaders(token),
        )
        .timeout(const Duration(seconds: 15));
    final data = _parse(res);
    return (data['url'] ?? '').toString();
  }

  // ═══════════════════════════════════════════════════════
  //  PLAID BANK LINKING
  // ═══════════════════════════════════════════════════════

  /// Create a Plaid Link token (backend calls Plaid API).
  static Future<String> createPlaidLinkToken() async {
    final h = await _authHeaders();
    final res = await _client
        .post(Uri.parse('$_baseUrl/plaid/create-link-token'), headers: h)
        .timeout(const Duration(seconds: 15));
    final data = _parse(res);
    return data['link_token'] as String;
  }

  /// Exchange Plaid public token for access token and save linked account.
  static Future<Map<String, dynamic>> exchangePlaidPublicToken({
    required String publicToken,
    String? accountId,
    String? institutionName,
    String? accountMask,
    String? accountSubtype,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/plaid/exchange-token'),
          headers: h,
          body: jsonEncode({
            'public_token': publicToken,
            'account_id': accountId,
            'institution_name': institutionName ?? 'Bank',
            'account_mask': accountMask ?? '',
            'account_subtype': accountSubtype ?? 'checking',
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  RIDE DISPATCH — Uber-style cascading driver assignment
  // ═══════════════════════════════════════════════════════

  /// Rider creates a ride and the system auto-dispatches to closest driver.
  static Future<Map<String, dynamic>> dispatchRideRequest({
    required int riderId,
    required String pickupAddress,
    required String dropoffAddress,
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    double? fare,
    String? vehicleType,
    DateTime? scheduledAt,
    bool isAirport = false,
    String? airportCode,
    String? terminal,
    String? pickupZone,
    String? notes,
    String? stripePaymentIntentId,
    String? quoteId,
    bool meetInside = false,
    // Booking-time stop ("+"): the backend folds them into trips.stops.
    double? stopLat,
    double? stopLng,
    String? stopAddress,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/dispatch/request'),
          headers: h,
          body: jsonEncode({
            'rider_id': riderId,
            'pickup_address': pickupAddress,
            'dropoff_address': dropoffAddress,
            'pickup_lat': pickupLat,
            'pickup_lng': pickupLng,
            'dropoff_lat': dropoffLat,
            'dropoff_lng': dropoffLng,
            if (fare != null) 'fare': fare,
            if (vehicleType != null) 'vehicle_type': vehicleType,
            if (scheduledAt != null)
              'scheduled_at': scheduledAt.toUtc().toIso8601String(),
            'is_airport': isAirport,
            'meet_inside': meetInside,
            if (quoteId != null) 'quote_id': quoteId,
            if (airportCode != null) 'airport_code': airportCode,
            if (terminal != null) 'terminal': terminal,
            if (pickupZone != null) 'pickup_zone': pickupZone,
            if (notes != null) 'notes': notes,
            if (stripePaymentIntentId != null)
              'stripe_payment_intent_id': stripePaymentIntentId,
            if (stopLat != null && stopLng != null) ...{
              'stop_lat': stopLat,
              'stop_lng': stopLng,
              if (stopAddress != null) 'stop_address': stopAddress,
            },
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ── SSE real-time stream for driver pending offers ──
  /// Returns a stream of offer events with automatic reconnection + exponential backoff.
  /// CANCELABLE: when the consumer unsubscribes, the HTTP connection is closed and
  /// the retry loop stops — preventing connection leaks in production.
  static Stream<List<Map<String, dynamic>>> streamDriverOffers(int driverId) {
    // Web: BrowserClient (fetch) buffers the entire response body, so SSE
    // events never arrive and no error ever fires — the caller would wait
    // forever with its polling fallback disabled. Fail fast instead so the
    // existing polling path takes over.
    if (kIsWeb) {
      return Stream.error(
        StateError('SSE is not supported on web — use polling fallback'),
      );
    }
    final controller = StreamController<List<Map<String, dynamic>>>();
    bool cancelled = false;

    Future<void> doConnect() async {
      int backoffMs = 1000;
      const maxBackoffMs = 30000;
      int retries = 0;

      while (!cancelled) {
        try {
          final h = await _authHeaders();
          final request = http.Request(
            'GET',
            Uri.parse(
                '$_baseUrl/dispatch/driver/pending/stream?driver_id=$driverId'),
          );
          request.headers.addAll(h);
          final response = await _client.send(request);

          if (response.statusCode != 200) {
            debugPrint('[SSE] Driver stream HTTP ${response.statusCode}');
            break; // Non-recoverable (auth error, etc.)
          }

          // Connected — reset backoff
          backoffMs = 1000;
          retries = 0;

          String buffer = '';
          await for (final chunk in response.stream.transform(utf8.decoder)) {
            if (cancelled) break;
            buffer += chunk;
            while (buffer.contains('\n\n')) {
              final idx = buffer.indexOf('\n\n');
              final block = buffer.substring(0, idx);
              buffer = buffer.substring(idx + 2);

              String? eventType;
              String? data;
              for (final line in block.split('\n')) {
                if (line.startsWith('event: ')) {
                  eventType = line.substring(7);
                } else if (line.startsWith('data: ')) {
                  data = line.substring(6);
                }
              }

              // Skip heartbeat pings
              if (eventType == 'heartbeat') continue;

              if (eventType == 'offers_update' && data != null) {
                try {
                  final parsed = jsonDecode(data);
                  if (parsed is List && !cancelled) {
                    controller.add(parsed.cast<Map<String, dynamic>>());
                  }
                } catch (_) {}
              }
            }
          }
        } catch (e) {
          if (cancelled) break;
          debugPrint('[SSE] Driver stream error (retry ${retries + 1}): $e');
        }

        if (cancelled) break;

        // Exponential backoff before reconnect — cap at 30s
        retries++;
        debugPrint('[SSE] Reconnecting driver stream in ${backoffMs}ms...');
        await Future.delayed(Duration(milliseconds: backoffMs));
        backoffMs = (backoffMs * 2).clamp(1000, maxBackoffMs);
      }

      if (!controller.isClosed) {
        await controller.close();
      }
    }

    controller.onCancel = () {
      cancelled = true;
      // No drain() here. That is the crash.
      //
      // The response stream is already being consumed by the `await for`
      // above, and it is single-subscription — so draining it opened a second
      // listen and threw "Bad state: Stream has already been listened to".
      // Crashlytics has it under ApiService.streamDriverOffers, across every
      // version from 1.0.3 to 1.0.9: the driver goes online, leaves, and the
      // cancel path throws on the way out.
      //
      // The loop already stops on `cancelled`, and closing the HTTP client's
      // connection is the client's job once nothing is reading it. Cancelling
      // a subscription that does not belong to us was never the way to end
      // this, and the drain was doing nothing useful even when it did not
      // throw — the bytes it discarded were the ones the loop had stopped
      // reading anyway.
    };

    doConnect();
    return controller.stream;
  }

  // ── SSE real-time stream for rider trip status ──
  /// Returns a stream of trip status events with automatic reconnection + exponential backoff.
  /// PRIMARY channel for instant updates (<100ms) — replaces Firestore listener.
  /// CANCELABLE: when the consumer unsubscribes, the HTTP connection is closed.
  static Stream<Map<String, dynamic>> streamTripStatus(int tripId) {
    // Web: fetch buffers the whole body — see streamDriverOffers. Fail fast
    // so callers fall back to polling / RTDB.
    if (kIsWeb) {
      return Stream.error(
        StateError('SSE is not supported on web — use polling fallback'),
      );
    }
    final controller = StreamController<Map<String, dynamic>>();
    bool cancelled = false;

    Future<void> doConnect() async {
      int backoffMs = 1000;
      const maxBackoffMs = 30000;
      int retries = 0;

      while (!cancelled) {
        try {
          final h = await _authHeaders();
          final request = http.Request(
            'GET',
            Uri.parse('$_baseUrl/dispatch/trip/$tripId/stream'),
          );
          request.headers.addAll(h);
          final response = await _client.send(request);

          if (response.statusCode != 200) {
            debugPrint('[SSE] Trip stream HTTP ${response.statusCode}');
            break;
          }

          // Connected — reset backoff
          backoffMs = 1000;
          retries = 0;

          String buffer = '';
          await for (final chunk in response.stream.transform(utf8.decoder)) {
            if (cancelled) break;
            buffer += chunk;
            while (buffer.contains('\n\n')) {
              final idx = buffer.indexOf('\n\n');
              final block = buffer.substring(0, idx);
              buffer = buffer.substring(idx + 2);

              String? eventType;
              String? data;
              for (final line in block.split('\n')) {
                if (line.startsWith('event: ')) {
                  eventType = line.substring(7);
                } else if (line.startsWith('data: ')) {
                  data = line.substring(6);
                }
              }

              if (eventType == 'heartbeat') continue;

              if ((eventType == 'trip_update' ||
                      eventType == 'dispatch_timeout') &&
                  data != null) {
                try {
                  final parsed = jsonDecode(data);
                  if (parsed is Map<String, dynamic> && !cancelled) {
                    if (eventType == 'dispatch_timeout' &&
                        !parsed.containsKey('status')) {
                      parsed['status'] = 'no_drivers';
                    }
                    controller.add(parsed);
                  }
                } catch (_) {}
              }
            }
          }
        } catch (e) {
          if (cancelled) break;
          debugPrint('[SSE] Trip stream error (retry ${retries + 1}): $e');
        }

        if (cancelled) break;

        retries++;
        if (retries > 10) break;
        debugPrint('[SSE] Reconnecting trip stream in ${backoffMs}ms...');
        await Future.delayed(Duration(milliseconds: backoffMs));
        backoffMs = (backoffMs * 2).clamp(1000, maxBackoffMs);
      }

      if (!controller.isClosed) {
        await controller.close();
      }
    }

    controller.onCancel = () {
      cancelled = true;
      // No drain() here. That is the crash.
      //
      // The response stream is already being consumed by the `await for`
      // above, and it is single-subscription — so draining it opened a second
      // listen and threw "Bad state: Stream has already been listened to".
      // Crashlytics has it under ApiService.streamDriverOffers, across every
      // version from 1.0.3 to 1.0.9: the driver goes online, leaves, and the
      // cancel path throws on the way out.
      //
      // The loop already stops on `cancelled`, and closing the HTTP client's
      // connection is the client's job once nothing is reading it. Cancelling
      // a subscription that does not belong to us was never the way to end
      // this, and the drain was doing nothing useful even when it did not
      // throw — the bytes it discarded were the ones the loop had stopped
      // reading anyway.
    };

    doConnect();
    return controller.stream;
  }

  /// Driver polls for their pending ride offers (returns a LIST now).
  static Future<List<Map<String, dynamic>>> getDriverPendingOffers(
    int driverId,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/dispatch/driver/pending?driver_id=$driverId'),
          headers: h,
        )
        .timeout(const Duration(seconds: 3));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      if (body is List) {
        return body.cast<Map<String, dynamic>>();
      }
      // Legacy: if backend returns a single map, wrap it
      if (body is Map<String, dynamic> && body.isNotEmpty) {
        return [body];
      }
    }
    return [];
  }

  /// Unclaimed instant trips near the driver — the marketplace pill's feed
  /// (user spec 2026-10-02). A trip lands here only after the cascade
  /// already rang someone and nobody took it; the first claim keeps it.
  static Future<List<Map<String, dynamic>>> getUnclaimedTrips(
    int driverId,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/dispatch/available?driver_id=$driverId'),
          headers: h,
        )
        .timeout(const Duration(seconds: 5));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final body = jsonDecode(res.body);
      if (body is List) return body.cast<Map<String, dynamic>>();
    }
    _signal401(res);
    return [];
  }

  /// How many OTHER drivers are online near each airport the driver's map
  /// is showing (owner spec 2026-11-01, the airport callout's "1-5 Drivers").
  /// [airports] = [{code, lat, lng}], the app's own list
  /// (lib/data/us_airports_geo.dart). Returns {code: count}, or null when the
  /// call failed — the callout then simply keeps no second line.
  static Future<Map<String, int>?> getAirportDriverCounts(
    List<Map<String, Object>> airports,
  ) async {
    if (airports.isEmpty) return const {};
    try {
      final h = await _authHeaders();
      final res = await _client
          .post(
            Uri.parse('$_baseUrl/drivers/airport-presence'),
            headers: h,
            body: jsonEncode({'airports': airports}),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        _signal401(res);
        return null;
      }
      final body = jsonDecode(res.body);
      final raw = body is Map ? body['counts'] : null;
      if (raw is! Map) return null;
      final out = <String, int>{};
      raw.forEach((k, v) {
        if (k is String && v is num && v.isFinite) out[k] = v.toInt();
      });
      return out;
    } catch (e) {
      debugPrint('[ApiService] airport presence failed: $e');
      return null;
    }
  }

  /// Grab an unclaimed trip off the board. The backend resolves the race
  /// atomically: 200 = yours, 409 = another driver took it first
  /// ("Ya este viaje no está disponible").
  static Future<Map<String, dynamic>> claimUnclaimedTrip({
    required int tripId,
    required int driverId,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse(
            '$_baseUrl/dispatch/claim?trip_id=$tripId&driver_id=$driverId',
          ),
          headers: h,
        )
        .timeout(const Duration(seconds: 30));
    final parsed = _parse(res);
    parsed['_http_status'] = res.statusCode;
    return parsed;
  }

  /// Driver accepts a ride offer.
  ///
  /// Timeout bumped to 30s (was 8s) because on slow cellular or during a
  /// Railway cold start the backend can take 10-20s to respond even when
  /// the accept WILL succeed. An 8s cutoff produced false TimeoutException
  /// failures that our caller interpreted as "trip no longer available"
  /// and silently force-cancelled the trip — the phantom-cancel bug.
  static Future<Map<String, dynamic>> acceptRideOffer({
    required int offerId,
    required int driverId,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse(
            '$_baseUrl/dispatch/driver/accept?offer_id=$offerId&driver_id=$driverId',
          ),
          headers: h,
        )
        .timeout(const Duration(seconds: 30));
    return _parse(res);
  }

  /// Driver rejects a ride offer (cascades to next driver).
  static Future<Map<String, dynamic>> rejectRideOffer({
    required int offerId,
    required int driverId,
    String? reason,
  }) async {
    final h = await _authHeaders();
    var uri =
        '$_baseUrl/dispatch/driver/reject?offer_id=$offerId&driver_id=$driverId';
    if (reason != null && reason.isNotEmpty) {
      uri += '&reason=${Uri.encodeComponent(reason)}';
    }
    final res = await _client
        .post(
          Uri.parse(uri),
          headers: h,
        )
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Hand an already-assigned trip back to dispatch.
  ///
  /// Called when this app accepted a trip but cannot actually drive it —
  /// the trip screen failed to open, or the accept blew up after the
  /// backend had already assigned us. Without this the trip stays in
  /// `driver_en_route` with a driver who is never coming, and the rider
  /// waits forever instead of being re-dispatched.
  ///
  /// Returns true only when the trip provably has no driver afterwards —
  /// either we released it, or the backend says it was never ours and
  /// nobody else has it. That is exactly the condition under which the
  /// caller may clear the driver info it optimistically wrote for the
  /// rider. A trip past pickup, or one another driver already took,
  /// returns false so that write is left alone.
  static Future<bool> releaseTrip({
    required int tripId,
    required int driverId,
    String? reason,
  }) async {
    try {
      final h = await _authHeaders();
      var uri =
          '$_baseUrl/dispatch/driver/release?trip_id=$tripId&driver_id=$driverId';
      if (reason != null && reason.isNotEmpty) {
        uri += '&reason=${Uri.encodeComponent(reason)}';
      }
      final res = await _client
          .post(Uri.parse(uri), headers: h)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        debugPrint('[ApiService] releaseTrip($tripId) refused: '
            '${res.statusCode} ${res.body}');
        return false;
      }
      final body = jsonDecode(res.body);
      if (body is! Map) return false;
      final status = (body['status'] ?? '').toString();
      if (status == 'released') return true;
      // Never ours — safe to clear only if nobody else picked it up.
      if (status == 'not_assigned') return body['assigned_to'] == null;
      return false;
    } catch (e) {
      debugPrint('[ApiService] releaseTrip($tripId) failed: $e');
      return false;
    }
  }

  /// Rider polls dispatch status to see if a driver accepted.
  /// Returns a map with at least `status`. On error the map will contain
  /// `{'status': 'error', 'error': '<reason>'}` — callers MUST check for
  /// `status == 'error'` before reading other fields to avoid null map access.
  static Future<Map<String, dynamic>> getDispatchStatus(int tripId) async {
    final h = await _authHeaders();
    try {
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/dispatch/trip/status?trip_id=$tripId'),
            headers: h,
          )
          .timeout(const Duration(seconds: 3));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic>) return body;
        debugPrint(
            '[ApiService] getDispatchStatus($tripId) — unexpected body type');
        return {'status': 'error', 'error': 'unexpected_body'};
      }
      debugPrint(
        '[ApiService] getDispatchStatus($tripId) status=${res.statusCode}',
      );
      return {'status': 'error', 'error': 'http_${res.statusCode}'};
    } catch (e) {
      debugPrint('[ApiService] getDispatchStatus($tripId) exception: $e');
      return {'status': 'error', 'error': e.toString()};
    }
  }

  /// Fetch a user's photo URL from the backend DB.
  /// Used as a fallback when the dispatch response doesn't include a photo URL
  /// and Firebase recovery chain fails (e.g., for Google social-login photos).
  static Future<String?> getUserPhotoUrl(int userId) async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .get(
            Uri.parse('$_baseUrl/dispatch/user/$userId/photo'),
            headers: h,
          )
          .timeout(const Duration(seconds: 3));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final url = data['photo_url']?.toString() ?? '';
        return url.isNotEmpty ? url : null;
      }
    } catch (e) {
      debugPrint('[ApiService] getUserPhotoUrl failed: $e');
    }
    return null;
  }

  /// Get a route from Google Directions API (or OSRM fallback).
  /// Returns a list of LatLng points for the route polyline, or null on failure.
  static Future<Map<String, dynamic>?> getDirectionsRoute({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  }) async {
    // Try Google Directions API
    try {
      final uri =
          Uri.https('maps.googleapis.com', '/maps/api/directions/json', {
        'origin': '$originLat,$originLng',
        'destination': '$destLat,$destLng',
        'key': Env.mapsServicesKey,
        'mode': 'driving',
      });
      final res = await _client.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['status'] == 'OK' && (data['routes'] as List).isNotEmpty) {
          return data as Map<String, dynamic>;
        }
      }
    } catch (_) {}

    // Fallback: OSRM
    try {
      final path = '/route/v1/driving/$originLng,$originLat;$destLng,$destLat';
      final uri = Uri.https('router.project-osrm.org', path, {
        'overview': 'full',
        'geometries': 'polyline',
      });
      final res = await _client.get(uri).timeout(const Duration(seconds: 10));
      final data = jsonDecode(res.body);
      if (data is Map<String, dynamic> &&
          data['code']?.toString().toUpperCase() == 'OK') {
        return {'source': 'osrm', ...data};
      }
    } catch (_) {}

    return null;
  }

  /// Get turn-by-turn navigation instructions from backend (Google Directions API).
  /// Returns parsed steps with distance, duration, and maneuver types.
  static Future<Map<String, dynamic>?> getNavigationInstructions({
    required double originLat,
    required double originLng,
    required double destLat,
    required double destLng,
  }) async {
    try {
      final h = await _authHeaders();
      final uri = Uri.parse(
        '$_baseUrl/navigation/instructions?origin_lat=$originLat&origin_lng=$originLng&dest_lat=$destLat&dest_lng=$destLng',
      );
      final res = await _client
          .get(uri, headers: h)
          .timeout(const Duration(seconds: 15));

      if (res.statusCode >= 200 && res.statusCode < 300) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      debugPrint('❌ Error fetching navigation instructions: $e');
      return null;
    }
  }

  /// Check if any drivers are online near a given location.
  /// Returns the count of online drivers. Falls back to 0 on error.
  static Future<int> getNearbyDriversCount({
    required double lat,
    required double lng,
    double radiusKm = 15.0,
  }) async {
    try {
      final h = await _authHeaders();
      // Cache for 15s — driver counts don't change rapidly
      final res = await _cachedGet(
        Uri.parse(
          '$_baseUrl/drivers/nearby?lat=$lat&lng=$lng&radius_km=$radiusKm',
        ),
        headers: h,
        cacheTtl: const Duration(seconds: 15),
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        if (body is List) return body.length;
        if (body is Map && body.containsKey('count')) {
          final c = body['count'];
          if (c is int) return c;
          if (c is double) return c.toInt();
          if (c is String) return int.tryParse(c) ?? 0;
          return 0;
        }
        return 0;
      }
    } catch (_) {}
    return 0;
  }

  /// The drivers themselves, not just how many.
  ///
  /// Same endpoint and the same 15 s cache as [getNearbyDriversCount], so
  /// asking for the list costs nothing extra when the count was already
  /// fetched for the same point.
  ///
  /// Each entry carries `lat`/`lng`; `distance_km` is only there when the
  /// answer came from Redis geo — the SQL fallback does not compute it — so
  /// callers that need a distance have to be able to work it out themselves.
  ///
  /// Throws when there is no answer (no network, timeout, an open circuit,
  /// a 5xx during a redeploy): unknown is not "no drivers". An empty list
  /// here sends the rider's booking into a reservation, so it may only mean
  /// the server said nobody is near.
  static Future<List<Map<String, dynamic>>> getNearbyDrivers({
    required double lat,
    required double lng,
    double radiusKm = 15.0,
    String tier = '',
  }) async {
    final h = await _authHeaders();
    final tierQ = tier.isEmpty ? '' : '&tier=$tier';
    final res = await _cachedGet(
      Uri.parse(
        '$_baseUrl/drivers/nearby?lat=$lat&lng=$lng&radius_km=$radiusKm$tierQ',
      ),
      headers: h,
      cacheTtl: const Duration(seconds: 15),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException(res.statusCode, 'nearby drivers');
    }
    final body = jsonDecode(res.body);
    final list = body is List ? body : (body is Map ? body['drivers'] : null);
    if (list is! List) {
      throw const FormatException('nearby drivers: no list in the answer');
    }
    return list
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList(growable: false);
  }

  // ═══════════════════════════════════════════════════════
  //  VEHICLE  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Get the driver's vehicle info.
  /// Change the plate on the selected vehicle.
  static Future<Map<String, dynamic>> changeLicensePlate({
    required String plate,
    required String confirmPlate,
    String? state,
    int? vehicleId,
  }) async {
    final token = await getToken();
    if (token == null) throw ApiException(401, 'Not logged in');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/vehicle/plate'),
          headers: _jsonHeaders(token),
          body: jsonEncode({
            'plate': plate,
            'confirm_plate': confirmPlate,
            if (state != null && state.isNotEmpty) 'state': state,
            if (vehicleId != null) 'vehicle_id': vehicleId,
          }),
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  /// Daily face check (2026-10-23, owner spec): the liveness photo goes to
  /// the server, which stores it and stamps last_face_verified_at. The 200
  /// body is `{ok, pending_review}` — pending_review=true means the selfie
  /// landed in MANUAL dispatch review (dress-code rejection path): the
  /// driver must NOT connect until it clears.
  /// A failed upload answers `{ok: false, status, detail}` (2026-10-29)
  /// instead of a bare null, so the caller can log WHY the stamp never
  /// landed: on Android the full-resolution shot blew the 5 MB body cap
  /// (413) and the GO fell open silently — the selfie came back on every
  /// connect. [bytes] is the already-downscaled JPEG; without it the file
  /// at [photoPath] goes up as-is.
  static Future<Map<String, dynamic>?> submitFaceCheck(String photoPath,
      {Uint8List? bytes}) async {
    try {
      final payload = bytes ?? await File(photoPath).readAsBytes();
      final token = await getToken();
      if (token == null) {
        return const {'ok': false, 'status': 401, 'detail': 'no token'};
      }
      final res = await _client
          .post(Uri.parse('$_baseUrl/drivers/face-check'),
              headers: _jsonHeaders(token),
              body: jsonEncode({'photo_b64': base64Encode(payload)}))
          .timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) {
        String detail = '';
        try {
          final body = jsonDecode(res.body);
          detail = body is Map ? (body['detail']?.toString() ?? '') : '';
        } on FormatException {
          detail = res.body.length > 120 ? res.body.substring(0, 120) : res.body;
        }
        debugPrint('submitFaceCheck HTTP ${res.statusCode}: $detail');
        return {'ok': false, 'status': res.statusCode, 'detail': detail};
      }
      final data = jsonDecode(res.body);
      return data is Map<String, dynamic> ? data : const {'ok': true};
    } catch (e) {
      debugPrint('submitFaceCheck failed: $e');
      return {'ok': false, 'status': 0, 'detail': '${e.runtimeType}: $e'};
    }
  }

  /// Check if driver can go online (backend single source of truth).
  static Future<Map<String, dynamic>> canGoOnline() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/drivers/can-go-online'), headers: h)
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  static Future<Map<String, dynamic>?> getVehicle() async {
    final h = await _authHeaders();
    final res = await _cachedGet(
      Uri.parse('$_baseUrl/drivers/vehicle'),
      headers: h,
      cacheTtl: const Duration(minutes: 5),
    );
    final data = _parse(res);
    return data['vehicle'] as Map<String, dynamic>?;
  }

  /// Create or update the driver's vehicle.
  static Future<Map<String, dynamic>> saveVehicle({
    required String make,
    required String model,
    required int year,
    String? color,
    required String plate,
    String? vin,
    String? vehicleType,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/vehicle'),
          headers: h,
          body: jsonEncode({
            'make': make,
            'model': model,
            'year': year,
            if (color != null) 'color': color,
            'plate': plate,
            if (vin != null) 'vin': vin,
            if (vehicleType != null) 'vehicle_type': vehicleType,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// List all vehicles the driver owns (multi-vehicle 2026-08-29).
  static Future<List<Map<String, dynamic>>> getVehicles() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/drivers/vehicles'), headers: h)
        .timeout(const Duration(seconds: 8));
    final data = _parse(res);
    final list = data['vehicles'] as List? ?? [];
    return list.cast<Map<String, dynamic>>();
  }

  /// Add a NEW vehicle (does not touch the existing one).
  static Future<Map<String, dynamic>> addVehicle({
    required String make,
    required String model,
    required int year,
    String? color,
    required String plate,
    String? vin,
    int? doors,
    int? seatbelts,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/vehicles'),
          headers: h,
          body: jsonEncode({
            'make': make,
            'model': model,
            'year': year,
            if (color != null) 'color': color,
            'plate': plate,
            if (vin != null) 'vin': vin,
            if (doors != null) 'doors': doors,
            if (seatbelts != null) 'seatbelts': seatbelts,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Mark one vehicle as the active one (the one that receives trips).
  static Future<Map<String, dynamic>> useVehicle(int vehicleId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/vehicles/$vehicleId/use'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Remove a vehicle. If it was active, the oldest approved one becomes
  /// active; if none are approved, the driver is offline.
  static Future<Map<String, dynamic>> deleteVehicle(int vehicleId) async {
    final h = await _authHeaders();
    final res = await _client
        .delete(
          Uri.parse('$_baseUrl/drivers/vehicles/$vehicleId'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  DOCUMENT  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Get all driver documents. If [vehicleId] is given, only documents for
  /// that vehicle are returned (multi-vehicle 2026-08-29).
  static Future<List<Map<String, dynamic>>> getDocuments(
      {int? vehicleId}) async {
    final h = await _authHeaders();
    final uri = vehicleId != null
        ? Uri.parse('$_baseUrl/drivers/documents?vehicle_id=$vehicleId')
        : Uri.parse('$_baseUrl/drivers/documents');
    final res =
        await _client.get(uri, headers: h).timeout(const Duration(seconds: 8));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    return [];
  }

  /// Upload a document via multipart file upload (no base64 overhead).
  /// [filePath] is the local file path to upload.
  /// [vehicleId] links vehicle-level docs (insurance/registration/inspection)
  /// to a specific car (multi-vehicle 2026-08-29).
  static Future<Map<String, dynamic>> uploadDocument({
    required String docType,
    String? photoBase64,
    String? docNumber,
    String? expiryDate,
    String? filePath,
    int? vehicleId,
  }) async {
    // ── Multipart upload (preferred — sends raw file, no base64 bloat) ──
    if (filePath != null) {
      final h = await _authHeaders();
      final uri = Uri.parse('$_baseUrl/drivers/documents/upload');
      final req = http.MultipartRequest('POST', uri);
      // Copy auth headers (skip content-type — multipart sets its own)
      h.forEach((k, v) {
        if (k.toLowerCase() != 'content-type') req.headers[k] = v;
      });
      req.fields['doc_type'] = docType;
      if (vehicleId != null) req.fields['vehicle_id'] = vehicleId.toString();
      req.files.add(await http.MultipartFile.fromPath('file', filePath));
      debugPrint(
          '[ApiService] uploadDocument($docType) multipart file=${filePath.split('/').last} → $uri');
      final streamed = await req.send().timeout(const Duration(seconds: 60));
      final res = await http.Response.fromStream(streamed);
      debugPrint(
          '[ApiService] uploadDocument($docType) response: ${res.statusCode}');
      if (res.statusCode >= 300) {
        debugPrint(
            '[ApiService] uploadDocument ERROR: status=${res.statusCode}');
      }
      return _parse(res);
    }

    // ── Fallback: base64 JSON upload (legacy) ──
    final h = await _authHeaders();
    final payload = jsonEncode({
      'doc_type': docType,
      if (photoBase64 != null) 'photo': photoBase64,
      if (docNumber != null) 'doc_number': docNumber,
      if (expiryDate != null) 'expiry_date': expiryDate,
      if (vehicleId != null) 'vehicle_id': vehicleId,
    });
    debugPrint(
        '[ApiService] uploadDocument($docType) base64 payload=${(payload.length / 1024).toStringAsFixed(0)}KB');
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/documents'),
          headers: h,
          body: payload,
        )
        .timeout(const Duration(seconds: 60));
    debugPrint(
        '[ApiService] uploadDocument($docType) response: ${res.statusCode}');
    if (res.statusCode >= 300) {
      debugPrint('[ApiService] uploadDocument ERROR: status=${res.statusCode}');
    }
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  RATING  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Submit a rating for a trip.
  static Future<Map<String, dynamic>> rateTrip({
    required int tripId,
    required int stars,
    String? comment,
    double tipAmount = 0.0,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/rate'),
          headers: h,
          body: jsonEncode({
            'stars': stars,
            if (comment != null) 'comment': comment,
            'tip_amount': tipAmount,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// The driver's report about the rider of a trip he just finished (the
  /// end-of-trip page, under 3 stars): `POST /trips/{id}/driver-report`.
  /// Returns the HTTP status and the server's `detail` — 200 stored, 409
  /// `already_reported` (it is there already) or `trip_not_finished` (the
  /// completion has not landed yet). Throws only when no answer came.
  static Future<({int status, String detail})> reportTripRider({
    required int tripId,
    required String text,
    int? stars,
  }) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/driver-report'),
          headers: h,
          body: jsonEncode({
            'text': text,
            if (stars != null) 'stars': stars,
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 401) _signal401(res);
    var detail = '';
    try {
      final m = jsonDecode(res.body);
      if (m is Map) detail = '${m['detail'] ?? ''}';
    } catch (_) {}
    return (status: res.statusCode, detail: detail);
  }

  /// The stars a driver gives the rider of a trip he just finished (the
  /// end-of-trip page, every rating): `POST /trips/{id}/driver-rating`.
  /// `POST /trips/{id}/rate` is the rider's only and answers a driver 403.
  /// Returns the HTTP status and the server's `detail` — 200 stored (a
  /// second call answers what is kept and changes nothing), 409
  /// `trip_not_finished` (the completion has not landed yet). Throws only
  /// when no answer came.
  static Future<({int status, String detail})> rateTripRider({
    required int tripId,
    required int stars,
    List<String> tags = const [],
  }) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/driver-rating'),
          headers: h,
          body: jsonEncode({
            'stars': stars,
            if (tags.isNotEmpty) 'tags': tags,
          }),
        )
        .timeout(const Duration(seconds: 10));
    if (res.statusCode == 401) _signal401(res);
    var detail = '';
    try {
      final m = jsonDecode(res.body);
      if (m is Map) detail = '${m['detail'] ?? ''}';
    } catch (_) {}
    return (status: res.statusCode, detail: detail);
  }

  /// Get ratings for a user.
  static Future<Map<String, dynamic>> getUserRatings(int userId) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/users/$userId/ratings'), headers: h)
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  ACTIVE TRIP
  // ═══════════════════════════════════════════════════════

  /// Ultra-lightweight trip status poll — raw SQL on backend, no ORM joins.
  /// Primary channel for rider tracking screen status updates.
  static Future<Map<String, dynamic>?> pollTripStatus(int tripId) async {
    final h = await _authHeaders();
    try {
      final res = await _client
          .get(Uri.parse('$_baseUrl/trips/$tripId/poll'), headers: h)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic>) return body;
        debugPrint(
            '[ApiService] pollTripStatus($tripId) — unexpected body type');
        return null;
      }
      // H3 fix: previously all non-200 responses returned null silently,
      // which masked 401 (session expired) and 5xx (backend down) errors
      // and left the rider tracking screen completely blind.
      debugPrint(
        '[ApiService] pollTripStatus($tripId) status=${res.statusCode}',
      );
    } catch (e) {
      debugPrint('[ApiService] pollTripStatus($tripId) error: $e');
    }
    return null;
  }

  /// Fetch the current user's active (in-progress) trip, if any.
  /// Returns null if no active trip exists.
  /// What /trips/active says, without guessing on a failure: '' when the
  /// server answered "no active trip", the trip's status when it has one,
  /// null when it could not be read (timeout, the 502 of a Railway
  /// redeploy) — never take that as "no trip" (rule #21).
  static Future<String?> activeTripStatusOrNull() async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .get(Uri.parse('$_baseUrl/trips/active'), headers: h)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body);
      if (body == null || (body is String && body == 'null')) return '';
      if (body is Map<String, dynamic>) {
        return (body['status'] ?? '').toString().toLowerCase();
      }
    } catch (e) {
      debugPrint('[ApiService] activeTripStatusOrNull error: $e');
    }
    return null;
  }

  static Future<Map<String, dynamic>?> getActiveTrip() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/trips/active'), headers: h)
        .timeout(const Duration(seconds: 8));
    if (res.statusCode == 200) {
      final body = jsonDecode(res.body);
      if (body == null || (body is String && body == 'null')) return null;
      if (body is Map<String, dynamic>) return body;
    }
    return null;
  }

  /// Get driver's last known location for a trip.
  /// Used by rider tracking screen to show car immediately on open.
  static Future<Map<String, dynamic>?> getDriverLocation(int tripId) async {
    try {
      final h = await _authHeaders();
      final res = await _client
          .get(Uri.parse('$_baseUrl/trips/$tripId/driver-location'), headers: h)
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        if (body is Map<String, dynamic>) return body;
      }
    } catch (e) {
      debugPrint('[ApiService] getDriverLocation($tripId) error: $e');
    }
    return null;
  }

  // ═══════════════════════════════════════════════════════
  //  CHAT  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Send a chat message during a trip.
  static Future<Map<String, dynamic>> sendChatMessage({
    required int tripId,
    required String message,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/chat'),
          headers: h,
          body: jsonEncode({'message': message}),
        )
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Get chat messages for a trip.
  /// When [peek] is true, the server does NOT mark messages as read —
  /// used by the unread-count badge so it can keep displaying the count
  /// without forcing read state.
  static Future<List<Map<String, dynamic>>> getChatMessages(
    int tripId, {
    bool peek = false,
  }) async {
    final h = await _authHeaders();
    final qs = peek ? '?peek=true' : '';
    final res = await _client
        .get(Uri.parse('$_baseUrl/trips/$tripId/chat$qs'), headers: h)
        .timeout(const Duration(seconds: 8));
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    return [];
  }

  // ═══════════════════════════════════════════════════════
  //  NOTIFICATION  ENDPOINTS
  // ═══════════════════════════════════════════════════════

  /// Get user notifications.
  /// ✅ QUICK WIN #3: Added 5s cache for notification list
  /// Short TTL keeps them fresh while reducing API load
  static Future<List<Map<String, dynamic>>> getNotifications(
      {bool useCache = true}) async {
    final h = await _authHeaders();
    final res = await _cachedGet(
      Uri.parse('$_baseUrl/notifications'),
      headers: h,
      cacheTtl: const Duration(seconds: 5),
      useCache: useCache,
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final list = jsonDecode(res.body) as List;
      return list.cast<Map<String, dynamic>>();
    }
    _signal401(res);
    return [];
  }

  /// Mark a notification as read.
  static Future<void> markNotificationRead(int notifId) async {
    final h = await _authHeaders();
    await _client
        .patch(Uri.parse('$_baseUrl/notifications/$notifId/read'), headers: h)
        .timeout(const Duration(seconds: 5));
  }

  /// Mark all notifications as read.
  static Future<void> markAllNotificationsRead() async {
    final h = await _authHeaders();
    await _client
        .post(Uri.parse('$_baseUrl/notifications/read-all'), headers: h)
        .timeout(const Duration(seconds: 5));
  }

  static Future<void> deleteNotification(int notifId) async {
    final h = await _authHeaders();
    final res = await _client
        .delete(Uri.parse('$_baseUrl/notifications/$notifId'), headers: h)
        .timeout(const Duration(seconds: 5));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Notification delete failed (${res.statusCode})');
    }
  }

  // ═══════════════════════════════════════════════════════
  //  FORGOT PASSWORD
  // ═══════════════════════════════════════════════════════

  /// Request a password reset code.
  static Future<Map<String, dynamic>> forgotPassword(String identifier) async {
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/forgot-password'),
          headers: _jsonHeaders(),
          body: jsonEncode({'identifier': identifier}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Reset password with the code received.
  static Future<Map<String, dynamic>> resetPassword({
    required String code,
    required String newPassword,
  }) async {
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/reset-password'),
          headers: _jsonHeaders(),
          body: jsonEncode({'code': code, 'new_password': newPassword}),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  PROMO CODE
  // ═══════════════════════════════════════════════════════

  /// Validate and redeem a promo code.
  /// Returns `{"code": "...", "discount_percent": 15, "message": "..."}`.
  static Future<Map<String, dynamic>> validatePromoCode(String code) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/promo/validate'),
          headers: h,
          body: jsonEncode({'code': code}),
        )
        .timeout(const Duration(seconds: 8));
    return _parse(res);
  }

  /// Create a PayPal order via backend proxy (secrets stay server-side).
  /// Returns `{ order_id, approval_url }`.
  static Future<Map<String, dynamic>> createPayPalOrder({
    required String amount,
    String currency = 'USD',
    String description = 'Cruise ride payment',
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/paypal/create-order'),
          headers: h,
          body: jsonEncode({
            'amount': amount,
            'currency': currency,
            'description': description,
          }),
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  /// Capture a PayPal order after user approval.
  static Future<Map<String, dynamic>> capturePayPalOrder(String orderId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/payments/paypal/capture-order'),
          headers: h,
          body: jsonEncode({'order_id': orderId}),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  RIDER PAYMENT METHODS (server-synced)
  // ═══════════════════════════════════════════════════════

  static Future<List<Map<String, dynamic>>> getRiderPaymentMethods() async {
    final h = await _authHeaders();
    final res = await _cachedGet(
      Uri.parse('$_baseUrl/riders/payment-methods'),
      headers: h,
      cacheTtl: const Duration(seconds: 30),
    );
    final body = _parse(res);
    if (body is List) return (body as List).cast<Map<String, dynamic>>();
    final wrapped = body['data'];
    if (wrapped is List) return wrapped.cast<Map<String, dynamic>>();
    return [];
  }

  static Future<Map<String, dynamic>> addRiderPaymentMethod({
    required String methodType,
    required String displayName,
    String? stripePmId,
    bool setDefault = false,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/riders/payment-methods'),
          headers: h,
          body: jsonEncode({
            'method_type': methodType,
            'display_name': displayName,
            if (stripePmId != null) 'stripe_pm_id': stripePmId,
            'set_default': setDefault,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  static Future<void> deleteRiderPaymentMethod(int pmId) async {
    final h = await _authHeaders();
    await _client
        .delete(Uri.parse('$_baseUrl/riders/payment-methods/$pmId'), headers: h)
        .timeout(const Duration(seconds: 10));
  }

  static Future<void> setDefaultRiderPaymentMethod(int pmId) async {
    final h = await _authHeaders();
    await _client
        .patch(
          Uri.parse('$_baseUrl/riders/payment-methods/$pmId/default'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
  }

  // ═══════════════════════════════════════════════════════
  //  TRIP CHARGE
  // ═══════════════════════════════════════════════════════

  /// Multi-stop v1 (2026-08-05): add ONE extra stop to a live trip. The
  /// extra was quoted client-side from the street-routed delta
  /// (stop_pricing.dart); the backend clamps it to its honest band and
  /// folds it into the fare.
  static Future<Map<String, dynamic>> addTripStop({
    required int tripId,
    required double lat,
    required double lng,
    required String label,
    required int extraCents,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/stops'),
          headers: h,
          body: jsonEncode({
            'lat': lat,
            'lng': lng,
            'label': label,
            'extra_cents': extraCents,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Move a live trip's destination. [newFare] is the full re-priced
  /// fare (old fare + signed street-routed delta, floored at \$3).
  static Future<Map<String, dynamic>> changeTripDestination({
    required int tripId,
    required double lat,
    required double lng,
    required String label,
    double? newFare,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .patch(
          Uri.parse('$_baseUrl/trips/$tripId/destination'),
          headers: h,
          body: jsonEncode({
            'lat': lat,
            'lng': lng,
            'label': label,
            if (newFare != null) 'new_fare': newFare,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Charge the rider's saved default card for a completed trip.
  /// Returns the charge result: {status, payment_intent_id, amount, error?}
  static Future<Map<String, dynamic>> chargeTrip(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/charge'),
          headers: h,
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  STRIPE SETUP INTENT
  // ═══════════════════════════════════════════════════════

  /// Create a Stripe SetupIntent for saving a card for future off-session charges.
  /// Returns the client_secret needed to confirm via Stripe SDK.
  static Future<String?> createSetupIntent() async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/payments/setup-intent'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    final data = _parse(res);
    return data['client_secret'] as String?;
  }

  // ═══════════════════════════════════════════════════════
  //  RIDER PAYMENT METHOD SYNC
  // ═══════════════════════════════════════════════════════

  /// Sync a Stripe PaymentMethod to the backend so it survives app reinstalls
  /// and is available for off-session charging.
  static Future<Map<String, dynamic>> syncPaymentMethodToBackend({
    required String stripePaymentMethodId,
    required String type,
    required String last4,
    required String brand,
    bool setDefault = true,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/users/me/payment-methods/sync'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode({
            'stripe_pm_id': stripePaymentMethodId,
            'method_type': type,
            'display_name':
                '${brand[0].toUpperCase()}${brand.substring(1)} ending in $last4',
            'set_default': setDefault,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Persist the card behind a confirmed Apple Pay / Google Pay intent so
  /// the booking gate and the scheduled dispatcher can charge it
  /// off-session (2026-08-29: a wallet-only rider hit "No payment method
  /// on file" booking a scheduled ride).
  static Future<Map<String, dynamic>> saveWalletMethod({
    String? paymentIntentId,
    String? setupIntentId,
    required String methodType, // 'apple_pay' | 'google_pay'
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/payments/save-wallet-method'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode({
            if (paymentIntentId != null) 'payment_intent_id': paymentIntentId,
            if (setupIntentId != null) 'setup_intent_id': setupIntentId,
            'method_type': methodType,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Fetch the rider's saved payment methods from the backend.
  /// Used to restore cards after app reinstall.
  static Future<List<Map<String, dynamic>>> getMyPaymentMethods() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/users/me/payment-methods'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    final dynamic data = _parse(res);
    final dynamic listSource =
        data is Map<String, dynamic> ? data['data'] : data;
    if (listSource is List) {
      final out = <Map<String, dynamic>>[];
      final listData = listSource;
      for (var i = 0; i < listData.length; i++) {
        final dynamic item = listData[i];
        if (item is Map<String, dynamic>) {
          out.add(item);
        } else if (item is Map) {
          out.add(Map<String, dynamic>.from(item));
        }
      }
      return out;
    }
    return [];
  }

  // ═══════════════════════════════════════════════════════
  //  STRIPE LINK / FINANCIAL CONNECTIONS (BANK ACCOUNT)
  // ═══════════════════════════════════════════════════════

  /// List the rider's linked US bank accounts (ACH). Each entry has
  /// stripe_pm_id, bank_name and last4. Empty list when none/Stripe off.
  static Future<List<Map<String, dynamic>>> getBankAccounts() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/stripe/bank-accounts'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    final dynamic data = _parse(res);
    if (data is Map<String, dynamic>) {
      final accounts = data['accounts'];
      if (accounts is List) {
        final out = <Map<String, dynamic>>[];
        for (final item in accounts) {
          if (item is Map<String, dynamic>) {
            out.add(item);
          } else if (item is Map) {
            out.add(Map<String, dynamic>.from(item));
          }
        }
        return out;
      }
    }
    return [];
  }

  /// Create a Stripe Financial Connections session for bank account linking.
  static Future<Map<String, dynamic>?>
      createFinancialConnectionsSession() async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/stripe/financial-connections'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Convert a Financial Connections account (fca_...) into an attached
  /// us_bank_account PaymentMethod on the backend. Returns the display
  /// info (bank name / last4 / stripe_pm_id) or throws on failure.
  static Future<Map<String, dynamic>?> attachBankAccount(
      String accountId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/stripe/bank-accounts/attach'),
          headers: h,
          body: jsonEncode({'account_id': accountId}),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Create a Stripe Billing Portal session for Link payment method management.
  static Future<Map<String, dynamic>?> createLinkSession() async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/stripe/link-session'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  STRIPE PAYMENT INTENT
  // ═══════════════════════════════════════════════════════

  /// Create a Stripe PaymentIntent for authorizing a ride payment.
  /// Returns the full response map with client_secret, payment_intent_id, etc.
  static Future<Map<String, dynamic>> createPaymentIntent({
    required int amountCents,
    String currency = 'usd',
    String? paymentMethodId,
    int? tripId,
    bool holdOnly = false,
  }) async {
    final h = await _authHeaders();
    final body = <String, dynamic>{
      'amount': amountCents,
      'currency': currency,
      if (holdOnly) 'hold_only': true,
    };
    if (paymentMethodId != null) body['payment_method_id'] = paymentMethodId;
    if (tripId != null) body['trip_id'] = tripId;
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/payments/create-intent'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Capture a previously authorized (held) PaymentIntent.
  /// Called when the trip is completed to finalize the charge.
  static Future<Map<String, dynamic>> capturePaymentIntent(
    String paymentIntentId,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/payments/capture/$paymentIntentId'),
          headers: h,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Cancel a held PaymentIntent when rider cancels before trip starts.
  static Future<void> cancelPaymentIntent(String paymentIntentId) async {
    try {
      final h = await _authHeaders();
      await _client
          .post(
            Uri.parse('$_baseUrl/payments/cancel/$paymentIntentId'),
            headers: h,
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('[ApiService] cancelPaymentIntent failed: $e');
    }
  }

  // ═══════════════════════════════════════════════════════
  //  REFUNDS
  // ═══════════════════════════════════════════════════════

  /// Request a refund for a paid trip. [amount] null = full refund.
  static Future<Map<String, dynamic>> refundTrip(
    int tripId, {
    double? amount,
    String reason = 'requested_by_customer',
  }) async {
    final h = await _authHeaders();
    final body = <String, dynamic>{'reason': reason};
    if (amount != null) body['amount'] = amount;
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/refund'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  FARE BREAKDOWN
  // ═══════════════════════════════════════════════════════

  /// Get detailed fare breakdown for a trip.
  static Future<Map<String, dynamic>> getFareBreakdown(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/trips/$tripId/fare-breakdown'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  SURGE PRICING
  // ═══════════════════════════════════════════════════════

  /// Get current surge multiplier for a location.
  static Future<Map<String, dynamic>> getCurrentSurge(
    double lat,
    double lng,
  ) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/surge/current?lat=$lat&lng=$lng'),
          headers: h,
        )
        .timeout(const Duration(seconds: 5));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  SAFETY / SOS
  // ═══════════════════════════════════════════════════════

  /// Send SOS alert with location to trusted contacts via backend.
  static Future<Map<String, dynamic>> sendSosAlert({
    required double lat,
    required double lng,
    required int tripId,
    required List<String> contactPhones,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/safety/sos-alert'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode({
            'lat': lat,
            'lng': lng,
            'trip_id': tripId,
            'contact_phones': contactPhones,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Report a zero-tolerance (drug/alcohol) violation by a driver.
  /// Per Fla. Stat. § 627.748(10) the backend suspends the driver
  /// immediately while the complaint is investigated.
  static Future<Map<String, dynamic>> reportZeroTolerance({
    int? tripId,
    int? driverId,
    String category = 'impairment',
    String? description,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/safety/zero-tolerance/report'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode({
            if (tripId != null) 'trip_id': tripId,
            if (driverId != null) 'driver_id': driverId,
            'category': category,
            if (description != null) 'description': description,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  BACKGROUND CHECK
  // ═══════════════════════════════════════════════════════

  /// Initiate a background check for the current driver via Checkr.
  static Future<Map<String, dynamic>> initiateBackgroundCheck({
    String? firstName,
    String? lastName,
    String? dob,
    String? ssnLast4,
    String? licenseNumber,
    String? licenseState,
  }) async {
    final h = await _authHeaders();
    final body = <String, dynamic>{};
    if (firstName != null) body['first_name'] = firstName;
    if (lastName != null) body['last_name'] = lastName;
    if (dob != null) body['dob'] = dob;
    if (ssnLast4 != null) body['ssn_last4'] = ssnLast4;
    if (licenseNumber != null) body['license_number'] = licenseNumber;
    if (licenseState != null) body['license_state'] = licenseState;
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/drivers/background-check'),
          headers: h,
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  /// Get the current background check status.
  static Future<Map<String, dynamic>> getBackgroundCheckStatus() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/drivers/background-check/status'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Fetch the standalone "Background Check Disclosure and Authorization"
  /// document (FCRA). Returns `{document_id, version, content_hash,
  /// content_markdown}`.
  static Future<Map<String, dynamic>> fetchBackgroundCheckDisclosure() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/legal/background-check-disclosure'),
          headers: h,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Record acceptance of the Background Check Disclosure and Authorization.
  /// FCRA requires this consent to be logged separately from ToS/privacy/ICA.
  static Future<Map<String, dynamic>> recordBackgroundCheckConsent({
    required String version,
    required String contentHash,
    required String deviceInfo,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/consent'),
          headers: h,
          body: jsonEncode({
            'consent_type': 'background_check_disclosure',
            'action': 'accepted',
            'version': version,
            'document_id': 'background_check_disclosure_authorization',
            'content_hash': contentHash,
            'device_info': deviceInfo,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Fetch the Cruiseinride Driver Terms of Service document
  /// (Cruise in Ride, Inc. / Florida). Returns `{document_id, version,
  /// content_hash, content_markdown}`.
  static Future<Map<String, dynamic>> fetchDriverTermsOfService() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/legal/driver-terms-of-service'),
          headers: h,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Record acceptance of the Cruiseinride Driver Terms of Service.
  /// Logged as its own consent type, separate from the FCRA background
  /// check disclosure and the Independent Contractor Agreement.
  static Future<Map<String, dynamic>> recordDriverTermsConsent({
    required String version,
    required String contentHash,
    required String deviceInfo,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/consent'),
          headers: h,
          body: jsonEncode({
            'consent_type': 'driver_terms_of_service',
            'action': 'accepted',
            'version': version,
            'document_id': 'driver_terms_of_service',
            'content_hash': contentHash,
            'device_info': deviceInfo,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  // ── Digital contracts (e-acceptance, 2026-10-21 — Uber-style) ────────────
  //
  // The five required driver contracts live server-side (legal_documents
  // table, dispatch-editable). Acceptance is a ConsentLog row with the full
  // evidence (version, content hash, IP, user agent, device info, exact
  // timestamp); can_go_online refuses drivers with any contract pending.

  /// `{contracts: [{slug, title_en, title_es, version, accepted_version,
  /// accepted_at, needs_acceptance}], all_current}` for the signed-in driver.
  static Future<Map<String, dynamic>> getContracts() async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/legal/contracts'), headers: h)
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Full markdown of one contract: `{slug, title, version, locale,
  /// content_markdown, content_hash}` (EN fallback when `lang` is missing).
  static Future<Map<String, dynamic>> getContract(String slug,
      {String lang = 'en'}) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/legal/contracts/$slug?lang=$lang'),
            headers: h)
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Record the verifiable e-acceptance of one contract. The version must
  /// be the current one — a stale text can never be signed (400).
  static Future<Map<String, dynamic>> acceptContract({
    required String slug,
    required String version,
    required String contentHash,
    String deviceInfo = '',
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/legal/contracts/$slug/accept'),
          headers: h,
          body: jsonEncode({
            'version': version,
            'content_hash': contentHash,
            'device_info': deviceInfo,
          }),
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// The signed-copy PDF receipt (evidence block + the exact text the
  /// driver accepted), as raw bytes for save/share.
  static Future<Uint8List> downloadContractReceipt(String slug) async {
    final h = await _authHeaders();
    final res = await _client
        .get(Uri.parse('$_baseUrl/legal/contracts/$slug/receipt.pdf'),
            headers: h)
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw ApiException(res.statusCode, 'receipt download failed');
    }
    return res.bodyBytes;
  }

  /// Fetch the current user's consent history (all consent types).
  /// Returns the `items` list from `{items: [...]}`.
  static Future<List<Map<String, dynamic>>> fetchConsentHistory() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/auth/consent/history'),
          headers: h,
        )
        .timeout(const Duration(seconds: 15));
    final parsed = _parse(res);
    final items = parsed['items'];
    if (items is List) {
      return items.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  /// URL of the English CFPB "Summary of Your Rights Under the FCRA" PDF
  /// (current March 2023 model form).
  static String get backgroundCheckSummaryOfRightsUrlEn =>
      '$publicBaseUrl/static/legal/cfpb_summary_of_rights_en_2023-03.pdf';

  /// URL of the Spanish CFPB "Resumen de Sus Derechos bajo la FCRA" PDF
  /// (current March 2023 model form).
  static String get backgroundCheckSummaryOfRightsUrlEs =>
      '$publicBaseUrl/static/legal/cfpb_summary_of_rights_es_2023-03.pdf';

  // ═══════════════════════════════════════════════════════
  //  TRIP SHARING
  // ═══════════════════════════════════════════════════════

  /// Generate a share token/URL for a trip.
  static Future<Map<String, dynamic>> shareTrip(int tripId) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/trips/$tripId/share'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  DRIVER DEMAND HEATMAP
  // ═══════════════════════════════════════════════════════

  /// Get demand heatmap data for drivers.
  static Future<Map<String, dynamic>> getDriverDemandHeatmap(
    double lat,
    double lng, {
    double radiusKm = 10.0,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse(
            '$_baseUrl/drivers/demand-heatmap?lat=$lat&lng=$lng&radius_km=$radiusKm',
          ),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  FARE ESTIMATION
  // ═══════════════════════════════════════════════════════

  /// Estimate fare for a ride (server-side validation of client estimates).
  static Future<Map<String, dynamic>> estimateFare({
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    String vehicleType = 'comfort',
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse(
            '$_baseUrl/estimate-fare?pickup_lat=$pickupLat&pickup_lng=$pickupLng'
            '&dropoff_lat=$dropoffLat&dropoff_lng=$dropoffLng&vehicle_type=$vehicleType',
          ),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════
  //  PRIVACY & DATA EXPORT (GDPR/CCPA)
  // ═══════════════════════════════════════════════════════

  /// Export all user data for GDPR/CCPA compliance.
  static Future<Map<String, dynamic>> exportUserData() async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/auth/export-data'),
          headers: h,
        )
        .timeout(const Duration(seconds: 30));
    return _parse(res);
  }

  /// Record user consent action (terms, privacy, location, analytics, ads).
  static Future<Map<String, dynamic>> recordConsent({
    required String consentType,
    required String action, // 'accepted' or 'revoked'
    String? version,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/auth/consent'),
          headers: h,
          body: jsonEncode({
            'consent_type': consentType,
            'action': action,
            if (version != null) 'version': version,
          }),
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }

  /// Update device info and privacy preferences in one call.
  static Future<void> updateDeviceInfo({
    String? appVersion,
    String? deviceModel,
    String? osVersion,
    bool? privacyLocation,
    bool? privacyAnalytics,
    bool? privacyAds,
  }) async {
    final updates = <String, dynamic>{};
    if (appVersion != null) updates['app_version'] = appVersion;
    if (deviceModel != null) updates['device_model'] = deviceModel;
    if (osVersion != null) updates['os_version'] = osVersion;
    if (privacyLocation != null) updates['privacy_location'] = privacyLocation;
    if (privacyAnalytics != null)
      updates['privacy_analytics'] = privacyAnalytics;
    if (privacyAds != null) updates['privacy_ads'] = privacyAds;
    if (updates.isNotEmpty) {
      await updateMe(updates);
    }
  }

  // ═══════════════════════════════════════════════════════
  //  WALLET (Feature 12.2)
  // ═══════════════════════════════════════════════════════

  /// Get current wallet balance.
  /// Returns: {id, balance, currency, updated_at}
  static Future<Map<String, dynamic>> getWalletBalance() async {
    final h = await _authHeaders();
    final res = await _cachedGet(
      Uri.parse('$_baseUrl/wallet/balance'),
      headers: h,
      cacheTtl: const Duration(seconds: 10),
    );
    return _parse(res);
  }

  /// Get wallet transactions history.
  /// Returns: {balance, currency, transactions[]}
  static Future<Map<String, dynamic>> getWalletTransactions({
    int limit = 50,
    int offset = 0,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse(
              '$_baseUrl/wallet/transactions?limit=$limit&offset=$offset'),
          headers: h,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Top up wallet with amount.
  /// Returns: {status, new_balance, transaction}
  static Future<Map<String, dynamic>> topUpWallet({
    required double amount,
    String? paymentMethodId,
  }) async {
    final h = await _authHeaders();
    final body = <String, dynamic>{'amount': amount};
    if (paymentMethodId != null) body['payment_method_id'] = paymentMethodId;
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/wallet/top-up'),
          headers: {...h, 'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 20));
    return _parse(res);
  }

  /// Pay for a ride using wallet balance.
  /// Returns: {status, new_balance, amount_paid}
  static Future<Map<String, dynamic>> payRideWithWallet({
    required int tripId,
    required double amount,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/wallet/pay-ride?trip_id=$tripId&amount=$amount'),
          headers: h,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  STRIPE TERMINAL - TAP TO PAY (NFC Contactless Payments)
  // ═══════════════════════════════════════════════════════════════════════

  /// Obtiene un token de conexión para Stripe Terminal SDK
  static Future<String> getConnectionToken() async {
    final h = await _authHeaders();
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/stripe/connection-token'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    final data = _parse(res);
    return data['secret'] ?? '';
  }

  /// Crea un PaymentIntent para Tap to Pay
  static Future<Map<String, dynamic>> createTapToPayPaymentIntent({
    required int amount,
    String currency = 'usd',
    String? description,
  }) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final body = jsonEncode({
      'amount': amount,
      'currency': currency,
      'description': description ?? 'Cruise Ride Payment',
    });
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/stripe/create-payment-intent'),
          headers: h,
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Confirma un PaymentIntent de Tap to Pay
  static Future<Map<String, dynamic>> confirmTapToPayPayment({
    required String paymentIntentId,
  }) async {
    final h = await _authHeaders();
    h['Content-Type'] = 'application/json';
    final body = jsonEncode({
      'payment_intent_id': paymentIntentId,
    });
    final res = await _client
        .post(
          Uri.parse('$_baseUrl/stripe/capture-payment-intent'),
          headers: h,
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    return _parse(res);
  }

  /// Obtiene el estado de un PaymentIntent
  static Future<Map<String, dynamic>> getTapToPayPaymentStatus({
    required String paymentIntentId,
  }) async {
    final h = await _authHeaders();
    final res = await _client
        .get(
          Uri.parse('$_baseUrl/stripe/payment-status/$paymentIntentId'),
          headers: h,
        )
        .timeout(const Duration(seconds: 10));
    return _parse(res);
  }
}

/// Simple exception with HTTP status code.
class ApiException implements Exception {
  final int statusCode;
  final String message;
  const ApiException(this.statusCode, this.message);

  @override
  String toString() => 'ApiException($statusCode): $message';
}
