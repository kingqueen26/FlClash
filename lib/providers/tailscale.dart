import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/tailscale.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The one place the Tailscale settings live: a JSON file beside the app's
/// other state, so the profile build reads the same values the page shows.
final tailscaleSettingsProvider =
    NotifierProvider<TailscaleSettingsNotifier, TailscaleSettings>(
      TailscaleSettingsNotifier.new,
    );

const _settingsKey = 'tailscale.settings';

/// Where tsnet keeps the node key and its registration; excluded from backup,
/// because a restored copy collides with the node that wrote it.
const tailscaleStateDirectoryName = 'tailscale_state';

class TailscaleSettingsNotifier extends Notifier<TailscaleSettings> {
  @override
  TailscaleSettings build() {
    unawaited(_restore());
    return TailscaleSettings.disabled;
  }

  /// The app's own preference store, not a file of ours: it is loaded once at
  /// bootstrap, survives a reinstall of the same signature, and nothing sweeps
  /// it the way the profile build sweeps its own directories.
  Future<SharedPreferences?> _preferences() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (error) {
      commonPrint.log('Unable to open preferences: $error');
      return null;
    }
  }

  Future<void> _restore() async {
    final preferences = await _preferences();
    final raw = preferences?.getString(_settingsKey);
    if (raw == null || raw.isEmpty) {
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        state = TailscaleSettings.fromJson(Map<String, Object?>.from(decoded));
      }
    } catch (error) {
      commonPrint.log('Unable to read tailscale settings: $error');
    }
  }

  Future<void> update(TailscaleSettings Function(TailscaleSettings) fn) async {
    state = fn(state);
    final preferences = await _preferences();
    await preferences?.setString(_settingsKey, jsonEncode(state.toJson()));
  }
}
