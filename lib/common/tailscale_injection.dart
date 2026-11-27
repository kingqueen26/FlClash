import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/tailscale.dart';

/// The prefix a Tailscale address space occupies; every address in it belongs
/// to the tailnet and never to the network the phone is standing on.
const _tailscaleCidr = '100.64.0.0/10';

/// MagicDNS is answered by the node itself, so the resolver is the outbound
/// rather than an address: mihomo turns `tailscale://<name>` into a query
/// through the node's local client, which is the only resolver that knows the
/// tailnet's names when control pushes no DNS configuration.
const _magicDnsResolver = 'tailscale://$tailscaleBuiltinProxyName';

/// Writes the built-in tsnet node into a profile on its way to the Core.
///
/// A subscription cannot carry it: the node's state directory is a path only
/// this app knows, and its rules have to stand above the subscription's own.
/// The write is idempotent — a rebuild replaces the node it wrote last time,
/// so switching the feature off and on again leaves one node, not two.
void injectTailscaleConfig(
  Map<dynamic, dynamic> rawConfig,
  TailscaleInjection injection,
) {
  if (!injection.enabled || injection.stateDir.isEmpty) {
    commonPrint.log(
      '[tailscale-inject] skipped enabled=${injection.enabled} '
      'stateDir="${injection.stateDir}"',
    );
    return;
  }
  final name = injection.proxyName;
  final node = <String, dynamic>{
    'name': name,
    'type': 'tailscale',
    'hostname': injection.hostname,
    'state-dir': injection.stateDir,
    'udp': true,
    'accept-routes': injection.acceptRoutes,
    // No auth-key: the login is interactive, and a key would outlive the
    // account it was cut from.
    if (injection.controlUrl.isNotEmpty) 'control-url': injection.controlUrl,
    if (injection.exitNode.isNotEmpty) 'exit-node': injection.exitNode,
  };
  // The Core copies the profile's own `proxies` over the overlay this build
  // writes, and a rule naming a missing proxy fails the whole config, so the
  // Core merges the two lists by name instead: a profile's entry wins, the
  // node the app adds survives.
  final proxies = rawConfig['proxies'];
  rawConfig['proxies'] = <dynamic>[
    for (final proxy in proxies is List ? proxies : const <Object?>[])
      if (proxy is! Map || proxy['name'] != name) proxy,
    node,
  ];

  // A prefix from a peer can be v6, and the Core rejects `IP-CIDR` holding one,
  // so each prefix picks the rule type that can carry it. A default route is
  // dropped: an exit node is opted into through the setting, not by a rule.
  String? ruleFor(String raw) {
    final cidr = raw.trim();
    if (cidr.isEmpty || cidr == '0.0.0.0/0' || cidr == '::/0') {
      return null;
    }
    final type = cidr.contains(':') ? 'IP-CIDR6' : 'IP-CIDR';
    return '$type,$cidr,$name,no-resolve';
  }

  final injectedRules = <String>[
    'IP-CIDR,$_tailscaleCidr,$name,no-resolve',
    'DOMAIN-SUFFIX,ts.net,$name',
    for (final cidr in injection.customCidrs) ?ruleFor(cidr),
  ];
  final rules = rawConfig['rules'];
  final existing = <String>[
    if (rules is List)
      for (final rule in rules)
        if (rule != null) '$rule',
  ];
  rawConfig['rules'] = <String>[
    for (final rule in injectedRules)
      if (!existing.contains(rule)) rule,
    ...existing,
  ];

  final dns = rawConfig['dns'] is Map
      ? Map<String, dynamic>.from(rawConfig['dns'] as Map)
      : <String, dynamic>{};
  final policy = dns['nameserver-policy'] is Map
      ? Map<String, dynamic>.from(dns['nameserver-policy'] as Map)
      : <String, dynamic>{};
  commonPrint.log(
    '[tailscale-inject] node=${jsonEncode(node)} rules=${jsonEncode(injectedRules)}',
  );
  policy['+.ts.net'] = _magicDnsResolver;
  dns['nameserver-policy'] = policy;
  rawConfig['dns'] = dns;
}
