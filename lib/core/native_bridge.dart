import 'package:flutter/services.dart';

import 'models.dart';

/// Thin wrapper over the two platform channels. Kept as a class so tests can fake it.
class NativeBridge {
  const NativeBridge();

  static const _methods = MethodChannel('kosh_trail/control');
  static const _events = EventChannel('kosh_trail/state');

  /// Throttled engine snapshots (native side pushes <= 1/s, heartbeat 2 s).
  Stream<Map<Object?, Object?>> snapshots() =>
      _events.receiveBroadcastStream().where((e) => e is Map).cast<Map<Object?, Object?>>();

  Future<T?> invoke<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _methods.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    }
  }

  Future<CommandResult> command(String method, [Map<String, Object?>? args]) async {
    try {
      final r = await _methods.invokeMethod<Object?>(method, args);
      if (r is Map) return CommandResult(r['ok'] == true, r['error'] as String?);
      return const CommandResult(true);
    } on PlatformException catch (e) {
      return CommandResult(false, e.message ?? e.code);
    } on MissingPluginException {
      return const CommandResult(false, 'Native engine unavailable');
    }
  }
}
