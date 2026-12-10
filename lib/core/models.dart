import 'package:flutter/foundation.dart';

enum HikeMode { idle, ascent, paused, descent }

HikeMode _mode(Object? s) => switch (s) {
  'ascent' => HikeMode.ascent,
  'paused' => HikeMode.paused,
  'descent' => HikeMode.descent,
  _ => HikeMode.idle,
};

double? _d(Object? v) => v is num ? v.toDouble() : null;
int _i(Object? v, [int fallback = 0]) => v is num ? v.toInt() : fallback;
bool _b(Object? v) => v == true;
String _s(Object? v) => v is String ? v : '';
Map<Object?, Object?> _m(Object? v) => v is Map ? v : const {};

/// Rarely-changing hike/service state. Equality keeps rebuilds to real changes.
@immutable
class HikeStatus {
  const HikeStatus({
    required this.tracking,
    required this.mode,
    required this.sim,
    required this.simDrift,
    required this.muted,
  });

  final bool tracking;
  final HikeMode mode;
  final bool sim;
  final bool simDrift;
  final bool muted;

  static const initial = HikeStatus(tracking: false, mode: HikeMode.idle, sim: false, simDrift: false, muted: false);

  factory HikeStatus.fromSnapshot(Map<Object?, Object?> s) => HikeStatus(
    tracking: _b(s['tracking']),
    mode: _mode(s['mode']),
    sim: _b(s['sim']),
    simDrift: _b(s['simDrift']),
    muted: _b(s['muted']),
  );

  @override
  bool operator ==(Object other) =>
      other is HikeStatus &&
      other.tracking == tracking &&
      other.mode == mode &&
      other.sim == sim &&
      other.simDrift == simDrift &&
      other.muted == muted;

  @override
  int get hashCode => Object.hash(tracking, mode, sim, simDrift, muted);
}

/// Position + trail telemetry (changes with every fix).
@immutable
class Telemetry {
  const Telemetry({
    this.hasFix = false,
    this.lat,
    this.lon,
    this.alt,
    this.accuracyM,
    this.fixAgeMs,
    this.weakGps = false,
    this.rawAccuracyM,
    this.locationError,
    this.offTrail = false,
    this.deviationM,
    this.rejoinBearing,
    this.distToBaseM,
    this.nearestLat,
    this.nearestLon,
    this.trailEpoch = 0,
    this.trailCount = 0,
    this.trailLengthM = 0,
    this.gainM = 0,
    this.descentReady = false,
    this.trackCount = 0,
    this.trackLengthM = 0,
    this.guideId = 0,
    this.guideName = '',
    this.guideCount = 0,
    this.guideLengthM = 0,
    this.toEndM,
    this.savedId = 0,
  });

  final bool hasFix;
  final double? lat, lon, alt, accuracyM;
  final int? fixAgeMs;
  final bool weakGps;
  final double? rawAccuracyM;
  final String? locationError;
  final bool offTrail;
  final double? deviationM, rejoinBearing, distToBaseM, nearestLat, nearestLon;
  final int trailEpoch, trailCount;
  final double trailLengthM, gainM;
  final bool descentReady;

  /// Points walked on the way down, and their length.
  final int trackCount;
  final double trackLengthM;

  /// The saved trail being followed (0 = none).
  final int guideId;
  final String guideName;
  final int guideCount;
  final double guideLengthM;

  /// Along the followed trail to its end.
  final double? toEndM;

  /// Saved trail holding this hike (0 = not saved).
  final int savedId;

  bool get following => guideId != 0;

  static const empty = Telemetry();

  factory Telemetry.fromSnapshot(Map<Object?, Object?> s) {
    final fix = _m(s['fix']);
    final trail = _m(s['trail']);
    final dev = _m(s['dev']);
    final err = fix['error'];
    return Telemetry(
      hasFix: _b(fix['has']),
      lat: _d(fix['lat']),
      lon: _d(fix['lon']),
      alt: _d(fix['alt']),
      accuracyM: _d(fix['acc']),
      fixAgeMs: fix['ageMs'] is num ? _i(fix['ageMs']) : null,
      weakGps: _b(fix['weak']),
      rawAccuracyM: _d(fix['rawAcc']),
      locationError: err is String ? err : null,
      offTrail: _b(dev['offTrail']),
      deviationM: _d(dev['deviationM']),
      rejoinBearing: _d(dev['rejoinBearing']),
      distToBaseM: _d(dev['distToBaseM']),
      nearestLat: _d(dev['nearestLat']),
      nearestLon: _d(dev['nearestLon']),
      trailEpoch: _i(trail['epoch']),
      trailCount: _i(trail['count']),
      trailLengthM: _d(trail['lengthM']) ?? 0,
      gainM: _d(trail['gainM']) ?? 0,
      descentReady: _b(trail['descentReady']),
      trackCount: _i(trail['track']),
      trackLengthM: _d(trail['trackM']) ?? 0,
      guideId: _i(trail['guideId']),
      guideName: _s(trail['guideName']),
      guideCount: _i(trail['guideCount']),
      guideLengthM: _d(trail['guideM']) ?? 0,
      toEndM: _d(trail['toEndM']),
      savedId: _i(trail['savedId']),
    );
  }

