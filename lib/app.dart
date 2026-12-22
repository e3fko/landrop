import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/errors.dart';
import 'core/files.dart';
import 'core/identity.dart';
import 'core/names.dart';
import 'core/network.dart';
import 'core/node.dart';
import 'core/stores.dart';
import 'core/transfer.dart';
import 'platform/android.dart';
import 'platform/window.dart';
import 'platform/windows.dart';
import 'ui/strings.dart';

class Settings {
  Settings(this._file) {
    final json = _file.readSync();
    if (json is! Map<String, dynamic>) return;
    deviceName = json['deviceName'] as String? ?? deviceName;
    saveFolder = json['saveFolder'] as String?;
    language = json['language'] as String? ?? language;
    theme = json['theme'] as String? ?? theme;
    keepInTray = json['keepInTray'] as bool? ?? keepInTray;
    autostart = json['autostart'] as bool? ?? autostart;
    sendTo = json['sendTo'] as bool? ?? sendTo;
    background = json['background'] as bool? ?? background;
  }

  final JsonFile _file;

  String deviceName = '';

  /// A path on Windows, a tree URI on Android, null for the default.
  String? saveFolder;
  String language = 'system';
  String theme = 'system';
  bool keepInTray = true;
  bool autostart = false;
  bool sendTo = true;
  bool background = false;

  Future<void> save() => _file.write({
    'deviceName': deviceName,
    'saveFolder': saveFolder,
    'language': language,
    'theme': theme,
    'keepInTray': keepInTray,
    'autostart': autostart,
    'sendTo': sendTo,
    'background': background,
  });
}

