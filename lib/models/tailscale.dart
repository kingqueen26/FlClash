import 'package:flutter/foundation.dart';

/// The name the app gives the tsnet node it injects, so a subscription can
/// neither shadow it nor be shadowed by it.
const tailscaleBuiltinProxyName = 'TAILSCALE_BUILTIN';

/// What the Core answers for one `type: tailscale` outbound.
class TailscaleProxyStatus {
  const TailscaleProxyStatus({
    required this.name,
    this.backendState = 'Stopped',
    this.authUrl = '',
    this.tailscaleIps = const [],
    this.hostname = '',
    this.dnsName = '',
    this.selfOnline = false,
    this.running = false,
    this.started = false,
    this.controlUrl = '',
    this.health = const [],
    this.lastError = '',
  });

  final String name;

  /// `NoState`, `NeedsLogin`, `NeedsMachineAuth`, `Stopped`, `Starting`,
  /// `Running`, or `Error` when the Core could not read the backend.
  final String backendState;
  final String authUrl;
  final List<String> tailscaleIps;
  final String hostname;
  final String dnsName;
  final bool selfOnline;
  final bool running;
  final bool started;
  final String controlUrl;
  final List<String> health;
  final String lastError;

  bool get needsLogin => backendState == 'NeedsLogin';

  bool get needsMachineAuth => backendState == 'NeedsMachineAuth';

  static TailscaleProxyStatus fromJson(Map<String, Object?> json) {
    List<String> strings(Object? value) => [
      for (final item in value is List ? value : const [])
        if (item != null) '$item',
    ];
    return TailscaleProxyStatus(
      name: json['name'] as String? ?? '',
      backendState: json['backend-state'] as String? ?? 'Stopped',
      authUrl: json['auth-url'] as String? ?? '',
      tailscaleIps: strings(json['tailscale-ips']),
      hostname: json['hostname'] as String? ?? '',
      dnsName: json['dns-name'] as String? ?? '',
      selfOnline: json['self-online'] as bool? ?? false,
      running: json['running'] as bool? ?? false,
      started: json['started'] as bool? ?? false,
      controlUrl: json['control-url'] as String? ?? '',
      health: strings(json['health']),
      lastError: json['last-error'] as String? ?? '',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TailscaleProxyStatus &&
      other.name == name &&
      other.backendState == backendState &&
      other.authUrl == authUrl &&
      listEquals(other.tailscaleIps, tailscaleIps) &&
      other.hostname == hostname &&
      other.dnsName == dnsName &&
      other.selfOnline == selfOnline &&
      other.running == running &&
      other.started == started &&
      other.controlUrl == controlUrl &&
      listEquals(other.health, health) &&
      other.lastError == lastError;

  @override
  int get hashCode => Object.hash(
    name,
    backendState,
    authUrl,
    Object.hashAll(tailscaleIps),
    hostname,
    dnsName,
    selfOnline,
    running,
    started,
    controlUrl,
    Object.hashAll(health),
    lastError,
  );
}

/// The user's Tailscale settings, kept beside the app's other state and read
/// when a profile is built.
class TailscaleSettings {
  const TailscaleSettings({
    this.enabled = false,
    this.hostname = 'flclash-android',
    this.acceptRoutes = true,
    this.controlUrl = '',
    this.exitNode = '',
    this.customCidrs = const [],
  });

  final bool enabled;
  final String hostname;
  final bool acceptRoutes;

  /// Empty means Tailscale's own control plane; a Headscale URL goes here.
  final String controlUrl;
  final String exitNode;

  /// Home subnets to route into the tsnet node, in CIDR form.
  final List<String> customCidrs;

  static const disabled = TailscaleSettings();

  TailscaleSettings copyWith({
    bool? enabled,
    String? hostname,
    bool? acceptRoutes,
    String? controlUrl,
    String? exitNode,
    List<String>? customCidrs,
  }) {
    return TailscaleSettings(
      enabled: enabled ?? this.enabled,
      hostname: hostname ?? this.hostname,
      acceptRoutes: acceptRoutes ?? this.acceptRoutes,
      controlUrl: controlUrl ?? this.controlUrl,
      exitNode: exitNode ?? this.exitNode,
      customCidrs: customCidrs ?? this.customCidrs,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'hostname': hostname,
    'accept-routes': acceptRoutes,
    'control-url': controlUrl,
    'exit-node': exitNode,
    'custom-cidrs': customCidrs,
  };

  static TailscaleSettings fromJson(Map<String, Object?> json) {
    final cidrs = json['custom-cidrs'];
    return TailscaleSettings(
      enabled: json['enabled'] as bool? ?? false,
      hostname: json['hostname'] as String? ?? 'flclash-android',
      acceptRoutes: json['accept-routes'] as bool? ?? true,
      controlUrl: json['control-url'] as String? ?? '',
      exitNode: json['exit-node'] as String? ?? '',
      customCidrs: [
        for (final cidr in cidrs is List ? cidrs : const [])
          if (cidr != null) '$cidr',
      ],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TailscaleSettings &&
      other.enabled == enabled &&
      other.hostname == hostname &&
      other.acceptRoutes == acceptRoutes &&
      other.controlUrl == controlUrl &&
      other.exitNode == exitNode &&
      listEquals(other.customCidrs, customCidrs);

  @override
  int get hashCode => Object.hash(
    enabled,
    hostname,
    acceptRoutes,
    controlUrl,
    exitNode,
    Object.hashAll(customCidrs),
  );
}

/// Settings as a profile build reads them: the state directory is resolved to
/// an absolute path first, because the build runs in a background isolate that
/// cannot ask `path_provider` anything.
class TailscaleInjection {
  const TailscaleInjection({
    this.enabled = false,
    this.proxyName = tailscaleBuiltinProxyName,
    this.hostname = 'flclash-android',
    this.stateDir = '',
    this.acceptRoutes = true,
    this.controlUrl = '',
    this.exitNode = '',
    this.customCidrs = const [],
  });

  final bool enabled;
  final String proxyName;
  final String hostname;
  final String stateDir;
  final bool acceptRoutes;
  final String controlUrl;
  final String exitNode;
  final List<String> customCidrs;

  static const disabled = TailscaleInjection();

  factory TailscaleInjection.of(
    TailscaleSettings settings, {
    required String stateDir,
  }) {
    return TailscaleInjection(
      enabled: settings.enabled,
      hostname: settings.hostname.trim().isEmpty
          ? 'flclash-android'
          : settings.hostname.trim(),
      stateDir: stateDir,
      acceptRoutes: settings.acceptRoutes,
      controlUrl: settings.controlUrl.trim(),
      exitNode: settings.exitNode.trim(),
      customCidrs: settings.customCidrs,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TailscaleInjection &&
      other.enabled == enabled &&
      other.proxyName == proxyName &&
      other.hostname == hostname &&
      other.stateDir == stateDir &&
      other.acceptRoutes == acceptRoutes &&
      other.controlUrl == controlUrl &&
      other.exitNode == exitNode &&
      listEquals(other.customCidrs, customCidrs);

  @override
  int get hashCode => Object.hash(
    enabled,
    proxyName,
    hostname,
    stateDir,
    acceptRoutes,
    controlUrl,
    exitNode,
    Object.hashAll(customCidrs),
  );
}
