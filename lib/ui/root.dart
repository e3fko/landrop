import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/transfer.dart';
import 'dialogs.dart';
import 'history_page.dart';
import 'send_page.dart';
import 'settings_page.dart';
import 'transfers_page.dart';

class LanDropApp extends StatelessWidget {
  const LanDropApp(this.app, {super.key});
  final AppController app;

  static ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0F766E),
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: scheme,
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        width: 480,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app,
    builder: (context, _) => MaterialApp(
      title: 'LanDrop',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: switch (app.settings.theme) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      locale: Locale(app.strings.slovak ? 'sk' : 'en'),
      supportedLocales: const [Locale('en'), Locale('sk')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomeScreen(app),
    ),
  );
}

class HomeScreen extends StatefulWidget {
  const HomeScreen(this.app, {super.key});
  final AppController app;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _page = 0;
  bool _dragging = false;
  final _subscriptions = <StreamSubscription<Object?>>[];

  AppController get app => widget.app;

  @override
  void initState() {
    super.initState();
    _subscriptions
      ..add(app.offers.stream.listen(_showOffer))
      ..add(app.prompts.stream.listen(_showPrompt))
      ..add(app.messages.stream.listen(_showMessage))
      ..add(app.arrivals.stream.listen((_) => setState(() => _page = 0)));
    app.window
      ?..onHover = ((hovering) => setState(() => _dragging = hovering))
      ..onDrop = app.addPaths;
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _showOffer(IncomingOffer offer) async {
    await showOffer(context, app, offer);
    if (mounted && await offer.answerOrNull == true) {
      setState(() => _page = 1);
    }
  }

  void _showPrompt(PairPrompt prompt) {
    if (mounted) unawaited(showPairPrompt(context, app, prompt));
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 6)),
      );
  }

  @override
  Widget build(BuildContext context) {
    final s = app.strings;
    final pages = [
      SendPage(app, onSent: () => setState(() => _page = 1)),
      TransfersPage(app),
      HistoryPage(app),
      SettingsPage(app),
    ];
    final items = [
      (Icons.send_outlined, Icons.send, s.send),
      (Icons.swap_vert, Icons.swap_vert, s.transfers),
      (Icons.history, Icons.history, s.history),
      (Icons.settings_outlined, Icons.settings, s.settings),
    ];
    final wide = MediaQuery.sizeOf(context).width >= 720;
    void select(int index) => setState(() => _page = index);

    Widget body = SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: pages[_page],
        ),
      ),
    );
    if (wide) {
      body = Row(
        children: [
          NavigationRail(
            selectedIndex: _page,
            onDestinationSelected: select,
            labelType: NavigationRailLabelType.all,
            destinations: [
              for (final (icon, selected, label) in items)
                NavigationRailDestination(
                  icon: Icon(icon),
                  selectedIcon: Icon(selected),
                  label: Text(label),
                ),
            ],
          ),
          Expanded(child: body),
        ],
      );
    }
    final scaffold = Scaffold(
      body: body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _page,
              onDestinationSelected: select,
              destinations: [
                for (final (icon, selected, label) in items)
                  NavigationDestination(
                    icon: Icon(icon),
                    selectedIcon: Icon(selected),
                    label: label,
                  ),
              ],
            ),
    );
    if (app.window == null) return scaffold;
    return Stack(
      children: [
        scaffold,
        if (_dragging)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).colorScheme.primaryContainer
                  .withValues(alpha: 0.9),
              child: Center(
                child: Text(
                  s.dropHere,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
