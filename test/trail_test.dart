import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/core/controller.dart';
import 'package:kosh_trail/core/models.dart';
import 'package:kosh_trail/core/native_bridge.dart';
import 'package:kosh_trail/core/trail_geometry.dart';
import 'package:kosh_trail/main.dart';
import 'package:kosh_trail/ui/trails_screen.dart';

import 'models_test.dart' show snapshot;

Float64List _line(int n, {double lat0 = 46.5, double lon = 7.9}) => Float64List.fromList([
  for (var i = 0; i < n; i++) ...[lat0 + i * 0.0001, lon, 1400.0 + i],
]);

/// Engine stand-in for trails: serves the ascent, the walked descent, a followed trail
/// and a two-trail library; records every call.
class TrailBridge extends NativeBridge {
  final events = StreamController<Map<Object?, Object?>>.broadcast();
  final calls = <String, Map<String, Object?>?>{};

  @override
  Stream<Map<Object?, Object?>> snapshots() => events.stream;

  @override
  Future<T?> invoke<T>(String method, [Map<String, Object?>? args]) async {
    calls[method] = args;
    final Object? r = switch (method) {
      'getConfig' => <Object?, Object?>{'disclosureAccepted': true, 'memberId': 7, 'groupId': 4821},
      'getTrail' => {
        'epoch': 5,
        'from': args?['from'],
        'points': _line(3),
        'off': Uint8List.fromList([0, 1, 0]),
        'trackFrom': args?['trackFrom'],
        'track': _line(2, lon: 7.9001),
        'trackOff': Uint8List.fromList([0, 1]),
        'guideId': 9,
        'guide': args?['guide'] == true ? _line(4, lon: 7.8999) : null,
      },
      'listTrails' => [
        {
          'id': 9,
          'name': 'Machame route',
          'source': 'shared',
          'savedAt': 1765000000000,
          'hikedAt': 0,
          'lengthM': 5400.0,
          'gainM': 1200.0,
          'downM': 0.0,
          'points': 300,
        },
        {
          'id': 4,
          'name': 'Sunday hike',
          'source': 'mine',
          'savedAt': 1765100000000,
          'hikedAt': 1765090000000,
          'lengthM': 812.0,
          'gainM': 120.0,
          'downM': 790.0,
          'points': 90,
        },
      ],
      'trailDetail' => {
        'id': args?['id'],
        'up': _line(5),
        'upOff': Uint8List(5),
        'down': _line(4, lon: 7.9001),
        'downOff': Uint8List.fromList([0, 0, 1, 1]),
      },
      _ => null,
    };
    return r as T?;
  }

  @override
  Future<CommandResult> command(String method, [Map<String, Object?>? args]) async {
    calls[method] = args;
    return const CommandResult(true);
  }
}

Map<Object?, Object?> _snap({String mode = 'idle', int guideId = 0, int savedId = 0}) {
  final s = Map<Object?, Object?>.of(snapshot(count: 3));
  s['mode'] = mode;
  s['trail'] = {
    'epoch': 5,
    'count': 3,
    'lengthM': 812.0,
    'gainM': 120.0,
    'descentReady': false,
    'track': 2,
    'trackM': 790.0,
    'guideId': guideId,
    'guideName': guideId == 0 ? '' : 'Machame route',
    'guideCount': guideId == 0 ? 0 : 4,
    'guideM': 5400.0,
    'toEndM': guideId == 0 ? null : 3100.0,
    'savedId': savedId,
  };
  s['dev'] = {'offTrail': false, 'deviationM': 3.0, 'distToBaseM': 200.0};
  s['alerts'] = <Object?>[];
  return s;
}

