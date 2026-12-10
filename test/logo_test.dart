import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/ui/logo.dart';
import 'package:kosh_trail/ui/walking_loader.dart';

import '../tool/generate_icons_test.dart' as gen;

void main() {
  test('every layer parses into a shape on the 108 grid', () {
    for (final l in LogoArt.layers) {
      final b = parseSvgPath(l.d).getBounds();
      expect(b.inflate(l.strokeWidth / 2).isEmpty, isFalse, reason: l.d);
      const e = 0.01;
      expect(b.left >= -e && b.top >= -e && b.right <= 108 + e && b.bottom <= 108 + e, isTrue, reason: '$b for ${l.d}');
    }
  });

  test('the hiker stays inside the adaptive-icon safe circle', () {
    const centre = Offset(54, 54), safeRadius = 33.0;
    for (final l in LogoArt.hiker) {
      for (final m in parseSvgPath(l.d).computeMetrics()) {
        for (var d = 0.0; d <= m.length; d += 0.5) {
          final p = m.getTangentForOffset(d)!.position;
          expect((p - centre).distance + l.strokeWidth / 2, lessThanOrEqualTo(safeRadius), reason: l.d);
        }
      }
    }
  });

  test("the logo is the loader's hiker, pole planted on the trail", () {
    final pose = HikerPose.at(LogoArt.phase);
    final head = parseSvgPath(LogoArt.hiker[8].d).getBounds();
    expect(head.center.dx, closeTo(LogoArt.g(pose.head).dx, 0.02));
    expect(head.center.dy, closeTo(LogoArt.g(pose.head).dy, 0.02));
    expect(head.width / 2, closeTo(HikerPose.headR * LogoArt.scale, 0.02));
    final trail = LogoArt.g(const Offset(0, HikerPose.groundY)).dy;
    expect(LogoArt.g(LogoArt.poleTip).dy, closeTo(trail, 1e-9));
    expect(LogoArt.poleTip.dx, greaterThan(pose.nearArm.$2.dx), reason: 'reaching forward');
  });

  test('checked-in Android icon assets match the artwork (re-run tool/generate_icons_test.dart if not)', () {
    const res = 'android/app/src/main/res';
    expect(File('$res/drawable/ic_launcher_foreground.xml').readAsStringSync(), gen.launcherForeground());
    expect(File('$res/drawable/ic_launcher_background.xml').readAsStringSync(), gen.launcherBackground());
    expect(File('$res/drawable/ic_launcher_monochrome.xml').readAsStringSync(), gen.launcherMonochrome());
    expect(File('$res/drawable/ic_stat_trail.xml').readAsStringSync(), gen.notificationIcon());
    expect(File('$res/mipmap-anydpi-v26/ic_launcher.xml').readAsStringSync(), gen.adaptiveIcon);
  });

  test('path parser handles arcs, curves and implicit repeats', () {
    final p = parseSvgPath('M0,0 L10,0 10,10 C10,20 0,20 0,10 Q-5,5 0,0 Z M20,20 A5,5 0 1,0 30,20 A5,5 0 1,0 20,20 Z');
    final b = p.getBounds();
    expect(b.left, closeTo(-5, 0.01)); // bounds include the quadratic's control point
    expect(b.right, closeTo(30, 0.01));
    expect(b.bottom, closeTo(25, 0.01));
    expect(() => parseSvgPath('M0,0 m5,5'), throwsFormatException);
    expect(p.contains(const Offset(25, 20)), isTrue, reason: 'the two arcs close a full circle');
  });

  testWidgets('KoshLogo paints at app sizes', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Row(children: [KoshLogo(size: 24), KoshLogo(size: 52), KoshLogo(size: 160)]),
      ),
    );
    expect(find.bySemanticsLabel('kosh-trail logo'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });
}
