import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/haptic_service.dart';
import 'package:geolocator/geolocator.dart';

import '../config/api_keys.dart';
import '../config/page_transitions.dart';
import '../l10n/app_localizations.dart';
import '../models/lat_lng.dart';
import '../services/directions_service.dart';
import '../services/local_data_service.dart';
import '../services/place_ranking.dart' show placeDistanceText;
import '../services/places_service.dart';
import '../utils/place_label.dart';
import '../services/rider_heat_reporter.dart';
import '../widgets/neu_style.dart';
import '../widgets/place_glyph.dart';
import '../widgets/route_connector_line.dart';
import 'map_picker_screen.dart';
import 'ride_request_screen.dart';
import 'schedule_datetime_screen.dart';
import 'schedule_flow_entry.dart';

// ═══════════════════════════════════════════════════════════════════
//  Design tokens (match Shopify "vipRide__locPicker")
// ═══════════════════════════════════════════════════════════════════

const _gold = Color(0xFFE8C547);

// Field geometry the connector line is laid against: every field row is
// 14 + _kFieldContentH + 14 tall and its marker sits on the row's center,
// so the line can start and end exactly at the rings (owner 2026-11-08:
// "ese círculo y línea como el de la app" — the offer card's rail).
const double _kFieldPadV = 14;
const double _kFieldContentH = 24;
const double _kFieldPadH = 12;
const double _kRing = 13;
// The line touches each ring with a hairline of air, like the offer card.
const double _kRingGap = 1;
// Fondo negro puro como en la web
const _bg = Color(0xFF000000);
const _cardBg = Color(0xFF1A1A1F);

// ═══════════════════════════════════════════════════════════════════
//  PickupDropoffSearchScreen — locpicker port
// ═══════════════════════════════════════════════════════════════════

class PickupDropoffSearchScreen extends StatefulWidget {
  final String initialPickupText;
  final double? initialPickupLat;
  final double? initialPickupLng;
  // 2026-04-27 fix: when entered from the Schedule / Airport flow this
  // screen used to pushReplacement RideRequestScreen WITHOUT carrying
  // scheduledAt / isAirportTrip forward. Result: the next screen reset
  // to immediate-dispatch mode and the CTA showed "Request Ride"
  // instead of "Reserve Now". Now the schedule wrapper passes these
  // through and the screen forwards them on every push it does.
  final DateTime? scheduledAt;
  final bool isAirportTrip;

  /// 2026-08-22: the page is a LINK in the schedule chain (hub → addresses
  /// → datetime → booking). In chain mode a confirmed address pair continues
  /// to the Depart/Arrive wheels instead of pushing RideRequestScreen, and
  /// the map fine-tune step is skipped — the pin is confirmed at the end,
  /// on the pickup page.
  final bool scheduleChain;

  /// Calendar shortcut prefill: the event start seeds the datetime wheels.
  final DateTime? schedulePrefill;

  const PickupDropoffSearchScreen({
    super.key,
    this.initialPickupText = 'Current location',
    this.initialPickupLat,
    this.initialPickupLng,
    this.scheduledAt,
    this.isAirportTrip = false,
    this.scheduleChain = false,
    this.schedulePrefill,
  });

  @override
  State<PickupDropoffSearchScreen> createState() =>
      _PickupDropoffSearchScreenState();
}

class _PickupDropoffSearchScreenState extends State<PickupDropoffSearchScreen> {
  final _placesService = PlacesService(ApiKeys.webServices);

  final _pickupCtrl = TextEditingController();
  final _dropoffCtrl = TextEditingController();
  final _pickupFocus = FocusNode();
  final _dropoffFocus = FocusNode();

  List<PlaceSuggestion> _suggestions = [];
  bool _loading = false;
  Timer? _debounce;
  List<FavoritePlace> _favorites = [];
  List<String> _recents = [];

  // Camera state captured from the last map-picker confirm — lets
  // RideRequestScreen boot at the exact same view and eliminates the
  // perceived "two-map" handoff flash.
  double? _handoffLat;
  double? _handoffLng;
  double? _handoffZoom;
  double? _handoffBearing;
  double? _handoffPitch;
  bool _handoffCover = false;

  bool _editingPickup = false;
  bool _editingDropoff = true;

  // Optional mid-trip stop ("+" on the fields card). The backend takes at
  // most ONE extra stop and only via the live-trip endpoint, so at booking
  // time it travels inside the notes line ("Stop: …") — see
  // ride_request_controller's notes composition.
  bool _editingStop = false;

  /// The rider emptied the pickup with its ✕ — until a new one is chosen,
  /// tapping the empty field doesn't fill in the GPS address again.
  bool _pickupCleared = false;
  bool _showStop = false;
  final _stopCtrl = TextEditingController();
  final _stopFocus = FocusNode();
  PlaceDetails? _stopDetails;
  String _stopLabel = '';

  /// In chain mode the page stops pushing RideRequestScreen once — the flag
  /// flips when the chain has already consumed the confirmed pair.
  bool _scheduleChainLive = false;

  /// The "when" chip's menu is showing (its chevron points up).
  bool _whenMenuOpen = false;

  PlaceDetails? _pickupDetails;
  PlaceDetails? _dropoffDetails;
  String _pickupLabel = '';
  String _dropoffLabel = '';

  double? _resolvedLat;
  double? _resolvedLng;

