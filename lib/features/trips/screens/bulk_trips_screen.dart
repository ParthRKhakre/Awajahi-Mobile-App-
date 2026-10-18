import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../contacts/bulk_import.dart';
import '../../contacts/screens/bulk_import_screen.dart';
import '../bulk_trips.dart';
import '../trip_controller.dart';
import '../widgets/ewb_pick.dart';

final tripQueuesProvider = FutureProvider.autoDispose<List<TripQueue>>(
  (ref) => ref.watch(bulkTripRepositoryProvider).queues(),
);

final tripQueueProvider = FutureProvider.autoDispose.family<TripQueue, String>(
  (ref, id) => ref.watch(bulkTripRepositoryProvider).queue(id),
);

/// What an upload starts from; a test stands in for the pickers.
typedef PickTripSource =
    Future<({File file, bool sheet})?> Function(BuildContext context);

Future<({File file, bool sheet})?> pickTripSource(BuildContext context) async {
  final how = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
            title: const Text('From a spreadsheet'),
            subtitle: const Text('Excel or CSV, one trip per row'),
            onTap: () => Navigator.pop(ctx, 'sheet'),
          ),
          ListTile(
            leading: const Icon(Icons.document_scanner_outlined),
            title: const Text('From a photo or PDF'),
            subtitle: const Text('A trip register or loading list'),
            onTap: () => Navigator.pop(ctx, 'doc'),
          ),
        ],
      ),
    ),
  );
  if (how == null || !context.mounted) return null;
  if (how == 'doc') {
    final p = await pickEwbFile(context);
    return p == null ? null : (file: p.file, sheet: false);
  }
  final picked = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['xlsx', 'xls', 'csv'],
  );
  final path = picked?.path;
  return path == null ? null : (file: File(path), sheet: true);
}

/// F-159 — the web's bulk trip upload. Uploads wait here, on the server,
/// until every row worth keeping has been added.
class BulkTripsScreen extends ConsumerStatefulWidget {
  const BulkTripsScreen({super.key, this.pick = pickTripSource});

  final PickTripSource pick;

  @override
  ConsumerState<BulkTripsScreen> createState() => _BulkTripsScreenState();
}

class _BulkTripsScreenState extends ConsumerState<BulkTripsScreen> {
  bool _reading = false;

  Future<void> _upload() async {
    final src = await widget.pick(context);
    if (src == null || !mounted) return;
    final repo = ref.read(bulkTripRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _reading = true);
    try {
      String? id;
      if (src.sheet) {
        final a = await repo.detect(src.file);
        if (!mounted) return;
        setState(() => _reading = false);
        final mapping = await nav.push<Map<String, String?>>(
          MaterialPageRoute(builder: (_) => _MatchColumns(analysis: a)),
        );
        if (mapping == null || !mounted) return;
        setState(() => _reading = true);
        id = await repo.parse(src.file, mapping);
      } else {
        id = await repo.extract(src.file);
      }
      if (!mounted) return;
      setState(() => _reading = false);
      ref.invalidate(tripQueuesProvider);
      if (id == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('No trips found in that file.')),
        );
        return;
      }
      await nav.push<void>(
        MaterialPageRoute(builder: (_) => TripQueueScreen(queueId: id!)),
      );
      ref.invalidate(tripQueuesProvider);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _reading = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was read.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(tripQueuesProvider);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Upload trips')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _reading ? null : _upload,
        icon: _reading
            ? const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.upload_file_outlined),
        label: Text(_reading ? 'Reading…' : 'Upload'),
      ),
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the uploads",
          onRetry: () => ref.invalidate(tripQueuesProvider),
        ),
        data: (qs) => qs.isEmpty
            ? const EmptyState(
                icon: Icons.upload_file_outlined,
                title: 'No uploads yet',
                body:
                    'Upload a spreadsheet of trips, or a photo of the trip '
                    'register. Each row is checked before any trip is made.',
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  Space.s3,
                  Space.gutter,
                  96,
                ),
                itemCount: qs.length,
                separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
                itemBuilder: (context, i) {
                  final q = qs[i];
                  final s = q.summary;
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      onTap: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => TripQueueScreen(queueId: q.id),
                          ),
                        );
                        ref.invalidate(tripQueuesProvider);
                      },
                      title: Text(q.name, style: t.bodyStrong),
                      subtitle: Text(
                        [
                          if (s.committed > 0) '${s.committed} added',
                          if (s.addable > 0) '${s.addable} ready',
                          if (s.errors + s.failed > 0)
                            '${s.errors + s.failed} to fix',
                          if (q.at case final d?) shortDate(d),
                        ].join(' · '),
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                      trailing: Icon(Icons.chevron_right, color: c.textDim),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _MatchColumns extends StatefulWidget {
  const _MatchColumns({required this.analysis});

  final BulkAnalysis analysis;

  @override
  State<_MatchColumns> createState() => _MatchColumnsState();
}

class _MatchColumnsState extends State<_MatchColumns> {
  late Map<String, String?> _mapping = {...widget.analysis.mapping};

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final missing = missingRequired(tripFields, _mapping);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Which column is which?')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          for (final f in tripFields)
            ColumnMatch(
              field: f,
              analysis: widget.analysis,
              column: _mapping[f.key],
              onChanged: (v) =>
                  setState(() => _mapping = {..._mapping, f.key: v}),
            ),
          if (missing.isNotEmpty)
            Text(
              'Still needed: ${missing.join(', ')}.',
              style: t.body.copyWith(color: c.warning),
            ),
          const SizedBox(height: Space.s2),
          FilledButton(
            onPressed: missing.isEmpty
                ? () => Navigator.pop(context, _mapping)
                : null,
            child: const Text('Read the trips'),
          ),
        ],
      ),
    );
  }
}

