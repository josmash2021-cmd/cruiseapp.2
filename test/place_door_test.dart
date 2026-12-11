// The door of a place (owner 2026-12-10, drawing
// https://claude.ai/artifact/TbYGXDazi5Nn768gA5gWvQ): Crunch Fitness at
// 1761 E Hallandale Beach Blvd opens at the FRONT, the face that looks at
// the boulevard, on the gym's own part of a building it shares with
// OfficeMax. Mapbox's routable point is on the side service road. The
// footprint and roads below are the real ones the map draws there.
import 'dart:math' as math;

import 'package:cruise_app/map/map_features.dart';
import 'package:cruise_app/map/place_door.dart';
import 'package:cruise_app/utils/place_label.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:flutter_test/flutter_test.dart';

double _m(LatLng a, LatLng b) {
  const r = 6371000.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final s = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(a.latitude * math.pi / 180) *
          math.cos(b.latitude * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(s), math.sqrt(1 - s));
}

/// Google's point for the gym (inside the building, its west part).
const _gym = LatLng(25.9870668, -80.1299591);

/// Mapbox's routable point: the side service road.
const _mapboxPoint = LatLng(25.98705, -80.130126);

/// Where the owner confirmed the door: the lane in front of "Crunch Fitness".
const _ownerDoor = LatLng(25.986902, -80.129837);

const _address =
    'Crunch Fitness - Hallandale, 1761 E Hallandale Beach Blvd, Hallandale Beach, FL 33009, USA';

