import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'models.dart';

/// Distributes members evenly across guides (counts differ by at most one) while keeping
/// as many existing assignments as possible, so tapping Auto-Balance twice is a no-op.
List<RosterEntry> autoBalance(List<RosterEntry> roster) {
  final guides = roster.where((e) => e.guide).map((e) => e.id).toList()..sort();
  if (guides.isEmpty) return roster.map((e) => e.guide ? e : e.copyWith(guideId: 0)).toList();

  final members = roster.where((e) => !e.guide).toList()..sort((a, b) => a.id.compareTo(b.id));
  final floor = members.length ~/ guides.length;
  final load = {for (final g in guides) g: 0};
  final assignment = <int, int>{};
  final leftovers = <RosterEntry>[];

  // Pass 1: keep valid existing assignments up to the floor share.
  for (final m in members) {
    final g = m.guideId;
    if (load.containsKey(g) && load[g]! < floor) {
      assignment[m.id] = g;
      load[g] = load[g]! + 1;
    } else {
      leftovers.add(m);
    }
  }
  // Pass 2: least-loaded guide, preferring the member's previous guide on ties.
  for (final m in leftovers) {
    final minLoad = load.values.reduce((a, b) => a < b ? a : b);
    final candidates = guides.where((g) => load[g] == minLoad).toList();
    final g = candidates.contains(m.guideId) ? m.guideId : candidates.first;
    assignment[m.id] = g;
    load[g] = load[g]! + 1;
  }
  return roster.map((e) => e.guide ? e.copyWith(guideId: 0) : e.copyWith(guideId: assignment[e.id] ?? 0)).toList();
}

/// Highest member number the radio packet can carry (one byte, 0 and 255 reserved).
const maxMemberNumber = 254;

/// Smallest member number not already used (1..254), or -1 when the roster is full.
int nextFreeId(Iterable<RosterEntry> roster, {Iterable<int> alsoTaken = const []}) {
  final used = {...roster.map((e) => e.id), ...alsoTaken};
  for (var i = 1; i <= maxMemberNumber; i++) {
    if (!used.contains(i)) return i;
  }
  return -1;
}

/// The number a newly added person gets: one more than the highest so far, so a number
/// given to someone who was then removed is not handed to somebody else. Falls back to the
/// smallest free number once 254 is taken; -1 when the roster is full.
int nextMemberNumber(Iterable<RosterEntry> roster) {
  var top = 0;
  for (final e in roster) {
    if (e.id > top) top = e.id;
  }
  return top < maxMemberNumber ? top + 1 : nextFreeId(roster);
}

final _rng = Random.secure();

/// A fresh five-digit group code (the radio filters on it), different from [avoid].
int newGroupCode({int avoid = 0, Random? random}) {
  final r = random ?? _rng;
  while (true) {
    final g = 10000 + r.nextInt(65535 - 10000 + 1);
    if (g != avoid) return g;
  }
}

/// A random, non-zero event id that stays exact in JSON (below 2^53).
int newRosterId({Random? random}) {
  final r = random ?? _rng;
  return (r.nextInt(1 << 21) << 32 | r.nextInt(1 << 32)) + 1;
}

/// Last second of [day], local time: an event "until 14 Dec" runs through that whole day.
DateTime endOfDay(DateTime day) => DateTime(day.year, day.month, day.day, 23, 59, 59);

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Sun 14 Dec 2026".
String fmtDay(DateTime d) => '${_weekdays[d.weekday - 1]} ${d.day} ${_months[d.month - 1]} ${d.year}';

const _v1 = 'KT1:';
const _v2 = 'KT2:';
const maxEventName = 48;

/// Everything a phone needs to join an event, as one pasteable code. [forId] makes it a
/// personal invite: the phone that opens it is that person, no picking from a list.
@immutable
class RosterCode {
  const RosterCode({
    required this.groupId,
    required this.roster,
    this.rosterId = 0,
    this.name = '',
    this.organiserId = 0,
    this.validUntilMs = 0,
    this.forId,
  });

  final int groupId;
  final List<RosterEntry> roster;

  /// 0 for an old KT1 code, which carries no event.
  final int rosterId;
  final String name;
  final int organiserId;
  final int validUntilMs;
  final int? forId;

  bool get isEvent => rosterId != 0;
  DateTime? get validUntil => validUntilMs > 0 ? DateTime.fromMillisecondsSinceEpoch(validUntilMs) : null;
  RosterEntry? get invitee => forId == null ? null : entry(forId!);
  RosterEntry? entry(int id) => roster.where((e) => e.id == id).firstOrNull;
  RosterEntry? get organiser => entry(organiserId);

  bool expiredAt(DateTime now) => validUntilMs > 0 && now.millisecondsSinceEpoch > validUntilMs;