  /// Fix age rounded to seconds so a heartbeat alone does not trigger a rebuild.
  int? get fixAgeSec => fixAgeMs == null ? null : fixAgeMs! ~/ 1000;

  @override
  bool operator ==(Object other) =>
      other is Telemetry &&
      other.hasFix == hasFix &&
      other.lat == lat &&
      other.lon == lon &&
      other.alt == alt &&
      other.accuracyM == accuracyM &&
      other.fixAgeSec == fixAgeSec &&
      other.weakGps == weakGps &&
      other.locationError == locationError &&
      other.offTrail == offTrail &&
      other.deviationM == deviationM &&
      other.rejoinBearing == rejoinBearing &&
      other.distToBaseM == distToBaseM &&
      other.trailEpoch == trailEpoch &&
      other.trailCount == trailCount &&
      other.descentReady == descentReady &&
      other.trackCount == trackCount &&
      other.guideId == guideId &&
      other.guideName == guideName &&
      other.guideCount == guideCount &&
      other.toEndM == toEndM &&
      other.savedId == savedId;

  @override
  int get hashCode => Object.hash(
    hasFix,
    lat,
    lon,
    alt,
    accuracyM,
    fixAgeSec,
    weakGps,
    offTrail,
    deviationM,
    distToBaseM,
    trailEpoch,
    trailCount,
    descentReady,
    trackCount,
    guideId,
    guideName,
    toEndM,
    savedId,
  );
}

@immutable
class PeerInfo {
  const PeerInfo({
    required this.id,
    required this.name,
    required this.guide,
    required this.guideId,
    required this.hasFix,
    required this.seen,
    this.lat,
    this.lon,
    this.distM,
    this.bearing,
    this.ageMs,
    this.hops = 0,
    this.rssi = 0,
    this.alert = false,
    this.sim = false,
    this.longRange = false,
    this.viaLongRange = false,
  });

  final int id;
  final String name;
  final bool guide;
  final int guideId;
  final bool hasFix;
  final bool seen;
  final double? lat, lon, distM, bearing;
  final int? ageMs;
  final int hops, rssi;
  final bool alert, sim;

  /// Their phone also sends on Bluetooth long range.
  final bool longRange;

  /// Just heard directly over long range.
  final bool viaLongRange;

  String get label => name.trim().isNotEmpty ? name.trim() : (guide ? 'Guide $id' : 'Member $id');

  /// Lost-signal threshold mirrors the native guide rule (45 s).
  bool get stale => !seen || (ageMs ?? 0) > 45000;

  /// Still heard, but packets are being missed (silent > 10 s) or the direct signal is weak:
  /// the link may drop soon. Mirrors the native fast-listening trigger.
  bool get fading =>
      seen && !stale && ((ageMs ?? 0) > 10000 || (hops == 0 && rssi < -88 && rssi != 0 && (ageMs ?? 0) < 10000));

  factory PeerInfo.fromMap(Map<Object?, Object?> m) => PeerInfo(
    id: _i(m['id']),
    name: _s(m['name']),
    guide: _b(m['guide']),
    guideId: _i(m['guideId']),
    hasFix: _b(m['hasFix']),
    seen: _b(m['seen']),
    lat: _d(m['lat']),
    lon: _d(m['lon']),
    distM: _d(m['distM']),
    bearing: _d(m['bearing']),
    ageMs: m['ageMs'] is num ? _i(m['ageMs']) : null,
    hops: _i(m['hops']),
    rssi: _i(m['rssi']),
    alert: _b(m['alert']),
    sim: _b(m['sim']),
    longRange: _b(m['lr']),
    viaLongRange: _b(m['lrHeard']),
  );
}

