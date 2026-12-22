import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/stores.dart';
import '../core/transfer.dart';
import 'dialogs.dart';
import 'transfers_page.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage(this.app, {super.key});
  final AppController app;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: app.node.history,
    builder: (context, _) {
      final s = app.strings;
      final records = app.node.history.records;
      if (records.isEmpty) return EmptyState(Icons.history, s.noHistory);
      return ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: records.length + 1,
        itemBuilder: (context, index) => index == 0
            ? Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () async {
                    if (await confirm(
                      context,
                      app,
                      s.clearHistoryQuestion,
                      s.clearHistory,
                    )) {
                      await app.node.history.clear();
                    }
                  },
                  child: Text(s.clearHistory),
                ),
              )
            : _tile(context, records[index - 1]),
      );
    },
  );

  Widget _tile(BuildContext context, HistoryRecord record) {
    final s = app.strings;
    final material = MaterialLocalizations.of(context);
    final time = record.time;
    final when =
        '${material.formatCompactDate(time)} '
        '${material.formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: s.slovak)}';
    final status = TransferStatus.values.firstWhere(
      (v) => v.name == record.status,
      orElse: () => TransferStatus.failed,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          shape: const Border(),
          leading: Icon(record.outgoing ? Icons.upload : Icons.download),
          title: Text(record.peerName),
          subtitle: Text(
            '${s.files(record.count)} · ${s.size(record.bytes)} · '
            '${s.status(status)}\n$when',
          ),
          children: [
            for (final file in record.files)
              ListTile(
                dense: true,
                title: Text(file.name),
                subtitle: Text(s.size(file.size)),
                onTap: () => app.openFile(file),
                trailing: Wrap(
                  children: [
                    IconButton(
                      tooltip: s.openFile,
                      onPressed: () => app.openFile(file),
                      icon: const Icon(Icons.open_in_new),
                    ),
                    if (app.canOpenFolder(record))
                      IconButton(
                        tooltip: s.openFolder,
                        onPressed: () => app.openFolderOf(file),
                        icon: const Icon(Icons.folder_open),
                      ),
                  ],
                ),
              ),
            if (record.count > record.files.length && record.files.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(s.andMore(record.count - record.files.length)),
              ),
          ],
        ),
      ),
    );
  }
}
