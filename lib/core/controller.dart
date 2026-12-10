import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'models.dart';
import 'native_bridge.dart';
import 'roster_tools.dart';
import 'trail_geometry.dart';

/// App state hub. Each concern lives in its own [ValueNotifier] so a GPS update repaints the
/// trail canvas without rebuilding the group roster, and vice versa. Notifiers only fire
/// when their value actually changes (value equality on the models).
class KoshController {
  KoshController([this.bridge = const NativeBridge()]);

  final NativeBridge bridge;

  final status = ValueNotifier<HikeStatus>(HikeStatus.initial);
  final telemetry = ValueNotifier<Telemetry>(Telemetry.empty);
  final group = ValueNotifier<GroupSnapshot>(GroupSnapshot.empty);
  final ble = ValueNotifier<BleStatus>(BleStatus.empty);
  final config = ValueNotifier<KoshConfig>(KoshConfig.defaults);
  final permissions = ValueNotifier<PermissionSnapshot?>(null);
  final rosterStatus = ValueNotifier<RosterStatus>(RosterStatus.none);
  final geometry = TrailGeometry();

  /// Saved-trails list version: bumps whenever the engine's library changes.
  final libraryRev = ValueNotifier<int>(0);

  /// Corridor width preview while a slider is being dragged (null = use config).
  final corridorPreview = ValueNotifier<double?>(null);

  final _messages = StreamController<String>.broadcast();
  Stream<String> get messages => _messages.stream;

  StreamSubscription<Map<Object?, Object?>>? _sub;
  bool _fetchingTrail = false;
  int? _seenRev;
  int? _seenLibraryRev;
  int _pendingThresholdWrites = 0;

  Future<void> init() async {
    final cfg = await bridge.invoke<Map<Object?, Object?>>('getConfig');
    if (cfg != null) config.value = KoshConfig.fromMap(cfg);
    await refreshPermissions();
    _sub = bridge.snapshots().listen(_onSnapshot, onError: (Object e) => debugPrint('snapshot error: $e'));
  }

  void dispose() {
    _sub?.cancel();
    _messages.close();
  }

  void _onSnapshot(Map<Object?, Object?> s) {
    status.value = HikeStatus.fromSnapshot(s);
    final t = Telemetry.fromSnapshot(s);
    telemetry.value = t;
    group.value = GroupSnapshot.fromSnapshot(s);
    ble.value = BleStatus.fromSnapshot(s);
    final rs = RosterStatus.fromSnapshot(s);
    rosterStatus.value = rs;
    if (_seenRev != rs.rev) {
      // The engine closed the roster on its own (end date, organiser's broadcast) or
      // after endEvent / leaveEvent: re-read the config it changed.
      final first = _seenRev == null;
      _seenRev = rs.rev;
      if (!first) {
        _reloadConfig();
        final m = _endMessage(rs);
        if (m != null) _messages.add(m);
      }
    }

    // Echo thresholds unless the user is mid-edit (avoids slider jitter).
    final c = s['cfg'];
    if (c is Map && _pendingThresholdWrites == 0) {
      double v(Object? x, double f) => x is num ? x.toDouble() : f;
      final cur = config.value;
      config.value = cur.copyWith(
        offTrailM: v(c['offTrailM'], cur.offTrailM),
        guideMaxM: v(c['guideMaxM'], cur.guideMaxM),
        peerMaxM: v(c['peerMaxM'], cur.peerMaxM),
      );
    }
    final lib = LibraryStatus.fromSnapshot(s);
    if (_seenLibraryRev != lib.rev) {
      // First snapshot: only a fresh message (a file opened with the app just now).
      final fresh = _seenLibraryRev != null || (lib.msgAgeMs ?? 1 << 30) < 20000;
      _seenLibraryRev = lib.rev;
      libraryRev.value = lib.rev;
      if (fresh && lib.msg != null) _messages.add(lib.msg!);
    }

    _syncTrail(t);
    if (t.hasFix && t.lat != null) geometry.ensureProjection(t.lat!, t.lon!);
  }

  Future<void> _syncTrail(Telemetry t) async {
    final g = geometry;
    if (t.trailEpoch != g.epoch || t.trailCount < g.count || t.trackCount < g.trackCount) g.reset(t.trailEpoch);
    if (t.guideId == 0 && g.guideId != 0) g.setGuide(0, null);
    final wantGuide = t.guideId != 0 && t.guideId != g.guideId;
    if (_fetchingTrail || (t.trailCount <= g.count && t.trackCount <= g.trackCount && !wantGuide)) return;
    _fetchingTrail = true;
    try {
      final from = g.count, trackFrom = g.trackCount;
      final r = await bridge.invoke<Map<Object?, Object?>>('getTrail', {
        'from': from,
        'trackFrom': trackFrom,
        'guide': wantGuide,
      });
      if (r == null || r['epoch'] != g.epoch) return;
      final pts = r['points'], off = r['off'];
      if (r['from'] == g.count && pts is Float64List) g.append(pts, off is Uint8List ? off : null);
      final tr = r['track'], trOff = r['trackOff'];
      if (r['trackFrom'] == g.trackCount && tr is Float64List) g.appendTrack(tr, trOff is Uint8List ? trOff : null);
      final gp = r['guide'];
      if (wantGuide && gp is Float64List && r['guideId'] == t.guideId) g.setGuide(t.guideId, gp);
    } finally {
      _fetchingTrail = false;
    }
  }