void main() {
  group('TrailGeometry', () {
    test('splits each line into on- and off-trail paths', () {
      final g = TrailGeometry()..reset(1);
      g.append(_line(4), Uint8List.fromList([0, 0, 1, 0]));
      expect(g.count, 4);
      expect(g.ascent.anyOff, isTrue);
      expect(g.ascent.offAt(2), isTrue);
      double len(Path p) => p.computeMetrics().fold(0.0, (a, m) => a + m.length);
      expect(len(g.ascent.off), greaterThan(5), reason: 'one segment walked off trail');
      expect(len(g.ascent.ok), greaterThan(len(g.ascent.off)), reason: 'two segments on trail');

      g.appendTrack(_line(3, lon: 7.91));
      expect(g.trackCount, 3);
      expect(g.track.anyOff, isFalse);
      expect(g.bounds.width, greaterThan(100), reason: 'bounds cover the descent too');

      g.setGuide(9, _line(2, lat0: 46.49));
      expect(g.guideCount, 2);
      g.setGuide(0, null);
      expect(g.guideCount, 0);
      expect(g.bounds.top, greaterThan(-1000), reason: 'bounds shrink back without the trail');

      g.reset(2);
      expect(g.isEmpty, isTrue);
      expect(g.count + g.trackCount + g.guideCount, 0);
    });

    test('snapshot carries the descent, followed trail and save state', () {
      final t = Telemetry.fromSnapshot(_snap(mode: 'ascent', guideId: 9, savedId: 4));
      expect(t.trackCount, 2);
      expect(t.following, isTrue);
      expect(t.guideName, 'Machame route');
      expect(t.toEndM, 3100.0);
      expect(t.savedId, 4);
      expect(Telemetry.fromSnapshot(snapshot()).following, isFalse);
    });
  });

  testWidgets('controller pulls ascent, descent and followed trail', (tester) async {
    final bridge = TrailBridge();
    final c = KoshController(bridge);
    await c.init();
    bridge.events.add(_snap(mode: 'ascent', guideId: 9));
    await tester.pump(const Duration(milliseconds: 20));
    expect(c.geometry.count, 3);
    expect(c.geometry.trackCount, 2);
    expect(c.geometry.guideCount, 4);
    expect(bridge.calls['getTrail'], {'from': 0, 'trackFrom': 0, 'guide': true});

    bridge.events.add(_snap(mode: 'idle'));
    await tester.pump(const Duration(milliseconds: 20));
    expect(c.geometry.guideCount, 0, reason: 'stopped following');
    await bridge.events.close();
  });

  testWidgets('save after a hike, browse trails, follow one', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final bridge = TrailBridge();
    final c = KoshController(bridge);
    await c.init();
    await tester.pumpWidget(KoshTrailApp(controller: c));
    addTearDown(bridge.events.close);

    // A finished, unsaved hike offers SAVE.
    bridge.events.add(_snap());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Hike done'), findsOneWidget);
    await tester.tap(find.text('SAVE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400)); // dialog in (its cursor blinks: no settle)
    await tester.enterText(find.byType(TextField), 'Ngong hills');
    await tester.tap(find.widgetWithText(FilledButton, 'SAVE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(bridge.calls['saveTrail'], {'name': 'Ngong hills'});
    await tester.pump(const Duration(seconds: 6)); // let the snackbar go

    // The library.
    await tester.tap(find.byTooltip('Saved trails'));
    await tester.pumpAndSettle();
    expect(find.byType(TrailsPage), findsOneWidget);
    expect(find.text('Machame route'), findsOneWidget);
    expect(find.text('Sunday hike'), findsOneWidget);
    expect(find.text('SHARED'), findsOneWidget);

    await tester.tap(find.text('Machame route'));
    await tester.pumpAndSettle();
    expect(bridge.calls['trailDetail'], {'id': 9});
    expect(find.text('FOLLOW THIS TRAIL'), findsOneWidget);
    await tester.tap(find.text('SHARE (GPX FILE)'));
    await tester.pump();
    expect(bridge.calls['shareTrail'], {'id': 9});

    await tester.tap(find.text('FOLLOW THIS TRAIL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    // The "Following" snackbar comes and goes, then nothing animates (hidden tabs included).
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);

    // Following: the strip names the trail and can stop it.
    bridge.events.add(_snap(mode: 'ascent', guideId: 9));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Machame route · '), findsOneWidget);
    expect(find.text('TO THE END'), findsOneWidget);
    await tester.tap(find.text('STOP'));
    await tester.pump();
    expect(bridge.calls.containsKey('stopFollowing'), isTrue);
  });
}