@immutable
class AlertInfo {
  const AlertInfo({
    required this.key,
    required this.kind,
    required this.title,
    required this.detail,
    required this.a,
    required this.b,
    required this.sinceMs,
    required this.acked,
    this.distM,
  });

  final String key, kind, title, detail;
  final int a, b, sinceMs;
  final bool acked;
  final double? distM;

  bool get isLost => kind == 'guide_lost' || kind == 'near_lost';

  /// Nearby check: too few people near this phone.
  bool get isAlone => kind == 'alone';

  /// Nearby check: someone who was walking with this phone has nobody near them.
  bool get isLeftAlone => kind == 'left_alone';

  factory AlertInfo.fromMap(Map<Object?, Object?> m) => AlertInfo(
    key: _s(m['key']),
    kind: _s(m['kind']),
    title: _s(m['title']),
    detail: _s(m['detail']),
    a: _i(m['a']),
    b: _i(m['b']),
    sinceMs: _i(m['sinceMs']),
    acked: _b(m['acked']),
    distM: _d(m['distM']),
  );
}

@immutable
class GroupSnapshot {
  const GroupSnapshot({required this.peers, required this.alerts, required this.selfId, required this.selfIsGuide});

  final List<PeerInfo> peers;
  final List<AlertInfo> alerts;
  final int selfId;
  final bool selfIsGuide;

  static const empty = GroupSnapshot(peers: [], alerts: [], selfId: 0, selfIsGuide: false);

  Iterable<AlertInfo> get unacked => alerts.where((a) => !a.acked);

  Set<int> get alertingIds => {
    for (final a in alerts) ...[a.a, a.b],
  };

  factory GroupSnapshot.fromSnapshot(Map<Object?, Object?> s) {
    final cfg = _m(s['cfg']);
    final peers =
        (s['peers'] is List ? s['peers'] as List : const [])
            .whereType<Map<Object?, Object?>>()
            .map(PeerInfo.fromMap)
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    final alerts = (s['alerts'] is List ? s['alerts'] as List : const [])
        .whereType<Map<Object?, Object?>>()
        .map(AlertInfo.fromMap)
        .toList();
    return GroupSnapshot(peers: peers, alerts: alerts, selfId: _i(cfg['memberId']), selfIsGuide: _b(cfg['isGuide']));
  }
}

@immutable
class BleStatus {
  const BleStatus({
    this.status = 'off',
    this.advertising = false,
    this.scanning = false,
    this.mode = 'balanced',
    this.rx = 0,
    this.tx = 0,
    this.relayed = 0,
    this.lastRxAgeMs,
    this.error,
    this.locationSource = 'none',
    this.longRangeSupported,
    this.longRangeSending = false,
    this.longRangeListening = false,
  });

  final String status, mode, locationSource;
  final bool advertising, scanning;

  /// Bluetooth long range on this phone; null until Bluetooth has been on.
  final bool? longRangeSupported;
  final bool longRangeSending, longRangeListening;
  final int rx, tx, relayed;
  final int? lastRxAgeMs;
  final String? error;

  static const empty = BleStatus();

  factory BleStatus.fromSnapshot(Map<Object?, Object?> s) {
    final b = _m(s['ble']);
    final fix = _m(s['fix']);
    final err = b['error'];
    return BleStatus(
      status: _s(b['status']),
      advertising: _b(b['adv']),
      scanning: _b(b['scan']),
      mode: _s(b['mode']),
      rx: _i(b['rx']),
      tx: _i(b['tx']),
      relayed: _i(b['relayed']),
      lastRxAgeMs: b['lastRxAgeMs'] is num ? _i(b['lastRxAgeMs']) : null,
      error: err is String ? err : null,
      locationSource: _s(fix['source']),
      longRangeSupported: b['lr'] is bool ? b['lr'] as bool : null,
      longRangeSending: _b(b['lrAdv']),
      longRangeListening: _b(b['lrScan']),
    );
  }
}

@immutable
class RosterEntry {
  const RosterEntry({required this.id, required this.name, required this.guide, this.guideId = 0});

  final int id;
  final String name;
  final bool guide;

  /// Assigned guide id; 0 = unassigned. Ignored for guides.
  final int guideId;

  String get label => name.trim().isNotEmpty ? name.trim() : (guide ? 'Guide $id' : 'Member $id');

  RosterEntry copyWith({String? name, bool? guide, int? guideId}) =>
      RosterEntry(id: id, name: name ?? this.name, guide: guide ?? this.guide, guideId: guideId ?? this.guideId);