  Future<void> _reloadConfig() async {
    final cfg = await bridge.invoke<Map<Object?, Object?>>('getConfig');
    if (cfg != null) config.value = KoshConfig.fromMap(cfg);
  }

  static String? _endMessage(RosterStatus rs) {
    final name = rs.lastEndName.isEmpty ? 'The event' : '"${rs.lastEndName}"';
    return switch (rs.lastEnd) {
      'ended' => '$name ended. Roster deleted.',
      'closed' => 'The organiser ended $name.',
      'expired' => '$name is over. Roster deleted.',
      'left' => 'You left $name.',
      _ => null,
    };
  }

  Future<void> refreshPermissions() async {
    final m = await bridge.invoke<Map<Object?, Object?>>('getStatus');
    if (m != null) permissions.value = PermissionSnapshot.fromMap(m);
  }

  Future<bool> _run(String method, [Map<String, Object?>? args]) async {
    final r = await bridge.command(method, args);
    if (!r.ok && r.error != null) _messages.add(r.error!);
    return r.ok;
  }

  // ---------------------------------------------------------------- hike

  Future<bool> startMonitoring() async {
    final ok = await _run('startMonitoring');
    await refreshPermissions();
    return ok;
  }

  Future<bool> stopMonitoring() => _run('stopMonitoring');
  Future<bool> startAscent() => _run('startAscent');
  Future<bool> pauseAscent() => _run('pauseAscent');
  Future<bool> startDescent() => _run('startDescent');
  Future<bool> endHike() => _run('endHike');

  // ---------------------------------------------------------------- saved trails

  Future<List<SavedTrail>> listTrails() async {
    final l = await bridge.invoke<List<Object?>>('listTrails');
    return [
      for (final m in l ?? const [])
        if (m is Map) SavedTrail.fromMap(m),
    ];
  }

  /// Points of a saved trail for a preview: the route up and the walked descent.
  Future<TrailGeometry?> trailPreview(int id) async {
    final m = await bridge.invoke<Map<Object?, Object?>>('trailDetail', {'id': id});
    if (m == null) return null;
    final g = TrailGeometry()..epoch = id;
    final up = m['up'], upOff = m['upOff'], down = m['down'], downOff = m['downOff'];
    if (up is Float64List) g.append(up, upOff is Uint8List ? upOff : null);
    if (down is Float64List) g.appendTrack(down, downOff is Uint8List ? downOff : null);
    return g;
  }

  Future<bool> saveTrail(String name) => _run('saveTrail', {'name': name});
  Future<bool> renameTrail(int id, String name) => _run('renameTrail', {'id': id, 'name': name});
  Future<bool> deleteTrail(int id) => _run('deleteTrail', {'id': id});
  Future<bool> followTrail(int id) => _run('followTrail', {'id': id});
  Future<bool> stopFollowing() => _run('stopFollowing');
  Future<bool> shareTrail(int id) => _run('shareTrail', {'id': id});

  /// Opens the file picker for a GPX file. @return the added trail's name, or null.
  Future<String?> importTrail() async {
    final r = await bridge.invoke<Map<Object?, Object?>>('importTrail');
    if (r == null) return null;
    final err = r['error'];
    if (err is String) _messages.add(err);
    final name = r['name'];
    return r['ok'] == true && name is String ? name : null;
  }

  // ---------------------------------------------------------------- thresholds

  Future<void> _threshold(String method, double meters, KoshConfig next) async {
    config.value = next;
    _pendingThresholdWrites++;
    try {
      await _run(method, {'meters': meters});
    } finally {
      _pendingThresholdWrites--;
    }
  }

  Future<void> setOffTrailThreshold(double m) =>
      _threshold('setOffTrailThreshold', m, config.value.copyWith(offTrailM: m));
  Future<void> setGuideMaxDistance(double m) =>
      _threshold('setGuideMaxDistance', m, config.value.copyWith(guideMaxM: m));
  Future<void> setPeerMaxDistance(double m) => _threshold('setPeerMaxDistance', m, config.value.copyWith(peerMaxM: m));

