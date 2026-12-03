import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_failure_message.dart';
import '../../../core/api/interceptors.dart' show idempotencyKeyHeader;
import '../../../core/api/mutation_keys.dart';
import '../../../core/design_system/components/components.dart';
import '../../../core/design_system/patterns/patterns.dart';
import '../../../core/l10n/l10n.dart';

class DataExportsScreen extends ConsumerStatefulWidget {
  const DataExportsScreen({super.key});

  @override
  ConsumerState<DataExportsScreen> createState() => _DataExportsScreenState();
}

class _DataExportsScreenState extends ConsumerState<DataExportsScreen> {
  static const _requestIntent = 'request-data-export';
  static const _refreshInterval = Duration(seconds: 15);

  final _cancel = CancelToken();
  final _keys = MutationKeys();
  List<DataExportOutput> _items = [];
  String? _cursor;
  Timer? _poll;
  bool _loaded = false;
  bool _busy = false;
  bool _launchFailed = false;
  Object? _error;

  DataExportsClient get _api => ref.read(campusApiProvider).dataExports;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _perform(Future<void> Function() action) async {
    if (_busy) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _error = null;
      _launchFailed = false;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) _error = error;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_error == null &&
            _items.any((export) => export.status == ExportStatus.pending)) {
          _poll = Timer(_refreshInterval, () => unawaited(_refresh()));
        }
      }
    }
  }

  Future<void> _readPage({String? cursor}) async {
    final page = await _api.listMyDataExports(
      cancelToken: _cancel,
      cursor: cursor,
    );
    if (!mounted) return;
    _items = cursor == null ? page.items : [..._items, ...page.items];
    _cursor = page.nextPage;
    _loaded = true;
  }

  Future<void> _refresh() => _perform(_readPage);

  Future<void> _request() => _perform(() async {
    final requested = await _api.exportMyData(
      cancelToken: _cancel,
      options: Options(
        headers: {idempotencyKeyHeader: _keys.of(_requestIntent)},
      ),
    );
    if (!mounted) return;
    _keys.done(_requestIntent);
    _items = [requested, ..._items.where((item) => item.id != requested.id)];
    await _readPage();
  });

  Future<void> _download(DataExportOutput export) => _perform(() async {
    final result = await _api.downloadMyDataExport(
      exportId: export.id,
      cancelToken: _cancel,
    );
    if (!mounted) return;
    final url = Uri.tryParse(result.url);
    if (url == null ||
        !url.hasAuthority ||
        (url.scheme != 'https' && url.scheme != 'http')) {
      _launchFailed = true;
      return;
    }
    _launchFailed = !await launchUrl(
      url,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: '_self',
    ).then((opened) => opened, onError: (Object _) => false);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final pending = _items.any(
      (export) => export.status == ExportStatus.pending,
    );
    final format = DateFormat.yMMMd(l10n.localeName).add_jm();

    return FlowScaffold(
      title: l10n.dataExportTitle,
      children: [
        Text(l10n.dataExportDescription),
        FilledButton.icon(
          onPressed: _busy || pending || !_loaded ? null : _request,
          icon: const Icon(Icons.archive_outlined),
          label: Text(l10n.dataExportRequest),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _refresh,
          icon: const Icon(Icons.refresh),
          label: Text(l10n.dataExportRefresh),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_error case final error?)
          InlineNotice(
            tone: NoticeTone.error,
            message: apiFailureMessage(l10n, error),
          ),
        if (_launchFailed)
          InlineNotice(
            tone: NoticeTone.error,
            message: l10n.dataExportDownloadFailed,
          ),
        if (_loaded && _items.isEmpty) Text(l10n.dataExportEmpty),
        for (final export in _items)
          FormSection(
            key: ValueKey(export.id),
            title: format.format(export.createdAt.toLocal()),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(switch (export.status) {
                  ExportStatus.pending => l10n.dataExportPending,
                  ExportStatus.ready => l10n.dataExportReady,
                  ExportStatus.failed => l10n.dataExportFailed,
                  ExportStatus.expired => l10n.dataExportExpired,
                  _ => l10n.dataExportUnknown,
                }),
                if (export.status == ExportStatus.ready) ...[
                  if (export.expiresAt case final expiry?)
                    Text(
                      l10n.dataExportAvailableUntil(
                        format.format(expiry.toLocal()),
                      ),
                    ),
                  TextButton.icon(
                    onPressed: _busy ? null : () => _download(export),
                    icon: const Icon(Icons.download_outlined),
                    label: Text(l10n.dataExportDownload),
                  ),
                ],
              ],
            ),
          ),
        if (_cursor case final cursor?)
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _perform(() => _readPage(cursor: cursor)),
            child: Text(l10n.dataExportLoadMore),
          ),
      ],
    );
  }
}