  Map<String, Object?> toMap() => {'id': id, 'name': name, 'guide': guide, 'guideId': guide ? 0 : guideId};

  factory RosterEntry.fromMap(Map<Object?, Object?> m) =>
      RosterEntry(id: _i(m['id']), name: _s(m['name']), guide: _b(m['guide']), guideId: _i(m['guideId']));

  @override
  bool operator ==(Object other) =>
      other is RosterEntry && other.id == id && other.name == name && other.guide == guide && other.guideId == guideId;

  @override
  int get hashCode => Object.hash(id, name, guide, guideId);
}

@immutable
class KoshConfig {
  const KoshConfig({
    this.offTrailM = 25,
    this.guideMaxM = 50,
    this.peerMaxM = 40,
    this.nearMin = 1,
    this.muted = false,
    this.simulation = false,
    this.groupId = 10000,
    this.memberId = 1,
    this.isGuide = false,
    this.myName = '',
    this.roster = const [],
    this.disclosureAccepted = false,
    this.themeMode = 'dark',
    this.rosterId = 0,
    this.rosterName = '',
    this.organiserId = 0,
    this.validUntilMs = 0,
    this.rosterOwner = false,
    this.revokedRosters = const [],
  });

  final double offTrailM, guideMaxM, peerMaxM;

  /// Nearby check: at least this many people within [peerMaxM].
  final int nearMin;
  final bool muted, simulation;
  final int groupId, memberId;
  final bool isGuide;
  final String myName;
  final List<RosterEntry> roster;
  final bool disclosureAccepted;

  /// 'dark', 'light' or 'system'.
  final String themeMode;

  /// The event this phone is registered for; 0 = none (manual group or not set up).
  final int rosterId;
  final String rosterName;

  /// Member number of the organiser (normally #1).
  final int organiserId;

  /// End of the event (wall clock, ms since epoch); 0 = no end date.
  final int validUntilMs;

  /// This phone created the roster and may edit or end it.
  final bool rosterOwner;

  /// Events that ended on this phone; their codes are refused.
  final List<int> revokedRosters;

  static const defaults = KoshConfig();

  bool get hasRoster => rosterId != 0;
  DateTime? get validUntil => validUntilMs > 0 ? DateTime.fromMillisecondsSinceEpoch(validUntilMs) : null;
  RosterEntry? get self => roster.where((e) => e.id == memberId).firstOrNull;
  RosterEntry? entry(int id) => roster.where((e) => e.id == id).firstOrNull;

  factory KoshConfig.fromMap(Map<Object?, Object?> m) => KoshConfig(
    offTrailM: _d(m['offTrailM']) ?? 25,
    guideMaxM: _d(m['guideMaxM']) ?? 50,
    peerMaxM: _d(m['peerMaxM']) ?? 40,
    nearMin: _i(m['nearMin'], 1),
    muted: _b(m['muted']),
    simulation: _b(m['simulation']),
    groupId: _i(m['groupId'], 10000),
    memberId: _i(m['memberId'], 1),
    isGuide: _b(m['isGuide']),
    myName: _s(m['myName']),
    roster: (m['roster'] is List ? m['roster'] as List : const [])
        .whereType<Map<Object?, Object?>>()
        .map(RosterEntry.fromMap)
        .toList(),
    disclosureAccepted: _b(m['disclosureAccepted']),
    themeMode: m['themeMode'] is String ? m['themeMode'] as String : 'dark',
    rosterId: _i(m['rosterId']),
    rosterName: _s(m['rosterName']),
    organiserId: _i(m['organiserId']),
    validUntilMs: _i(m['validUntilMs']),
    rosterOwner: _b(m['rosterOwner']),
    revokedRosters: (m['revokedRosters'] is List ? m['revokedRosters'] as List : const [])
        .whereType<num>()
        .map((e) => e.toInt())
        .toList(),
  );

