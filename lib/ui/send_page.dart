import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/discovery.dart';
import '../core/stores.dart';
import 'dialogs.dart';

IconData platformIcon(String platform) =>
    platform == 'windows' ? Icons.computer : Icons.smartphone;

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class SendPage extends StatelessWidget {
  const SendPage(this.app, {required this.onSent, super.key});

  final AppController app;
  final VoidCallback onSent;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([app, app.node.peers, app.node.discovery]),
    builder: (context, _) {
      final s = app.strings;
      final peers = app.node.peers.all;
      final nearby = [
        for (final d in app.node.discovery.devices)
          if (app.node.peers[d.fingerprint] == null) d,
      ];
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SelectionCard(app),
          SectionTitle(s.myDevices),
          if (peers.isEmpty) Text(s.noDevices),
          for (final peer in peers) _peerTile(context, peer),
          SectionTitle(s.nearby),
          if (nearby.isEmpty) Text(s.searching),
          for (final device in nearby) _nearbyTile(context, device),
          const SizedBox(height: 24),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => showQrDialog(context, app),
                icon: const Icon(Icons.qr_code),
                label: Text(s.showQr),
              ),
              if (Platform.isAndroid)
                OutlinedButton.icon(
                  onPressed: () => scanQr(context, app),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(s.scanQr),
                ),
              OutlinedButton.icon(
                onPressed: () => showIpDialog(context, app),
                icon: const Icon(Icons.lan_outlined),
                label: Text(s.connectByIp),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => HotspotGuide(app)),
                ),
                icon: const Icon(Icons.wifi_tethering),
                label: Text(s.hotspotTitle),
              ),
            ],
          ),
        ],
      );
    },
  );

  Widget _peerTile(BuildContext context, Peer peer) {
    final s = app.strings;
    final online = app.node.discovery[peer.fingerprint] != null;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          leading: Icon(
            platformIcon(peer.platform),
            color: online ? colors.primary : colors.outline,
          ),
          title: Text(peer.name),
          subtitle: Text(online ? s.online : s.offline),
          onTap: () async {
            // Without a selection, choosing files comes first.
            if (app.selection.isEmpty) await app.pickFiles();
            if (app.selection.isEmpty) return;
            app.sendTo(peer);
            onSent();
          },
          trailing: PopupMenuButton<void Function()>(
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              CheckedPopupMenuItem(
                checked: peer.autoAccept,
                value: () {
                  peer.autoAccept = !peer.autoAccept;
                  unawaited(app.node.peers.save(peer));
                },
                child: Text(s.autoAccept),
              ),
              PopupMenuItem(
                value: () async {
                  if (await confirm(
                    context,
                    app,
                    s.removeQuestion(peer.name),
                    s.remove,
                  )) {
                    await app.node.unpair(peer.fingerprint);
                  }
                },
                child: Text(s.removeDevice),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _nearbyTile(BuildContext context, FoundDevice device) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Card(
      child: ListTile(
        leading: Icon(platformIcon(device.platform)),
        title: Text(device.name),
        subtitle: Text(device.addresses.keys.join(', ')),
        trailing: FilledButton.tonal(
          onPressed: () => pairByCode(
            context,
            app,
            device.endpoints,
            fingerprint: device.fingerprint,
          ),
          child: Text(app.strings.pair),
        ),
      ),
    ),
  );
}

class _SelectionCard extends StatelessWidget {
  const _SelectionCard(this.app);
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final s = app.strings;
    final text = Theme.of(context).textTheme;
    final files = [
      for (final i in app.selection)
        if (!i.entry.isDir) i.entry,
    ];
    final selected = app.selection.isNotEmpty;
    final size = files.fold(0, (sum, f) => sum + f.size);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    selected
                        ? '${s.files(files.length)} · ${s.size(size)}'
                        : s.nothingSelected,
                    style: text.titleLarge,
                  ),
                ),
                if (selected)
                  IconButton(
                    onPressed: app.clearSelection,
                    tooltip: s.clearSelection,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            if (app.isReading)
              Text(s.readingFiles)
            else if (selected) ...[
              Text(
                files.take(3).map((f) => f.path).join('\n') +
                    (files.length > 3
                        ? '\n${s.andMore(files.length - 3)}'
                        : ''),
              ),
              const SizedBox(height: 8),
              Text(s.tapDevice, style: text.titleSmall),
            ] else
              Text(Platform.isWindows ? s.dropHint : s.shareHint),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: app.isReading ? null : app.pickFiles,
                  icon: const Icon(Icons.insert_drive_file_outlined),
                  label: Text(s.pickFiles),
                ),
                FilledButton.tonalIcon(
                  onPressed: app.isReading ? null : app.pickFolder,
                  icon: const Icon(Icons.folder_outlined),
                  label: Text(s.pickFolder),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class HotspotGuide extends StatelessWidget {
  const HotspotGuide(this.app, {super.key});
  final AppController app;

  @override
  Widget build(BuildContext context) {
    final steps = app.strings.hotspotSteps;
    return Scaffold(
      appBar: AppBar(title: Text(app.strings.hotspotTitle)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final (index, (title, text)) in steps.indexed)
            ListTile(
              leading: CircleAvatar(child: Text('${index + 1}')),
              title: Text(title),
              subtitle: Text(text),
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
            ),
        ],
      ),
    );
  }
}