  @override
  void initState() {
    super.initState();
    _scheduleChainLive = widget.scheduleChain;
    // Now or reservation for the panel's "Pidiendo ahora" (2026-11-15).
    RiderHeatReporter.instance
        .setWhen(scheduledAt: widget.scheduledAt, later: _scheduleChainLive);

    _pickupCtrl.text = widget.initialPickupText;
    _pickupLabel = widget.initialPickupText;

    if (widget.initialPickupLat != null && widget.initialPickupLng != null) {
      _resolvedLat = widget.initialPickupLat;
      _resolvedLng = widget.initialPickupLng;
      _pickupDetails = PlaceDetails(
        address: widget.initialPickupText,
        lat: widget.initialPickupLat!,
        lng: widget.initialPickupLng!,
      );
      _resolveAddressFromCoords(widget.initialPickupLat!, widget.initialPickupLng!);
    } else {
      _resolveGpsPickup();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dropoffFocus.requestFocus();
    });
    _loadFavorites();
  }

  /// The default pickup text is the English 'Current location' (a constructor
  /// default can't read the localizations): in a Spanish app the field read
  /// "Current location" until the GPS address came back — or for good when it
  /// didn't (owner capture 2026-11-08). Swapped for the rider's language here.
  bool _placeholderLocalized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_placeholderLocalized) return;
    _placeholderLocalized = true;
    const english = 'Current location';
    final here = S.of(context).currentLocation;
    if (here == english) return;
    if (_pickupCtrl.text == english) _pickupCtrl.text = here;
    if (_pickupLabel == english) _pickupLabel = here;
    final d = _pickupDetails;
    if (d != null && d.address == english) {
      _pickupDetails = PlaceDetails(address: here, lat: d.lat, lng: d.lng);
    }
  }

  /// The pickup still shows the "Current location" placeholder, in either
  /// language (the constructor default is English; the field shows it
  /// translated).
  bool _isPickupPlaceholder(String text) =>
      text == widget.initialPickupText ||
      text == 'Current location' ||
      text == S.of(context).currentLocation;

  Future<void> _resolveGpsPickup() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 5));
      if (!mounted) return;
      _resolvedLat = pos.latitude;
      _resolvedLng = pos.longitude;
      final address = await _placesService
          .reverseGeocode(lat: pos.latitude, lng: pos.longitude)
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      // The rider emptied the field (✕) while this was resolving: it stays
      // empty — the answer must not come back and refill it.
      if (_pickupCleared) return;
      if (address != null && address.isNotEmpty) {
        setState(() {
          _pickupDetails = PlaceDetails(
            address: address,
            lat: pos.latitude,
            lng: pos.longitude,
          );
          _pickupLabel = address;
          _pickupCtrl.text = address;
        });
      } else {
        _pickupDetails = PlaceDetails(
          address: widget.initialPickupText,
          lat: pos.latitude,
          lng: pos.longitude,
        );
      }
    } catch (_) {
      // GPS unavailable — keep placeholder text
    }
  }

  Future<void> _resolveAddressFromCoords(double lat, double lng) async {
    try {
      final address = await _placesService
          .reverseGeocode(lat: lat, lng: lng)
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (address != null && address.isNotEmpty) {
        setState(() {
          _pickupDetails = PlaceDetails(address: address, lat: lat, lng: lng);
          _pickupLabel = address;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadFavorites() async {
    final favs = await LocalDataService.getFavorites();
    final recents = await LocalDataService.getRecentSearches();
    if (mounted) {
      setState(() {
        _favorites = favs;
        _recents = recents;
      });
    }
  }

  FavoritePlace? _findFavoriteByKey(String key) {
    for (final f in _favorites) {
      if (f.label.toLowerCase() == key.toLowerCase()) return f;
    }
    return null;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    // Left the page: the "typing an address" run on the panel is over.
    RiderHeatReporter.instance.typingDone();
    _pickupCtrl.dispose();
    _dropoffCtrl.dispose();
    _stopCtrl.dispose();
    _pickupFocus.dispose();
    _dropoffFocus.dispose();
    _stopFocus.dispose();
    super.dispose();
  }

  // ── Input handling ──

  void _onTextChanged(String text) {
    _debounce?.cancel();
    // The panel's live list (owner 2026-11-07): "typing an address" for the
    // pickup or the dropoff field — throttled in the reporter. The stop
    // field is not a booking step.
    if (!_editingStop) {
      if (_editingDropoff) {
        RiderHeatReporter.instance.typing('dropoff', text);
      } else if (_editingPickup) {
        RiderHeatReporter.instance.typing('pickup', text);
      }
    }
    if (text.trim().length < 2) {
      setState(() => _suggestions = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () {
      _search(text.trim());
    });
  }

  Future<void> _search(String query) async {
    setState(() => _loading = true);
    try {
      final results = await _placesService.autocomplete(
        query,
        latitude: _resolvedLat ?? widget.initialPickupLat,
        longitude: _resolvedLng ?? widget.initialPickupLng,
      );
      if (mounted) {
        setState(() {
          _suggestions = results;
          _loading = false;
        });
      }
    } catch (e, st) {
      debugPrint('❌ Address search error: $e');
      debugPrint('$st');
      if (mounted) {
        setState(() {
          _suggestions = [];
          _loading = false;
        });
      }
    }
  }

  Future<void> _onSuggestionTap(PlaceSuggestion suggestion) async {
    final details = await _placesService.details(suggestion.placeId);
    // Places lookup failed (network hiccup — more likely on a fast repeat):
    // before, the tap just died silently and the rider thought the flow was
    // broken (2026-08-25 report: wheels page "sometimes" never shows).
    if (details == null) {
      debugPrint('[ScheduleChain] place details lookup failed for '
          '${suggestion.placeId}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(S.of(context).connectionError),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }
    if (!mounted) return;

    // The business name and the street entrance (owner 2026-12-10, drawing
    // JMvGjssTAPDZTEvQJ7G1Jc): the address keeps "Crunch Fitness, …" so the
    // driver knows the place, and the pin starts where a car stops — the
    // address's access point on the street — not in the middle of the
    // building. Airports keep their own terminal flow.
    var place = details;
    String? placeName;
    if (suggestion.placeType != PlaceType.airport) {
      final entry = await _placesService.accessPoint(
          lat: details.lat, lng: details.lng);
      if (!mounted) return;
      placeName = suggestion.placeType != PlaceType.home &&
              isBusinessName(suggestion.mainText)
          ? suggestion.mainText!.trim()
          : null;
      place = PlaceDetails(
        address: placeLabel(placeName, details.address),
        lat: entry?.lat ?? details.lat,
        lng: entry?.lng ?? details.lng,
      );
      // The business's own point and address go with it: the map pages
      // find its door from them (front face, its own part of the building).
      RecentPlaceNames.remember(placeName, place.lat, place.lng,
          placeLat: details.lat,
          placeLng: details.lng,
          address: details.address);
    }
    // What the field shows: the named address for a business, the
    // suggestion's own words otherwise (unchanged).
    final label = placeName != null ? place.address : suggestion.description;

    if (_editingStop) {
      setState(() {
        _stopDetails = place;
        _stopLabel = label;
        _stopCtrl.text = label;
        _suggestions = [];
        // The stop is in — the next empty field takes the focus.
        if (_dropoffDetails == null) {
          _editingStop = false;
          _editingDropoff = true;
        }
      });
      if (_dropoffDetails == null) _dropoffFocus.requestFocus();
    } else if (_editingDropoff) {
      // Heat on the drivers' map (owner 2026-11-05): the dropoff raises the
      // rider's step at the pickup — or where they are, if none is typed.
      final pLat = _pickupDetails?.lat ?? widget.initialPickupLat;
      final pLng = _pickupDetails?.lng ?? widget.initialPickupLng;
      RiderHeatReporter.instance.typingDone();
      if (pLat != null && pLng != null) {
        RiderHeatReporter.instance.dropoff(
          pLat,
          pLng,
          pickupAddress: _pickupLabel,
          dropoffLat: place.lat,
          dropoffLng: place.lng,
          dropoffAddress: label,
        );
      }
      setState(() {
        _dropoffDetails = place;
        _dropoffLabel = label;
        _dropoffCtrl.text = label;
        _suggestions = [];
      });
      // Always open the MapPicker centered on the chosen address so the
      // rider can fine-tune the exact dropoff pin before we route to
      // ride_request — matches the live web behavior where tapping a
      // dropoff suggestion drops the rider into the map confirm step.
      // In the schedule chain the pin confirm happens at the END (the
      // pickup page), so the chain continues straight to the wheels.
      if (_pickupDetails != null) {
        if (_scheduleChainLive) {
          await _continueScheduleChain();
        } else {
          await _confirmDropoffOnMap(place);
        }
      } else {
        if (mounted) {
          setState(() {
            _editingPickup = true;
            _editingDropoff = false;
          });
        }
        _pickupFocus.requestFocus();
      }
    } else {
      RiderHeatReporter.instance.typingDone();
      final chosenDropoff = _dropoffDetails;
      if (chosenDropoff != null) {
        RiderHeatReporter.instance.dropoff(
          place.lat,
          place.lng,
          pickupAddress: label,
          dropoffLat: chosenDropoff.lat,
          dropoffLng: chosenDropoff.lng,
          dropoffAddress: _dropoffLabel.isNotEmpty
              ? _dropoffLabel
              : chosenDropoff.address,
        );
      } else {
        RiderHeatReporter.instance.pickup(
          place.lat,
          place.lng,
          pickupAddress: label,
        );
      }
      setState(() {
        _pickupDetails = place;
        _pickupCleared = false;
        _pickupLabel = label;
        _pickupCtrl.text = label;
        _suggestions = [];
      });
      if (_dropoffDetails != null) {
        _returnResults();
      } else {
        setState(() {
          _editingPickup = false;
          _editingDropoff = true;
        });
        _dropoffFocus.requestFocus();
      }
    }
    // Record recent
    if (suggestion.description.isNotEmpty) {
      await LocalDataService.addRecentSearch(suggestion.description);
      if (mounted) _loadFavorites();
    }
  }

  /// Push the single-canvas picker pre-centered on [seed] so the rider
  /// can nudge the pin to the exact dropoff location, then confirm to
  /// go straight to route preview — same flow as "Choose on map".
  Future<void> _confirmDropoffOnMap(PlaceDetails seed) async {
    HapticService.lightImpact();
    if (!mounted) return;

    // ── Single-canvas map picker (same as _openMapPicker) ──
    // Instead of pushing the old separate MapPickerScreen that creates
    // its own Mapbox instance, we pushReplacement straight into
    // RideRequestScreen's pickingLocation phase. The same Mapbox canvas
    // then drives picker → confirm → route preview with zero teleports.
    setState(() => _handoffCover = true);
    // push, NOT pushReplacement: replacing this screen left the picker
    // sitting directly on top of the home screen, so its back arrow
    // dropped the rider all the way home instead of back to the search
    // they came from. Keeping this screen on the stack is cheap — it
    // holds no map instance.
    _pushPicker(
      RideRequestScreen(
          initialPickupDetails: _pickupDetails,
          initialDropoffDetails: seed,
          initialPickupLabel: _pickupLabel,
          initialDropoffLabel: seed.address,
          handoffLat: seed.lat,
          handoffLng: seed.lng,
          pickerMode: true,
          pickerIsPickup: false,
          // The stop survives the pin-confirm: the booking continues in
          // THIS same canvas, so it must arrive here too.
          initialStopAddress: _stopDetails != null
              ? (_stopLabel.isNotEmpty ? _stopLabel : _stopDetails!.address)
              : null,
          initialStopLat: _stopDetails?.lat,
          initialStopLng: _stopDetails?.lng,
          // Forward Schedule/Airport context so the destination CTA
          // says "Reserve Now" instead of "Request Ride".
          scheduledAt: widget.scheduledAt,
          isAirportTrip: widget.isAirportTrip,
      ),
    );
  }

  /// Push the single-canvas picker and lift the black handoff cover when
  /// it comes back, so returning here doesn't land on a blank screen.
  void _pushPicker(Widget picker, {ValueChanged<Object?>? onResult}) {
    Navigator.of(context).push(slideUpFadeRoute(picker)).then((raw) {
      if (!mounted) return;
      setState(() => _handoffCover = false);
      onResult?.call(raw);
    });
  }

  /// The spot marked on the map, into the field it was marked for; then
  /// the next empty field takes the focus — as when a suggestion is tapped.
  void _applyMapPick(String field, Map<dynamic, dynamic> raw) {
    final address = (raw['address'] as String?)?.trim() ?? '';
    final lat = (raw['lat'] as num?)?.toDouble();
    final lng = (raw['lng'] as num?)?.toDouble();
    if (address.isEmpty || lat == null || lng == null) return;
    final place = PlaceDetails(address: address, lat: lat, lng: lng);
    if (field == 'pickup') {
      RiderHeatReporter.instance.typingDone();
      RiderHeatReporter.instance.pickup(lat, lng, pickupAddress: address);
    }
    setState(() {
      _suggestions = [];
      if (field == 'stop') {
        _stopDetails = place;
        _stopLabel = address;
        _stopCtrl.text = address;
      } else {
        _pickupDetails = place;
        _pickupCleared = false;
        _pickupLabel = address;
        _pickupCtrl.text = address;
      }
      if (_dropoffDetails == null) {
        _editingPickup = false;
        _editingStop = false;
        _editingDropoff = true;
      }
    });
    if (_dropoffDetails == null) _dropoffFocus.requestFocus();
  }

  /// The ✕ in the pickup / destination field: empties it for a new search
  /// (owner 2026-11-08, "una x para borrar todo más fácil"). The place it
  /// held goes too — an empty field never books the old address.
  void _clearField({required bool pickup}) {
    HapticService.selectionClick();
    _debounce?.cancel();
    (pickup ? _pickupCtrl : _dropoffCtrl).clear();
    setState(() {
      _suggestions = [];
      _loading = false;
      if (pickup) {
        _pickupDetails = null;
        _pickupLabel = '';
        _pickupCleared = true;
      } else {
        _dropoffDetails = null;
        _dropoffLabel = '';
      }
    });
    (pickup ? _pickupFocus : _dropoffFocus).requestFocus();
  }

  Future<void> _onFieldSubmitted(String value) async {
    final query = value.trim();
    if (query.isEmpty) return;

    setState(() => _loading = true);

    try {
      final results = await _placesService.autocomplete(
        query,
        latitude: _resolvedLat ?? widget.initialPickupLat,
        longitude: _resolvedLng ?? widget.initialPickupLng,
      );
      if (results.isNotEmpty && mounted) {
        await _onSuggestionTap(results.first);
        return;
      }

      final exact = await _placesService.geocodeAddress(
        query,
        latitude: _resolvedLat ?? widget.initialPickupLat,
        longitude: _resolvedLng ?? widget.initialPickupLng,
      );
      if (exact != null && mounted) {
        final exactSuggestion = PlaceSuggestion(
          description: exact.address.isEmpty ? query : exact.address,
          placeId: 'exact:${exact.lat},${exact.lng}',
          lat: exact.lat,
          lng: exact.lng,
        );
        await _onSuggestionTap(exactSuggestion);
        return;
      }
    } catch (_) {}

    if (mounted) setState(() => _loading = false);
  }

  Future<void> _openMapPicker() async {
    HapticService.lightImpact();
    final lat = _resolvedLat ?? widget.initialPickupLat;
    final lng = _resolvedLng ?? widget.initialPickupLng;

    // ── Single-canvas map picker (matches the Shopify widget) ──
    // Instead of pushing a separate MapPickerScreen that creates its
    // own Mapbox instance and then pushReplacement'ing back, we
    // pushReplacement straight into RideRequestScreen's pickingLocation
    // phase. The same Mapbox canvas then drives picker → confirm →
    // route preview with zero teleports.
    // The pickup before there is a destination, and the stop, come back
    // into their own field (owner 2026-11-08: the marked spot goes "en el
    // pickup donde se escribe"); before, a lone pickup was committed inside
    // the picker and lost on the way back, and a stop was set as the
    // destination.
    final field = _editingStop
        ? 'stop'
        : (_editingPickup ? 'pickup' : 'dropoff');
    final returnsPlace =
        field == 'stop' || (field == 'pickup' && _dropoffDetails == null);
    setState(() => _handoffCover = true);
    // push, NOT pushReplacement — see _pushPicker: keeping this screen on
    // the stack is what makes the picker's back arrow return here instead
    // of falling through to the home screen.
    _pushPicker(
      RideRequestScreen(
        initialPickupDetails: _pickupDetails,
        initialDropoffDetails: _dropoffDetails,
        initialPickupLabel: _pickupLabel,
        initialDropoffLabel: _dropoffLabel,
        handoffLat: lat,
        handoffLng: lng,
        pickerMode: true,
        pickerIsPickup: _editingPickup,
        pickerReturnsPlace: returnsPlace,
        pickerIsStop: field == 'stop',
        // Same stop carry-over as _confirmDropoffOnMap — the booking
        // continues inside this canvas.
        initialStopAddress: _stopDetails != null
            ? (_stopLabel.isNotEmpty ? _stopLabel : _stopDetails!.address)
            : null,
        initialStopLat: _stopDetails?.lat,
        initialStopLng: _stopDetails?.lng,
        // Forward Schedule/Airport context so the destination CTA
        // says "Reserve Now" instead of "Request Ride".
        scheduledAt: widget.scheduledAt,
        isAirportTrip: widget.isAirportTrip,
      ),
      onResult: (raw) {
        if (returnsPlace && raw is Map) _applyMapPick(field, raw);
      },
    );
    return;
    // Unreachable (kept for reference / fallback path — auto-stripped).
    // ignore: dead_code
    final raw = await Navigator.of(context).push<Map<String, dynamic>>(
      slideUpFadeRoute(
        MapPickerScreen(
          initialLat: lat,
          initialLng: lng,
          isPickup: _editingPickup,
        ),
      ),
    );
    if (raw == null || !mounted) return;

    final result = PlaceDetails(
      address: (raw['address'] as String?) ?? '',
      lat: (raw['lat'] as num?)?.toDouble() ?? 0,
      lng: (raw['lng'] as num?)?.toDouble() ?? 0,
    );
    if (result.address.isEmpty) return;

    _handoffLat = result.lat;
    _handoffLng = result.lng;
    _handoffZoom = (raw['zoom'] as num?)?.toDouble();
    _handoffBearing = (raw['bearing'] as num?)?.toDouble();
    _handoffPitch = (raw['pitch'] as num?)?.toDouble();

    if (_editingDropoff) {
      setState(() {
        _dropoffDetails = result;
        _dropoffLabel = result.address;
        _dropoffCtrl.text = result.address;
      });
      if (_pickupDetails != null) _returnResults();
    } else {
      setState(() {
        _pickupDetails = result;
        _pickupLabel = result.address;
        _pickupCtrl.text = result.address;
      });
      if (_dropoffDetails != null) _returnResults();
    }
  }

  Future<void> _onSavedPlaceTap(String key) async {
    HapticService.selectionClick();
    final fav = _findFavoriteByKey(key);
    if (fav == null || fav.address.isEmpty) {
      // Not saved yet — open map picker so the user can pick & save later
      await _openMapPicker();
      return;
    }
    final addr = fav.address;
    final lat = fav.lat ?? 0;
    final lng = fav.lng ?? 0;
    if (_editingDropoff) {
      setState(() {
        _dropoffDetails = PlaceDetails(address: addr, lat: lat, lng: lng);
        _dropoffLabel = addr;
        _dropoffCtrl.text = addr;
      });
      if (_pickupDetails != null) _returnResults();
    } else {
      setState(() {
        _pickupDetails = PlaceDetails(address: addr, lat: lat, lng: lng);
        _pickupLabel = addr;
        _pickupCtrl.text = addr;
      });
      if (_dropoffDetails != null) _returnResults();
    }
  }

  Future<void> _onRecentTap(String recent) async {
    HapticService.selectionClick();
    if (_editingDropoff) {
      _dropoffCtrl.text = recent;
      _onTextChanged(recent);
      _dropoffFocus.requestFocus();
    } else {
      _pickupCtrl.text = recent;
      _onTextChanged(recent);
      _pickupFocus.requestFocus();
    }
  }

  /// Schedule chain continuation: addresses are set → route estimate → the
  /// Depart/Arrive wheels → the shared booking tail (airline page when the
  /// dropoff is an airport, then RideRequestScreen).
  Future<void> _continueScheduleChain() async {
    final dropoff = _dropoffDetails;
    if (dropoff == null) {
      // Never silent (2026-08-25): the wheels page not appearing after this
      // point must leave a trace.
      debugPrint('[ScheduleChain] continuation called with no dropoff — '
          'the wheels page cannot open');
      return;
    }

    // The estimate rides into the wheels page so Depart shows the real
    // drop-off clock time and Arrive the real pickup time. No route → the
    // page omits those lines rather than guessing.
    int? estimatedMinutes;
    final origin = _pickupDetails;
    if (origin != null) {
      try {
        // Capped: the estimate is optional — the wheels page must never hang
        // behind an uncapped route fetch (build 587: "wheels never show").
        final route = await DirectionsService(ApiKeys.webServices)
            .getRoute(
              origin: LatLng(origin.lat, origin.lng),
              destination: LatLng(dropoff.lat, dropoff.lng),
            )
            .timeout(const Duration(milliseconds: 800),
                onTimeout: () => null);
        final secs = route?.durationSeconds;
        if (secs != null && secs > 0) {
          estimatedMinutes = (secs / 60).ceil();
        }
      } catch (_) {}
    }
    if (!mounted) return;

    final record = await Navigator.of(context)
        .push<(DateTime, Map<String, dynamic>)?>(
      slideUpFadeRoute(ScheduleDateTimeScreen(
        initialPickupLat: origin?.lat ?? widget.initialPickupLat,
        initialPickupLng: origin?.lng ?? widget.initialPickupLng,
        initialDateTime: widget.schedulePrefill,
        estimatedMinutes: estimatedMinutes,
        // Addresses already chosen — Next bubbles the pair straight up.
        prefilledPickup: _pickupDetails,
        prefilledDropoff: dropoff,
        prefilledPickupLabel: _pickupLabel,
        prefilledDropoffLabel:
            _dropoffLabel.isNotEmpty ? _dropoffLabel : dropoff.address,
        prefilledStopAddress: _stopDetails != null
            ? (_stopLabel.isNotEmpty ? _stopLabel : _stopDetails!.address)
            : null,
        prefilledStopLat: _stopDetails?.lat,
        prefilledStopLng: _stopDetails?.lng,
      )),
    );
    if (record == null || !mounted) return;
    final (scheduledAt, searchResult) = record;
    await continueScheduleToBooking(
      context,
      scheduledAt: scheduledAt,
      searchResult: searchResult,
      fallbackPickupLat: origin?.lat ?? widget.initialPickupLat,
      fallbackPickupLng: origin?.lng ?? widget.initialPickupLng,
    );
  }

  Future<void> _returnResults() async {
    if (_dropoffDetails == null) {
      Navigator.of(context).pop();
      return;
    }
    // Schedule chain: addresses first, then the Depart/Arrive wheels —
    // RideRequestScreen comes at the end of the chain, not here.
    if (_scheduleChainLive) {
      await _continueScheduleChain();
      return;
    }

    PlaceDetails? effectivePickup = _pickupDetails;
    final hereLabel = S.of(context).currentLocation;
    if (effectivePickup == null) {
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.high),
        ).timeout(const Duration(seconds: 3));
        effectivePickup = PlaceDetails(
          address: _pickupLabel.isNotEmpty ? _pickupLabel : hereLabel,
          lat: pos.latitude,
          lng: pos.longitude,
        );
      } catch (_) {
        if (widget.initialPickupLat != null &&
            widget.initialPickupLng != null) {
          effectivePickup = PlaceDetails(
            address: _pickupLabel.isNotEmpty ? _pickupLabel : hereLabel,
            lat: widget.initialPickupLat!,
            lng: widget.initialPickupLng!,
          );
        }
      }
    }

    final dropoff = _dropoffDetails!;
    final dropLabel =
        _dropoffLabel.isNotEmpty ? _dropoffLabel : dropoff.address;

    // Schedule with a fixed datetime: return the address record to the
    // datetime page above us; it will pop the complete (scheduledAt,
    // searchResult) pair to the caller and run the shared booking tail.
    if (widget.scheduledAt != null) {
      final searchResult = <String, dynamic>{
        'pickup': effectivePickup,
        'dropoff': dropoff,
        'pickupLabel': _pickupLabel,
        'dropoffLabel': dropLabel,
        if (_stopDetails != null &&
            (_stopLabel.isNotEmpty || _stopDetails!.address.isNotEmpty))
          'stopAddress':
              _stopLabel.isNotEmpty ? _stopLabel : _stopDetails!.address,
        if (_stopDetails != null) ...{
          'stopLat': _stopDetails!.lat,
          'stopLng': _stopDetails!.lng,
        },
      };
      if (mounted) Navigator.of(context).pop(searchResult);
      return;
    }

    RouteResult? preloaded;
    if (effectivePickup != null) {
      try {
        preloaded = await DirectionsService(ApiKeys.webServices)
            .getRoute(
              origin: LatLng(effectivePickup.lat, effectivePickup.lng),
              destination: LatLng(dropoff.lat, dropoff.lng),
              // The stop rides the preload too — a stop-less straight line
              // would flash under the real pickup → stop → dropoff route.
              waypoints: _stopDetails == null
                  ? null
                  : [LatLng(_stopDetails!.lat, _stopDetails!.lng)],
            )
            .timeout(const Duration(milliseconds: 200));
      } catch (_) {}
    }

    if (!mounted) return;

    // Hide the search chrome with a pure black layer so the user never
    // sees the list/cards peek through while the ride-request screen
    // fades in. The RideRequestScreen's own background is black too, so
    // the visible sequence becomes: map-picker (with pin) → black fade
    // → ride-request map (positioned at the same camera state).
    setState(() => _handoffCover = true);

    Navigator.of(context).pushReplacement(
      slideUpFadeRoute(
        RideRequestScreen(
          initialPickupDetails: effectivePickup,
          initialDropoffDetails: dropoff,
          initialPickupLabel: _pickupLabel,
          initialDropoffLabel: dropLabel,
          initialDropoffAddress: dropLabel,
          preloadedRoute: preloaded,
          // The cinematic's documented start frame: the DROPOFF pin,
          // top-down, zoomed in — it tilts/zooms out to the full route from
          // there. The _handoff* fields were only ever written in the dead
          // legacy MapPickerScreen block, so this path always passed null
          // and the sequence started wherever the rider's GPS happened to
          // be instead. (_handoff* ?? keeps the legacy values meaningful if
          // that path is ever revived.)
          handoffLat: _handoffLat ?? dropoff.lat,
          handoffLng: _handoffLng ?? dropoff.lng,
          handoffZoom: _handoffZoom ?? 16.0,
          handoffBearing: _handoffBearing ?? 0.0,
          handoffPitch: _handoffPitch ?? 0.0,
          // The "+" stop rides too — address for the booking notes,
          // coordinates for the map pin and the pickup → stop → dropoff
          // route. (This push dropped the stop entirely until now.)
          initialStopAddress: _stopDetails != null
              ? (_stopLabel.isNotEmpty ? _stopLabel : _stopDetails!.address)
              : null,
          initialStopLat: _stopDetails?.lat,
          initialStopLng: _stopDetails?.lng,
          // Forward Schedule/Airport context so the destination CTA
          // says "Reserve Now" instead of "Request Ride".
          scheduledAt: widget.scheduledAt,
          isAirportTrip: widget.isAirportTrip,
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════
  //  Build
  // ═════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: neuBase,
        resizeToAvoidBottomInset: true,
        body: Stack(
          children: [
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                child: Column(
                  children: [
                    // ── Title row: X + dynamic centered title ──
                    // "Schedule a ride" in the schedule chain · "Start" while
                    // the pickup is unset or being changed · "Destination"
                    // once the pickup is in place (2026-08-22 redesign).
                    _buildTitleRow(),
                    const SizedBox(height: 12),

                    // ── Top row: fields + add-stop ──
                    _buildTopRow(),

                    // ── When: "Ahora ▾" / "Programado ▾" — the schedule
                    // chain with the addresses already typed, and back ──
                    if (widget.scheduledAt == null) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _buildWhenChip(),
                      ),
                    ],

                const SizedBox(height: 16),

                // ── Body: suggestions OR shortcuts (cross-fade) ──
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    switchInCurve: const Cubic(0, 0, 0.2, 1),
                    switchOutCurve: Curves.easeIn,
                    transitionBuilder: (child, anim) {
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, -0.03),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: (_suggestions.isNotEmpty || _loading)
                        ? KeyedSubtree(
                            key: const ValueKey('suggestions'),
                            child: _buildSuggestionsList(),
                          )
                        : KeyedSubtree(
                            key: const ValueKey('shortcuts'),
                            child: _buildShortcuts(),
                          ),
                  ),
                ),
              ],
                ),
              ),
            ),
            // Handoff cover — black opaque layer that hides search content
            // the instant we start pushing RideRequestScreen, so the
            // transition reads as a clean fade between two map views.
            IgnorePointer(
              ignoring: !_handoffCover,
              child: AnimatedOpacity(
                opacity: _handoffCover ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 120),
                child: Container(color: _bg),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// When the ride is: "Ahora ▾", or "Programado ▾" in gold (owner pick B,
  /// 2026-11-08, Uber-style). Before, "Programar con tiempo" just vanished
  /// when tapped and only the title said so — a mistaken tap had no way
  /// back to "now" short of closing the page. The menu switches both ways.
  Widget _buildWhenChip() {
    final s = S.of(context);
    final later = _scheduleChainLive;
    final fg = later ? const Color(0xFF141414) : Colors.white;
    return PopupMenuButton<bool>(
      key: const ValueKey('when-chip'),
      tooltip: '',
      offset: const Offset(0, 40),
      color: const Color(0xFF22222B),
      // A soft lift, not Material's 12dp slab (it drew a black ring on the
      // dark page); the hairline edge does the separating.
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.45),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
      constraints: const BoxConstraints(minWidth: 250, maxWidth: 280),
      onOpened: () {
        HapticService.lightImpact();
        setState(() => _whenMenuOpen = true);
      },
      onCanceled: () => setState(() => _whenMenuOpen = false),
      onSelected: _setWhen,
      itemBuilder: (_) => [
        _whenItem(
          value: false,
          icon: Icons.schedule_rounded,
          title: s.pickupNow,
          subtitle: s.whenNowSub,
          selected: !later,
        ),
        _whenItem(
          value: true,
          icon: Icons.event_outlined,
          title: s.scheduleAheadChip,
          subtitle: s.whenLaterSub,
          selected: later,
        ),
      ],
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: later
            ? BoxDecoration(
                color: _gold,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: _gold.withValues(alpha: 0.25),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              )
            : neuBox(radius: 20),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: const Cubic(0.22, 1, 0.36, 1),
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.schedule_rounded,
                  color: later ? fg : _gold, size: 15),
              const SizedBox(width: 6),
              Text(
                later ? s.whenScheduledChip : s.whenNowChip,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 3),
              AnimatedRotation(
                turns: _whenMenuOpen ? 0.5 : 0,
                duration: const Duration(milliseconds: 250),
                child: Icon(Icons.keyboard_arrow_down_rounded,
                    color: fg, size: 17),
              ),
            ],
          ),
        ),
      ),
    );
  }

  PopupMenuItem<bool> _whenItem({
    required bool value,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
  }) {
    return PopupMenuItem<bool>(
      value: value,
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          Icon(icon, color: _gold, size: 19),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            const Icon(Icons.check_rounded, color: _gold, size: 19),
          ],
        ],
      ),
    );
  }

  /// "Programar con tiempo" with both addresses goes straight to the day and
  /// time (as the old chip did); without them it waits for the destination.
  /// "Recoger ahora" turns it back off.
  void _setWhen(bool later) {
    setState(() {
      _whenMenuOpen = false;
      _scheduleChainLive = later;
    });
    RiderHeatReporter.instance
        .setWhen(scheduledAt: later ? widget.scheduledAt : null, later: later);
    if (later && _pickupDetails != null && _dropoffDetails != null) {
      _continueScheduleChain();
    }
  }

  Widget _buildTitleRow() {
    final s = S.of(context);
    final String title;
    if (_scheduleChainLive || widget.scheduledAt != null) {
      title = s.schedDateTimeTitle; // "Schedule a ride"
    } else if (_editingPickup || _pickupDetails == null) {
      // No pickup yet — or the rider tapped Start to change it.
      title = s.addressTitleStart;
    } else {
      title = s.addressTitleDestination;
    }
    return Row(
      children: [
        // X, not a back arrow — this page closes the flow.
        _CircleBtn(
          icon: Icons.close_rounded,
          onTap: () => Navigator.of(context).pop(),
        ),
        Expanded(
          child: Center(
            child: Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
        const SizedBox(width: 38), // balance the X
      ],
    );
  }

  Widget _buildTopRow() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // .vipRide__locPicker__fieldsWrap — restyled to the shared
        // neumorphic surface. The gold dot + connector line inside are
        // unchanged; the fields keep their subtle/transparent backgrounds.
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: neuBox(radius: 20),
            // Stack so the dotted vertical line connecting the gold
            // pickup dot to the white dropoff dot can be drawn
            // independently of the field column. The line lives in
            // the same horizontal column as the dots (left margin 18:
            // 6px container padding + 12px field padding == dot column).
            child: Stack(
                  children: [
                    Column(
                      children: [
                        _buildField(
                          dot: const _Dot(_Mark.pickup),
                          label: S.of(context).currentLocation,
                          labelColor: _gold, // Dorado para pickup
                          controller: _pickupCtrl,
                          focusNode: _pickupFocus,
                          onTap: () {
                            setState(() {
                              _editingPickup = true;
                              _editingDropoff = false;
                              _editingStop = false;
                              _suggestions = [];
                            });
                            // Live-resolve the rider's GPS into a real
                            // street address whenever they tap the
                            // pickup field while it still shows the
                            // generic "Current location" placeholder.
                            final txt = _pickupCtrl.text.trim();
                            // Not right after its ✕: the rider emptied it
                            // to type, a tap must not refill it with GPS.
                            if ((txt.isEmpty && !_pickupCleared) ||
                                _isPickupPlaceholder(txt)) {
                              _resolveGpsPickup();
                            } else if (txt.length >= 2) {
                              // Auto-search existing text so suggestions
                              // appear immediately without requiring the
                              // user to type an extra character.
                              _onTextChanged(txt);
                            }
                          },
                          onChanged: _editingPickup ? _onTextChanged : null,
                          onSubmitted:
                              _editingPickup ? _onFieldSubmitted : null,
                          active: _editingPickup,
                          placeholderHint: S.of(context).enterPickupAddress,
                          isPickup: true,
                          onClear: () => _clearField(pickup: true),
                        ),
                        // .vipRide__locPicker__field--pickup border-bottom
                        Container(
                          height: 1,
                          color: Colors.white.withValues(alpha: 0.06),
                        ),
                        // Optional intermediate stop — appears from the "+"
                        // on the right of the card, between Start and
                        // Destination, and leaves with its ✕.
                        if (_showStop) ...[
                          _buildField(
                            dot: const _Dot(_Mark.stop),
                            label: S.of(context).stopFieldLabel,
                            labelColor: _gold,
                            controller: _stopCtrl,
                            focusNode: _stopFocus,
                            onTap: () {
                              setState(() {
                                _editingPickup = false;
                                _editingDropoff = false;
                                _editingStop = true;
                                _suggestions = [];
                              });
                              final txt = _stopCtrl.text.trim();
                              if (txt.length >= 2) _onTextChanged(txt);
                            },
                            onChanged: _editingStop ? _onTextChanged : null,
                            onSubmitted:
                                _editingStop ? _onFieldSubmitted : null,
                            active: _editingStop,
                            placeholderHint: S.of(context).stopFieldLabel,
                            isPickup: true,
                            trailing: GestureDetector(
                              onTap: () => setState(() {
                                _showStop = false;
                                _editingStop = false;
                                _stopDetails = null;
                                _stopLabel = '';
                                _stopCtrl.clear();
                              }),
                              child: Icon(Icons.close_rounded,
                                  color: Colors.white.withValues(alpha: 0.4),
                                  size: 18),
                            ),
                          ),
                          Container(
                            height: 1,
                            color: Colors.white.withValues(alpha: 0.06),
                          ),
                        ],
                        _buildField(
                          dot: const _Dot(_Mark.dropoff),
                          label: S.of(context).whereTo,
                          labelColor: _gold,
                          controller: _dropoffCtrl,
                          focusNode: _dropoffFocus,
                          onTap: () {
                            setState(() {
                              _editingPickup = false;
                              _editingDropoff = true;
                              _editingStop = false;
                              _suggestions = [];
                            });
                            // Auto-search existing text so suggestions
                            // appear immediately when tapping into a
                            // field that already has user input.
                            final txt = _dropoffCtrl.text.trim();
                            if (txt.length >= 2) {
                              _onTextChanged(txt);
                            }
                          },
                          onChanged: _editingDropoff ? _onTextChanged : null,
                          onSubmitted:
                              _editingDropoff ? _onFieldSubmitted : null,
                          active: _editingDropoff,
                          placeholderHint: S.of(context).whereTo,
                          isPickup: false,
                          onClear: () => _clearField(pickup: false),
                        ),
                      ],
                    ),
                    // The app's route rail: gold leaving the pickup ring,
                    // white reaching the drop-off ring (RouteConnectorLine,
                    // the offer card's). A stop splits it around its ring —
                    // the stop sits exactly halfway, every row being the
                    // same height.
                    Positioned(
                      left: _kFieldPadH + _kRing / 2 - 1,
                      top: _kFieldPadV + _kFieldContentH / 2 + _kRing / 2 + _kRingGap,
                      bottom: _kFieldPadV + _kFieldContentH / 2 + _kRing / 2 + _kRingGap,
                      child: _showStop
                          ? Column(
                              children: [
                                Expanded(
                                  child: RouteConnectorLine(
                                    bottom: Color.lerp(_gold, Colors.white, 0.5)!,
                                  ),
                                ),
                                const SizedBox(height: _kRing + 2 * _kRingGap),
                                Expanded(
                                  child: RouteConnectorLine(
                                    top: Color.lerp(_gold, Colors.white, 0.5)!,
                                  ),
                                ),
                              ],
                            )
                          : const RouteConnectorLine(),
                    ),
                  ],
                ),
              ),
        ),
        const SizedBox(width: 10),
        // "+" — add an intermediate stop. One at a time: the backend holds
        // at most one extra stop per trip.
        if (!_showStop)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _CircleBtn(
              icon: Icons.add_rounded,
              onTap: () {
                HapticService.lightImpact();
                setState(() {
                  _showStop = true;
                  _editingPickup = false;
                  _editingDropoff = false;
                  _editingStop = true;
                  _suggestions = [];
                });
                _stopFocus.requestFocus();
              },
            ),
          ),
      ],
    );
  }

  Widget _buildField({
    required Widget dot,
    required String label,
    required Color labelColor,
    required TextEditingController controller,
    required FocusNode focusNode,
    required VoidCallback onTap,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onSubmitted,
    required bool active,
    required String placeholderHint,
    required bool isPickup,
    // Optional right-side affordance (the stop field's remove ✕).
    Widget? trailing,
    // Empties the field: its ✕ shows while it's the active one and has text.
    VoidCallback? onClear,
  }) {
    // .vipRide__locPicker__field
    //   display:flex; align-items:center; gap:12px;
    //   padding:13px 12px;
    //   background:transparent;
    //   border-radius: 10px 10px 0 0 (pickup) / 0 0 10px 10px (dropoff)
    //   :focus-within background: rgba(255,255,255,.04)
    final radius = isPickup
        ? const BorderRadius.only(
            topLeft: Radius.circular(10), topRight: Radius.circular(10))
        : const BorderRadius.only(
            bottomLeft: Radius.circular(10),
            bottomRight: Radius.circular(10));
    // 1:1 with web .vipRide__locPicker__field — single line per row,
    // no duplicated label above the input. The gold (pickup) / muted
    // (dropoff) tone comes from the TextField's own text color, not
    // from a separate label widget. Pickup defaults to its placeholder
    // text "Current location" rendered in gold; once the rider edits
    // or types, the text turns white.
    final bool textIsPlaceholder =
        controller.text.isEmpty || _isPickupPlaceholder(controller.text);
    final Color resolvedTextColor = isPickup
        ? (textIsPlaceholder
            ? _gold
            : Colors.white)
        : Colors.white;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(
            horizontal: _kFieldPadH, vertical: _kFieldPadV),
        // Active field becomes a sunken neumorphic well (same language as
        // the home address sheet); inactive stays transparent on the card.
        decoration: active
            ? neuBox(radius: 10, pressed: true)
            : BoxDecoration(
                color: Colors.transparent,
                borderRadius: radius,
              ),
        child: SizedBox(
          height: _kFieldContentH,
          child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            dot,
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                onChanged: onChanged,
                onSubmitted: onSubmitted,
                onTap: onTap,
                cursorColor: _gold,
                textInputAction: TextInputAction.search,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  color: resolvedTextColor,
                  fontSize: 15,
                  fontWeight: isPickup && textIsPlaceholder
                      ? FontWeight.w700
                      : FontWeight.w500,
                  letterSpacing: -0.1,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: placeholderHint,
                  hintStyle: TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white.withValues(alpha: 0.40),
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing,
            ] else if (onClear != null && active)
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: controller,
                builder: (_, value, __) => value.text.isEmpty
                    ? const SizedBox.shrink()
                    : Semantics(
                        button: true,
                        label: S.of(context).clearField,
                        child: GestureDetector(
                          key: ValueKey(
                              isPickup ? 'clear-pickup' : 'clear-dropoff'),
                          onTap: onClear,
                          behavior: HitTestBehavior.opaque,
                          child: SizedBox(
                            width: 34,
                            height: _kFieldContentH,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Icon(Icons.close_rounded,
                                  color: Colors.white.withValues(alpha: 0.4),
                                  size: 18),
                            ),
                          ),
                        ),
                      ),
              ),
          ],
          ),
        ),
      ),
    );
  }

  Widget _buildShortcuts() {
    final s = S.of(context);
    final recents = _recents;

    return ListView(
      padding: const EdgeInsets.only(top: 2, bottom: 24),
      physics: const BouncingScrollPhysics(),
      children: [
        // ── "Choose on map" premium shortcut ──
        _ShortcutCard(
          icon: const MapPickGlyph(),
          title: s.chooseOnMap,
          subtitle: s.dropPinAtExactSpot,
          onTap: _openMapPicker,
        ),

        const SizedBox(height: 22),

        // ── SAVED PLACES ──
        _sectionLabel(s.savedPlaces),
        const SizedBox(height: 10),
        Row(
          children: [
            _SavedChip(
              icon: Icons.home_rounded,
              label: s.home,
              onTap: () => _onSavedPlaceTap('home'),
            ),
            const SizedBox(width: 8),
            _SavedChip(
              icon: Icons.work_rounded,
              label: s.work,
              onTap: () => _onSavedPlaceTap('work'),
            ),
            const SizedBox(width: 8),
            _SavedChip(
              icon: Icons.flight_takeoff_rounded,
              label: s.airportLabel,
              onTap: () => _onSavedPlaceTap('airport'),
            ),
          ],
        ),

        // ── RECENT ──
        if (recents.isNotEmpty) ...[
          const SizedBox(height: 22),
          _sectionLabel(s.recentLabel),
          const SizedBox(height: 4),
          ...recents.take(6).map(
                (r) => _RecentRow(
                  address: r,
                  onTap: () => _onRecentTap(r),
                ),
              ),
        ],
      ],
    );
  }

  Widget _buildSuggestionsList() {
    // Show spinner while loading even if we have stale suggestions,
    // so the user knows a new search is in progress.
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(color: _gold, strokeWidth: 2.5),
        ),
      );
    }

    // If search completed but returned nothing, show a friendly empty state
    // instead of falling back to shortcuts (which would hide the fact that
    // a search was attempted).
    if (_suggestions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 48),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                color: Colors.white.withValues(alpha: 0.25),
                size: 36,
              ),
              const SizedBox(height: 12),
              Text(
                S.of(context).noResultsFound,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(top: 4, bottom: 24),
      itemCount: _suggestions.length,
      physics: const BouncingScrollPhysics(),
      itemBuilder: (_, i) {
        // Race guard: when a new search replaces _suggestions with a
        // shorter/empty list mid-frame (or while the list is scrolled
        // far), ListView can still request stale indices beyond the new
        // itemCount before it clamps its scroll offset. Never index
        // out of range — that threw RangeError in production.
        if (i < 0 || i >= _suggestions.length) {
          return const SizedBox.shrink();
        }
        final s = _suggestions[i];
        return _SuggestionRow(
          key: ValueKey('sug_${s.placeId}'),
          suggestion: s,
          staggerIndex: i,
          onTap: () => _onSuggestionTap(s),
        );
      },
    );
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontFamily: 'Poppins',
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.4,
          color: _gold.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
