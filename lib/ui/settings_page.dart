import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/names.dart';
import '../core/network.dart';
import 'send_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage(this.app, {super.key});
  final AppController app;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  AppController get app => widget.app;
  late final _name = TextEditingController(text: app.settings.deviceName);

  @override
  void initState() {
    super.initState();
    app.refreshAddresses();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _saveName() {
    if (_name.text.trim().isEmpty) {
      _name.text = app.settings.deviceName;
      return;
    }
    final name = safeDeviceName(_name.text);
    if (name != app.settings.deviceName) {
      app.change((s) => s.deviceName = name);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) {
      final s = app.strings;
      final settings = app.settings;
      final port = app.node.port;
      final suffix = port == defaultPort ? '' : ':$port';
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Focus(
            onFocusChange: (focused) {
              if (!focused) _saveName();
            },
            child: TextField(
              controller: _name,
              maxLength: 40,
              onSubmitted: (_) => _saveName(),
              decoration: InputDecoration(
                labelText: s.deviceName,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          ListTile(
            title: Text(s.address),
            subtitle: SelectableText(
              app.addresses.isEmpty
                  ? s.noAddress
                  : app.addresses.map((a) => '$a$suffix').join('\n'),
            ),
          ),
          ListTile(
            title: Text(s.saveTo),
            subtitle: Text(app.saveFolderLabel),
            onTap: app.chooseSaveFolder,
            trailing: settings.saveFolder == null
                ? const Icon(Icons.edit_outlined)
                : IconButton(
                    tooltip: s.defaultFolder,
                    onPressed: () => app.change((s) => s.saveFolder = null),
                    icon: const Icon(Icons.restart_alt),
                  ),
          ),
          if (Platform.isAndroid)
            SwitchListTile(
              title: Text(s.backgroundReceive),
              subtitle: Text(s.backgroundReceiveHelp),
              value: settings.background,
              onChanged: app.changeBackground,
            ),
          if (Platform.isWindows) ...[
            SwitchListTile(
              title: Text(s.keepInTray),
              subtitle: Text(s.keepInTrayHelp),
              value: settings.keepInTray,
              onChanged: (v) => app.change((s) => s.keepInTray = v),
            ),
            SwitchListTile(
              title: Text(s.autostart),
              value: settings.autostart,
              onChanged: app.changeAutostart,
            ),
            SwitchListTile(
              title: Text(s.sendToMenu),
              value: settings.sendTo,
              onChanged: app.changeSendTo,
            ),
          ],
          SectionTitle(s.language),
          SegmentedButton(
            segments: [
              ButtonSegment(value: 'system', label: Text(s.system)),
              const ButtonSegment(value: 'sk', label: Text('Slovenčina')),
              const ButtonSegment(value: 'en', label: Text('English')),
            ],
            selected: {settings.language},
            onSelectionChanged: (v) => app.change((s) => s.language = v.first),
          ),
          SectionTitle(s.theme),
          SegmentedButton(
            segments: [
              ButtonSegment(value: 'system', label: Text(s.system)),
              ButtonSegment(value: 'light', label: Text(s.light)),
              ButtonSegment(value: 'dark', label: Text(s.dark)),
            ],
            selected: {settings.theme},
            onSelectionChanged: (v) => app.change((s) => s.theme = v.first),
          ),
          const SizedBox(height: 16),
          ListTile(
            title: Text(s.fingerprint),
            subtitle: SelectableText(app.node.identity.fingerprint),
          ),
        ],
      );
    },
  );
}
