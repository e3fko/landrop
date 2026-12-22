import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'ui/root.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = await AppController.start(args);
  if (app == null) exit(0);
  runApp(LanDropApp(app));
  // With Windows autostart the app waits in the tray without a window.
  if (!args.contains('--hidden')) unawaited(app.window?.show());
}