  /// Nearby check: at least [min] people (1–5) within the near distance.
  Future<void> setNearMin(int min) async {
    final n = min.clamp(1, 5);
    config.value = config.value.copyWith(nearMin: n);
    await _run('setNearMin', {'min': n});
  }

  Future<void> setMuted(bool muted) async {
    config.value = config.value.copyWith(muted: muted);
    await _run('setMuted', {'muted': muted});
  }

  // ---------------------------------------------------------------- group

  Future<bool> setIdentity({
    required int groupId,
    required int memberId,
    required bool isGuide,
    required String name,
  }) async {
    final ok = await _run('setIdentity', {'groupId': groupId, 'memberId': memberId, 'isGuide': isGuide, 'name': name});
    if (ok) {
      config.value = config.value.copyWith(groupId: groupId, memberId: memberId, isGuide: isGuide, myName: name);
    }
    return ok;
  }

  Future<void> setRoster(List<RosterEntry> roster) async {
    config.value = config.value.copyWith(roster: List.unmodifiable(roster));
    await _run('setRoster', {'roster': roster.map((e) => e.toMap()).toList()});
  }

  Future<void> upsertRosterEntry(RosterEntry e) {
    final list = [...config.value.roster];
    final i = list.indexWhere((x) => x.id == e.id);
    if (i >= 0) {
      list[i] = e;
    } else {
      list.add(e);
    }
    list.sort((a, b) => a.id.compareTo(b.id));
    return setRoster(list);
  }

  Future<void> removeRosterEntry(int id) {
    final list = config.value.roster
        .where((e) => e.id != id)
        .map((e) => e.guideId == id ? e.copyWith(guideId: 0) : e)
        .toList();
    return setRoster(list);
  }

  Future<void> autoBalanceRoster() => setRoster(autoBalance(config.value.roster));

  // ---------------------------------------------------------------- events (roster lifecycle)

  /// The event this phone is registered for, as a shareable code (null without one).
  RosterCode? get myEvent {
    final c = config.value;
    if (!c.hasRoster) return null;
    return RosterCode(
      groupId: c.groupId,
      roster: c.roster,
      rosterId: c.rosterId,
      name: c.rosterName,
      organiserId: c.organiserId,
      validUntilMs: c.validUntilMs,
    );
  }

  /// Organiser: starts a new event with a fresh group code and event id. The organiser is
  /// #1 on the roster.
  Future<bool> createEvent({
    required String name,
    required String myName,
    required bool iAmGuide,
    DateTime? until,
  }) async {
    final c = config.value;
    final me = RosterEntry(id: 1, name: myName.trim(), guide: iAmGuide);
    final event = RosterCode(
      groupId: newGroupCode(avoid: c.groupId),
      roster: [me],
      rosterId: newRosterId(),
      name: name.trim(),
      organiserId: 1,
      validUntilMs: until == null ? 0 : endOfDay(until).millisecondsSinceEpoch,
    );
    return _register(event, me, owner: true);
  }

  /// Organiser: rename the event or move its end date (null = no end date).
  Future<bool> updateEventDetails({required String name, DateTime? until}) async {
    final c = config.value;
    if (!c.rosterOwner) return false;
    final meta = {
      'rosterId': c.rosterId,
      'name': name.trim(),
      'organiserId': c.organiserId,
      'validUntilMs': until == null ? 0 : endOfDay(until).millisecondsSinceEpoch,
      'owner': true,
    };
    final ok = await _run('setRoster', {'roster': c.roster.map((e) => e.toMap()).toList(), 'meta': meta});
    await _reloadConfig();
    return ok;
  }

  /// Organiser: adds a guide or member under the next free number and returns the entry.
  Future<RosterEntry?> addPerson({required String name, required bool guide}) async {
    final id = nextMemberNumber(config.value.roster);
    if (id < 0) {
      _messages.add('The roster is full (254 people).');
      return null;
    }
    final e = RosterEntry(id: id, name: name.trim(), guide: guide);
    await upsertRosterEntry(e);
    return e;
  }

  /// Organiser: edits a person. Editing yourself also updates what this phone sends.
  Future<void> updatePerson(RosterEntry e) async {
    final old = config.value.entry(e.id);
    var list = [for (final x in config.value.roster) x.id == e.id ? e : x];
    // A guide who becomes a member no longer leads anyone.
    if (old != null && old.guide && !e.guide) {
      list = [for (final x in list) x.guideId == e.id ? x.copyWith(guideId: 0) : x];
    }
    await setRoster(list);
    final c = config.value;
    if (e.id == c.memberId && (e.guide != c.isGuide || e.name != c.myName)) {
      await setIdentity(groupId: c.groupId, memberId: c.memberId, isGuide: e.guide, name: e.name);
    }
  }

  /// Organiser: assigns a member to a guide (0 = any guide).
  Future<void> assignToGuide(int memberId, int guideId) async {
    final e = config.value.entry(memberId);
    if (e == null || e.guide) return;
    await setRoster([for (final x in config.value.roster) x.id == memberId ? x.copyWith(guideId: guideId) : x]);
  }

