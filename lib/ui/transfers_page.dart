import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/transfer.dart';

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
        const SizedBox(height: 12),
        Text(text),
      ],
    ),
  );
}

class TransfersPage extends StatelessWidget {
  const TransfersPage(this.app, {super.key});
  final AppController app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.node,
    builder: (context, _) {
      final s = app.strings;
      final transfers = app.node.transfers;
      if (transfers.isEmpty) return EmptyState(Icons.swap_vert, s.noTransfers);
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (transfers.any((t) => t.status.isFinal))
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: app.node.clearFinished,
                child: Text(s.clearFinished),
              ),
            ),
          for (final transfer in transfers)
            Padding(
              key: ValueKey(transfer),
              padding: const EdgeInsets.only(bottom: 8),
              child: ListenableBuilder(
                listenable: transfer,
                builder: (context, _) => _card(context, transfer),
              ),
            ),
        ],
      );
    },
  );

  Widget _card(BuildContext context, Transfer t) {
    final s = app.strings;
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final error = t.error;
    final remaining = t.remaining;
    final file = t.currentFile;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(t.outgoing ? Icons.upload : Icons.download),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    t.outgoing
                        ? s.sendingTo(t.peerName)
                        : s.receivingFrom(t.peerName),
                    style: text.titleMedium,
                  ),
                ),
                Text(s.status(t.status)),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value:
                  t.status == TransferStatus.connecting ||
                      t.status == TransferStatus.waiting
                  ? null
                  : t.progress,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 8),
            Text(
              [
                '${t.doneFiles} / ${s.files(t.fileCount)}',
                '${s.size(t.doneBytes)} / ${s.size(t.totalBytes)}',
                if (t.speed > 0) '${s.size(t.speed.round())}/s',
                if (remaining != null) s.remaining(s.duration(remaining)),
              ].join(' · '),
            ),
            if (t.status == TransferStatus.active && file != null)
              Text(
                file,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall,
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  s.error(error),
                  style: TextStyle(color: colors.error),
                ),
              ),
            if (t.status == TransferStatus.interrupted && !t.outgoing)
              Text(s.waitingForSender),
            if (!t.status.isFinal ||
                (!t.outgoing && t.status == TransferStatus.completed))
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(spacing: 8, children: _actions(t)),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(Transfer t) {
    final s = app.strings;
    if (t.status == TransferStatus.completed) {
      final first = app.fileOf(t);
      return [
        if (first != null && t.fileCount == 1)
          TextButton(
            onPressed: () => app.openFile(first),
            child: Text(s.openFile),
          ),
        TextButton(
          onPressed: () => app.openFolderOf(first),
          child: Text(s.openFolder),
        ),
      ];
    }
    final interrupted = t.status == TransferStatus.interrupted;
    return [
      TextButton(
        onPressed: () => app.node.cancel(t),
        child: Text(interrupted ? s.discard : s.cancel),
      ),
      if (interrupted && t.outgoing)
        FilledButton(
          onPressed: () => app.node.resume(t),
          child: Text(s.resume),
        ),
    ];
  }
}
