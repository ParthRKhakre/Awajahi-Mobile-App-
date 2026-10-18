import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/net/retry_token.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../print/fm_pdf.dart';
import '../../print/print_kit.dart';
import '../../print/print_repository.dart';
import '../fm_repository.dart';
import '../models/fm_document.dart';
import '../models/trip.dart';
import '../models/trip_ledger.dart';
import '../trip_controller.dart';

final _fmListProvider = FutureProvider.autoDispose
    .family<List<FmDocument>, String>(
      (ref, tripId) => ref.watch(fmRepositoryProvider).forTrip(tripId),
    );

/// What the form and the PDF need besides the memo: the company and the
/// trip as `invoice-preview` has them, what was paid to a hired lorry's
/// owner, and the trip's expenses for the ledger.
typedef FmContext = ({
  TripPrintContext print,
  Money hirePaid,
  List<LedgerEntry> expenses,
});

/// Keyed by the trip's id and whether it is hired — a Trip has no value
/// equality, and those are the only two parts of it this reads.
final _fmContextProvider = FutureProvider.autoDispose
    .family<FmContext, ({String id, bool hired})>((ref, trip) async {
      final trips = ref.watch(tripRepositoryProvider);
      final print = await ref
          .watch(printRepositoryProvider)
          .tripContext(trip.id);
      // Neither is worth failing the memo over.
      Future<List<LedgerEntry>> soft(Future<List<LedgerEntry>> f) =>
          f.catchError((_) => const <LedgerEntry>[]);
      final hire = trip.hired
          ? await soft(trips.hirePayments(trip.id))
          : const <LedgerEntry>[];
      final expenses = await soft(trips.expenses(trip.id));
      return (
        print: print,
        hirePaid: Money.sum(hire.map((e) => e.amount)),
        expenses: expenses,
      );
    });

/// F-150 — a trip's freight memos. Opened from the trip.
///
/// A memo carries the freight, the advance and the driver's expenses, so it
/// is only offered to a role that may see money.
class FreightMemosScreen extends ConsumerWidget {
  const FreightMemosScreen({super.key, required this.trip});

  final Trip trip;

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    FmDocument? doc,
  ) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => FmFormScreen(trip: trip, doc: doc),
      ),
    );
    ref.invalidate(_fmListProvider(trip.id));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(_fmListProvider(trip.id));
    final canCreate = ref.watch(accessProvider).can(Res.trips, Act.create);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text('Freight memos · ${trip.referenceLabel}')),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              onPressed: () => _open(context, ref, null),
              icon: const Icon(Icons.add),
              label: const Text('New freight memo'),
            )
          : null,
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the freight memos",
          onRetry: () => ref.invalidate(_fmListProvider(trip.id)),
        ),
        data: (docs) => docs.isEmpty
            ? const EmptyState(
                icon: Icons.description_outlined,
                title: 'No freight memo yet',
                body:
                    'Make one from the trip: it fills in the lorry, driver, '
                    'route, freight and expenses for you.',
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(
                  Space.s4,
                  Space.s4,
                  Space.s4,
                  96,
                ),
                children: [
                  for (final d in docs)
                    Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        onTap: () => _open(context, ref, d),
                        leading: Icon(
                          d.editable
                              ? Icons.edit_note_outlined
                              : Icons.verified_outlined,
                          color: d.editable ? c.warning : c.success,
                        ),
                        title: Text(d.label, style: t.bodyStrong),
                        subtitle: Text(
                          [
                            d.editable ? 'Draft' : 'Finalised',
                            if (d.date case final at?) fmDate(at, time: true),
                          ].join(' · '),
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                        trailing: Icon(Icons.chevron_right, color: c.textDim),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

/// Make, edit, finalise and share one memo.
class FmFormScreen extends ConsumerWidget {
  const FmFormScreen({super.key, required this.trip, this.doc});

  final Trip trip;
  final FmDocument? doc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final ctx = ref.watch(
      _fmContextProvider((id: trip.id, hired: trip.isHired)),
    );
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(doc?.label ?? 'New freight memo')),
      body: ctx.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && !e.isTransport
              ? e.message
              : "Couldn't load the trip's details",
          onRetry: () => ref.invalidate(
            _fmContextProvider((id: trip.id, hired: trip.isHired)),
          ),
        ),
        data: (fc) => FmForm(trip: trip, doc: doc, context: fc),
      ),
    );
  }
}