  KoshConfig copyWith({
    double? offTrailM,
    double? guideMaxM,
    double? peerMaxM,
    int? nearMin,
    bool? muted,
    bool? simulation,
    int? groupId,
    int? memberId,
    bool? isGuide,
    String? myName,
    List<RosterEntry>? roster,
    bool? disclosureAccepted,
    String? themeMode,
    int? rosterId,
    String? rosterName,
    int? organiserId,
    int? validUntilMs,
    bool? rosterOwner,
    List<int>? revokedRosters,
  }) => KoshConfig(
    offTrailM: offTrailM ?? this.offTrailM,
    guideMaxM: guideMaxM ?? this.guideMaxM,
    peerMaxM: peerMaxM ?? this.peerMaxM,
    nearMin: nearMin ?? this.nearMin,
    muted: muted ?? this.muted,
    simulation: simulation ?? this.simulation,
    groupId: groupId ?? this.groupId,
    memberId: memberId ?? this.memberId,
    isGuide: isGuide ?? this.isGuide,
    myName: myName ?? this.myName,
    roster: roster ?? this.roster,
    disclosureAccepted: disclosureAccepted ?? this.disclosureAccepted,
    themeMode: themeMode ?? this.themeMode,
    rosterId: rosterId ?? this.rosterId,
    rosterName: rosterName ?? this.rosterName,
    organiserId: organiserId ?? this.organiserId,
    validUntilMs: validUntilMs ?? this.validUntilMs,
    rosterOwner: rosterOwner ?? this.rosterOwner,
    revokedRosters: revokedRosters ?? this.revokedRosters,
  );

  @override
  bool operator ==(Object other) =>
      other is KoshConfig &&
      other.offTrailM == offTrailM &&
      other.guideMaxM == guideMaxM &&
      other.peerMaxM == peerMaxM &&
      other.nearMin == nearMin &&
      other.muted == muted &&
      other.simulation == simulation &&
      other.groupId == groupId &&
      other.memberId == memberId &&
      other.isGuide == isGuide &&
      other.myName == myName &&
      listEquals(other.roster, roster) &&
      other.disclosureAccepted == disclosureAccepted &&
      other.themeMode == themeMode &&
      other.rosterId == rosterId &&
      other.rosterName == rosterName &&
      other.organiserId == organiserId &&
      other.validUntilMs == validUntilMs &&
      other.rosterOwner == rosterOwner &&
      listEquals(other.revokedRosters, revokedRosters);

  @override
  int get hashCode => Object.hash(
    offTrailM,
    guideMaxM,
    peerMaxM,
    nearMin,
    muted,
    simulation,
    groupId,
    memberId,
    isGuide,
    myName,
    Object.hashAll(roster),
    disclosureAccepted,
    themeMode,
    rosterId,
    rosterName,
    organiserId,
    validUntilMs,
    rosterOwner,
    Object.hashAll(revokedRosters),
  );
}

/// Roster lifecycle as the engine reports it in every snapshot.
@immutable
class RosterStatus {
  const RosterStatus({
    this.rev = 0,
    this.id = 0,
    this.expiredPending = false,
    this.closingLeftMs,
    this.lastEnd,
    this.lastEndName = '',
  });

  /// Bumped when the engine changed the config by itself (the event ended or expired).
  final int rev;
  final int id;

  /// The end date passed during a hike; the roster closes when the hike ends.
  final bool expiredPending;

  /// While set, this phone is telling the ended event's group that it is over.
  final int? closingLeftMs;

  /// Why the last roster went away: 'ended', 'closed', 'expired' or 'left'.
  final String? lastEnd;
  final String lastEndName;

  static const none = RosterStatus();

  bool get closing => closingLeftMs != null;

