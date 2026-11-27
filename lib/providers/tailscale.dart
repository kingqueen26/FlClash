import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/tailscale.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

/// The one place the Tailscale settings live: a JSON file beside the app's
/// other state, so the profile build reads the same values the page shows.
final tailscaleSettingsProvider =
    NotifierProvider<TailscaleSettingsNotifier, TailscaleSettings>(
      TailscaleSettingsNotifier.new,
    );

const _settingsFileName = 'tailscale_settings.json';

/// Where tsnet keeps the node key and its registration; excluded from backup,
/// because a restored copy collides with the node that wrote it.
const tailscaleStateDirectoryName = 'tailscale_state';

class TailscaleSettingsNotifier extends Notifier<TailscaleSettings> {
  @override
  TailscaleSettings build() {
    unawaited(_restore());
    return TailscaleSettings.disabled;
  }

  Future<File> _settingsFile() async {
    return File(p.join(await appPath.homeDirPath, _settingsFileName));
  }

  Future<void> _restore() async {
    try {
      final file = await _settingsFile();
      if (!await file.exists()) {
        return;
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        return;
      }
      state = TailscaleSettings.fromJson(Map<String, Object?>.from(decoded));
    } catch (error) {
      commonPrint.log('Unable to read tailscale settings: $error');
    }
  }

  Future<void> update(TailscaleSettings Function(TailscaleSettings) fn) async {
    state = fn(state);
    try {
      final file = await _settingsFile();
      await file.writeAsStringAtomically(jsonEncode(state.toJson()));
    } catch (error) {
      commonPrint.log('Unable to save tailscale settings: $error');
    }
  }
}