const gymRing = <LatLng>[LatLng(25.9876951, -80.1294895), LatLng(25.9876071, -80.1294804), LatLng(25.9876099, -80.1293203), LatLng(25.9869866, -80.1292976), LatLng(25.9869491, -80.1300342), LatLng(25.9876760, -80.1300608), LatLng(25.9876951, -80.1294895)];
final roads = <NamedRoad>[
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875205, -80.1302982), LatLng(25.9875219, -80.1302997), LatLng(25.9875205, -80.1303012)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875205, -80.1292778), LatLng(25.9877353, -80.1292854), LatLng(25.9877667, -80.1292923), LatLng(25.9878001, -80.1293150), LatLng(25.9878301, -80.1293499), LatLng(25.9878424, -80.1294000), LatLng(25.9878458, -80.1294880), LatLng(25.9878363, -80.1295972), LatLng(25.9878097, -80.1297755), LatLng(25.9878035, -80.1300084), LatLng(25.9878029, -80.1300653), LatLng(25.9877879, -80.1300972), LatLng(25.9877606, -80.1301214), LatLng(25.9877306, -80.1301321), LatLng(25.9875962, -80.1301290), LatLng(25.9875737, -80.1301404), LatLng(25.9875546, -80.1301563), LatLng(25.9875205, -80.1302034)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9878097, -80.1297755), LatLng(25.9882775, -80.1297983)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9882741, -80.1300304), LatLng(25.9878035, -80.1300084)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875205, -80.1302178), LatLng(25.9875410, -80.1302261), LatLng(25.9875533, -80.1302284), LatLng(25.9876365, -80.1302390), LatLng(25.9877040, -80.1302421), LatLng(25.9878390, -80.1302148), LatLng(25.9878847, -80.1302057), LatLng(25.9879740, -80.1302057), LatLng(25.9880006, -80.1302231), LatLng(25.9880061, -80.1302557)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875219, -80.1302997), LatLng(25.9875928, -80.1303346), LatLng(25.9876133, -80.1304166)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875219, -80.1302997), LatLng(25.9875533, -80.1302284)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875962, -80.1301290), LatLng(25.9875205, -80.1301131)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9877401, -80.1279381), LatLng(25.9878063, -80.1279730), LatLng(25.9879126, -80.1280466), LatLng(25.9879883, -80.1281338), LatLng(25.9880388, -80.1282112)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9877374, -80.1277863), LatLng(25.9877510, -80.1278592), LatLng(25.9877401, -80.1279381), LatLng(25.9877353, -80.1279684), LatLng(25.9877088, -80.1280147), LatLng(25.9876774, -80.1280504), LatLng(25.9876317, -80.1280830), LatLng(25.9876119, -80.1280921), LatLng(25.9875676, -80.1281027), LatLng(25.9875314, -80.1281027), LatLng(25.9875205, -80.1281004)]),
  NamedRoad("E Hallandale Beach Blvd", 'primary', <LatLng>[LatLng(25.9861089, -80.1286125), LatLng(25.9861062, -80.1286732), LatLng(25.9860885, -80.1291906), LatLng(25.9860496, -80.1300866), LatLng(25.9860441, -80.1302034), LatLng(25.9859787, -80.1319065), LatLng(25.9859773, -80.1319665), LatLng(25.9859643, -80.1322881), LatLng(25.9859098, -80.1337553), LatLng(25.9858934, -80.1342341), LatLng(25.9858921, -80.1342652), LatLng(25.9858873, -80.1344487)]),
  NamedRoad("Golden Isles Dr", 'street', <LatLng>[LatLng(25.9845827, -80.1291223), LatLng(25.9846264, -80.1291238), LatLng(25.9849019, -80.1291329), LatLng(25.9849892, -80.1291352), LatLng(25.9851181, -80.1291436), LatLng(25.9852654, -80.1291527), LatLng(25.9856268, -80.1291769), LatLng(25.9857318, -80.1291800), LatLng(25.9859268, -80.1291853), LatLng(25.9860885, -80.1291906)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868611, -80.1302406), LatLng(25.9868686, -80.1303248), LatLng(25.9868659, -80.1303650), LatLng(25.9868563, -80.1304059), LatLng(25.9868345, -80.1304659), LatLng(25.9868297, -80.1305865), LatLng(25.9868127, -80.1314248), LatLng(25.9868093, -80.1317184)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868093, -80.1317184), LatLng(25.9867179, -80.1315697), LatLng(25.9867240, -80.1313709), LatLng(25.9867404, -80.1309742), LatLng(25.9867479, -80.1307746), LatLng(25.9867547, -80.1305827), LatLng(25.9867602, -80.1304568), LatLng(25.9867684, -80.1304112), LatLng(25.9868611, -80.1302406)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868611, -80.1302406), LatLng(25.9867649, -80.1302352), LatLng(25.9860441, -80.1302034)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9872314, -80.1301374), LatLng(25.9873228, -80.1302110), LatLng(25.9873998, -80.1302633), LatLng(25.9874298, -80.1302671), LatLng(25.9875014, -80.1302792), LatLng(25.9875219, -80.1302997), LatLng(25.9874919, -80.1303415), LatLng(25.9874387, -80.1303452), LatLng(25.9874312, -80.1303437), LatLng(25.9873351, -80.1303263)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9860496, -80.1300866), LatLng(25.9861328, -80.1301078), LatLng(25.9867888, -80.1301389), LatLng(25.9868645, -80.1301427)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9865017, -80.1303817), LatLng(25.9864901, -80.1307557), LatLng(25.9864799, -80.1307853), LatLng(25.9864608, -80.1308050), LatLng(25.9864390, -80.1308156), LatLng(25.9862358, -80.1308042)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9867404, -80.1309742), LatLng(25.9865488, -80.1309635)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9867479, -80.1307746), LatLng(25.9865563, -80.1307663)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9865897, -80.1286125), LatLng(25.9865897, -80.1286231), LatLng(25.9865836, -80.1288310), LatLng(25.9865767, -80.1290313), LatLng(25.9865692, -80.1292080)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9862692, -80.1295676), LatLng(25.9868863, -80.1295972)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9862617, -80.1297634), LatLng(25.9868782, -80.1297937)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9862944, -80.1288166), LatLng(25.9865836, -80.1288310)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9863019, -80.1286125), LatLng(25.9862992, -80.1286823), LatLng(25.9862944, -80.1288166), LatLng(25.9862862, -80.1289759), LatLng(25.9862971, -80.1290017), LatLng(25.9863176, -80.1290191), LatLng(25.9865767, -80.1290313)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9865897, -80.1286231), LatLng(25.9863803, -80.1286125)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9878097, -80.1297755), LatLng(25.9878295, -80.1297763)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9878295, -80.1300099), LatLng(25.9878035, -80.1300084)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9874858, -80.1343175), LatLng(25.9874926, -80.1341058), LatLng(25.9875014, -80.1339169), LatLng(25.9875233, -80.1337933), LatLng(25.9875546, -80.1336097), LatLng(25.9875676, -80.1335293), LatLng(25.9875867, -80.1330157), LatLng(25.9876112, -80.1329163), LatLng(25.9876590, -80.1328131), LatLng(25.9876726, -80.1326978), LatLng(25.9876787, -80.1325286), LatLng(25.9876842, -80.1323572), LatLng(25.9876897, -80.1321850), LatLng(25.9876944, -80.1320173), LatLng(25.9876999, -80.1318443), LatLng(25.9877047, -80.1316744), LatLng(25.9877047, -80.1316365), LatLng(25.9876897, -80.1316016), LatLng(25.9876637, -80.1315667), LatLng(25.9876385, -80.1315522), LatLng(25.9876051, -80.1315492), LatLng(25.9873807, -80.1315401), LatLng(25.9873541, -80.1315265), LatLng(25.9873323, -80.1315037), LatLng(25.9873166, -80.1314741), LatLng(25.9873057, -80.1314286), LatLng(25.9873460, -80.1304173), LatLng(25.9873432, -80.1303695), LatLng(25.9873351, -80.1303263), LatLng(25.9873098, -80.1302846), LatLng(25.9872805, -80.1302580), LatLng(25.9872457, -80.1302352), LatLng(25.9872021, -80.1302246), LatLng(25.9869266, -80.1302095), LatLng(25.9868625, -80.1302072), LatLng(25.9868625, -80.1302072)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9867199, -80.1340763), LatLng(25.9861321, -80.1340520), LatLng(25.9861103, -80.1340330), LatLng(25.9860994, -80.1340011), LatLng(25.9861055, -80.1338479), LatLng(25.9861123, -80.1336499), LatLng(25.9861198, -80.1334542), LatLng(25.9861280, -80.1332554), LatLng(25.9861355, -80.1330582), LatLng(25.9861423, -80.1328602), LatLng(25.9861498, -80.1326629), LatLng(25.9861580, -80.1324694), LatLng(25.9861642, -80.1322995), LatLng(25.9861717, -80.1321319), LatLng(25.9861785, -80.1319369), LatLng(25.9861873, -80.1317412), LatLng(25.9861955, -80.1315431), LatLng(25.9862044, -80.1313406), LatLng(25.9862126, -80.1311449), LatLng(25.9862173, -80.1310182), LatLng(25.9862310, -80.1309597), LatLng(25.9862358, -80.1308042), LatLng(25.9862460, -80.1304484), LatLng(25.9862596, -80.1304173), LatLng(25.9862828, -80.1303908), LatLng(25.9863087, -80.1303748), LatLng(25.9865017, -80.1303817), LatLng(25.9866838, -80.1303885), LatLng(25.9867274, -80.1303976), LatLng(25.9867684, -80.1304112)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868297, -80.1305865), LatLng(25.9867547, -80.1305827), LatLng(25.9865986, -80.1305774), LatLng(25.9865624, -80.1306229), LatLng(25.9865563, -80.1307663), LatLng(25.9865488, -80.1309635), LatLng(25.9865065, -80.1309719), LatLng(25.9862310, -80.1309597)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868659, -80.1301146), LatLng(25.9869266, -80.1301184), LatLng(25.9872314, -80.1301374), LatLng(25.9873166, -80.1301412), LatLng(25.9873964, -80.1301563), LatLng(25.9874387, -80.1301723), LatLng(25.9875124, -80.1302148), LatLng(25.9875410, -80.1302261), LatLng(25.9875533, -80.1302284), LatLng(25.9876365, -80.1302390), LatLng(25.9877040, -80.1302421), LatLng(25.9878295, -80.1302163)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9875962, -80.1301290), LatLng(25.9874483, -80.1300987), LatLng(25.9872314, -80.1301374)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9870445, -80.1292589), LatLng(25.9870664, -80.1286125)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868706, -80.1299955), LatLng(25.9862835, -80.1299644), LatLng(25.9862644, -80.1299553), LatLng(25.9862549, -80.1299348), LatLng(25.9862617, -80.1297634), LatLng(25.9862692, -80.1295676), LatLng(25.9862740, -80.1294250), LatLng(25.9862835, -80.1294000), LatLng(25.9862992, -80.1293795), LatLng(25.9863190, -80.1293689), LatLng(25.9868952, -80.1293985)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9860885, -80.1291906), LatLng(25.9865692, -80.1292080), LatLng(25.9869007, -80.1292520), LatLng(25.9870445, -80.1292589), LatLng(25.9877353, -80.1292854), LatLng(25.9877667, -80.1292923), LatLng(25.9878001, -80.1293150), LatLng(25.9878295, -80.1293491)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9878295, -80.1296450), LatLng(25.9878097, -80.1297755), LatLng(25.9878035, -80.1300084), LatLng(25.9878029, -80.1300653), LatLng(25.9877879, -80.1300972), LatLng(25.9877606, -80.1301214), LatLng(25.9877306, -80.1301321), LatLng(25.9875962, -80.1301290), LatLng(25.9875737, -80.1301404), LatLng(25.9875546, -80.1301563), LatLng(25.9875124, -80.1302148)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9868611, -80.1302406), LatLng(25.9868625, -80.1302072), LatLng(25.9868645, -80.1301427), LatLng(25.9868659, -80.1301146), LatLng(25.9868672, -80.1300835), LatLng(25.9868706, -80.1299955), LatLng(25.9868754, -80.1298756), LatLng(25.9868782, -80.1297937), LatLng(25.9868863, -80.1295972), LatLng(25.9868952, -80.1293985), LatLng(25.9869007, -80.1292520)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9862992, -80.1286823), LatLng(25.9861062, -80.1286732)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9865972, -80.1284077), LatLng(25.9863115, -80.1283910)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9870855, -80.1280064), LatLng(25.9866115, -80.1279859), LatLng(25.9863681, -80.1279768), LatLng(25.9863428, -80.1279927), LatLng(25.9863285, -80.1280200), LatLng(25.9863210, -80.1281831), LatLng(25.9863115, -80.1283910), LatLng(25.9863019, -80.1286087), LatLng(25.9862992, -80.1286823), LatLng(25.9862944, -80.1288166), LatLng(25.9862876, -80.1289562)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9866115, -80.1279859), LatLng(25.9865972, -80.1284077), LatLng(25.9865945, -80.1284904), LatLng(25.9865897, -80.1286231), LatLng(25.9865836, -80.1288310), LatLng(25.9865788, -80.1289562)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9865897, -80.1286231), LatLng(25.9863019, -80.1286087)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9870541, -80.1289562), LatLng(25.9870698, -80.1285078), LatLng(25.9870855, -80.1280064), LatLng(25.9870923, -80.1278121)]),
  NamedRoad("", 'service', <LatLng>[LatLng(25.9870698, -80.1285078), LatLng(25.9865945, -80.1284904)]),
];