const _dateKeys = {
  'fm_date',
  'lr_rec_date',
  'loading_arrival',
  'loading_date',
  'ls_date',
  'unloading_arrival',
  'unloading_date',
};

class FmForm extends ConsumerStatefulWidget {
  const FmForm({
    super.key,
    required this.trip,
    required this.doc,
    required this.context,
  });

  final Trip trip;
  final FmDocument? doc;
  final FmContext context;

  @override
  ConsumerState<FmForm> createState() => _FmFormState();
}

class _FmFormState extends ConsumerState<FmForm> {
  /// The prefill, overlaid with the saved memo: a memo the web wrote keeps
  /// every key it has, and gains any it lacks.
  late final Map<String, Object?> _start = {
    ...fmPrefill(
      widget.trip,
      widget.context.print,
      hirePaid: widget.context.hirePaid,
    ),
    ...?widget.doc?.form,
  };
  late final Map<String, TextEditingController> _c = {
    for (final e in _start.entries)
      if (e.value is! List && !_dateKeys.contains(e.key))
        e.key: TextEditingController(text: e.value?.toString() ?? ''),
  };
  late final Map<String, DateTime?> _dates = {
    for (final k in _dateKeys) k: fmParse(_start[k]),
  };
  late final List<(TextEditingController, TextEditingController)> _materials = [
    for (final m in fmMaterials(_start))
      (
        TextEditingController(text: m.name),
        TextEditingController(text: m.weight),
      ),
  ];
  late FmDocument? _doc = widget.doc;
  final _retry = RetryToken();
  bool _busy = false;

