import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/tailscale_controller.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The built-in tsnet node: its state, the one-tap OAuth login, and the settings
/// the profile build writes into every config.
class TailscalePage extends ConsumerStatefulWidget {
  const TailscalePage({super.key});

  @override
  ConsumerState<TailscalePage> createState() => _TailscalePageState();
}

class _TailscalePageState extends ConsumerState<TailscalePage> {
  String _stateDirectory = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      ref.read(tailscaleControllerProvider.notifier).refresh();
    });
    _resolveStateDirectory();
  }

  Future<void> _resolveStateDirectory() async {
    final home = await appPath.homeDirPath;
    if (!mounted) {
      return;
    }
    setState(() {
      _stateDirectory =
          '$home${Platform.pathSeparator}$tailscaleStateDirectoryName';
    });
  }

  String _stateLabel(BuildContext context, TailscaleViewState state) {
    final localizations = context.appLocalizations;
    if (state.phase == TailscalePhase.applying) {
      return localizations.connecting;
    }
    if (state.phase == TailscalePhase.awaitingAuth) {
      return localizations.tailscaleWaitingAuth;
    }
    final status = state.status;
    if (status == null) {
      return localizations.disconnected;
    }
    if (status.running) {
      return localizations.connected;
    }
    return switch (status.backendState) {
      'Starting' => localizations.connecting,
      _ => localizations.disconnected,
    };
  }

  List<Widget> _statusItems(BuildContext context, TailscaleViewState state) {
    final localizations = context.appLocalizations;
    final controller = ref.read(tailscaleControllerProvider.notifier);
    final status = state.status;
    final ips = status?.tailscaleIps ?? const <String>[];
    return [
      ListItem(
        leading: const GlyphIcon(AppGlyphs.vpn),
        title: Text(localizations.status),
        subtitle: Text(_stateLabel(context, state)),
      ),
      if (status != null && status.hostname.isNotEmpty)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.devices),
          title: Text(localizations.hostname),
          subtitle: Text(status.hostname),
        ),
      if (ips.isNotEmpty)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.link),
          title: Text(localizations.address),
          subtitle: Text(ips.join(', ')),
        ),
      if (status != null && status.tailnetName.isNotEmpty)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.dns),
          title: Text(localizations.tailscaleTailnet),
          subtitle: Text(status.tailnetName),
        ),
      if (status != null && status.routes.isNotEmpty)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.target),
          title: Text(localizations.tailscaleRoutes),
          subtitle: Text(status.routes.join(', ')),
        ),
      if (state.phase == TailscalePhase.awaitingAuth)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.openExternal),
          title: Text(localizations.tailscaleAuthPage),
          subtitle: Text(state.authUrl),
          onTap: controller.reopenAuthPage,
        ),
      if (status == null || !status.running)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.account),
          title: Text(localizations.tailscaleSignIn),
          subtitle: Text(
            status == null
                ? localizations.tailscaleNotApplied
                : 'login.tailscale.com',
          ),
          onTap: controller.signIn,
        ),
      if (status != null && status.started)
        ListItem(
          leading: const GlyphIcon(AppGlyphs.block),
          title: Text(localizations.tailscaleSignOut),
          onTap: controller.signOut,
        ),
    ];
  }

  List<Widget> _settingsItems(
    BuildContext context,
    TailscaleSettings settings,
  ) {
    final localizations = context.appLocalizations;
    final notifier = ref.read(tailscaleSettingsProvider.notifier);
    Future<void> applySettings(TailscaleSettings next) async {
      await notifier.update((_) => next);
      await ref.read(tailscaleControllerProvider.notifier).applyConfig();
    }

    return [
      ListItem.toggle(
        leading: const GlyphIcon(AppGlyphs.vpn),
        title: Text(localizations.tailscaleEnable),
        value: settings.enabled,
        onChanged: (value) => applySettings(settings.copyWith(enabled: value)),
      ),
      if (settings.enabled) ...[
        ListItem.input(
          leading: const GlyphIcon(AppGlyphs.devices),
          title: Text(localizations.tailscaleNodeName),
          dialogTitle: localizations.tailscaleNodeName,
          value: settings.hostname,
          resetValue: TailscaleSettings.disabled.hostname,
          onChanged: (value) =>
              applySettings(settings.copyWith(hostname: (value ?? '').trim())),
        ),
        ListItem.toggle(
          leading: const GlyphIcon(AppGlyphs.rules),
          title: Text(localizations.tailscaleAcceptRoutes),
          value: settings.acceptRoutes,
          onChanged: (value) =>
              applySettings(settings.copyWith(acceptRoutes: value)),
        ),
        ListItem.input(
          leading: const GlyphIcon(AppGlyphs.cloudSync),
          title: Text(localizations.tailscaleControlUrl),
          subtitle: Text(
            settings.controlUrl.isEmpty
                ? 'login.tailscale.com'
                : settings.controlUrl,
          ),
          dialogTitle: localizations.tailscaleControlUrl,
          value: settings.controlUrl,
          keyboardType: TextInputType.url,
          onChanged: (value) => applySettings(
            settings.copyWith(controlUrl: (value ?? '').trim()),
          ),
        ),
        ListItem.input(
          leading: const GlyphIcon(AppGlyphs.nodeGroup),
          title: Text(localizations.tailscaleExitNode),
          subtitle: Text(
            settings.exitNode.isEmpty
                ? localizations.defaultText
                : settings.exitNode,
          ),
          dialogTitle: localizations.tailscaleExitNode,
          value: settings.exitNode,
          onChanged: (value) =>
              applySettings(settings.copyWith(exitNode: (value ?? '').trim())),
        ),
        ListItem.input(
          leading: const GlyphIcon(AppGlyphs.layers),
          title: Text(localizations.tailscaleSubnets),
          subtitle: Text(
            settings.customCidrs.isEmpty
                ? '192.168.0.0/16'
                : settings.customCidrs.join(', '),
          ),
          dialogTitle: localizations.tailscaleSubnets,
          value: settings.customCidrs.join(', '),
          onChanged: (value) => applySettings(
            settings.copyWith(
              customCidrs: [
                for (final part in (value ?? '').split(','))
                  if (part.trim().isNotEmpty) part.trim(),
              ],
            ),
          ),
        ),
        if (_stateDirectory.isNotEmpty)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.key),
            title: Text(localizations.tailscaleStateDir),
            subtitle: Text(_stateDirectory),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final settings = ref.watch(tailscaleSettingsProvider);
    final state = ref.watch(tailscaleControllerProvider);
    final items = [
      generateSection(
        title: localizations.tailscaleBuiltin,
        items: _statusItems(context, state),
        footer: state.error,
      ),
      generateSection(
        title: localizations.settings,
        items: _settingsItems(context, settings),
        footer: localizations.tailscaleOutboundOnly,
        last: true,
      ),
    ];
    final busy =
        state.phase == TailscalePhase.starting ||
        state.phase == TailscalePhase.applying;
    return Scaffold(
      title: localizations.tailscale,
      actions: [
        AppBarActionButton(
          data: IconButtonData(
            glyph: state.status?.running == true
                ? AppGlyphs.checkCircle
                : AppGlyphs.vpn,
            tooltip: localizations.tailscaleSignIn,
            isLoading: busy,
            onPressed: () =>
                ref.read(tailscaleControllerProvider.notifier).signIn(),
          ),
        ),
      ],
      body: PrismListView(
        itemCount: items.length,
        itemBuilder: (_, index) => items[index],
        padding: context.listInsets.page(
          top: context.sectionsTopPadding,
          bottom: 20 + context.bottomInset,
        ),
      ),
    );
  }
}
