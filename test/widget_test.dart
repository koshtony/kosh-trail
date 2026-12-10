import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/core/controller.dart';
import 'package:kosh_trail/core/models.dart';
import 'package:kosh_trail/core/native_bridge.dart';
import 'package:kosh_trail/core/roster_tools.dart';
import 'package:kosh_trail/main.dart';
import 'package:kosh_trail/ui/roster_screen.dart';

import 'models_test.dart' show snapshot;

/// Stands in for the native engine: keeps a config the commands change, records every
/// call, and lets the test push snapshots.
class FakeBridge extends NativeBridge {
  FakeBridge(KoshConfig initial) : cfg = initial.toWire();

  final events = StreamController<Map<Object?, Object?>>.broadcast();
  final calls = <String, Map<String, Object?>?>{};
  Map<Object?, Object?> cfg;

  @override
  Stream<Map<Object?, Object?>> snapshots() => events.stream;

  @override
  Future<T?> invoke<T>(String method, [Map<String, Object?>? args]) async {
    calls[method] = args;
    final Object? r = switch (method) {
      'getConfig' => Map<Object?, Object?>.of(cfg),
      'getStatus' => {
        'location': 'granted',
        'backgroundLocation': 'denied',
        'bluetooth': 'granted',
        'notifications': 'granted',
        'batteryUnrestricted': false,
        'locationEnabled': true,
        'bluetoothEnabled': true,
        'bleSupported': true,
        'advertiseSupported': true,
        'gms': true,
        'sdkInt': 35,
        'ttsReady': true,
        'longRange': 'unsupported',
      },
      'getTrail' => {
        'epoch': 3,
        'from': 0,
        'points': Float64List.fromList([46.5, 7.9, 1400, 46.501, 7.9, 1420, 46.502, 7.901, 1440]),
      },
      _ => null,
    };
    return r as T?;
  }

  @override
  Future<CommandResult> command(String method, [Map<String, Object?>? args]) async {
    calls[method] = args;
    final a = args ?? const {};
    switch (method) {
      case 'setRoster':
        cfg['roster'] = a['roster'];
        if (a['meta'] case final Map<Object?, Object?> m) {
          cfg
            ..['rosterId'] = m['rosterId']
            ..['rosterName'] = m['name']
            ..['organiserId'] = m['organiserId']
            ..['validUntilMs'] = m['validUntilMs']
            ..['rosterOwner'] = m['owner'];
        }
      case 'setIdentity':
        cfg
          ..['groupId'] = a['groupId']
          ..['memberId'] = a['memberId']
          ..['isGuide'] = a['isGuide']
          ..['myName'] = a['name'];
      case 'endEvent' || 'leaveEvent':
        if (method == 'endEvent') cfg['revokedRosters'] = [...(cfg['revokedRosters'] as List? ?? []), cfg['rosterId']];
        cfg
          ..['roster'] = <Object?>[]
          ..['rosterId'] = 0
          ..['rosterName'] = ''
          ..['organiserId'] = 0
          ..['validUntilMs'] = 0
          ..['rosterOwner'] = false
          ..['groupId'] = 51234;
    }
    return const CommandResult(true);
  }
}

extension on KoshConfig {
  Map<Object?, Object?> toWire() => {
    'offTrailM': offTrailM,
    'guideMaxM': guideMaxM,
    'peerMaxM': peerMaxM,
    'muted': muted,
    'simulation': simulation,
    'groupId': groupId,
    'memberId': memberId,
    'isGuide': isGuide,
    'myName': myName,
    'roster': roster.map((e) => e.toMap()).toList(),
    'disclosureAccepted': disclosureAccepted,
    'themeMode': themeMode,
    'rosterId': rosterId,
    'rosterName': rosterName,
    'organiserId': organiserId,
    'validUntilMs': validUntilMs,
    'rosterOwner': rosterOwner,
    'revokedRosters': revokedRosters,
  };
}

const _guideWithRoster = KoshConfig(
  disclosureAccepted: true,
  isGuide: true,
  memberId: 2,
  groupId: 4821,
  roster: [
    RosterEntry(id: 2, name: 'Sam', guide: true),
    RosterEntry(id: 4, name: 'Bea', guide: false, guideId: 2),
  ],
);

