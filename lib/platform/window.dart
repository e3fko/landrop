import 'package:flutter/services.dart';

/// Window and tray icon, implemented in `windows/runner/flutter_window.cpp`.
class NativeWindow {
  NativeWindow() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'quit':
          onQuit?.call();
        case 'hover':
          onHover?.call(call.arguments as bool);
        case 'drop':
          onDrop?.call((call.arguments as List).cast<String>());
      }
    });
  }

  static const _channel = MethodChannel('landrop/window');

  /// The user chose to quit, from the tray or by closing the window.
  void Function()? onQuit;

  /// Files are being dragged over the window.
  void Function(bool hovering)? onHover;
  void Function(List<String> paths)? onDrop;

  Future<void> show() => _channel.invokeMethod('show');

  Future<void> configure({
    required bool keepInTray,
    required String open,
    required String quit,
  }) => _channel.invokeMethod('configure', {
    'keepInTray': keepInTray,
    'open': open,
    'quit': quit,
  });

  Future<void> destroy() => _channel.invokeMethod('destroy');
}
