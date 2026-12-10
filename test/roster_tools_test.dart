import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kosh_trail/core/models.dart';
import 'package:kosh_trail/core/roster_tools.dart';

RosterEntry g(int id) => RosterEntry(id: id, name: 'G$id', guide: true);
RosterEntry m(int id, [int guideId = 0]) => RosterEntry(id: id, name: 'M$id', guide: false, guideId: guideId);

Map<int, int> loads(List<RosterEntry> r) {
  final out = <int, int>{for (final e in r.where((e) => e.guide)) e.id: 0};
  for (final e in r.where((e) => !e.guide)) {
    out[e.guideId] = (out[e.guideId] ?? 0) + 1;
  }
  return out;
}

void main() {
  group('autoBalance', () {
    test('distributes evenly (difference at most one)', () {
      final r = autoBalance([g(1), g(2), g(3), for (var i = 10; i < 17; i++) m(i)]);
      final l = loads(r);
      expect(l.keys, containsAll([1, 2, 3]));
      expect(l.containsKey(0), isFalse, reason: 'nobody left unassigned');
      final counts = l.values.toList()..sort();
      expect(counts.last - counts.first, lessThanOrEqualTo(1));
      expect(counts.reduce((a, b) => a + b), 7);
    });

    test('keeps existing valid assignments and is idempotent', () {
      final start = [g(1), g(2), m(10, 1), m(11, 1), m(12, 2), m(13, 0)];
      final once = autoBalance(start);
      expect(once.firstWhere((e) => e.id == 10).guideId, 1);
      expect(once.firstWhere((e) => e.id == 12).guideId, 2);
      expect(once.firstWhere((e) => e.id == 13).guideId, 2, reason: 'goes to the lighter guide');
      expect(autoBalance(once), once);
    });

    test('rebalances an overloaded guide and drops assignments to unknown guides', () {
      final r = autoBalance([g(1), g(2), m(10, 1), m(11, 1), m(12, 1), m(13, 1), m(14, 99)]);
      final counts = loads(r).values.toList()..sort();
      expect(counts, [2, 3]);
    });

    test('with no guides everyone is unassigned', () {
      final r = autoBalance([m(10, 4), m(11)]);
      expect(r.every((e) => e.guideId == 0), isTrue);
    });
  });

  test('nextFreeId skips used numbers', () {
    expect(nextFreeId([g(1), m(2), m(4)]), 3);
    expect(nextFreeId([], alsoTaken: [1]), 2);
  });

  group('nextMemberNumber', () {
    test('counts up from the highest number, so removed numbers are not reused', () {
      expect(nextMemberNumber([]), 1);
      expect(nextMemberNumber([g(1), m(2), m(3)]), 4);
      expect(nextMemberNumber([g(1), m(5)]), 6, reason: '2-4 may still be in someone\'s head');
    });

    test('falls back to gaps at the top of the range, then reports full', () {
      expect(nextMemberNumber([g(1), m(254)]), 2);
      expect(nextMemberNumber([for (var i = 1; i <= 254; i++) m(i)]), -1);
    });
  });

  test('group codes are five digits and avoid the current one', () {
    final rng = Random(7);
    for (var i = 0; i < 500; i++) {
      final c = newGroupCode(avoid: 12345, random: rng);
      expect(c, inInclusiveRange(10000, 65535));
      expect(c, isNot(12345));
    }
  });

  test('event ids are non-zero and JSON-exact', () {
    final rng = Random(1);
    for (var i = 0; i < 200; i++) {
      final id = newRosterId(random: rng);
      expect(id, inInclusiveRange(1, 1 << 53));
    }
  });

  test('endOfDay covers the whole local day', () {
    expect(endOfDay(DateTime(2026, 12, 14, 8, 30)), DateTime(2026, 12, 14, 23, 59, 59));
    expect(fmtDay(DateTime(2026, 12, 14)), 'Mon 14 Dec 2026');
  });

  group('roster code', () {
    final event = RosterCode(
      groupId: 48213,
      rosterId: 9007199254740991,
      name: 'Mt Kenya day hike',
      organiserId: 1,
      validUntilMs: DateTime(2026, 12, 14, 23, 59, 59).millisecondsSinceEpoch,
      roster: [
        g(1),
        m(2, 1),
        const RosterEntry(id: 7, name: 'Wanjirũ ✓', guide: false, guideId: 1),
      ],
    );

    test('round trips the event, names (incl. unicode) and assignments', () {
      final code = encodeRosterCode(event);
      expect(code, startsWith('KT2:'));
      final back = decodeRosterCode('Here is our roster:\n$code\nthanks')!;
      expect(back, event);
      expect(back.forId, isNull);
      expect(back.organiser?.name, 'G1');
    });

    test('a personal invite names its person, and only a person on the roster', () {
      expect(decodeRosterCode(encodeRosterCode(event.forPerson(7)))!.invitee?.name, 'Wanjirũ ✓');
      expect(decodeRosterCode(encodeRosterCode(event.forPerson(99)))!.forId, isNull);
    });

    test('share texts carry the right code', () {
      final all = decodeRosterCode(rosterShareText(event.forPerson(2)))!;
      expect(all.forId, isNull, reason: 'the group message never signs anyone in');
      expect(rosterShareText(event), contains('Mt Kenya day hike'));
      final text = inviteText(event, event.entry(2)!);
      expect(text, contains('#2 (member)'));
      expect(decodeRosterCode(text)!.forId, 2);
    });

    test('refuses ended, expired and empty events', () {
      final before = DateTime(2026, 12, 14, 12);
      final after = DateTime(2026, 12, 15, 0, 0, 1);
      expect(event.problem(now: before), isNull);
      expect(event.problem(now: after), contains('ended on Mon 14 Dec 2026'));
      expect(event.problem(now: before, revoked: [event.rosterId]), contains('has ended'));
      expect(const RosterCode(groupId: 1, roster: []).problem(now: before), isNotNull);
    });

    test('still reads old KT1 codes as a plain group', () {
      const old = 'KT1:eyJnIjo0ODIxLCJyIjpbWzEsMSwwLCJHMSJdLFsyLDAsMSwiTTIiXV19';
      final back = decodeRosterCode(old)!;
      expect(back.isEvent, isFalse);
      expect(back.groupId, 4821);
      expect(back.roster, [g(1), m(2, 1)]);
    });

    test('rejects garbage and out-of-range values', () {
      expect(decodeRosterCode('hello'), isNull);
      expect(decodeRosterCode('KT2:!!!'), isNull);
      expect(decodeRosterCode(encodeRosterCode(RosterCode(groupId: 70000, roster: [g(1)]))), isNull);
    });
  });
}