/// Connects the core with the platform and the UI.
class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController._(this.dataDir, this.settings, this.android, this.window);

  final Directory dataDir;
  final Settings settings;
  final AndroidBridge? android;
  final NativeWindow? window;
  late final LanDropNode node;
  late String _defaultFolder;

  /// Files waiting for the user to choose a device.
  List<SourceItem> selection = const [];
  int _reading = 0;
  List<String> addresses = const [];

  /// Dialogs and messages, handled by the root widget. Events that arrive
  /// before the UI is built are kept.
  final offers = StreamController<IncomingOffer>();
  final prompts = StreamController<PairPrompt>();
  final messages = StreamController<String>();

  /// Files arrived from outside, so the page with devices should be shown.
  final arrivals = StreamController<void>();

  final _openOffers = <String, IncomingOffer>{};
  SingleInstance? _instance;
  Timer? _serviceTimer;
  bool _serviceShown = false;
  bool _visible = true;

  Strings get strings => Strings.of(settings.language);
  bool get isReading => _reading > 0;

  /// Returns null when an already running instance took over.
  static Future<AppController?> start(List<String> args) async {
    final dataDir = await getApplicationSupportDirectory();
    final paths = args.where((a) => !a.startsWith('--')).toList();
    late final AppController app;
    SingleInstance? instance;
    if (Platform.isWindows) {
      final early = <List<String>>[];
      var ready = false;
      instance = await SingleInstance.acquire(dataDir, paths, (paths) {
        ready ? app._activated(paths) : early.add(paths);
      });
      if (instance == null) return null;
      app = await _create(dataDir);
      app._instance = instance;
      ready = true;
      for (final paths in early) {
        app._activated(paths);
      }
    } else {
      app = await _create(dataDir);
    }
    if (paths.isNotEmpty) unawaited(app.addPaths(paths));
    return app;
  }

  static Future<AppController> _create(Directory dataDir) async {
    final app = AppController._(
      dataDir,
      Settings(JsonFile(File(p.join(dataDir.path, 'settings.json')))),
      Platform.isAndroid ? AndroidBridge() : null,
      Platform.isWindows ? NativeWindow() : null,
    );
    await app._init();
    return app;
  }

  Future<void> _init() async {
    if (settings.deviceName.isEmpty) {
      settings.deviceName = safeDeviceName(
        await android?.deviceName() ?? Platform.localHostname,
      );
      await settings.save();
    }
    if (Platform.isWindows) {
      final downloads =
          (await getDownloadsDirectory())?.path ??
          p.join(Platform.environment['USERPROFILE']!, 'Downloads');
      _defaultFolder = p.join(downloads, 'LanDrop');
    } else {
      _defaultFolder = 'Download/LanDrop';
    }
    node = LanDropNode(
      identity: await Identity.loadOrCreate(dataDir),
      dataDir: dataDir,
      platform: Platform.isWindows ? 'windows' : 'android',
      deviceName: () => settings.deviceName,
      storage: _storage,
      sources: android == null
          ? const LocalSourceOpener()
          : const AndroidSourceOpener(),
      onOffer: _onOffer,
      onPairPrompt: _onPrompt,
      onPaired: (peer) => messages.add(strings.paired(peer.name)),
    );
    await node.start();
    node.addListener(_transfersChanged);

    WidgetsBinding.instance.addObserver(this);
    final android_ = android;
    if (android_ != null) {
      android_
        ..onShared = _takeShared
        ..onNetworkChanged = _networkChanged
        ..onOfferAnswered = (id, accept) => _openOffers[id]?.respond(accept);
      await _takeShared();
      if (settings.background) await _updateService();
    }
    final window_ = window;
    if (window_ != null) {
      window_.onQuit = quit;
      await _configureWindow();
      unawaited(_ensureShortcuts());
    }
    await _updateDiscovery();
    await refreshAddresses();
  }

  ReceiveStorage _storage() => Platform.isAndroid
      ? AndroidStorage(settings.saveFolder)
      : LocalStorage(
          Directory(settings.saveFolder ?? _defaultFolder),
          freeSpaceOf: Platform.isWindows ? windowsFreeSpace : null,
        );

  /// Readable name of the folder for received files.
  String get saveFolderLabel {
    final folder = settings.saveFolder;
    if (folder == null) return _defaultFolder;
    if (!Platform.isAndroid) return folder;
    final id = Uri.decodeComponent(folder.split('/tree/').last);
    return id.replaceFirst('primary:', '');
  }

  Future<void> refreshAddresses() async {
    addresses = [for (final a in await localAddresses()) a.address];
    notifyListeners();
  }

  void _networkChanged() {
    unawaited(node.discovery.refresh());
    unawaited(refreshAddresses());
  }

  // -------------------------------------------------------------- lifecycle

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!Platform.isAndroid) return;
    _visible = state == AppLifecycleState.resumed;
    if (_visible) {
      for (final id in _openOffers.keys) {
        unawaited(android!.hideOffer(id));
      }
      unawaited(refreshAddresses());
    }
    // `inactive` covers short interruptions such as a permission dialog.
    if (state != AppLifecycleState.inactive) unawaited(_updateDiscovery());
  }

  /// Discovery, and with it the multicast lock, runs only when needed.
  Future<void> _updateDiscovery() async {
    final wanted = !Platform.isAndroid || _visible || settings.background;
    if (wanted == node.discovery.running) return;
    if (wanted) {
      await android?.multicast(true);
      await node.discovery.start();
    } else {
      node.discovery.stop();
      await android?.multicast(false);
    }
  }

  Future<void> quit() async {
    await node.stop();
    await _instance?.release();
    await window?.destroy();
  }

  // --------------------------------------------------------------- windows

  void _activated(List<String> paths) {
    unawaited(window?.show());
    if (paths.isNotEmpty) unawaited(addPaths(paths));
  }

  Future<void> _configureWindow() => window!.configure(
    keepInTray: settings.keepInTray,
    open: strings.trayOpen,
    quit: strings.trayQuit,
  );

  /// Refreshes entries that contain the program path.
  Future<void> _ensureShortcuts() async {
    try {
      await setSendTo(settings.sendTo);
      if (settings.autostart) await setAutostart(true);
    } catch (e) {
      debugPrint('Shell integration failed: $e');
    }
  }

  // -------------------------------------------------------------- selection

  Future<void> addPaths(List<String> paths) {
    arrivals.add(null);
    return _addFrom(() => collectLocal(paths));
  }

  Future<void> pickFiles() => _addFrom(() async {
    final bridge = android;
    if (bridge != null) return bridge.pickFiles();
    final files = await openFiles();
    return collectLocal(files.map((f) => f.path));
  });

  Future<void> pickFolder() => _addFrom(() async {
    final bridge = android;
    if (bridge != null) return bridge.pickFolder();
    final folder = await getDirectoryPath();
    return folder == null ? const [] : collectLocal([folder]);
  });

  Future<void> _addFrom(Future<List<SourceItem>> Function() load) async {
    _reading++;
    notifyListeners();
    try {
      selection = [...selection, ...await load()];
    } catch (e) {
      debugPrint('Reading the selection failed: $e');
      messages.add(strings.someFilesUnreadable);
    } finally {
      _reading--;
      notifyListeners();
    }
  }

  Future<void> _takeShared() async {
    final (items, failed) = await android!.takeShared();
    if (failed) messages.add(strings.someFilesUnreadable);
    if (items.isEmpty) return;
    arrivals.add(null);
    selection = [...selection, ...items];
    notifyListeners();
  }

  void clearSelection() {
    selection = const [];
    notifyListeners();
  }

  /// Sends the current selection.
  void sendTo(Peer peer) {
    if (selection.isEmpty) return;
    node.send(peer, selection);
    clearSelection();
    unawaited(android?.requestNotifications());
  }

  // ------------------------------------------------------ incoming requests

  void _onOffer(IncomingOffer offer) {
    final id = offer.transfer.id;
    _openOffers[id] = offer;
    offers.add(offer);
    unawaited(window?.show());
    final s = strings;
    if (!_visible) {
      unawaited(
        android?.showOffer(
          id: id,
          title: s.offerTitle(offer.transfer.peerName),
          text: describe(offer.transfer),
          accept: s.accept,
          decline: s.decline,
        ),
      );
    }
    unawaited(
      offer.closed.then((_) {
        _openOffers.remove(id);
        return android?.hideOffer(id);
      }),
    );
  }

  void _onPrompt(PairPrompt prompt) {
    prompts.add(prompt);
    unawaited(window?.show());
    if (!_visible) {
      unawaited(
        android?.showOffer(
          id: 'pair',
          title: strings.compareCode,
          text: strings.compareHelp(prompt.name),
        ),
      );
      unawaited(prompt.closed.then((_) => android?.hideOffer('pair')));
    }
  }

  String describe(Transfer t) =>
      '${strings.files(t.fileCount)} · ${strings.size(t.totalBytes)}';

  // ------------------------------------------------- foreground service

  final _watched = <Transfer>{};

  void _transfersChanged() {
    if (android == null) return;
    for (final t in node.transfers) {
      if (_watched.add(t)) t.addListener(_scheduleService);
    }
    _watched.removeWhere((t) {
      if (node.transfers.contains(t)) return false;
      t.removeListener(_scheduleService);
      return true;
    });
    _scheduleService();
  }

  /// Android drops notifications that are updated too often.
  void _scheduleService() {
    _serviceTimer ??= Timer(
      Duration(milliseconds: _serviceShown ? 1000 : 0),
      () {
        _serviceTimer = null;
        unawaited(_updateService());
      },
    );
  }

  Future<void> _updateService() async {
    final running = node.transfers
        .where(
          (t) =>
              t.status == TransferStatus.active ||
              t.status == TransferStatus.retrying ||
              (t.outgoing && t.status.isRunning),
        )
        .toList();
    final s = strings;
    if (running.isEmpty && !settings.background) {
      if (_serviceShown) await android!.hideService();
      _serviceShown = false;
      return;
    }
    if (running.isEmpty) {
      _serviceShown = await android!.showService(
        title: 'LanDrop',
        text: s.readyToReceive,
        progress: -1,
        active: false,
      );
      return;
    }
    final total = running.fold(0, (sum, t) => sum + t.totalBytes);
    final done = running.fold(0, (sum, t) => sum + t.doneBytes);
    final speed = running.fold(0.0, (sum, t) => sum + t.speed);
    final first = running.first;
    _serviceShown = await android!.showService(
      title: running.length > 1
          ? '${s.transfers}: ${running.length}'
          : first.outgoing
          ? s.sendingTo(first.peerName)
          : s.receivingFrom(first.peerName),
      text: speed > 0
          ? '${s.size(done)} / ${s.size(total)} · ${s.size(speed.round())}/s'
          : s.status(first.status),
      progress: total == 0 ? -1 : (done * 100 ~/ total),
      active: true,
    );
  }

  // ---------------------------------------------------------------- settings

  /// Applies a change; reports it when the system refuses.
  Future<void> change(FutureOr<void> Function(Settings s) edit) async {
    try {
      await edit(settings);
      await settings.save();
      if (window != null) await _configureWindow();
    } catch (e) {
      debugPrint('Changing a setting failed: $e');
      messages.add(strings.settingFailed);
    }
    notifyListeners();
  }

  Future<void> changeAutostart(bool on) => change((s) async {
    await setAutostart(on);
    s.autostart = on;
  });

  Future<void> changeSendTo(bool on) => change((s) async {
    await setSendTo(on);
    s.sendTo = on;
  });

  Future<void> changeBackground(bool on) async {
    await change((s) => s.background = on);
    if (on && !await android!.requestNotifications()) {
      messages.add(strings.notificationsDenied);
    }
    await _updateService();
    await _updateDiscovery();
  }

  Future<void> chooseSaveFolder() => change((s) async {
    final folder = android == null
        ? await getDirectoryPath()
        : await android!.pickSaveFolder();
    if (folder != null) s.saveFolder = folder;
  });

  // ----------------------------------------------------------------- opening

  /// The first finished file of a transfer.
  HistoryFile? fileOf(Transfer t) {
    if (t.locations.isEmpty) return null;
    final MapEntry(:key, :value) = t.locations.entries.first;
    return HistoryFile(t.entries[key].path, t.entries[key].size, value);
  }

  /// Android cannot open the folder a sent file came from.
  bool canOpenFolder(HistoryRecord record) =>
      Platform.isWindows || !record.outgoing;

  Future<void> openFile(HistoryFile file) async {
    var ok = false;
    final bridge = android;
    if (bridge != null) {
      ok = await bridge.openFile(file.location, file.name);
    } else if (await File(file.location).exists()) {
      await openInWindows(file.location);
      ok = true;
    }
    if (!ok) messages.add(strings.cannotOpen);
  }

  Future<void> openFolderOf(HistoryFile? file) async {
    final bridge = android;
    if (bridge != null) {
      if (!await bridge.openFolder(settings.saveFolder)) {
        messages.add(strings.cannotOpen);
      }
    } else if (file != null && await File(file.location).exists()) {
      await revealInWindows(file.location);
    } else {
      final folder = Directory(settings.saveFolder ?? _defaultFolder);
      await folder.create(recursive: true);
      await openInWindows(folder.path);
    }
  }
}

/// Runs a pairing or connection attempt and reports a clear message.
Future<bool> reportErrors(
  AppController app,
  Future<void> Function() action,
) async {
  try {
    await action();
    return true;
  } on LanDropException catch (e) {
    debugPrint('$e');
    app.messages.add(app.strings.error(e.code));
    return false;
  }
}