//  Building blocks
// ═══════════════════════════════════════════════════════════════════

enum _Mark { pickup, stop, dropoff }

/// The rail's markers, the offer card's: a gold ring with a gold dot for
/// the pickup, an empty white ring for the drop-off — and an empty gold
/// ring for a stop on the way.
class _Dot extends StatelessWidget {
  final _Mark mark;
  const _Dot(this.mark);

  @override
  Widget build(BuildContext context) {
    final color = mark == _Mark.dropoff ? Colors.white : _gold;
    return Container(
      key: ValueKey('search-rail-${mark.name}'),
      width: _kRing,
      height: _kRing,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.fromBorderSide(BorderSide(color: color, width: 1.8)),
      ),
      alignment: Alignment.center,
      child: mark == _Mark.pickup
          ? Container(
              width: 5,
              height: 5,
              decoration:
                  const BoxDecoration(color: _gold, shape: BoxShape.circle),
            )
          : null,
    );
  }
}

class _CircleBtn extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _CircleBtn({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    // Pressed neumorphic circle (same language as account/address sheet).
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 40,
        height: 40,
        decoration: neuBox(radius: 14, pressed: true),
        alignment: Alignment.center,
        child: Icon(
          icon,
          color: Colors.white.withValues(alpha: 0.85),
          size: 18,
        ),
      ),
    );
  }
}

