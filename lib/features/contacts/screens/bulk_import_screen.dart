import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../bulk_import.dart';

typedef PickSheet = Future<File?> Function(List<String> extensions);

Future<File?> pickSheetFile(List<String> extensions) async {
  final picked = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: extensions,
  );
  final path = picked?.path;
  return path == null ? null : File(path);
}

/// F-158 — many customers, suppliers, drivers, lorries or shops from one
/// spreadsheet. The server reads the file and suggests which column is
/// which; this screen shows that guess with a sample value beside each
/// field, so a wrong match is caught before anything is created.
///
/// Returns true when anything was created, so the list can reload.
class BulkImportScreen extends ConsumerStatefulWidget {
  const BulkImportScreen({
    super.key,
    required this.kind,
    this.pick = pickSheetFile,
  });

  final BulkKind kind;
  final PickSheet pick;

  @override
  ConsumerState<BulkImportScreen> createState() => _BulkImportScreenState();
}

class _BulkImportScreenState extends ConsumerState<BulkImportScreen> {
  File? _file;
  BulkAnalysis? _analysis;
  Map<String, String?> _mapping = const {};
  BulkResult? _result;
  bool _busy = false;
  String? _error;

  BulkKind get _kind => widget.kind;

  Future<void> _choose() async {
    final file = await widget.pick(_kind.extensions);
    if (file == null || !mounted) return;
    setState(() {
      _file = file;
      _analysis = null;
      _result = null;
      _error = null;
      _busy = true;
    });
    try {
      final a = await ref
          .read(bulkImportRepositoryProvider)
          .analyze(_kind, file);
      if (!mounted) return;
      setState(() {
        _analysis = a;
        _mapping = {...a.mapping};
        _busy = false;
        if (a.totalRows == 0) _error = 'That file has no rows to import.';
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.isTransport ? 'No signal. Nothing was read.' : e.message;
      });
    }
  }

  Future<void> _import() async {
    final file = _file;
    final a = _analysis;
    if (file == null || a == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(bulkImportRepositoryProvider)
          .import(_kind, file, mapping: _mapping, dateFormat: a.dateFormat);
      if (!mounted) return;
      setState(() {
        _result = r;
        _busy = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        // Importing twice adds everything twice; never retry blind.
        _error = e.isTransport
            ? 'No signal — some may have been added. Check the list before '
                  'importing again.'
            : e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final a = _analysis;
    final r = _result;
    final missing = missingRequired(_kind.fields, _mapping);

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          title: Text('Import ${_kind.label}'),
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: _busy
                ? null
                : () => Navigator.of(context).pop((r?.created ?? 0) > 0),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s8,
          ),
          children: [
            Text(
              'One row per ${_kind.label.substring(0, _kind.label.length - 1)}, '
              'with a heading row on top. ${_kind.pdf ? 'Excel, CSV or PDF' : 'Excel or CSV'}, '
              'up to 5,000 rows.',
              style: t.body.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: Space.s3),
            OutlinedButton.icon(
              onPressed: _busy || r != null ? null : _choose,
              icon: const Icon(Icons.upload_file_outlined, size: 18),
              label: Text(
                _file?.path.split(Platform.pathSeparator).last ??
                    'Choose the file',
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(Space.s4),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error case final e?)
              Padding(
                padding: const EdgeInsets.only(top: Space.s3),
                child: Text(e, style: t.body.copyWith(color: c.danger)),
              ),
            if (r != null) ...[
              const SizedBox(height: Space.s4),
              Text(
                '${r.created} added'
                '${r.skipped > 0 ? ', ${r.skipped} left out' : ''}.',
                style: t.titleM.copyWith(color: c.success),
              ),
              for (final (row, why) in r.errors.take(50))
                Padding(
                  padding: const EdgeInsets.only(top: Space.s1),
                  child: Text(
                    'Row $row: $why',
                    style: t.caption.copyWith(color: c.warning),
                  ),
                ),
              if (r.errors.length > 50)
                Text(
                  'and ${r.errors.length - 50} more',
                  style: t.caption.copyWith(color: c.textDim),
                ),
              const SizedBox(height: Space.s4),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(r.created > 0),
                child: const Text('Done'),
              ),
            ] else if (a != null && a.totalRows > 0) ...[
              const SizedBox(height: Space.s4),
              Text(
                '${a.totalRows} rows. Check which column is which:',
                style: t.bodyStrong.copyWith(color: c.text),
              ),
              const SizedBox(height: Space.s2),
              for (final f in _kind.fields)
                ColumnMatch(
                  field: f,
                  analysis: a,
                  column: _mapping[f.key],
                  enabled: !_busy,
                  onChanged: (v) =>
                      setState(() => _mapping = {..._mapping, f.key: v}),
                ),
              const SizedBox(height: Space.s3),
              if (missing.isNotEmpty)
                Text(
                  'Still needed: ${missing.join(', ')}.',
                  style: t.body.copyWith(color: c.warning),
                ),
              const SizedBox(height: Space.s2),
              FilledButton(
                onPressed: _busy || missing.isNotEmpty ? null : _import,
                child: Text('Add ${a.totalRows} ${_kind.label}'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One field and the column it is read from, with an example value from
/// the file so a wrong match shows. Shared with the bulk trip upload.
class ColumnMatch extends StatelessWidget {
  const ColumnMatch({
    super.key,
    required this.field,
    required this.analysis,
    required this.column,
    required this.onChanged,
    this.enabled = true,
  });

  final BulkField field;
  final BulkAnalysis analysis;
  final String? column;
  final ValueChanged<String?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final f = field;
    final a = analysis;
    final col = column;
    final example = col == null || a.sample.isEmpty
        ? null
        : a.sample.first[col]?.toString().trim();
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String?>(
            key: ValueKey('map-${f.key}'),
            initialValue: col,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: '${f.label}${f.required ? ' *' : ''}',
            ),
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('Not in the file'),
              ),
              for (final h in a.headers)
                DropdownMenuItem<String?>(value: h, child: Text(h)),
            ],
            onChanged: enabled ? onChanged : null,
          ),
          if (example != null && example.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 2),
              child: Text(
                'e.g. $example',
                style: t.caption.copyWith(color: c.textDim),
              ),
            ),
        ],
      ),
    );
  }
}

