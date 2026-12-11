// The business name on a trip's address and the pin at the street entrance
// (owner 2026-12-10, drawing https://claude.ai/artifact/JMvGjssTAPDZTEvQJ7G1Jc:
// "jhon fue al gym crunch fitness y solo aparecía la dirección", "aparece el
// pin en la estructura y no donde esté la puerta").
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:cruise_app/utils/place_label.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  setUp(RecentPlaceNames.clearForTest);

  test('the name goes in front of the address, once', () {
    expect(placeLabel('Crunch Fitness', '1761 E Hallandale Beach Blvd, Hallandale Beach, FL'),
        'Crunch Fitness, 1761 E Hallandale Beach Blvd, Hallandale Beach, FL');
    expect(placeLabel(null, '1761 E Hallandale Beach Blvd'), '1761 E Hallandale Beach Blvd');
    expect(placeLabel('Crunch Fitness', 'Crunch Fitness, 1761 E Hallandale Beach Blvd'),
        'Crunch Fitness, 1761 E Hallandale Beach Blvd', reason: 'never twice');
  });

  test('a house number is not a business name', () {
    expect(isBusinessName('Crunch Fitness'), isTrue);
    expect(isBusinessName('1761 East Hallandale Beach Boulevard'), isFalse);
    expect(isBusinessName(''), isFalse);
  });

  test('the name stays only while the pin is at the place', () {
    RecentPlaceNames.remember('Crunch Fitness', 25.98687, -80.12995);
    // 30 m away: the same gym.
    expect(RecentPlaceNames.nameNear(25.98714, -80.12995), 'Crunch Fitness');
    // ~300 m away: another place.
    expect(RecentPlaceNames.nameNear(25.98957, -80.12995), isNull);
    expect(RecentPlaceNames.label('1761 E Hallandale Beach Blvd', 25.98700, -80.12990),
        'Crunch Fitness, 1761 E Hallandale Beach Blvd');
  });

  test('the search, the destination map and the pickup page are wired', () {
    final search = _read('lib/screens/pickup_dropoff_search_screen.dart');
    expect(search, contains('_placesService.accessPoint('));
    expect(search, contains('RecentPlaceNames.remember(placeName, place.lat, place.lng,'));
    expect(search, contains('placeLat: details.lat,'),
        reason: "the business's own point goes with it: the door is found from it");
    expect(search, contains('await _confirmDropoffOnMap(place);'),
        reason: 'the picker opens at the entrance, with the named address');
    final picker = _read('lib/screens/ride_request_map.dart');
    expect(picker, contains('? placeLabel(_pickerName, addr)'),
        reason: 'the destination picker names the pin with the same rules');
    expect(picker, contains('PlaceDoor.frontDoor('));
    final pickup = _read('lib/screens/set_pickup_location_screen.dart');
    expect(pickup, contains('placeLabel(_pinName, address)'));
    expect(pickup, contains('PlaceDoor.frontDoor('));
    expect(pickup, contains('RecentPlaceNames.placeNear('));
    final places = _read('lib/services/places_service.dart');
    expect(places, contains("'/search/geocode/v6/reverse'"));
    expect(places, contains("coords['routable_points']"));
  });

  test('the business picked keeps its own point and address', () {
    RecentPlaceNames.remember('Crunch Fitness - Hallandale', 25.98705, -80.130126,
        placeLat: 25.9870668, placeLng: -80.1299591,
        address: '1761 E Hallandale Beach Blvd, Hallandale Beach, FL 33009, USA');
    final p = RecentPlaceNames.placeNear(25.98706, -80.13012)!;
    expect(p.placeLat, 25.9870668);
    expect(p.address, startsWith('1761 E Hallandale'));
    expect(RecentPlaceNames.placeNear(25.99500, -80.13012), isNull);
  });

  test('the short name drops the branch only when it is the city', () {
    const a = '1761 E Hallandale Beach Blvd, Hallandale Beach, FL 33009, USA';
    expect(shortPlaceName('Crunch Fitness - Hallandale', a), 'Crunch Fitness');
    expect(shortPlaceName('Pizza - Bar', a), 'Pizza - Bar');
    expect(shortPlaceName('Publix', a), 'Publix');
  });
}
