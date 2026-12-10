import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/core/models.dart';
import 'package:kosh_trail/core/trail_geometry.dart';

Map<Object?, Object?> snapshot({bool offTrail = false, int count = 0, double? dev}) => {
  'tracking': true,
  'mode': 'descent',
  'sim': true,
  'muted': false,
  'fix': {
    'has': true,
    'lat': 46.5,
    'lon': 7.9,
    'alt': 1432.4,
    'acc': 4.0,
    'ageMs': 1200,
    'weak': false,
    'source': 'fused',
  },
  'trail': {'epoch': 3, 'count': count, 'lengthM': 812.0, 'gainM': 120.0, 'descentReady': true},
  'dev': {'offTrail': offTrail, 'deviationM': dev, 'rejoinBearing': 270.0, 'distToBaseM': 640.0},
  'peers': [
    {
      'id': 4,
      'name': 'Bea',
      'guide': false,
      'guideId': 2,
      'hasFix': true,
      'lat': 46.5,
      'lon': 7.9,
      'distM': 61.0,
      'bearing': 10.0,
      'ageMs': 2000,
      'hops': 1,
      'seen': true,
    },
    {'id': 2, 'name': '', 'guide': true, 'guideId': 0, 'hasFix': false, 'seen': false},
  ],
  'alerts': [
    {
      'key': 'far:2:4',
      'kind': 'guide_far',
      'title': 'Guide alert: Bea',
      'detail': 'Bea is 61 m',
      'a': 2,
      'b': 4,
      'distM': 61.0,
      'sinceMs': 4000,
      'acked': false,
    },
  ],
  'ble': {'status': 'active', 'adv': true, 'scan': true, 'mode': 'balanced', 'rx': 42, 'tx': 40, 'relayed': 3},
  'cfg': {'offTrailM': 25.0, 'guideMaxM': 50.0, 'peerMaxM': 40.0, 'groupId': 4821, 'memberId': 2, 'isGuide': true},
};

void main() {
  test('snapshot parsing tolerates nulls and sorts peers', () {
    final s = snapshot(offTrail: true, dev: 32.4);
    final t = Telemetry.fromSnapshot(s);
    expect(t.offTrail, isTrue);
    expect(t.deviationM, 32.4);
    expect(t.fixAgeSec, 1);
    final g = GroupSnapshot.fromSnapshot(s);
    expect(g.peers.map((p) => p.id), [2, 4]);
    expect(g.peers.first.label, 'Guide 2');
    expect(g.peers.first.stale, isTrue);
    expect(g.peers.last.stale, isFalse);
    expect(g.alertingIds, {2, 4});
    expect(g.selfIsGuide, isTrue);
    expect(HikeStatus.fromSnapshot(s).mode, HikeMode.descent);
    expect(BleStatus.fromSnapshot(s).locationSource, 'fused');
  });

  test('value equality suppresses no-op rebuilds', () {
    expect(Telemetry.fromSnapshot(snapshot(dev: 3)), Telemetry.fromSnapshot(snapshot(dev: 3)));
    expect(Telemetry.fromSnapshot(snapshot(dev: 3)) == Telemetry.fromSnapshot(snapshot(dev: 4)), isFalse);
    expect(HikeStatus.fromSnapshot(snapshot()), HikeStatus.fromSnapshot(snapshot()));
  });

  test('trail geometry appends incrementally in local metres', () {
    final geo = TrailGeometry()..reset(1);
    const lat0 = 46.0, lon0 = 7.0;
    const dLat = 100 / 111194.93; // ~100 m north
    geo.append(Float64List.fromList([lat0, lon0, 1000, lat0 + dLat, lon0, 1010]));
    expect(geo.count, 2);
    final p = geo.worldAt(1)!;
    expect(p.dx, closeTo(0, 1e-6));
    expect(p.dy, closeTo(-100, 0.05)); // north is up (negative y)
    geo.append(Float64List.fromList([lat0 + dLat, lon0 + 0.001, 1012]));
    expect(geo.count, 3);
    expect(geo.bounds.width, closeTo(77.4, 0.5)); // 0.001° lon at 46°N ≈ 77 m
  });

  test('signal: weak after 10 s or below -88 dBm, lost after 45 s', () {
    PeerInfo peer(int age, {int rssi = -70, int hops = 0}) =>
        PeerInfo.fromMap({'id': 4, 'seen': true, 'hasFix': true, 'ageMs': age, 'rssi': rssi, 'hops': hops});
    expect((peer(3000).fading, peer(3000).stale), (false, false));
    expect((peer(12000).fading, peer(12000).stale), (true, false));
    expect((peer(30000).fading, peer(30000).stale), (true, false), reason: 'not lost yet at 30 s');
    expect((peer(46000).fading, peer(46000).stale), (false, true));
    expect(peer(2000, rssi: -92).fading, isTrue, reason: 'heard directly but weakly');
    expect(peer(2000, rssi: -92, hops: 1).fading, isFalse, reason: 'relayed: rssi is not theirs');
  });

  test('long range: supported, not, or unknown while Bluetooth is off', () {
    PermissionSnapshot snap(Object? v) => PermissionSnapshot.fromMap({'longRange': ?v});
    expect(snap('supported').longRange, 'supported');
    expect(snap('unsupported').longRange, 'unsupported');
    expect(snap(null).longRange, 'unknown', reason: 'older native side');
  });

  test('long range: per person and radio status', () {
    final p = PeerInfo.fromMap({'id': 3, 'seen': true, 'lr': true, 'lrHeard': true});
    expect(p.longRange, isTrue);
    expect(p.viaLongRange, isTrue);
    final old = PeerInfo.fromMap({'id': 3, 'seen': true});
    expect(old.longRange || old.viaLongRange, isFalse, reason: 'older native side');

    final b = BleStatus.fromSnapshot({
      'ble': {'lr': true, 'lrAdv': true, 'lrScan': false},
    });
    expect(b.longRangeSupported, isTrue);
    expect(b.longRangeSending, isTrue);
    expect(b.longRangeListening, isFalse);
    expect(
      BleStatus.fromSnapshot({
        'ble': {'lr': null},
      }).longRangeSupported,
      isNull,
      reason: 'Bluetooth never on',
    );
  });
}