/// F-158 — tick several lorries and delete them in one go. The server keeps
/// any that have an active trip or expense history, and says which.
class LorryBulkDeleteSheet extends ConsumerStatefulWidget {
  const LorryBulkDeleteSheet({super.key, required this.truckNos});

  final List<String> truckNos;

  @override
  ConsumerState<LorryBulkDeleteSheet> createState() =>
      _LorryBulkDeleteSheetState();
}

class _LorryBulkDeleteSheetState extends ConsumerState<LorryBulkDeleteSheet> {
  final _picked = <String>{};
  bool _busy = false;
  LorryDeletion? _done;

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${_picked.length} lorries?'),
        content: const Text(
          'Lorries with an active trip or any expenses are kept — their '
          'history needs them.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.danger,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final d = await ref
          .read(bulkImportRepositoryProvider)
          .deleteLorries(_picked.toList());
      if (mounted) {
        setState(() {
          _done = d;
          _busy = false;
        });
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing changed.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final done = _done;
    if (done != null) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${done.deleted.length} deleted',
                style: t.titleM.copyWith(color: c.text),
              ),
              for (final (no, why) in done.kept)
                Text(
                  '$no kept: $why',
                  style: t.caption.copyWith(color: c.warning),
                ),
              const SizedBox(height: Space.s3),
              FilledButton(
                onPressed: () =>
                    Navigator.pop(context, done.deleted.isNotEmpty),
                child: const Text('Done'),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.s4),
          child: Text(
            'Delete several lorries',
            style: t.titleM.copyWith(color: c.text),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final no in widget.truckNos)
                CheckboxListTile(
                  key: ValueKey('del-$no'),
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _picked.contains(no),
                  title: Text(no),
                  onChanged: _busy
                      ? null
                      : (v) => setState(() {
                          v == true ? _picked.add(no) : _picked.remove(no);
                        }),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.danger),
            onPressed: _busy || _picked.isEmpty ? null : _delete,
            child: Text(
              _picked.isEmpty ? 'Tick the lorries' : 'Delete ${_picked.length}',
            ),
          ),
        ),
      ],
    );
  }
}