  factory RosterStatus.fromSnapshot(Map<Object?, Object?> s) {
    final r = _m(s['roster']);
    return RosterStatus(
      rev: _i(r['rev']),
      id: _i(r['id']),
      expiredPending: _b(r['expiredPending']),
      closingLeftMs: r['closingLeftMs'] is num ? (r['closingLeftMs'] as num).toInt() : null,
      lastEnd: r['lastEnd'] is String ? r['lastEnd'] as String : null,
      lastEndName: _s(r['lastEndName']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RosterStatus &&
      other.rev == rev &&
      other.id == id &&
      other.expiredPending == expiredPending &&
      // Countdown in whole seconds, so the UI does not rebuild on every snapshot.
      (other.closingLeftMs == null) == (closingLeftMs == null) &&
      (other.closingLeftMs ?? 0) ~/ 1000 == (closingLeftMs ?? 0) ~/ 1000 &&
      other.lastEnd == lastEnd &&
      other.lastEndName == lastEndName;

  @override
  int get hashCode => Object.hash(rev, id, expiredPending, (closingLeftMs ?? -1) ~/ 1000, lastEnd, lastEndName);
}

/// Permission / device readiness for the pre-hike checklist.
@immutable
class PermissionSnapshot {
  const PermissionSnapshot({
    required this.location,
    required this.backgroundLocation,
    required this.bluetooth,
    required this.notifications,
    required this.batteryUnrestricted,
    required this.backgroundRestricted,
    required this.locationEnabled,
    required this.bluetoothEnabled,
    required this.bleSupported,
    required this.advertiseSupported,
    this.longRange = 'unknown',
    required this.gms,
    required this.sdkInt,
    required this.tracking,
    required this.ttsReady,
    this.ttsFailed = false,
  });

  /// granted | approximate | denied | blocked
  final String location, backgroundLocation, bluetooth, notifications;
  final bool batteryUnrestricted, backgroundRestricted, locationEnabled, bluetoothEnabled;
  final bool bleSupported, advertiseSupported, gms, tracking, ttsReady, ttsFailed;
  final int sdkInt;

  /// Bluetooth 5 long range (LE Coded PHY): supported | unsupported | unknown (Bluetooth off).
  final String longRange;

  factory PermissionSnapshot.fromMap(Map<Object?, Object?> m) => PermissionSnapshot(
    location: _s(m['location']),
    backgroundLocation: _s(m['backgroundLocation']),
    bluetooth: _s(m['bluetooth']),
    notifications: _s(m['notifications']),
    batteryUnrestricted: _b(m['batteryUnrestricted']),
    backgroundRestricted: _b(m['backgroundRestricted']),
    locationEnabled: _b(m['locationEnabled']),
    bluetoothEnabled: _b(m['bluetoothEnabled']),
    bleSupported: _b(m['bleSupported']),
    advertiseSupported: _b(m['advertiseSupported']),
    longRange: _s(m['longRange']).isEmpty ? 'unknown' : _s(m['longRange']),
    gms: _b(m['gms']),
    sdkInt: _i(m['sdkInt']),
    tracking: _b(m['tracking']),
    ttsReady: _b(m['ttsReady']),
    ttsFailed: _b(m['ttsFailed']),
  );

  bool get locationGranted => location == 'granted' || location == 'approximate';

  int get issues => [
    location == 'granted',
    backgroundLocation == 'granted',
    bluetooth == 'granted',
    notifications == 'granted',
    batteryUnrestricted && !backgroundRestricted,
    locationEnabled,
    bluetoothEnabled,
    ttsReady,
  ].where((ok) => !ok).length;
}

/// Outcome of a native command.
@immutable
class CommandResult {
  const CommandResult(this.ok, [this.error]);
  final bool ok;
  final String? error;
}

/// A trail in the library: recorded on this phone, or opened from a shared GPX file.
@immutable
class SavedTrail {
  const SavedTrail({
    required this.id,
    required this.name,
    required this.shared,
    required this.savedAt,
    required this.hikedAt,
    required this.lengthM,
    required this.gainM,
    required this.downM,
    required this.points,
  });

  final int id;
  final String name;

  /// Opened from a file rather than recorded here.
  final bool shared;
  final DateTime savedAt;
  final DateTime? hikedAt;
  final double lengthM, gainM, downM;
  final int points;

  factory SavedTrail.fromMap(Map<Object?, Object?> m) {
    final hiked = _i(m['hikedAt']);
    return SavedTrail(
      id: _i(m['id']),
      name: _s(m['name']),
      shared: m['source'] == 'shared',
      savedAt: DateTime.fromMillisecondsSinceEpoch(_i(m['savedAt'])),
      hikedAt: hiked > 0 ? DateTime.fromMillisecondsSinceEpoch(hiked) : null,
      lengthM: _d(m['lengthM']) ?? 0,
      gainM: _d(m['gainM']) ?? 0,
      downM: _d(m['downM']) ?? 0,
      points: _i(m['points']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedTrail && other.id == id && other.name == name && other.savedAt == savedAt && other.points == points;

  @override
  int get hashCode => Object.hash(id, name, savedAt, points);
}

/// Saved-trails list version plus an occasional message (a trail opened from another app).
@immutable
class LibraryStatus {
  const LibraryStatus({this.rev = 0, this.msg, this.msgAgeMs});

  final int rev;
  final String? msg;
  final int? msgAgeMs;

  factory LibraryStatus.fromSnapshot(Map<Object?, Object?> s) {
    final m = _m(s['library']);
    final msg = m['msg'];
    return LibraryStatus(
      rev: _i(m['rev']),
      msg: msg is String ? msg : null,
      msgAgeMs: m['msgAgeMs'] is num ? _i(m['msgAgeMs']) : null,
    );
  }
}