  /// Participant: registers this phone as [memberId] from a pasted code.
  Future<bool> joinEvent(RosterCode code, int memberId) async {
    final me = code.entry(memberId);
    if (me == null) return false;
    final c = config.value;
    final problem = code.problem(now: DateTime.now(), revoked: c.revokedRosters);
    if (problem != null) {
      _messages.add(problem);
      return false;
    }
    // Re-importing your own event keeps the organiser's rights.
    final owner = c.rosterOwner && code.isEvent && code.rosterId == c.rosterId;
    return _register(code, me, owner: owner);
  }

  Future<bool> _register(RosterCode event, RosterEntry me, {required bool owner}) async {
    final ok = await _run('setRoster', {
      'roster': event.roster.map((e) => e.toMap()).toList(),
      'meta': event.meta(owner: owner),
    });
    if (!ok) {
      await _reloadConfig();
      return false;
    }
    final idOk = await setIdentity(groupId: event.groupId, memberId: me.id, isGuide: me.guide, name: me.name);
    await _reloadConfig();
    return idOk;
  }

  /// No roster code: same group code and a unique number on every phone is enough.
  Future<bool> joinManually({
    required int groupId,
    required int memberId,
    required bool isGuide,
    required String name,
  }) async {
    if (config.value.hasRoster) await _run('leaveEvent');
    final ok = await setIdentity(groupId: groupId, memberId: memberId, isGuide: isGuide, name: name.trim());
    await _reloadConfig();
    return ok;
  }

  /// Organiser: ends the event and deletes its roster for good on this phone. With
  /// [tellNearby], phones in Bluetooth range (and those they relay to) close it too.
  Future<bool> endEvent({required bool tellNearby}) async {
    final ok = await _run('endEvent', {'tellNearby': tellNearby});
    await _reloadConfig();
    return ok;
  }

  /// Participant: drops the event on this phone; the code can be pasted again.
  Future<bool> leaveEvent() async {
    final ok = await _run('leaveEvent');
    await _reloadConfig();
    return ok;
  }

  Future<void> shareEvent() async {
    final e = myEvent;
    if (e != null) await shareText(rosterShareText(e));
  }

  Future<void> shareInvite(RosterEntry who) async {
    final e = myEvent;
    if (e != null) await shareText(inviteText(e, who));
  }

  Future<void> acknowledge(String key) => _run('acknowledge', {'key': key});
  Future<void> acknowledgeAll() => _run('acknowledge', {'key': 'all'});

  // ---------------------------------------------------------------- settings / dev

  Future<void> setSimulation(bool on) async {
    config.value = config.value.copyWith(simulation: on);
    await _run('setSimulation', {'enabled': on});
  }

  Future<void> setSimDrift(bool on) => _run('setSimDrift', {'enabled': on});
  Future<void> testVoice() => _run('testVoice');

  Future<void> setDisclosureAccepted(bool v) async {
    config.value = config.value.copyWith(disclosureAccepted: v);
    await _run('setDisclosureAccepted', {'accepted': v});
  }

  Future<void> setThemeMode(String mode) async {
    config.value = config.value.copyWith(themeMode: mode);
    await _run('setThemeMode', {'mode': mode});
  }

  /// Returns the fresh status, or null if the request could not be shown.
  Future<PermissionSnapshot?> requestPermission(String kind) async {
    try {
      final m = await bridge.invoke<Map<Object?, Object?>>('requestPermission', {'kind': kind});
      if (m != null) permissions.value = PermissionSnapshot.fromMap({...m, 'tracking': status.value.tracking});
      await refreshPermissions();
      return permissions.value;
    } on Exception catch (e) {
      _messages.add(e.toString());
      return null;
    }
  }

  Future<void> openBatterySettings() => bridge.invoke('openBatterySettings');
  Future<void> openAppSettings() => bridge.invoke('openAppSettings');
  Future<void> openLocationSettings() => bridge.invoke('openLocationSettings');
  Future<void> openNotificationSettings() => bridge.invoke('openNotificationSettings');
  Future<void> requestEnableBluetooth() => bridge.invoke('requestEnableBluetooth');
  Future<void> shareText(String text) => bridge.invoke('shareText', {'text': text});

  void toast(String message) => _messages.add(message);
}

/// Exposes the controller to the widget tree without rebuilding dependents.
class KoshScope extends InheritedWidget {
  const KoshScope({super.key, required this.controller, required super.child});

  final KoshController controller;

  static KoshController of(BuildContext context) => context.getInheritedWidgetOfExactType<KoshScope>()!.controller;

  @override
  bool updateShouldNotify(KoshScope oldWidget) => oldWidget.controller != controller;
}
