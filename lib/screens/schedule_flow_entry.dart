import 'package:flutter/material.dart';

import '../config/page_transitions.dart';
import '../l10n/app_localizations.dart';
import '../models/airport_models.dart';
import '../services/places_service.dart';
import 'airline_select_screen.dart';
import 'cruise_line_select_screen.dart';
import 'ride_request_screen.dart';
import '../data/airport_airlines.dart';
import '../data/cruise_ports.dart';

/// The post-addresses tail of the schedule flow (2026-08-22).
///
/// Both entries into scheduling land here: the hub's datetime page and any
/// legacy path that already holds a (scheduledAt, searchResult) pair. Kept
/// out of home_screen.dart so the flow's continuation has exactly one owner.
///
/// When the dropoff is a known airport, the airline page is pushed first and
/// the pick (or Skip) travels in the [AirportSelection] the booking reads.
/// A cruise port does the same with the cruise line page (2026-12-14): the
/// pick becomes the drop-off itself — "PortMiami · Terminal E — Carnival
/// Cruise Line" at that terminal's curb (or the port's main entrance) —
/// before the quote, so the price is simply this destination's.
Future<void> continueScheduleToBooking(
  BuildContext context, {
  required DateTime scheduledAt,
  required Map<String, dynamic> searchResult,
  double? fallbackPickupLat,
  double? fallbackPickupLng,
}) async {
  final pickupDetails = searchResult['pickup'] as PlaceDetails?;
  final dropoffDetails = searchResult['dropoff'] as PlaceDetails?;
  final pickupLabel = searchResult['pickupLabel'] as String? ?? '';
  final dropoffLabel = searchResult['dropoffLabel'] as String? ?? '';
  if (dropoffDetails == null) return;

  final effectivePickup = pickupDetails ??
      (fallbackPickupLat != null && fallbackPickupLng != null
          ? PlaceDetails(
              address: pickupLabel.isNotEmpty
                  ? pickupLabel
                  : S.of(context).currentLocation,
              lat: fallbackPickupLat,
              lng: fallbackPickupLng,
            )
          : null);
  var effectiveDropoffLabel =
      dropoffLabel.isNotEmpty ? dropoffLabel : dropoffDetails.address;
  var effectiveDropoff = dropoffDetails;

  // Airport dropoff → airline select before the booking page. Skip returns
  // null and the ride books without an airline line.
  AirportSelection? airportSelection;
  final airport = detectAirportForAddress(
    '$effectiveDropoffLabel ${dropoffDetails.address}',
  );
  if (airport != null) {
    String? airline;
    await maybeShowAirlineSelect(context, airport.code, (a) => airline = a);
    if (!context.mounted) return;
    airportSelection = AirportSelection(
      airport: airport,
      direction: AirportDirection.toAirport,
      airline: airline,
    );
  }
  if (!context.mounted) return;

  // Cruise port dropoff → cruise line page. Skip keeps the address as is.
  CruisePortSelection? cruiseSelection;
  final port = airport == null
      ? detectCruisePort(
          '$effectiveDropoffLabel ${dropoffDetails.address}',
          lat: dropoffDetails.lat,
          lng: dropoffDetails.lng,
        )
      : null;
  if (port != null) {
    cruiseSelection = await showCruiseLineSelect(context, port);
    if (!context.mounted) return;
    if (cruiseSelection != null) {
      final point = cruiseSelection.point;
      effectiveDropoffLabel = cruiseSelection.label;
      effectiveDropoff = PlaceDetails(
        address: cruiseSelection.label,
        lat: point.lat,
        lng: point.lng,
      );
    }
  }

  Navigator.of(context).push(
    slideUpFadeRoute(
      RideRequestScreen(
        scheduledAt: scheduledAt,
        isAirportTrip: airportSelection != null,
        airportSelection: airportSelection,
        cruisePortSelection: cruiseSelection,
        initialPickupDetails: effectivePickup,
        initialDropoffDetails: effectiveDropoff,
        initialPickupLabel: pickupLabel,
        initialDropoffLabel: effectiveDropoffLabel,
        initialDropoffAddress: effectiveDropoffLabel,
        // The intermediate stop the rider added on the addresses page —
        // the booking notes carry it ("Stop: …") and its coordinates pin
        // it on the map / route the preview through it.
        initialStopAddress: searchResult['stopAddress'] as String?,
        initialStopLat: (searchResult['stopLat'] as num?)?.toDouble(),
        initialStopLng: (searchResult['stopLng'] as num?)?.toDouble(),
      ),
    ),
  );
}