  bool get _editable => _doc?.editable ?? true;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    for (final (a, b) in _materials) {
      a.dispose();
      b.dispose();
    }
    super.dispose();
  }

  Map<String, Object?> _form() => {
    ..._start,
    for (final e in _c.entries) e.key: e.value.text.trim(),
    for (final e in _dates.entries) e.key: fmLocal(e.value),
    'materials': [
      for (final (n, w) in _materials)
        if (n.text.trim().isNotEmpty)
          {'name': n.text.trim(), 'weight': w.text.trim()},
    ],
  };

  void _say(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  bool _checked() {
    final missing = fmProblems(_form());
    if (missing.isEmpty) return true;
    _say('Still needed: ${missing.join(', ')}.');
    return false;
  }

  /// Creates the draft the first time, updates it after.
  Future<FmDocument?> _store() async {
    final repo = ref.read(fmRepositoryProvider);
    final body = fmBody(_form(), widget.trip);
    final doc = _doc;
    final saved = doc == null
        ? await repo.create(
            body,
            idempotencyKey: _retry.attempt(jsonEncode(body)).key,
          )
        : await repo.update(doc.id, body);
    if (saved != null) setState(() => _doc = saved);
    return saved ?? doc;
  }

  Future<void> _run(Future<void> Function() step) async {
    setState(() => _busy = true);
    try {
      await step();
    } on ApiError catch (e) {
      _say(e.isTransport ? 'No signal. Nothing was saved.' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveDraft() async {
    if (!_checked()) return;
    await _run(() async {
      await _store();
      _say('Draft saved.');
    });
  }

  Future<void> _finalise() async {
    if (!_checked()) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finalise this freight memo?'),
        content: const Text(
          'It is locked after this — nobody can change it on the phone or '
          'the web — and the trip is marked as having its FM.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Finalise'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(() async {
      final doc = await _store();
      if (doc == null) return;
      final done = await ref.read(fmRepositoryProvider).finalize(doc.id);
      if (done != null) setState(() => _doc = done);
      _say('Finalised.');
    });
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      final co = widget.context.print.company;
      final data = FmPdfData(
        form: _form(),
        company: co,
        expenses: widget.context.expenses,
      );
      final bytes = await buildFmPdf(
        data,
        logo: await PrintKit.image(co?.logoUrl),
        signature: await PrintKit.image(co?.signatureUrl),
      );
      await PrintKit.share(bytes, data.fileName);
    } catch (_) {
      _say("Couldn't make the PDF. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final doc = _doc;
    if (doc == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this freight memo?'),
        content: Text(
          doc.editable
              ? 'The draft is removed for everyone.'
              : 'The memo is removed and the trip goes back to having no FM.',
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
    final nav = Navigator.of(context);
    await _run(() async {
      await ref.read(fmRepositoryProvider).remove(doc.id);
      _say('Deleted.');
      nav.pop();
    });
  }

  Widget _text(
    String key,
    String label, {
    bool money = false,
    bool number = false,
    TextCapitalization caps = TextCapitalization.words,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s3),
    child: TextField(
      key: Key('fm-$key'),
      controller: _c[key],
      enabled: _editable && !_busy,
      textCapitalization: caps,
      minLines: lines,
      maxLines: lines,
      keyboardType: money || number
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      decoration: InputDecoration(
        labelText: label,
        prefixText: money ? '₹ ' : null,
      ),
    ),
  );

  Widget _when(String key, String label) {
    final d = _dates[key];
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2),
      child: OutlinedButton.icon(
        onPressed: !_editable || _busy
            ? null
            : () async {
                final now = DateTime.now();
                final day = await showDatePicker(
                  context: context,
                  initialDate: d ?? now,
                  firstDate: DateTime(now.year - 2),
                  lastDate: DateTime(now.year + 1),
                );
                if (day == null || !mounted) return;
                final time = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay.fromDateTime(d ?? now),
                );
                setState(
                  () => _dates[key] = DateTime(
                    day.year,
                    day.month,
                    day.day,
                    time?.hour ?? 0,
                    time?.minute ?? 0,
                  ),
                );
              },
        onLongPress: !_editable || _busy || d == null
            ? null
            : () => setState(() => _dates[key] = null),
        icon: const Icon(Icons.event_outlined, size: 18),
        label: Align(
          alignment: Alignment.centerLeft,
          child: Text('$label: ${d == null ? '—' : fmDate(d, time: true)}'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final access = ref.watch(accessProvider);
    final canWrite = access.can(
      Res.trips,
      _doc == null ? Act.create : Act.update,
    );
    final canDelete = _doc != null && access.can(Res.trips, Act.delete);

    Widget heading(String s) => Padding(
      padding: const EdgeInsets.only(bottom: Space.s2, top: Space.s3),
      child: Text(s, style: t.eyebrow.copyWith(color: c.textDim)),
    );

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              Space.s8,
            ),
            children: [
              if (!_editable)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s3),
                  child: Row(
                    children: [
                      Icon(Icons.verified_outlined, color: c.success, size: 18),
                      const SizedBox(width: Space.s2),
                      Expanded(
                        child: Text(
                          'Finalised — it can be shared, not changed.',
                          style: t.body.copyWith(color: c.success),
                        ),
                      ),
                      if (canDelete)
                        TextButton(
                          onPressed: _busy ? null : _delete,
                          child: const Text('Delete'),
                        ),
                    ],
                  ),
                ),
              heading('Company'),
              _text('company_name', 'Company name'),
              _text(
                'company_gst',
                'GSTIN',
                caps: TextCapitalization.characters,
              ),
              _text('company_pan', 'PAN', caps: TextCapitalization.characters),
              _text('company_address', 'Address', lines: 2),
              _text('company_city', 'City'),
              _text('company_pincode', 'PIN code', number: true),
              _text('company_contact', 'Contact number', number: true),
              _text('company_email', 'Email', caps: TextCapitalization.none),
              heading('Freight memo'),
              _text(
                'challan_no',
                'Challan / FM number',
                caps: TextCapitalization.characters,
              ),
              _when('fm_date', 'FM date'),
              _when('lr_rec_date', 'LR received'),
              heading('Trip'),
              _text('from', 'From'),
              _text('to', 'To'),
              _text(
                'truck_no',
                'Lorry number',
                caps: TextCapitalization.characters,
              ),
              _text('total_freight', 'Total freight', money: true),
              Text('Materials', style: t.label.copyWith(color: c.textMuted)),
              const SizedBox(height: Space.s2),
              for (var i = 0; i < _materials.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s2),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _materials[i].$1,
                          enabled: _editable && !_busy,
                          decoration: const InputDecoration(labelText: 'Name'),
                        ),
                      ),
                      const SizedBox(width: Space.s2),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _materials[i].$2,
                          enabled: _editable && !_busy,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Weight',
                          ),
                        ),
                      ),
                      if (_editable)
                        IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => setState(() {
                            final (a, b) = _materials.removeAt(i);
                            a.dispose();
                            b.dispose();
                          }),
                        ),
                    ],
                  ),
                ),
              if (_editable)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => setState(
                            () => _materials.add((
                              TextEditingController(),
                              TextEditingController(),
                            )),
                          ),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add material'),
                  ),
                ),
              const SizedBox(height: Space.s2),
              _text('weight', 'Total weight', number: true),
              _text('unit', 'Unit (Kg, Tons…)'),
              _text('bags', 'Number of bags', number: true),
              _text('advance', 'Advance paid', money: true),
              _text('hamali', 'Hamali', money: true),
              _text('commission', 'Commission', money: true),
              _text('driver_name', 'Driver (dasti to driver)'),
              _text('driver_mobile', 'Driver mobile', number: true),
              _text('vehicle_owner', 'Vehicle owner'),
              _text('supplier_name', 'Supplier (if any)'),
              _text('billing_type', 'Billing type / rate'),
              heading('Extras'),
              _text('mileage', 'Mileage (km)', number: true),
              _text('bachat', 'Bachat / savings', money: true),
              _text('rto_entry', 'RTO entry', money: true),
              _text('spare_parts', 'Spare parts', money: true),
              _text('tyre_charges', 'Tyre charges', money: true),
              _text('extra_charges', 'Extra charges', money: true),
              _text('tds', 'TDS', money: true),
              heading('Timeline'),
              _when('loading_arrival', 'Loading arrival'),
              _when('loading_date', 'Loading (departure)'),
              _when('ls_date', 'LS date'),
              _when('unloading_arrival', 'Unloading arrival'),
              _when('unloading_date', 'Unloading'),
              heading('Notes'),
              _text(
                'notes',
                'Trip notes',
                lines: 2,
                caps: TextCapitalization.sentences,
              ),
              _text(
                'driver_notes',
                'Driver notes',
                lines: 2,
                caps: TextCapitalization.sentences,
              ),
              _text(
                'fm_remarks',
                'FM remarks',
                lines: 2,
                caps: TextCapitalization.sentences,
              ),
              Text(
                'The PDF lists the trip\'s ${widget.context.expenses.length} '
                'recorded expenses as the driver\'s ledger. Long-press a date '
                'to clear it.',
                style: t.caption.copyWith(color: c.textDim),
              ),
              if (_editable && canDelete) ...[
                const SizedBox(height: Space.s3),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: _busy ? null : _delete,
                    child: Text(
                      'Delete this draft',
                      style: TextStyle(color: c.danger),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        SafeArea(
          child: Container(
            decoration: BoxDecoration(
              color: c.bg,
              border: Border(top: BorderSide(color: c.border)),
            ),
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              Space.s3,
            ),
            child: Row(
              children: [
                if (_editable && canWrite) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _saveDraft,
                      child: const Text('Save draft'),
                    ),
                  ),
                  const SizedBox(width: Space.s2),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _share,
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: const Text('PDF'),
                  ),
                ),
                if (_editable && access.can(Res.trips, Act.update)) ...[
                  const SizedBox(width: Space.s2),
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _finalise,
                      child: _busy
                          ? SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.onPrimary,
                              ),
                            )
                          : const Text('Finalise'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
