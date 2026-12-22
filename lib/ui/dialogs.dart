import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app.dart';
import '../core/network.dart';
import '../core/stores.dart';
import '../core/transfer.dart';

/// Shows a dialog that also closes when [closed] completes.
Future<void> _showUntil(
  BuildContext context,
  Future<void> closed,
  WidgetBuilder builder,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(canPop: false, child: builder(context)),
  );
  unawaited(
    closed.then((_) {
      if (route.isActive) navigator.removeRoute(route);
    }),
  );
  await navigator.push(route);
}

Future<void> showOffer(
  BuildContext context,
  AppController app,
  IncomingOffer offer,
) async {
  if (offer.isClosed) return;
  final s = app.strings;
  final transfer = offer.transfer;
  const shown = 100;
  final files = transfer.entries.where((e) => !e.isDir).toList();
  await _showUntil(
    context,
    offer.closed,
    (context) => AlertDialog(
      icon: const Icon(Icons.download),
      title: Text(s.offerTitle(transfer.peerName)),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              app.describe(transfer),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final file in files.take(shown))
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(child: Text(file.path)),
                          const SizedBox(width: 12),
                          Text(s.size(file.size)),
                        ],
                      ),
                    ),
                  if (files.length > shown)
                    Text(s.andMore(files.length - shown)),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => offer.respond(false),
          child: Text(s.decline),
        ),
        FilledButton(
          onPressed: () => offer.respond(true),
          child: Text(s.accept),
        ),
      ],
    ),
  );
}

Future<void> showPairPrompt(
  BuildContext context,
  AppController app,
  PairPrompt prompt,
) async {
  if (prompt.isClosed) return;
  final s = app.strings;
  var answered = false;
  await _showUntil(
    context,
    prompt.closed,
    (context) => StatefulBuilder(
      builder: (context, setState) {
        void answer(bool matches) {
          setState(() => answered = true);
          prompt.respond(matches);
        }

        return AlertDialog(
          icon: const Icon(Icons.link),
          title: Text(s.compareCode),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${prompt.code.substring(0, 3)} ${prompt.code.substring(3)}',
                style: Theme.of(context).textTheme.displaySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                  letterSpacing: 4,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                answered ? s.waitingForOther : s.compareHelp(prompt.name),
                textAlign: TextAlign.center,
              ),
            ],
          ),
          actions: answered
              ? null
              : [
                  TextButton(
                    onPressed: () => answer(false),
                    child: Text(s.codeDiffers),
                  ),
                  FilledButton(
                    onPressed: () => answer(true),
                    child: Text(s.codeMatches),
                  ),
                ],
        );
      },
    ),
  );
}

/// Shows this device's invite until somebody uses it.
Future<void> showQrDialog(BuildContext context, AppController app) async {
  final s = app.strings;
  final invite = await app.node.createInvite();
  if (!context.mounted) return;
  if (invite == null) {
    app.messages.add(s.noAddress);
    return;
  }
  final done = Completer<void>();
  final before = app.node.peers.all.toSet();
  void check() {
    // Saving a peer replaces its object, so re-pairing is noticed as well.
    if (!done.isCompleted &&
        app.node.peers.all.any((p) => !before.contains(p))) {
      done.complete();
    }
  }

  app.node.peers.addListener(check);
  await _showUntil(
    context,
    done.future,
    (context) => AlertDialog(
      title: Text(s.showQr),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Scanners need dark modules on white in both themes.
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(data: invite.encode(), size: 256),
            ),
            const SizedBox(height: 16),
            Text(s.qrHelp, textAlign: TextAlign.center),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (!done.isCompleted) done.complete();
          },
          child: Text(s.close),
        ),
      ],
    ),
  );
  app.node.peers.removeListener(check);
  app.node.cancelInvite();
}

Future<void> showIpDialog(BuildContext context, AppController app) async {
  final endpoint = await showDialog<Endpoint>(
    context: context,
    builder: (_) => _IpDialog(app),
  );
  if (endpoint != null && context.mounted) {
    await pairByCode(context, app, [endpoint]);
  }
}

class _IpDialog extends StatefulWidget {
  const _IpDialog(this.app);
  final AppController app;

  @override
  State<_IpDialog> createState() => _IpDialogState();
}

class _IpDialogState extends State<_IpDialog> {
  final _text = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final endpoint = parseEndpoint(_text.text);
    if (endpoint == null) {
      setState(() => _invalid = true);
    } else {
      Navigator.pop(context, endpoint);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.app.strings;
    return AlertDialog(
      title: Text(s.connectByIp),
      content: SizedBox(
        width: 360,
        child: TextField(
          controller: _text,
          autofocus: true,
          // Numeric keyboards of some phones have no dot or colon.
          keyboardType: TextInputType.url,
          autocorrect: false,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            hintText: '192.168.1.20',
            helperText: s.ipHelp,
            helperMaxLines: 3,
            errorText: _invalid ? s.ipInvalid : null,
            errorMaxLines: 3,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(s.pair)),
      ],
    );
  }
}

/// Pairs over the network; the code itself is confirmed in its own dialog.
Future<void> pairByCode(
  BuildContext context,
  AppController app,
  List<Endpoint> endpoints, {
  String? fingerprint,
}) => _withProgress(
  context,
  app,
  () => app.node.pairWithCode(endpoints, fingerprint: fingerprint),
);

Future<void> _withProgress(
  BuildContext context,
  AppController app,
  Future<Peer> Function() action,
) async {
  final finished = Completer<void>();
  unawaited(
    _showUntil(
      context,
      finished.future,
      (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 24),
            Expanded(child: Text(app.strings.connecting)),
          ],
        ),
      ),
    ),
  );
  await reportErrors(app, action);
  finished.complete();
}

Future<void> scanQr(BuildContext context, AppController app) async {
  final invite = await Navigator.push<PairingInvite>(
    context,
    MaterialPageRoute(builder: (_) => _ScanPage(app)),
  );
  if (invite != null && context.mounted) {
    await _withProgress(context, app, () => app.node.pairWithInvite(invite));
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage(this.app);
  final AppController app;

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _found = false;
  bool _foreign = false;

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _detected(BarcodeCapture capture) {
    if (_found) return;
    for (final code in capture.barcodes) {
      final invite = PairingInvite.tryParse(code.rawValue ?? '');
      if (invite != null) {
        _found = true;
        Navigator.pop(context, invite);
        return;
      }
    }
    if (capture.barcodes.isNotEmpty && !_foreign) {
      setState(() => _foreign = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.app.strings;
    return Scaffold(
      appBar: AppBar(title: Text(s.scanQr)),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _controller,
              onDetect: _detected,
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(s.cameraDenied, textAlign: TextAlign.center),
                ),
              ),
            ),
          ),
          if (_foreign)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(s.notInvite, textAlign: TextAlign.center),
            ),
        ],
      ),
    );
  }
}

/// Asks before something is removed for good.
Future<bool> confirm(
  BuildContext context,
  AppController app,
  String question,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(question),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(app.strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