/// One upload's rows: fix what the server flagged, then add the trips.
class TripQueueScreen extends ConsumerStatefulWidget {
  const TripQueueScreen({super.key, required this.queueId});

  final String queueId;

  @override
  ConsumerState<TripQueueScreen> createState() => _TripQueueScreenState();
}

class _TripQueueScreenState extends ConsumerState<TripQueueScreen> {
  RowState? _only;
  bool _busy = false;

  void _say(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _add(TripQueue q) async {
    final n = q.summary.addable;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add $n trips?'),
        content: Text(
          q.summary.warnings > 0
              ? '${q.summary.warnings} of them have warnings — check those '
                    'first if you have not. Rows with errors are left for '
                    'later.'
              : 'Rows with errors are left for later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('Add $n'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await ref.read(bulkTripRepositoryProvider).commit(q.id);
      ref.invalidate(tripQueueProvider(q.id));
      ref.invalidate(tripListProvider);
      _say(
        '${r.added} trips added'
        '${r.failed > 0 ? ', ${r.failed} could not be — see the rows' : ''}.',
      );
    } on ApiError catch (e) {
      // Each row carries its own key, so trying again is safe.
      _say(
        e.isTransport
            ? 'No signal. Try again — nothing is added twice.'
            : e.message,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _fix(TripQueue q, QueueRow row) async {
    final fixed = await showModalBottomSheet<QueueRow>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => _FixRowSheet(queueId: q.id, row: row),
    );
    if (fixed != null) ref.invalidate(tripQueueProvider(q.id));
  }

  Future<void> _discard(TripQueue q) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard this upload?'),
        content: const Text(
          'Trips already added stay. The rows not added yet are dropped.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final nav = Navigator.of(context);
    try {
      await ref.read(bulkTripRepositoryProvider).discard(q.id);
      nav.pop();
    } on ApiError catch (e) {
      _say(e.isTransport ? 'No signal.' : e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final async = ref.watch(tripQueueProvider(widget.queueId));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(async.valueOrNull?.name ?? 'Upload'),
        actions: [
          if (async.valueOrNull case final q?)
            IconButton(
              tooltip: 'Discard',
              icon: const Icon(Icons.delete_outline),
              onPressed: _busy ? null : () => _discard(q),
            ),
        ],
      ),
      bottomNavigationBar: switch (async.valueOrNull) {
        final q? when q.summary.addable > 0 => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(Space.s3),
            child: FilledButton(
              onPressed: _busy ? null : () => _add(q),
              child: _busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text('Add ${q.summary.addable} trips'),
            ),
          ),
        ),
        _ => null,
      },
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the upload",
          onRetry: () => ref.invalidate(tripQueueProvider(widget.queueId)),
        ),
        data: (q) {
          final s = q.summary;
          final rows = _only == null
              ? q.rows
              : q.rows
                    .where(
                      (r) =>
                          r.state == _only ||
                          (_only == RowState.error &&
                              r.state == RowState.failed),
                    )
                    .toList();
          return Column(
            children: [
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.gutter,
                    vertical: Space.s2,
                  ),
                  children: [
                    for (final (state, label) in [
                      (null, 'All ${s.total}'),
                      (RowState.ready, 'Ready ${s.ready}'),
                      (RowState.warning, 'Warnings ${s.warnings}'),
                      (RowState.error, 'To fix ${s.errors + s.failed}'),
                      (RowState.committed, 'Added ${s.committed}'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: Space.s2),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: _only == state,
                          onSelected: (_) => setState(() => _only = state),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                    Space.gutter,
                    Space.s2,
                    Space.gutter,
                    Space.s8,
                  ),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: Space.s2),
                  itemBuilder: (context, i) {
                    final r = rows[i];
                    final colour = switch (r.state) {
                      RowState.ready => c.success,
                      RowState.warning => c.warning,
                      RowState.committed => c.textDim,
                      _ => c.danger,
                    };
                    return Card(
                      key: ValueKey('row-${r.index}'),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: r.state == RowState.committed || _busy
                            ? null
                            : () => _fix(q, r),
                        child: Padding(
                          padding: const EdgeInsets.all(Space.s3),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.circle, size: 10, color: colour),
                                  const SizedBox(width: Space.s2),
                                  Expanded(
                                    child: Text(
                                      '${r.f('origin').isEmpty ? '?' : r.f('origin')} → '
                                      '${r.f('destination').isEmpty ? '?' : r.f('destination')}',
                                      style: t.bodyStrong.copyWith(
                                        color: c.text,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    'Row ${r.index + 1}',
                                    style: t.caption.copyWith(color: c.textDim),
                                  ),
                                ],
                              ),
                              Text(
                                [
                                  r.f('party_name'),
                                  r.f('truck_no'),
                                  r.f('start_date'),
                                  if (r.freight case final m?) m.format(),
                                  if (r.tripNumber case final n?) 'added as $n',
                                ].where((x) => x.isNotEmpty).join(' · '),
                                style: t.caption.copyWith(color: c.textMuted),
                              ),
                              for (final e in r.errors)
                                Text(
                                  e.message,
                                  style: t.caption.copyWith(color: c.danger),
                                ),
                              if (r.commitError case final e?)
                                Text(
                                  e,
                                  style: t.caption.copyWith(color: c.danger),
                                ),
                              for (final w in r.warnings)
                                Text(
                                  w.message,
                                  style: t.caption.copyWith(color: c.warning),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _FixRowSheet extends ConsumerStatefulWidget {
  const _FixRowSheet({required this.queueId, required this.row});

  final String queueId;
  final QueueRow row;

  @override
  ConsumerState<_FixRowSheet> createState() => _FixRowSheetState();
}

class _FixRowSheetState extends ConsumerState<_FixRowSheet> {
  late final Map<String, TextEditingController> _c = {
    for (final (k, _) in editableTripFields)
      k: TextEditingController(text: widget.row.f(k)),
  };
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final patch = <String, Object?>{
      for (final e in _c.entries)
        if (e.value.text.trim() != widget.row.f(e.key))
          e.key: switch (e.key) {
            'rate' || 'amount' => num.tryParse(e.value.text.trim()),
            _ => e.value.text.trim(),
          },
    };
    if (patch.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final row = await ref
          .read(bulkTripRepositoryProvider)
          .fixRow(widget.queueId, widget.row.index, patch);
      if (mounted) Navigator.pop(context, row);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.isTransport ? 'No signal. Nothing was saved.' : e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final flagged = {
      for (final n in [...widget.row.errors, ...widget.row.warnings]) n.field,
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(Space.s4, 0, Space.s4, Space.s4),
        children: [
          Text(
            'Row ${widget.row.index + 1}',
            style: t.titleM.copyWith(color: c.text),
          ),
          for (final n in widget.row.errors)
            Text(n.message, style: t.caption.copyWith(color: c.danger)),
          const SizedBox(height: Space.s3),
          for (final (k, label) in editableTripFields)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: TextField(
                key: Key('fix-$k'),
                controller: _c[k],
                enabled: !_saving,
                decoration: InputDecoration(
                  labelText: label,
                  // The fields the server flagged come first to the eye.
                  enabledBorder: flagged.contains(k)
                      ? OutlineInputBorder(
                          borderSide: BorderSide(color: c.warning),
                        )
                      : null,
                ),
              ),
            ),
          if (_error case final e?)
            Text(e, style: t.body.copyWith(color: c.danger)),
          const SizedBox(height: Space.s2),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: const Text('Save and check again'),
          ),
        ],
      ),
    );
  }
}
