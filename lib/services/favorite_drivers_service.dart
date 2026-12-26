import 'package:flutter/foundation.dart';

import '../widgets/tracking/vehicle_identity.dart' show vehicleCarLine;
import 'api_service.dart';

/// A driver the rider saved (owner 2026-12-26). Only what the trip already
/// shows of a driver: "Nombre I.", photo, rating, car, category — never a
/// phone or a last name (the server sends nothing else).
@immutable
class FavoriteDriver {
  const FavoriteDriver({
    required this.driverId,
    required this.name,
    required this.firstName,
    this.photoUrl,
    this.rating,
    this.car = '',
    this.vehicleMake = '',
    this.vehicleModel = '',
    this.vehicleColor = '',
    this.vehicleType = '',
    this.ridesTogether = 0,
    this.lastRideAt,
    this.canTake,
  });

  final int driverId;

  /// "Carlos M."
  final String name;
  final String firstName;
  final String? photoUrl;
  final double? rating;

  /// The server's own line ("Suburban negra"), used when the parts are
  /// missing.
  final String car;
  final String vehicleMake;
  final String vehicleModel;
  final String vehicleColor;

  /// The canonical tier of the active car: "vip", "premium"…
  final String vehicleType;

  /// Completed trips between the two.
  final int ridesTogether;
  final DateTime? lastRideAt;

  /// Whether the active car may take the category asked about; null when
  /// no category was asked.
  final bool? canTake;

  /// The name to speak to the rider with: "Carlos".
  String get shortFirst => firstName.trim().isNotEmpty
      ? firstName.trim()
      : name.trim().split(' ').first;

  /// "Chevrolet Suburban negro" / "Black Chevrolet Suburban" in the app's
  /// language — the car as every other screen writes it.
  String carLine({required bool es}) {
    final line = vehicleCarLine(
        make: vehicleMake, model: vehicleModel, color: vehicleColor, es: es);
    return line.isNotEmpty ? line : car;
  }

  /// "Suburban negro" / "Black Suburban": the model and its color, for a
  /// line that also has to hold the category ("· VIP") beside a button.
  /// Without a model, the full line.
  String shortCarLine({required bool es}) {
    if (vehicleModel.isEmpty) return carLine(es: es);
    return vehicleCarLine(
        make: '', model: vehicleModel, color: vehicleColor, es: es);
  }

  static FavoriteDriver? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['driver_id'] as num?)?.toInt();
    if (id == null) return null;
    String str(String k) => (raw[k] ?? '').toString().trim();
    final photo = str('photo_url');
    return FavoriteDriver(
      driverId: id,
      name: str('name'),
      firstName: str('first_name'),
      photoUrl: photo.isEmpty ? null : photo,
      rating: (raw['rating'] as num?)?.toDouble(),
      car: str('car'),
      vehicleMake: str('vehicle_make'),
      vehicleModel: str('vehicle_model'),
      vehicleColor: str('vehicle_color'),
      vehicleType: str('vehicle_type'),
      ridesTogether: (raw['rides_together'] as num?)?.toInt() ?? 0,
      lastRideAt: DateTime.tryParse(str('last_ride_at')),
      canTake: raw['can_take'] is bool ? raw['can_take'] as bool : null,
    );
  }
}

/// What the rating page and the driver's profile need about one trip's
/// driver: saved already, may be saved, and how full the list is.
@immutable
class FavoriteTripStatus {
  const FavoriteTripStatus({
    required this.driverId,
    required this.firstName,
    required this.isFavorite,
    required this.canSave,
    required this.count,
    required this.max,
  });

  final int? driverId;
  final String firstName;
  final bool isFavorite;

  /// A completed trip between the two exists and the driver is still with
  /// Cruise.
  final bool canSave;
  final int count;
  final int max;

  bool get full => !isFavorite && count >= max;

  /// Nothing to show: no driver, or a driver who cannot be saved yet.
  bool get hidden => driverId == null || (!isFavorite && !canSave);

  static FavoriteTripStatus? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return FavoriteTripStatus(
      driverId: (raw['driver_id'] as num?)?.toInt(),
      firstName: (raw['first_name'] ?? '').toString().trim(),
      isFavorite: raw['is_favorite'] == true,
      canSave: raw['can_save'] == true,
      count: (raw['count'] as num?)?.toInt() ?? 0,
      max: (raw['max'] as num?)?.toInt() ?? 10,
    );
  }
}

