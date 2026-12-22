import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'platform/window.dart';
import 'ui/root.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = await AppController.start(args);
  if (app == null) {
    // Leaves through the message loop; exit() can hang while the engine runs.
    await NativeWindow().destroy();
    return;
  }
  runApp(LanDropApp(app));
  // With Windows autostart the app waits in the tray without a window.
  if (!args.contains('--hidden')) unawaited(app.window?.show());
}