class _ShortcutCard extends StatefulWidget {
  final Widget icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ShortcutCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  State<_ShortcutCard> createState() => _ShortcutCardState();
}

class _ShortcutCardState extends State<_ShortcutCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    // .vipRide__locPicker__shortcut
    //   padding: 18px 20px; gap: 16px;
    //   .vipRide__locPicker__shortcutIcon: 48×48, border-radius 14,
    //     background rgba(255,255,255,.07), border 1px rgba(255,255,255,.08),
    //     color rgba(255,255,255,.6)
    //   Title: 15px w600 #fff
    //   Sub: 12px rgba(255,255,255,.38)
    //
    // .vipRide__locPicker__shortcut--premium (applied to "Choose on map"):
    //   background: linear-gradient(135deg, rgba(232,197,71,.08),
    //                                        rgba(255,255,255,.02));
    //   border: 1px solid rgba(232,197,71,.25);
    //   border-radius: 14px; margin-top: 4px;
    //   .shortcutIcon: background rgba(232,197,71,.18),
    //                  border-color rgba(232,197,71,.35), color #E8C547
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        // Raised neumorphic card; sinks into its pressed variant on tap
        // (press feedback preserved, only the skin changed).
        decoration: neuBox(radius: 20, pressed: _pressed),
        child: Row(
          children: [
            // Icon in a pressed neumorphic well, gold accent.
            Container(
              width: 48,
              height: 48,
              decoration: neuBox(radius: 14, pressed: true),
              alignment: Alignment.center,
              child: widget.icon,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    style: const TextStyle(
                      fontFamily: 'Poppins',
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    widget.subtitle,
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      color: Colors.white.withValues(alpha: 0.38),
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios_rounded,
              color: Colors.white.withValues(alpha: 0.22),
              size: 12,
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedChip extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SavedChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_SavedChip> createState() => _SavedChipState();
}

class _SavedChipState extends State<_SavedChip> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 120),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          // Neumorphic pill; sinks into its pressed variant on tap
          // (AnimatedScale above is untouched).
          decoration: neuBox(radius: 16, pressed: _pressed),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, color: _gold, size: 16),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: const TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentRow extends StatefulWidget {
  final String address;
  final VoidCallback onTap;
  const _RecentRow({required this.address, required this.onTap});

  @override
  State<_RecentRow> createState() => _RecentRowState();
}

class _RecentRowState extends State<_RecentRow> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        decoration: BoxDecoration(
          color: _pressed
              ? Colors.white.withValues(alpha: 0.04)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: neuBox(radius: 12, pressed: true),
              child: Icon(
                Icons.schedule_rounded,
                color: Colors.white.withValues(alpha: 0.55),
                size: 16,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                widget.address,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionRow extends StatefulWidget {
  final PlaceSuggestion suggestion;
  final int staggerIndex;
  final VoidCallback onTap;
  const _SuggestionRow({
    super.key,
    required this.suggestion,
    required this.staggerIndex,
    required this.onTap,
  });

  @override
  State<_SuggestionRow> createState() => _SuggestionRowState();
}

class _SuggestionRowState extends State<_SuggestionRow>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  late final AnimationController _entryCtl;

  @override
  void initState() {
    super.initState();
    _entryCtl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    // Stagger: first 5 rows cascade at 45ms each; later rows show instantly.
    final delay = widget.staggerIndex < 5
        ? Duration(milliseconds: 30 + 45 * widget.staggerIndex)
        : Duration.zero;
    Future.delayed(delay, () {
      if (mounted) _entryCtl.forward();
    });
  }

  @override
  void dispose() {
    _entryCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final desc = widget.suggestion.description;
    final comma = desc.indexOf(',');
    final fallbackPrimary = comma > 0 ? desc.substring(0, comma) : desc;
    final fallbackSecondary = comma > 0 ? desc.substring(comma + 1).trim() : '';
    final mainText = widget.suggestion.mainText;
    final primary =
        (mainText != null && mainText.isNotEmpty) ? mainText : fallbackPrimary;
    final secondary = (mainText != null && mainText.isNotEmpty)
        ? (widget.suggestion.secondaryText ?? '')
        : fallbackSecondary;

    return AnimatedBuilder(
      animation: _entryCtl,
      builder: (_, child) {
        final t = Curves.easeOutCubic.transform(_entryCtl.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 10 * (1 - t)),
            child: child,
          ),
        );
      },
      child: GestureDetector(
        onTap: () {
          HapticService.selectionClick();
          widget.onTap();
        },
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.only(
            // Press slides content 4px right (matches web's padding-left shift)
            left: _pressed ? 16 : 12,
            right: 12,
            top: 14,
            bottom: 14,
          ),
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: _pressed
                ? const Color(0x23D4AF37)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            // Left-border gold accent on press (matches web border-left-color).
            border: Border(
              left: BorderSide(
                color: _pressed ? _gold : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          child: Row(
            children: [
              // What it is (airport, store, hotel…) and how far, like Lyft:
              // several "Walmart Supercenter" rows differ by the distance.
              SizedBox(
                width: 44,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: neuBox(radius: 12, pressed: true),
                      // One thin-line family: pin for an address, bag,
                      // shopfront, plane… for a place (place_glyph.dart).
                      child: PlaceGlyph(widget.suggestion.placeType),
                    ),
                    if (widget.suggestion.distanceMiles != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        S.of(context).placeDistanceMi(placeDistanceText(
                            widget.suggestion.distanceMiles!)),
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.white.withValues(alpha: 0.45),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      primary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Poppins',
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (secondary.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        secondary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