  /// Why this phone must not join, or null.
  String? problem({required DateTime now, Iterable<int> revoked = const []}) {
    if (roster.isEmpty) return 'This code has nobody on its roster.';
    if (isEvent && revoked.contains(rosterId)) return 'This event has ended. Ask the organiser for a new roster.';
    if (expiredAt(now)) return 'This event ended on ${fmtDay(validUntil!)}. Ask the organiser for a new roster.';
    return null;
  }

  RosterCode forPerson(int? id) => RosterCode(
    groupId: groupId,
    roster: roster,
    rosterId: rosterId,
    name: name,
    organiserId: organiserId,
    validUntilMs: validUntilMs,
    forId: id,
  );

  /// The metadata the native side keeps next to the roster.
  Map<String, Object?> meta({required bool owner}) => {
    'rosterId': rosterId,
    'name': name,
    'organiserId': organiserId,
    'validUntilMs': validUntilMs,
    'owner': owner,
  };

  @override
  bool operator ==(Object other) =>
      other is RosterCode &&
      other.groupId == groupId &&
      listEquals(other.roster, roster) &&
      other.rosterId == rosterId &&
      other.name == name &&
      other.organiserId == organiserId &&
      other.validUntilMs == validUntilMs &&
      other.forId == forId;

  @override
  int get hashCode => Object.hash(groupId, Object.hashAll(roster), rosterId, name, organiserId, validUntilMs, forId);
}

/// Compact, offline-shareable code (paste, Quick Share, Bluetooth share, SMS).
String encodeRosterCode(RosterCode c) {
  final body = jsonEncode({
    'g': c.groupId,
    'i': c.rosterId,
    'n': c.name,
    'o': c.organiserId,
    'u': c.validUntilMs,
    'f': ?c.forId,
    'r': [
      for (final e in c.roster) [e.id, e.guide ? 1 : 0, e.guide ? 0 : e.guideId, e.name],
    ],
  });
  return _v2 + base64Url.encode(utf8.encode(body)).replaceAll('=', '');
}

/// Finds a KT2 (or older KT1) code anywhere in [raw]; null if there is no valid one.
RosterCode? decodeRosterCode(String raw) {
  final text = raw.trim();
  var start = text.indexOf(_v2);
  final v1 = start < 0;
  if (v1) start = text.indexOf(_v1);
  if (start < 0) return null;
  var b64 = text.substring(start + _v2.length).split(RegExp(r'\s')).first;
  b64 = b64.padRight((b64.length + 3) ~/ 4 * 4, '=');
  try {
    final obj = jsonDecode(utf8.decode(base64Url.decode(b64)));
    if (obj is! Map) return null;
    final g = obj['g'];
    final r = obj['r'];
    if (g is! int || g < 1 || g > 65535 || r is! List) return null;
    final seen = <int>{};
    final roster = <RosterEntry>[];
    for (final row in r) {
      if (row is! List || row.length < 4) continue;
      final id = row[0];
      if (id is! int || id < 1 || id > maxMemberNumber || !seen.add(id)) continue;
      roster.add(
        RosterEntry(
          id: id,
          guide: row[1] == 1,
          guideId: row[2] is int ? row[2] as int : 0,
          name: row[3] is String ? (row[3] as String) : '',
        ),
      );
    }
    if (v1) return RosterCode(groupId: g, roster: roster);
    int num(Object? v) => v is int && v > 0 ? v : 0;
    final name = obj['n'] is String ? (obj['n'] as String).trim() : '';
    final f = obj['f'];
    return RosterCode(
      groupId: g,
      roster: roster,
      rosterId: num(obj['i']),
      name: name.length > maxEventName ? name.substring(0, maxEventName) : name,
      organiserId: num(obj['o']),
      validUntilMs: num(obj['u']),
      forId: f is int && seen.contains(f) ? f : null,
    );
  } catch (_) {
    return null;
  }
}

String _role(RosterEntry e) => e.guide ? 'guide' : 'member';

/// Message for the whole group: anyone can join and pick their name.
String rosterShareText(RosterCode c) {
  final until = c.validUntil;
  return [
    'Join "${c.name}" on kosh-trail.',
    if (until != null) 'Valid until ${fmtDay(until)}.',
    'Open kosh-trail, go to Roster, tap Join an event and paste this whole message:',
    encodeRosterCode(c.forPerson(null)),
  ].join('\n');
}

/// Message for one person: opening it signs them in as [who].
String inviteText(RosterCode c, RosterEntry who) {
  final until = c.validUntil;
  return [
    '${who.name.isEmpty ? 'Hi' : 'Hi ${who.name}'}, you are #${who.id} (${_role(who)}) on "${c.name}".',
    if (until != null) 'Valid until ${fmtDay(until)}.',
    'Open kosh-trail, go to Roster, tap Join an event and paste this whole message:',
    encodeRosterCode(c.forPerson(who.id)),
  ].join('\n');
}