void main() {
  test('the street line of an address', () {
    expect(PlaceDoor.streetOf(_address), 'E Hallandale Beach Blvd');
    expect(PlaceDoor.streetOf('468 Golden Isles Dr, Hallandale Beach, FL'),
        'Golden Isles Dr');
    expect(PlaceDoor.streetOf('Gulfstream Park, Hallandale Beach, FL'), '');
  });

  test("Crunch Fitness: the door is at the front, in front of the gym's part",
      () {
    final door = PlaceDoor.frontDoor(
      place: _gym,
      address: _address,
      footprints: [gymRing],
      roads: roads,
    );
    expect(door, isNotNull);
    // Outside the building, on the boulevard side of its south wall.
    expect(door!.latitude, lessThan(25.98694));
    expect(_m(door, _ownerDoor), lessThan(20),
        reason: 'the lane in front of the gym, where the owner put the door');
    expect(_m(door, _mapboxPoint), greaterThan(20),
        reason: 'not the side road Mapbox gives');
  });

  test('a pin dropped on any building goes out to the lane in front of the '
      'nearest face', () {
    // On the roof near the west wall: out to the side road, not through
    // the building.
    const roof = LatLng(25.98740, -80.12999);
    final door = PlaceDoor.doorOf(ring: gymRing, near: roof, roads: roads);
    expect(door, isNotNull);
    expect(_m(door!, roof), lessThan(40));
    expect(PlaceDoor.buildingAt([gymRing], door), isNull,
        reason: 'the stop is never inside the building');
  });

  test('no footprint, no door: the caller keeps its point', () {
    expect(
        PlaceDoor.frontDoor(
            place: const LatLng(25.9900, -80.1400),
            address: _address,
            footprints: [gymRing],
            roads: roads),
        isNull);
    expect(PlaceDoor.parseRoads([null, 3, {'properties': 1}]), isEmpty);
  });

  test('the name: the picked business only at its building or door; another '
      'building takes the name the map writes on it', () {
    RecentPlaceNames.clearForTest();
    RecentPlaceNames.remember('Crunch Fitness - Hallandale', 25.98705, -80.130126,
        placeLat: _gym.latitude, placeLng: _gym.longitude, address: _address);
    final place = RecentPlaceNames.placeNear(25.98705, -80.130126);
    // A shop of its own, a few metres west of the gym.
    const shop = <LatLng>[
      LatLng(25.98700, -80.13090),
      LatLng(25.98700, -80.13060),
      LatLng(25.98680, -80.13060),
      LatLng(25.98680, -80.13090),
      LatLng(25.98700, -80.13090),
    ];
    final feats = MapFeatures(
      footprints: [gymRing, shop],
      roads: roads,
      pois: const [(at: LatLng(25.98690, -80.13075), name: 'Panera Bread')],
    );
    String? at(LatLng t, List<LatLng>? ring) => nameAtPin(
        place: place, placeDoor: _ownerDoor, target: t, ring: ring, feats: feats);
    expect(at(_ownerDoor, gymRing), 'Crunch Fitness - Hallandale');
    expect(at(const LatLng(25.98690, -80.13075), shop), 'Panera Bread',
        reason: 'the restaurant next door is not the gym');
    expect(at(const LatLng(25.98500, -80.12800), null), isNull,
        reason: 'far from both: only the street');
  });
}

