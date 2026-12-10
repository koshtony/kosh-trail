import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/core/controller.dart';
import 'package:kosh_trail/core/models.dart';
import 'package:kosh_trail/core/trail_geometry.dart';
import 'package:kosh_trail/main.dart';
import 'package:kosh_trail/ui/group_screen.dart';
import 'package:kosh_trail/ui/radar.dart';
import 'package:kosh_trail/ui/trail_canvas.dart';
import 'package:kosh_trail/ui/trail_screen.dart';
import 'package:kosh_trail/ui/widgets.dart';

import 'models_test.dart' show snapshot;
import 'trail_test.dart' show TrailBridge;

Future<TrailBridge> _start(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final bridge = TrailBridge();
  final c = KoshController(bridge);
  await c.init();
  await tester.pumpWidget(KoshTrailApp(controller: c));
  addTearDown(bridge.events.close);
  bridge.events.add(snapshot(count: 3, dev: 4.0));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return bridge;
}

bool _active(WidgetTester tester, String tooltip) =>
    tester.widget<MapButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(MapButton))).active;

void main() {
  group('MapViewController', () {
    const size = Size(300, 400);
    final g = TrailGeometry();

    test('zoom buttons keep the middle; follow keeps the hiker centred', () {
      final v = MapViewController();
      v.zoomBy((center: const Offset(10, 20), scale: 2), 1.6);
      expect(v.autoFit, isFalse);
      expect(v.center, const Offset(10, 20));
      expect(v.scale, closeTo(3.2, 1e-9));

      v.follow((center: v.center, scale: 0.2));
      expect(v.followMe, isTrue);
      expect(v.scale, 1.0, reason: 'zooms in to at least 1 px/m');
      expect(v.effective(size, g, const Offset(50, -70), 25).center, const Offset(50, -70));
      expect(v.effective(size, g, null, 25).center, const Offset(10, 20), reason: 'no fix: stays put');

      final copy = MapViewController.from(v);
      expect((copy.followMe, copy.autoFit, copy.scale), (true, false, 1.0));

      v.beginGesture((center: const Offset(50, -70), scale: 1), Offset.zero);
      expect(v.followMe, isFalse, reason: 'panning stops following');
      v.reset();
      expect((v.autoFit, v.followMe), (true, false));
    });
  });

  test('radar range steps and pinch snapping', () {
    expect(RadarPainter.nearestRange(90), 100);
    expect(RadarPainter.nearestRange(1), 10);
    expect(RadarPainter.stepRange(100, -1), 75);
    expect(RadarPainter.stepRange(100, 1), 150);
    expect(RadarPainter.stepRange(10, -1), 10);
    expect(RadarPainter.stepRange(5000, 1), 5000);
    final cfg = KoshConfig.fromMap(const {'guideMaxM': 50.0, 'peerMaxM': 40.0});
    expect(RadarPainter.autoRange(cfg, GroupSnapshot.fromSnapshot(snapshot())), 75, reason: 'Bea at 61 m');
  });

  testWidgets('group: limits on top; radar opens full screen and zooms', (tester) async {
    await _start(tester);
    await tester.tap(find.text('group'));
    await tester.pumpAndSettle();

    final limits = tester.getTopLeft(find.text('DISTANCE LIMITS')).dy;
    expect(limits, lessThan(tester.getTopLeft(find.text('Guide alert: Bea')).dy));
    expect(limits, lessThan(tester.getTopLeft(find.text('PROXIMITY RADAR')).dy));

    await tester.tap(find.byTooltip('Full screen'));
    await tester.pumpAndSettle();
    expect(find.byType(RadarPage), findsOneWidget);
    expect(find.text('ring 75 m · auto'), findsOneWidget);
    expect(_active(tester, 'Fit group'), isTrue);

    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(find.text('ring 50 m'), findsOneWidget);
    expect(_active(tester, 'Fit group'), isFalse);
    await tester.tap(find.byTooltip('Zoom out'));
    await tester.tap(find.byTooltip('Zoom out'));
    await tester.pump();
    expect(find.text('ring 100 m'), findsOneWidget);
    await tester.tap(find.byTooltip('Fit group'));
    await tester.pump();
    expect(find.text('ring 75 m · auto'), findsOneWidget);

    await tester.tap(find.byTooltip('Exit full screen'));
    await tester.pumpAndSettle();
    expect(find.byType(RadarPage), findsNothing);
    expect(find.text('DISTANCE LIMITS'), findsOneWidget);
  });

  testWidgets('group: guide limit, people near you and near distance, no switch', (tester) async {
    final bridge = await _start(tester);
    await tester.tap(find.text('group'));
    await tester.pumpAndSettle();
    expect(find.text('Guide max'), findsOneWidget);
    expect(find.text('People near'), findsOneWidget);
    expect(find.text('Near within'), findsOneWidget);
    expect(find.text('Max member-to-member'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.byTooltip('Fewer'), findsOneWidget);
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.remove)).onPressed, isNull, reason: 'at 1');

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(bridge.calls['setNearMin'], {'min': 2});

    // Someone silent for 2 minutes is still "Lost" (the guide check is always on).
    final s = snapshot(count: 3, dev: 4.0);
    s['alerts'] = const [];
    (s['peers'] as List).add({'id': 7, 'name': 'Cal', 'guideId': 0, 'hasFix': true, 'seen': true, 'ageMs': 120000});
    bridge.events.add(s);
    await tester.pump();
    await tester.scrollUntilVisible(
      find.textContaining('Lost · last heard'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
  });

  test('nearby check: config and alert kinds', () {
    expect(KoshConfig.fromMap(const {}).nearMin, 1);
    final cfg = KoshConfig.fromMap(const {'nearMin': 3});
    expect(cfg.nearMin, 3);
    expect(cfg.copyWith(nearMin: 2) == cfg, isFalse);
    AlertInfo a(String kind) => AlertInfo.fromMap({'kind': kind});
    expect(a('near_lost').isLost, isTrue);
    expect(a('guide_lost').isLost, isTrue);
    expect(a('alone').isAlone, isTrue);
    expect(a('left_alone').isLeftAlone, isTrue);
  });

  testWidgets('trail map: zoom, full screen, follow me', (tester) async {
    await _start(tester);
    expect(find.byTooltip('Fit trail'), findsNothing, reason: 'fitted already');
    await tester.tap(find.byTooltip('Zoom in'));
    await tester.pump();
    expect(find.byTooltip('Fit trail'), findsOneWidget);

    await tester.tap(find.byTooltip('Full screen'));
    await tester.pumpAndSettle();
    expect(find.byType(TrailMapPage), findsOneWidget);
    expect(find.text('ON TRAIL'), findsOneWidget);
    expect(find.text('640 m'), findsOneWidget, reason: 'to base');
    expect(_active(tester, 'Fit trail'), isFalse, reason: 'starts at the zoom it was opened with');

    await tester.tap(find.byTooltip('Follow me'));
    await tester.pump();
    expect(_active(tester, 'Follow me'), isTrue);
    await tester.tap(find.byTooltip('Fit trail'));
    await tester.pump();
    expect(_active(tester, 'Follow me'), isFalse);
    expect(_active(tester, 'Fit trail'), isTrue);

    await tester.tap(find.byTooltip('Exit full screen'));
    await tester.pumpAndSettle();
    expect(find.byType(TrailMapPage), findsNothing);
    expect(find.byType(TrailCanvas), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('hike interrupted (app updated): resume on its own line, buttons unwrapped', (tester) async {
    final bridge = await _start(tester);
    bridge.events.add({...snapshot(count: 3), 'tracking': false, 'mode': 'ascent'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('RESUME MONITORING'), findsOneWidget);
    for (final label in ['RESUME MONITORING', 'PAUSE', 'START DESCENT']) {
      expect(tester.getSize(find.text(label)).height, lessThan(20), reason: '$label on one line');
    }
    await tester.tap(find.text('RESUME MONITORING'));
    await tester.pump();
    expect(bridge.calls.containsKey('startMonitoring'), isTrue);
  });
}
