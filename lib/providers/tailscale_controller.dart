import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/tailscale.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

/// The page's state machine: a node is idle until the user signs in, sits in
/// `awaitingAuth` while the browser holds the OAuth page, and settles in
/// `running` once the Core reports the backend up.
enum TailscalePhase { idle, applying, starting, awaitingAuth, running, error }

class TailscaleViewState {
  const TailscaleViewState({
    this.phase = TailscalePhase.idle,
    this.status,
    this.error,
    this.authUrl = '',
  });

  final TailscalePhase phase;
  final TailscaleProxyStatus? status;
  final String? error;
  final String authUrl;

  TailscaleViewState copyWith({
    TailscalePhase? phase,
    TailscaleProxyStatus? status,
    String? error,
    String? authUrl,
    bool clearError = false,
  }) {
    return TailscaleViewState(
      phase: phase ?? this.phase,
      status: status ?? this.status,
      error: clearError ? null : (error ?? this.error),
      authUrl: authUrl ?? this.authUrl,
    );
  }
}

final tailscaleControllerProvider =
    NotifierProvider<TailscaleController, TailscaleViewState>(
      TailscaleController.new,
    );

/// How often a login in flight asks the Core whether control finished; the
/// Core cannot push the transition to Dart, so the page pulls it.
const _pollInterval = Duration(milliseconds: 1500);

/// Long enough for a first-time login with a second factor, short enough that a
/// forgotten page does not poll forever.
const _pollBudget = Duration(minutes: 5);

class TailscaleController extends Notifier<TailscaleViewState> {
  Timer? _timer;

  /// Set while a rebuild triggered by newly learned routes is in flight; the
  /// rebuild itself refreshes the status, which would otherwise re-enter here.
  bool _adoptingRoutes = false;

  @override
  TailscaleViewState build() {
    ref.onDispose(() => _timer?.cancel());
    return const TailscaleViewState();
  }

  CoreHandlerInterface get _core => ref.read(coreHandlerProvider);

  String get proxyName => tailscaleBuiltinProxyName;

  void _stopPolling() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refresh() async {
    try {
      final statuses = await _core.tailscaleStatus(proxyName: proxyName);
      final status = statuses.isEmpty ? null : statuses.first;
      if (status == null) {
        if (state.phase != TailscalePhase.awaitingAuth) {
          state = state.copyWith(phase: TailscalePhase.idle, clearError: true);
        }
        return;
      }
      if (status.running) {
        _stopPolling();
        state = state.copyWith(
          phase: TailscalePhase.running,
          status: status,
          clearError: true,
        );
        unawaited(_adoptRoutes(status));
        return;
      }
      if (state.phase != TailscalePhase.starting &&
          state.phase != TailscalePhase.awaitingAuth) {
        state = state.copyWith(phase: TailscalePhase.idle, status: status);
      } else {
        state = state.copyWith(status: status);
      }
    } catch (error) {
      if (state.phase == TailscalePhase.awaitingAuth) {
        return;
      }
      state = state.copyWith(
        phase: TailscalePhase.error,
        error: _describe(error),
      );
    }
  }

  /// Writes the subnets the node's peers advertise into the settings, then
  /// rebuilds once so the rules point those subnets at the node.
  ///
  /// Without this a user has to know that their home LAN is `192.168.3.0/24`
  /// and type it in: a tailnet address answers on `100.64.0.0/10`, a LAN one
  /// does not, and the rule has to name it before the packet leaves.
  Future<void> _adoptRoutes(TailscaleProxyStatus status) async {
    if (_adoptingRoutes || status.routes.isEmpty) {
      return;
    }
    final learned = <String>{
      for (final route in status.routes)
        if (route.trim().isNotEmpty) route.trim(),
    };
    final settings = ref.read(tailscaleSettingsProvider);
    if (learned.isEmpty || setEquals(learned, settings.learnedRoutes.toSet())) {
      return;
    }
    _adoptingRoutes = true;
    try {
      await ref
          .read(tailscaleSettingsProvider.notifier)
          .update(
            (current) =>
                current.copyWith(learnedRoutes: learned.toList()..sort()),
          );
      await applyConfig();
    } catch (error) {
      commonPrint.log('Unable to adopt tailscale routes: $error');
    } finally {
      _adoptingRoutes = false;
    }
  }

