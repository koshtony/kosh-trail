import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

const double _mPerDegLat = 6371008.8 * math.pi / 180.0;

/// Local equirectangular projection to metres: x east, y SOUTH (screen-oriented), so a
/// canvas transform of uniform scale + translate maps world to screen.
class LocalProjection {
  LocalProjection(this.originLat, this.originLon) : kx = _mPerDegLat * math.cos(originLat * math.pi / 180.0);

  final double originLat, originLon, kx;

  Offset project(double lat, double lon) => Offset((lon - originLon) * kx, -(lat - originLat) * _mPerDegLat);
}

/// One polyline in world space. [full] is the whole line; [ok] and [off] split it by the
/// off-trail flag of each segment's end point, so off-trail parts can be drawn red.
class TrailLine {
  final List<double> _lat = [];
  final List<double> _lon = [];
  final List<double> _alt = [];
  final List<bool> _off = [];
  Path full = Path();
  Path ok = Path();
  Path off = Path();
  bool _okOpen = false, _offOpen = false;
  Offset _lastP = Offset.zero;

  int get count => _lat.length;
  double latAt(int i) => _lat[i];
  double lonAt(int i) => _lon[i];
  double altAt(int i) => _alt[i];
  bool offAt(int i) => _off[i];
  bool _anyOff = false;

  /// Some part of the line was walked off trail.
  bool get anyOff => _anyOff;

  void clear() {
    _lat.clear();
    _lon.clear();
    _alt.clear();
    _off.clear();
    full = Path();
    ok = Path();
    off = Path();
    _okOpen = _offOpen = false;
    _lastP = Offset.zero;
    _anyOff = false;
  }

  /// Adds packed [lat, lon, alt]* triples; [flags] (one byte per point, 1 = off trail) may be null.
  void _append(
    Float64List triples,
    Uint8List? flags,
    LocalProjection Function(double, double) proj,
    void Function(Offset) grow,
  ) {
    for (var i = 0, k = 0; i + 2 < triples.length; i += 3, k++) {
      final la = triples[i], lo = triples[i + 1];
      final isOff = flags != null && k < flags.length && flags[k] != 0;
      final p = proj(la, lo).project(la, lo);
      grow(p);
      if (_lat.isEmpty) {
        full.moveTo(p.dx, p.dy);
      } else {
        full.lineTo(p.dx, p.dy);
        final target = isOff ? off : ok;
        final open = isOff ? _offOpen : _okOpen;
        if (!open) target.moveTo(_lastP.dx, _lastP.dy);
        target.lineTo(p.dx, p.dy);
        _offOpen = isOff;
        _okOpen = !isOff;
      }
      _lastP = p;
      _lat.add(la);
      _lon.add(lo);
      _alt.add(triples[i + 2]);
      _off.add(isOff);
      if (isOff) _anyOff = true;
    }
  }
}

/// The trail mirrored from the native engine: the ascent, the walked descent and a
/// followed (saved) trail. Points arrive incrementally via getTrail and the paths are
/// extended in place, never rebuilt, so repaints cost one transform + a few strokes.
class TrailGeometry extends ChangeNotifier {
  int epoch = -1;

  /// Saved trail id of [guide] (0 = none).
  int guideId = 0;

  final ascent = TrailLine();
  final track = TrailLine();
  final guide = TrailLine();
  LocalProjection? projection;
  Rect? _bounds;

  /// Everything drawn: ascent, walked descent and followed trail.
  Rect get bounds => _bounds ?? Rect.zero;
  bool get isEmpty => _bounds == null;

  int get count => ascent.count;
  int get trackCount => track.count;
  int get guideCount => guide.count;
  Path get path => ascent.full;
  double latAt(int i) => ascent.latAt(i);
  double lonAt(int i) => ascent.lonAt(i);
  double altAt(int i) => ascent.altAt(i);

  /// New hike: clears the ascent and walked descent (and the followed trail with them,
  /// which the controller fetches again).
  void reset(int newEpoch) {
    epoch = newEpoch;
    ascent.clear();
    track.clear();
    guide.clear();
    guideId = 0;
    projection = null;
    _bounds = null;
    notifyListeners();
  }

  /// Ensures a projection exists (first trail point or first fix becomes the origin).
  LocalProjection ensureProjection(double lat, double lon) => projection ??= LocalProjection(lat, lon);

  void _grow(Offset p) {
    final r = Rect.fromLTWH(p.dx, p.dy, 0, 0);
    _bounds = _bounds == null ? r : _bounds!.expandToInclude(r);
  }

  /// Appends ascent points (packed [lat, lon, alt]* triples) with optional off flags.
  void append(Float64List triples, [Uint8List? off]) {
    if (triples.length < 3) return;
    ascent._append(triples, off, ensureProjection, _grow);
    notifyListeners();
  }

  /// Appends walked-descent points.
  void appendTrack(Float64List triples, [Uint8List? off]) {
    if (triples.length < 3) return;
    track._append(triples, off, ensureProjection, _grow);
    notifyListeners();
  }

  /// Replaces the followed trail ([id] 0 with no points clears it).
  void setGuide(int id, Float64List? triples) {
    guideId = id;
    guide.clear();
    if (triples != null && triples.length >= 3) guide._append(triples, null, ensureProjection, _grow);
    _recomputeBounds();
    notifyListeners();
  }

  void _recomputeBounds() {
    _bounds = null;
    final proj = projection;
    if (proj == null) return;
    for (final l in [ascent, track, guide]) {
      for (var i = 0; i < l.count; i++) {
        _grow(proj.project(l.latAt(i), l.lonAt(i)));
      }
    }
  }

  Offset? worldAt(int i) => projection?.project(ascent.latAt(i), ascent.lonAt(i));
  Offset? trackAt(int i) => projection?.project(track.latAt(i), track.lonAt(i));
  Offset? guideAt(int i) => projection?.project(guide.latAt(i), guide.lonAt(i));
}
