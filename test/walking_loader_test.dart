import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/ui/theme.dart';
import 'package:kosh_trail/ui/walking_loader.dart';

Offset _planted(HikerPose p) => p.stanceIsNear ? p.nearLeg.$2 : p.farLeg.$2;
Offset _swinging(HikerPose p) => p.stanceIsNear ? p.farLeg.$2 : p.nearLeg.$2;

void main() {
  const sole = HikerPose.groundY - HikerPose.bootHalf;

  test('planted boot sits on the trail; the swinging boot and the pole never go below it', () {
    for (var i = 0; i < 1000; i++) {
      final p = HikerPose.at(i / 1000);
      expect(_planted(p).dy, closeTo(sole, 1e-9), reason: 'u=${i / 1000}');
      expect(_swinging(p).dy, lessThanOrEqualTo(sole + 1e-9));
      expect(p.poleTip.dy, lessThanOrEqualTo(HikerPose.groundY + 1e-9));
      expect(p.head.dy - HikerPose.headR, greaterThan(0), reason: 'head stays inside the box');
    }
  });

  test('planted boot moves back at exactly the trail scroll speed (no skidding)', () {
    const du = 0.001;
    for (var i = 0; i < 499; i++) {
      final u = i / 1000;
      final a = HikerPose.at(u), b = HikerPose.at(u + du);
      if (a.stanceIsNear != b.stanceIsNear) continue;
      final relA = _planted(a).dx - a.hip.dx, relB = _planted(b).dx - b.hip.dx;
      expect(relB - relA, closeTo(-HikerPose.cycleStride * du, 1e-9));
    }
  });

  test('no joint jumps between frames, including the cycle wrap', () {
    List<Offset> joints(HikerPose p) => [
      p.hip,
      p.shoulder,
      p.head,
      p.poleTip,
      p.nearLeg.$1,
      p.nearLeg.$2,
      p.farLeg.$1,
      p.farLeg.$2,
      p.nearArm.$1,
      p.nearArm.$2,
      p.farArm.$1,
      p.farArm.$2,
    ];
    for (var i = 0; i <= 1000; i++) {
      final a = joints(HikerPose.at(i / 1000)), b = joints(HikerPose.at((i + 1) / 1000));
      for (var j = 0; j < a.length; j++) {
        expect((a[j] - b[j]).distance, lessThan(1.0), reason: 'joint $j at u=${i / 1000}');
      }
    }
  });

  Widget host({bool still = false}) => MaterialApp(
    theme: buildTheme('dark'),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: const Scaffold(
        body: Center(child: WalkingLoader(label: 'Waiting for GPS fix…')),
      ),
    ),
  );

  testWidgets('animates with its caption and paints every frame without errors', (tester) async {
    await tester.pumpWidget(host());
    expect(find.text('Waiting for GPS fix…'), findsOneWidget);
    expect(find.bySemanticsLabel('Waiting for GPS fix…'), findsOneWidget);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 37));
    }
    expect(tester.binding.transientCallbackCount, greaterThan(0), reason: 'ticker running');
    expect(tester.takeException(), isNull);
  });

  testWidgets('holds a still pose when the system disables animations', (tester) async {
    await tester.pumpWidget(host(still: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.text('Waiting for GPS fix…'), findsOneWidget);
  });
}