  /// Rebuilds the profile and pushes it, so a node the user just enabled
  /// exists in the config the Core runs before any login is attempted.
  Future<bool> applyConfig() async {
    state = state.copyWith(phase: TailscalePhase.applying, clearError: true);
    // Drop the cached setup state first: the build reads the settings through
    // it, and a cached one would hand the Core the config it already has.
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId != null) {
      ref.invalidate(setupStateProvider(profileId));
    }
    final applied = await ref
        .read(setupActionProvider.notifier)
        .applyProfile(force: true);
    if (!applied) {
      state = state.copyWith(
        phase: TailscalePhase.error,
        error: 'profile build failed',
      );
      return false;
    }
    // The apply is done whether or not the node turned up; the refresh below
    // reports which, and a phase left at applying would read as a hang.
    state = state.copyWith(phase: TailscalePhase.idle);
    await refresh();
    return true;
  }

  Future<void> signIn() async {
    _stopPolling();
    state = state.copyWith(phase: TailscalePhase.starting, clearError: true);
    List<TailscaleProxyStatus> statuses;
    try {
      statuses = await _core.tailscaleStatus(proxyName: proxyName);
    } catch (error) {
      state = state.copyWith(
        phase: TailscalePhase.error,
        error: _describe(error),
      );
      return;
    }
    if (statuses.isEmpty) {
      final applied = await applyConfig();
      if (!applied) {
        return;
      }
      try {
        statuses = await _core.tailscaleStatus(proxyName: proxyName);
      } catch (error) {
        state = state.copyWith(
          phase: TailscalePhase.error,
          error: _describe(error),
        );
        return;
      }
      if (statuses.isEmpty) {
        state = state.copyWith(
          phase: TailscalePhase.error,
          error: 'tailscale node missing from the running config',
        );
        return;
      }
    }
    final TailscaleProxyStatus result;
    try {
      final answered = await _core.tailscaleLogin(proxyName);
      result = answered.isEmpty ? statuses.first : answered.first;
    } catch (error) {
      state = state.copyWith(
        phase: TailscalePhase.error,
        error: _describe(error),
      );
      return;
    }
    if (result.running) {
      state = state.copyWith(
        phase: TailscalePhase.running,
        status: result,
        clearError: true,
      );
      unawaited(_adoptRoutes(result));
      return;
    }
    if (result.authUrl.isEmpty) {
      state = state.copyWith(
        phase: TailscalePhase.idle,
        status: result,
        error: result.lastError.isEmpty ? null : result.lastError,
        clearError: result.lastError.isEmpty,
      );
      return;
    }
    state = state.copyWith(
      phase: TailscalePhase.awaitingAuth,
      status: result,
      authUrl: result.authUrl,
      clearError: true,
    );
    await _openAuthPage(result.authUrl);
    _startPolling();
  }

  /// Reopens the URL of a login that is still waiting, for a user who closed
  /// the tab before finishing.
  Future<void> reopenAuthPage() async {
    final url = state.authUrl;
    if (url.isEmpty) {
      return;
    }
    await _openAuthPage(url);
    _startPolling();
  }

  Future<void> signOut() async {
    _stopPolling();
    try {
      final statuses = await _core.tailscaleLogout(proxyName);
      state = TailscaleViewState(
        phase: TailscalePhase.idle,
        status: statuses.isEmpty ? null : statuses.first,
      );
    } catch (error) {
      state = state.copyWith(
        phase: TailscalePhase.error,
        error: _describe(error),
      );
    }
  }

  Future<void> _openAuthPage(String url) async {
    final launched = await launchUrl(
      Uri.parse(url),
      // Chrome Custom Tabs on Android: the OAuth page runs in the browser
      // process, so the app never sees the credentials.
      mode: LaunchMode.inAppBrowserView,
    );
    if (!launched) {
      state = state.copyWith(
        phase: TailscalePhase.error,
        error: 'no browser accepted the authorization page',
        authUrl: url,
      );
    }
  }

  void _startPolling() {
    _stopPolling();
    final deadline = DateTime.now().add(_pollBudget);
    _timer = Timer.periodic(_pollInterval, (timer) async {
      if (DateTime.now().isAfter(deadline)) {
        _stopPolling();
        state = state.copyWith(phase: TailscalePhase.idle);
        return;
      }
      await refresh();
    });
  }

  String _describe(Object error) {
    if (error is CoreMethodException) {
      return error.message;
    }
    return error.toString();
  }
}