/// Where a reservation's request for a favorite stands.
enum FavoriteRequestState {
  /// No favorite was asked for.
  none,

  /// Only the favorite sees it.
  waiting,

  /// Under 2 hours to the pickup: asked together with everyone.
  open,

  /// The favorite took it.
  taken,

  /// The time ran out, or someone else has it: it went to everyone.
  passed,

  /// The favorite said they cannot that day.
  declined,

  /// The rider changed to any driver.
  cancelled,
}

@immutable
class FavoriteRequestView {
  const FavoriteRequestView({
    required this.state,
    this.driver,
    this.deadline,
    this.ridesTogether = 0,
  });

  final FavoriteRequestState state;
  final FavoriteDriver? driver;

  /// When the favorite's time alone ends, on THIS phone's clock: the
  /// server's seconds left added to the moment the answer arrived, so a
  /// phone with the wrong time still counts right. Null = no clock.
  final DateTime? deadline;
  final int ridesTogether;

  bool get asking =>
      state == FavoriteRequestState.waiting ||
      state == FavoriteRequestState.open;

  /// Whole minutes left (rounded up), null without a clock.
  int? minutesLeft(DateTime now) {
    final d = deadline;
    if (d == null) return null;
    final secs = d.difference(now).inSeconds;
    if (secs <= 0) return 0;
    return (secs / 60).ceil();
  }

  static FavoriteRequestState _state(Object? raw) {
    switch ((raw ?? '').toString()) {
      case 'waiting':
        return FavoriteRequestState.waiting;
      case 'open':
        return FavoriteRequestState.open;
      case 'taken':
        return FavoriteRequestState.taken;
      case 'passed':
        return FavoriteRequestState.passed;
      case 'declined':
        return FavoriteRequestState.declined;
      case 'cancelled':
        return FavoriteRequestState.cancelled;
      default:
        return FavoriteRequestState.none;
    }
  }

  static FavoriteRequestView? fromJson(Object? raw, {DateTime? now}) {
    if (raw is! Map) return null;
    final secs = (raw['seconds_left'] as num?)?.toInt();
    return FavoriteRequestView(
      state: _state(raw['state']),
      driver: FavoriteDriver.fromJson(raw['driver']),
      deadline: secs == null
          ? null
          : (now ?? DateTime.now()).add(Duration(seconds: secs)),
      ridesTogether: (raw['rides_together'] as num?)?.toInt() ?? 0,
    );
  }
}

/// How saving a favorite ended.
enum FavoriteSaveResult { saved, full, noCompletedTrip, gone, failed }

/// The favorite the rider is about to reserve with: whether the server
/// will hold the reservation for that driver alone, and for how long.
typedef FavoriteIntent = ({bool exclusive, int waitMinutes});

typedef FavoriteCall = Future<({int status, dynamic body})> Function(
  String method,
  String path, {
  Map<String, dynamic>? body,
  Duration timeout,
});

/// The app's side of the favorite-drivers feature: thin calls over
/// [ApiService.favoriteDriversCall]. Nothing here throws — a call that got
/// no answer returns null / false, and no caller blocks a reservation on
/// it. A server without the feature answers 404: [supported] turns false
/// and the row that offers it stays hidden.
class FavoriteDriversService {
  FavoriteDriversService._();

  /// Test seam; the server by default.
  static FavoriteCall call = ApiService.favoriteDriversCall;

  /// Bumped whenever the list changed (saved, removed): pages showing it
  /// re-read.
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  /// null = not asked yet; false = this server has no favorite drivers.
  static bool? supported;

  static List<FavoriteDriver>? _last;

  /// The last list read with no category, for a first paint.
  static List<FavoriteDriver>? get cached => _last;

  @visibleForTesting
  static void resetForTest() {
    call = ApiService.favoriteDriversCall;
    supported = null;
    _last = null;
  }

  static bool _ok(int status) => status >= 200 && status < 300;

  static String _detail(dynamic body) =>
      body is Map ? (body['detail'] ?? '').toString() : '';