Future<(FakeBridge, KoshController)> _start(WidgetTester tester, KoshConfig cfg) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final bridge = FakeBridge(cfg);
  final c = KoshController(bridge);
  await c.init();
  await tester.pumpWidget(KoshTrailApp(controller: c));
  addTearDown(bridge.events.close);
  return (bridge, c);
}

Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Finder _inRoster(Finder f) => find.descendant(of: find.byType(RosterScreen), matching: f);

Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(f, 200, scrollable: _inRoster(find.byType(Scrollable)).first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('trail, group and check tabs render live engine state', (tester) async {
    final (bridge, c) = await _start(tester, _guideWithRoster);

    bridge.events.add(snapshot(offTrail: true, count: 3, dev: 32.0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Trail tab: telemetry + return guidance.
    expect(find.text('OFF TRAIL'), findsOneWidget);
    expect(find.text('32 m'), findsOneWidget);
    expect(find.text('Head west · 32 m to rejoin'), findsOneWidget);
    expect(find.text('END HIKE'), findsOneWidget);
    expect(c.geometry.count, 3, reason: 'trail pulled incrementally via getTrail');
    expect(bridge.calls['getTrail'], {'from': 0, 'trackFrom': 0, 'guide': false});
    expect(find.text('#2 · 4821'), findsOneWidget, reason: 'this phone in the app bar');

    // Threshold preset goes straight to the native engine.
    await tester.tap(find.widgetWithText(ChoiceChip, '50 m'));
    await tester.pump();
    expect(bridge.calls['setOffTrailThreshold'], {'meters': 50.0});

    // Group alert strip -> Group tab, acknowledge.
    expect(find.text('Guide alert: Bea'), findsOneWidget);
    await tester.tap(find.text('VIEW'));
    await tester.pumpAndSettle();
    expect(find.text('PROXIMITY RADAR'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'ACKNOWLEDGE'));
    await tester.pump();
    expect(bridge.calls['acknowledge'], {'key': 'far:2:4'});

    // Check tab flags missing background location + battery.
    await _tab(tester, 'check');
    expect(find.text('2 ITEMS NEED ATTENTION'), findsOneWidget, reason: 'long range is information, not an issue');
    expect(find.text('Not on this phone: normal range'), findsOneWidget);
    await tester.ensureVisible(find.text('BATTERY CHECK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('BATTERY CHECK'));
    await tester.pump();
    expect(bridge.calls.containsKey('openBatterySettings'), isTrue);

    // The look switches to light.
    await tester.ensureVisible(find.text('LIGHT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LIGHT'));
    await tester.pumpAndSettle();
    expect(bridge.calls['setThemeMode'], {'mode': 'light'});
  });

  testWidgets('organiser names the event, adds people with automatic numbers, shares and ends it', (tester) async {
    final (bridge, c) = await _start(tester, const KoshConfig(disclosureAccepted: true, memberId: 9, groupId: 12000));

    await _tab(tester, 'roster');
    await tester.tap(find.text('CREATE A ROSTER'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Mt Kenya day hike');
    await tester.enterText(find.byType(TextFormField).at(1), 'Tony');
    await tester.scrollUntilVisible(find.text('CREATE ROSTER'), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('CREATE ROSTER'));
    await tester.pumpAndSettle();

    final meta = bridge.calls['setRoster']!['meta']! as Map;
    expect(meta['name'], 'Mt Kenya day hike');
    expect(meta['owner'], isTrue);
    expect(meta['rosterId'], isNot(0));
    expect(bridge.calls['setIdentity'], containsPair('memberId', 1));
    expect(c.config.value.groupId, inInclusiveRange(10000, 65535), reason: 'a fresh group code');
    expect(c.config.value.groupId, isNot(12000));
    expect(find.text('Mt Kenya day hike'), findsOneWidget);
    expect(find.text('ORGANISER'), findsOneWidget);

    // Names only: the numbers come by themselves.
    await tester.tap(find.text('+ MEMBER'));
    await tester.pumpAndSettle();
    expect(find.text('#2'), findsOneWidget, reason: 'the next number, shown before typing a name');
    await tester.enterText(find.byType(TextField).last, 'Wanjiru');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();
    expect(find.text('#3'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'Otieno');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('#2 Wanjiru\n#3 Otieno'), findsOneWidget);
    await tester.tap(find.text('DONE'));
    await tester.pumpAndSettle();
    expect(c.config.value.roster.map((e) => (e.id, e.name, e.guide)), [
      (1, 'Tony', true),
      (2, 'Wanjiru', false),
      (3, 'Otieno', false),
    ]);

    // Share with everyone: a KT2 code without a person.
    await tester.tap(find.text('SHARE ROSTER CODE'));
    await tester.pump();
    final all = decodeRosterCode(bridge.calls['shareText']!['text']! as String)!;
    expect(all.name, 'Mt Kenya day hike');
    expect(all.roster.length, 3);
    expect(all.forId, isNull);

    // A personal invite names its person.
    await _scrollTo(tester, find.text('Otieno'));
    await tester.tap(find.byTooltip('More').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send personal invite'));
    await tester.pumpAndSettle();
    final invite = bridge.calls['shareText']!['text']! as String;
    expect(invite, contains('#3 (member)'));
    expect(decodeRosterCode(invite)!.forId, 3);

    // End the event: the roster goes, and the code is refused from then on.
    final eventId = c.config.value.rosterId;
    await tester.pump(const Duration(seconds: 6)); // the "Added 2 members" message goes away
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('END EVENT & DELETE ROSTER'));
    await tester.tap(find.text('END EVENT & DELETE ROSTER'));
    await tester.pumpAndSettle();
    expect(find.text('Tell nearby phones'), findsOneWidget);
    await tester.tap(find.text('END EVENT'));
    await tester.pumpAndSettle();
    expect(bridge.calls['endEvent'], {'tellNearby': true});
    expect(c.config.value.hasRoster, isFalse);
    expect(c.config.value.revokedRosters, [eventId]);
    expect(find.text('CREATE A ROSTER'), findsOneWidget);
    expect(all.problem(now: DateTime.now(), revoked: c.config.value.revokedRosters), contains('has ended'));
  });

  testWidgets('a personal invite registers the phone as that person', (tester) async {
    final (bridge, c) = await _start(tester, const KoshConfig(disclosureAccepted: true, memberId: 5, groupId: 12000));
    final event = RosterCode(
      groupId: 48213,
      rosterId: 777,
      name: 'Ngong hills',
      organiserId: 1,
      validUntilMs: endOfDay(DateTime.now().add(const Duration(days: 2))).millisecondsSinceEpoch,
      roster: const [
        RosterEntry(id: 1, name: 'Tony', guide: true),
        RosterEntry(id: 2, name: 'Wanjiru', guide: false, guideId: 1),
      ],
    );

    await _tab(tester, 'roster');
    await tester.tap(find.text('JOIN AN EVENT'));
    await tester.pumpAndSettle();

    // An ended event is refused.
    await tester.enterText(find.byType(TextField).first, rosterShareText(event.forPerson(null)));
    await tester.pumpAndSettle();
    expect(find.text('WHO ARE YOU?'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, inviteText(event, event.entry(2)!));
    await tester.pumpAndSettle();
    expect(find.text('THIS INVITE IS FOR'), findsOneWidget);
    expect(find.text('Ngong hills'), findsOneWidget);
    await tester.tap(find.text('REGISTER AS #2'));
    await tester.pumpAndSettle();

    expect(bridge.calls['setRoster']!['meta'], containsPair('owner', false));
    expect(bridge.calls['setIdentity'], {'groupId': 48213, 'memberId': 2, 'isGuide': false, 'name': 'Wanjiru'});
    expect(c.config.value.rosterName, 'Ngong hills');
    expect(find.text('YOU ARE'), findsOneWidget);
    expect(find.text('WITH #1 TONY'), findsNWidgets(2), reason: 'on "you are" and on the roster list');

    // Leaving drops the event on this phone only.
    await tester.pump(const Duration(seconds: 6)); // the "Registered as" message goes away
    await tester.pumpAndSettle();
    await _scrollTo(tester, find.text('LEAVE EVENT'));
    await tester.tap(find.text('LEAVE EVENT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LEAVE'));
    await tester.pumpAndSettle();
    expect(bridge.calls.containsKey('leaveEvent'), isTrue);
    expect(c.config.value.hasRoster, isFalse);
    expect(c.config.value.revokedRosters, isEmpty);
  });

  testWidgets('an ended or expired event cannot be joined', (tester) async {
    await _start(tester, const KoshConfig(disclosureAccepted: true, revokedRosters: [777]));
    const roster = [RosterEntry(id: 1, name: 'Tony', guide: true)];
    await _tab(tester, 'roster');
    await tester.tap(find.text('JOIN AN EVENT'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField).first,
      encodeRosterCode(const RosterCode(groupId: 1, rosterId: 777, roster: roster)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('This event has ended'), findsOneWidget);
    expect(find.textContaining('REGISTER AS'), findsNothing);

    final yesterday = endOfDay(DateTime.now().subtract(const Duration(days: 1)));
    await tester.enterText(
      find.byType(TextField).first,
      encodeRosterCode(
        RosterCode(groupId: 1, rosterId: 778, roster: roster, validUntilMs: yesterday.millisecondsSinceEpoch),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('This event ended on'), findsOneWidget);
  });

  testWidgets('boot shows the walking-hiker splash, then hands over to the app', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    final bridge = FakeBridge(_guideWithRoster);
    await tester.pumpWidget(KoshBoot(controller: KoshController(bridge), minSplash: const Duration(milliseconds: 400)));
    expect(find.text('Getting ready…'), findsOneWidget);
    expect(find.byType(HomeShell), findsNothing);

    await tester.pump(const Duration(milliseconds: 450)); // init done + minimum splash elapsed
    await tester.pumpAndSettle(); // cross-fade finishes; the loader's ticker goes away with it
    expect(find.text('Getting ready…'), findsNothing);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.text('roster'), findsOneWidget);
    expect(bridge.calls.containsKey('getConfig'), isTrue);

    await bridge.events.close();
  });
}