  /// The rider's favorites, newest first; with [vehicleType] each carries
  /// `canTake` for that category. Null = no answer (keep what is shown).
  static Future<List<FavoriteDriver>?> list({String? vehicleType}) async {
    final tier = (vehicleType ?? '').trim();
    final path = tier.isEmpty
        ? '/favorite-drivers'
        : '/favorite-drivers?vehicle_type=${Uri.encodeQueryComponent(tier)}';
    final r = await call('GET', path);
    if (r.status == 404) {
      supported = false;
      return null;
    }
    if (!_ok(r.status) || r.body is! Map) return null;
    supported = true;
    final raw = (r.body as Map)['favorites'];
    final out = <FavoriteDriver>[
      for (final f in (raw is List ? raw : const []))
        if (FavoriteDriver.fromJson(f) case final d?) d,
    ];
    if (tier.isEmpty) _last = out;
    return out;
  }

  /// Save the driver of [tripId] (the rating page) or [driverId].
  static Future<FavoriteSaveResult> save({int? driverId, int? tripId}) async {
    assert(driverId != null || tripId != null);
    final r = await call('POST', '/favorite-drivers', body: {
      if (driverId != null) 'driver_id': driverId,
      if (driverId == null && tripId != null) 'trip_id': tripId,
    });
    if (_ok(r.status)) {
      changed.value++;
      return FavoriteSaveResult.saved;
    }
    final detail = _detail(r.body);
    if (r.status == 409 && detail == 'favorites_full') {
      return FavoriteSaveResult.full;
    }
    if (r.status == 409 && detail == 'no_completed_trip') {
      return FavoriteSaveResult.noCompletedTrip;
    }
    if (r.status == 404) return FavoriteSaveResult.gone;
    return FavoriteSaveResult.failed;
  }

  static Future<bool> remove(int driverId) async {
    final r = await call('DELETE', '/favorite-drivers/$driverId');
    if (!_ok(r.status)) return false;
    _last = _last?.where((d) => d.driverId != driverId).toList();
    changed.value++;
    return true;
  }

  /// Saved already / may be saved, for the driver of [tripId]. Null = no
  /// answer or a server without the feature: show nothing.
  static Future<FavoriteTripStatus?> tripStatus(int tripId) async {
    final r = await call('GET', '/favorite-drivers/trip/$tripId');
    if (r.status == 404 && _detail(r.body) == 'Not Found') supported = false;
    if (!_ok(r.status)) return null;
    return FavoriteTripStatus.fromJson(r.body);
  }

  /// Said BEFORE the reservation is created, so the server holds it for
  /// that driver from its first instant (nobody else is told meanwhile).
  /// Null = the server did not take it: reserve as usual.
  static Future<FavoriteIntent?> registerIntent({
    required int driverId,
    required DateTime scheduledAt,
    required String vehicleType,
  }) async {
    final r = await call('POST', '/favorite-drivers/intent', body: {
      'driver_id': driverId,
      'scheduled_at': scheduledAt.toUtc().toIso8601String(),
      'vehicle_type': vehicleType,
    });
    if (!_ok(r.status) || r.body is! Map) return null;
    final m = r.body as Map;
    return (
      exclusive: m['exclusive'] == true,
      waitMinutes: (m['wait_minutes'] as num?)?.toInt() ?? 0,
    );
  }

  /// The rider went back to "any driver" (or the reservation failed).
  static Future<void> clearIntent() async {
    await call('DELETE', '/favorite-drivers/intent');
  }

  /// Ask [driverId] for the reservation just created. Safe to repeat: the
  /// server answers with the request it already holds.
  static Future<FavoriteRequestView?> askForTrip(int tripId, int driverId) async {
    final r = await call('POST', '/trips/$tripId/preferred-driver',
        body: {'driver_id': driverId});
    if (!_ok(r.status)) return null;
    return FavoriteRequestView.fromJson(r.body);
  }

  /// What the reservation's page shows.
  static Future<FavoriteRequestView?> requestOf(int tripId) async {
    final r = await call('GET', '/trips/$tripId/preferred-driver');
    if (!_ok(r.status)) return null;
    return FavoriteRequestView.fromJson(r.body);
  }

  /// "Cambiar a cualquier conductor".
  static Future<FavoriteRequestView?> switchToAny(int tripId) async {
    final r = await call('DELETE', '/trips/$tripId/preferred-driver');
    if (!_ok(r.status)) return null;
    return FavoriteRequestView.fromJson(r.body);
  }

  /// The driver: "No puedo ese día". True also when there was nothing left
  /// to answer (it already went to everyone).
  static Future<bool> decline(int tripId) async {
    final r = await call('POST', '/scheduled-trips/$tripId/favorite-decline');
    return _ok(r.status) ||
        (r.status == 409 && _detail(r.body) == 'not_waiting');
  }
}
