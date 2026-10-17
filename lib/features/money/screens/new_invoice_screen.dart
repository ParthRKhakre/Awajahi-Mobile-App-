import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/net/api_client.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../contacts/contacts_controller.dart';
import '../../contacts/models/contact.dart';
import '../books_repository.dart';
import '../models/new_invoice.dart';

/// The customer's uninvoiced trips, fetched when they are chosen.
final invoiceableTripsProvider = FutureProvider.autoDispose
    .family<List<InvoiceableTrip>, String>((ref, partyId) {
      return ref.watch(booksRepositoryProvider).invoiceableTrips(partyId);
    });

/// F-136 — make an invoice from a customer's finished trips.
///
/// One screen for what the web does in a picker and a page: customer, route,
/// trips, then pro forma or tax invoice, GST, due date and notes, with the
/// sums worked out as the server will work them.
class NewInvoiceScreen extends ConsumerStatefulWidget {
  const NewInvoiceScreen({super.key});

  @override
  ConsumerState<NewInvoiceScreen> createState() => _NewInvoiceScreenState();
}

class _NewInvoiceScreenState extends ConsumerState<NewInvoiceScreen> {
  String? _partyId;
  String? _routeKey;
  final Set<String> _picked = {};
  bool _proForma = true;
  int _gst = 0;
  late DateTime _due = _defaultDue();
  final _notes = TextEditingController();
  bool _saving = false;

  /// One key per body. A retry of the same invoice after a dropped
  /// connection replays rather than numbering a second one; changing the
  /// invoice gets a new key, so the server does not answer with the old one.
  String? _lastBody;
  String _key = ApiClient.newIdempotencyKey();

  /// The web's default: fifteen days out.
  static DateTime _defaultDue() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day + 15);
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  void _chooseParty(String? id) => setState(() {
    _partyId = id;
    _routeKey = null;
    _picked.clear();
  });

  void _chooseRoute(InvoiceRoute r) => setState(() {
    _routeKey = r.key;
    _picked
      ..clear()
      ..addAll(r.trips.map((t) => t.id));
  });

  Future<void> _pickDue() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2),
      helpText: 'Payment due by',
    );
    if (d != null) setState(() => _due = d);
  }

  Future<void> _create(InvoiceRoute route, InvoiceTotals totals) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!_proForma) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Make a tax invoice?'),
          content: Text(
            'It takes the next invoice number and puts '
            '${totals.balance.format()} on the customer\'s account. It can '
            'only be undone by voiding it.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Back'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Make invoice'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    final body = newInvoiceBody(
      partyId: _partyId!,
      route: route,
      tripIds: [
        for (final t in route.trips)
          if (_picked.contains(t.id)) t.id,
      ],
      dueDate: _due,
      gstRate: _gst,
      proForma: _proForma,
      notes: _notes.text,
    );
    final encoded = jsonEncode(body);
    if (encoded != _lastBody) {
      _lastBody = encoded;
      _key = ApiClient.newIdempotencyKey();
    }

    setState(() => _saving = true);
    try {
      final saved = await ref
          .read(booksRepositoryProvider)
          .createInvoice(body, idempotencyKey: _key);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            saved == null
                ? 'Invoice made.'
                : '${saved.label} made for ${saved.total.format()}.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport
                ? 'No signal. No invoice was made — try again.'
                : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final user = ref.watch(sessionProvider);
    final access = ref.watch(accessProvider);

    if (!canCreateInvoice(user, access)) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(title: const Text('New invoice')),
        body: const EmptyState(
          icon: Icons.receipt_long_outlined,
          title: "Only the owner's login, for now",
          body:
              'Invoices made from a staff login are saved under that person '
              'instead of the company (BE-26). Until the server is fixed, '
              "make them from the owner's account or the web.",
        ),
      );
    }

    final customers = ref.watch(contactsProvider(ContactKind.customers));
    final trips = _partyId == null
        ? null
        : ref.watch(invoiceableTripsProvider(_partyId!));
    final routes = trips?.valueOrNull == null
        ? const <InvoiceRoute>[]
        : InvoiceRoute.group(trips!.value!);
    InvoiceRoute? route;
    for (final r in routes) {
      if (r.key == _routeKey) route = r;
    }
    final chosen = route == null
        ? const <InvoiceableTrip>[]
        : route.trips.where((t) => _picked.contains(t.id)).toList();
    final totals = InvoiceTotals.of(chosen, _gst);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('New invoice'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          const _Heading('Customer'),
          DropdownButtonFormField<String>(
            initialValue: _partyId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Bill to'),
            items: [
              for (final p in customers.rows)
                DropdownMenuItem(value: p.id, child: Text(p.name)),
            ],
            onChanged: _saving ? null : _chooseParty,
          ),
          if (customers.rows.isEmpty && !customers.loading) ...[
            const SizedBox(height: Space.s2),
            Text(
              'No customers yet. Add one under Contacts first.',
              style: context.text.caption.copyWith(color: c.textMuted),
            ),
          ],
          if (trips != null) ...[
            const SizedBox(height: Space.s4),
            ...trips.when(
              loading: () => const [
                SkeletonBox(width: double.infinity, height: 56, radius: 12),
              ],
              error: (e, _) => [
                ErrorState(
                  message: e is ApiError && !e.isTransport
                      ? e.message
                      : "Couldn't load this customer's trips",
                  onRetry: () =>
                      ref.invalidate(invoiceableTripsProvider(_partyId!)),
                ),
              ],
              data: (_) => _tripsSection(context, routes, route),
            ),
          ],
          if (route != null) ...[
            const SizedBox(height: Space.s4),
            const _Heading('Invoice'),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: true, label: Text('Pro forma')),
                ButtonSegment(value: false, label: Text('Tax invoice')),
              ],
              selected: {_proForma},
              onSelectionChanged: _saving
                  ? null
                  : (v) => setState(() => _proForma = v.first),
            ),
            const SizedBox(height: Space.s2),
            Text(
              _proForma
                  ? 'A draft to send for approval. The trips stay open, and '
                        'it can be approved into a tax invoice later.'
                  : 'Numbered now and put on the customer\'s account. Any '
                        'advance on the trips is booked as received.',
              style: context.text.caption.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: Space.s3),
            DropdownButtonFormField<int>(
              initialValue: _gst,
              decoration: const InputDecoration(labelText: 'GST'),
              items: [
                for (final r in invoiceGstRates)
                  DropdownMenuItem(
                    value: r,
                    child: Text(r == 0 ? 'None (0%)' : '$r%'),
                  ),
              ],
              onChanged: _saving ? null : (v) => setState(() => _gst = v ?? 0),
            ),
            const SizedBox(height: Space.s3),
            OutlinedButton.icon(
              onPressed: _saving ? null : _pickDue,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text('Due by ${longDate(_due)}'),
            ),
            const SizedBox(height: Space.s3),
            TextField(
              controller: _notes,
              enabled: !_saving,
              minLines: 2,
              maxLines: 4,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notes or terms (optional)',
              ),
            ),
            const SizedBox(height: Space.s4),
            _TotalsCard(totals: totals, count: chosen.length),
          ],
        ],
      ),
      bottomNavigationBar: route == null
          ? null
          : _CreateBar(
              saving: _saving,
              enabled: chosen.isNotEmpty,
              label: _proForma
                  ? 'Make pro forma · ${totals.total.format()}'
                  : 'Make tax invoice · ${totals.total.format()}',
              onTap: () => _create(route!, totals),
            ),
    );
  }

  List<Widget> _tripsSection(
    BuildContext context,
    List<InvoiceRoute> routes,
    InvoiceRoute? route,
  ) {
    final c = context.colors;
    final t = context.text;
    if (routes.isEmpty) {
      return const [
        EmptyState(
          icon: Icons.local_shipping_outlined,
          title: 'Nothing to invoice',
          body:
              'Trips show here once they are unloaded and not yet on a tax '
              'invoice.',
        ),
      ];
    }
    return [
      const _Heading('Route'),
      Wrap(
        spacing: Space.s2,
        runSpacing: Space.s2,
        children: [
          for (final r in routes)
            ChoiceChip(
              label: Text(
                '${_city(r.origin)} → ${_city(r.destination)} · '
                '${r.trips.length}',
              ),
              selected: r.key == route?.key,
              onSelected: _saving ? null : (_) => _chooseRoute(r),
            ),
        ],
      ),
      if (route == null) ...[
        const SizedBox(height: Space.s2),
        Text(
          'An invoice covers one route, as on the web.',
          style: t.caption.copyWith(color: c.textMuted),
        ),
      ] else ...[
        const SizedBox(height: Space.s3),
        Row(
          children: [
            Expanded(
              child: Text(
                '${_picked.length} of ${route.trips.length} trips',
                style: t.caption.copyWith(color: c.textMuted),
              ),
            ),
            TextButton(
              onPressed: _saving
                  ? null
                  : () => setState(() {
                      if (_picked.length == route.trips.length) {
                        _picked.clear();
                      } else {
                        _picked.addAll(route.trips.map((x) => x.id));
                      }
                    }),
              child: Text(
                _picked.length == route.trips.length ? 'Clear' : 'Select all',
              ),
            ),
          ],
        ),
        for (final trip in route.trips)
          _TripRow(
            trip: trip,
            selected: _picked.contains(trip.id),
            onChanged: _saving
                ? null
                : (v) => setState(() {
                    if (v) {
                      _picked.add(trip.id);
                    } else {
                      _picked.remove(trip.id);
                    }
                  }),
          ),
      ],
    ];
  }

  /// "Nagpur, Maharashtra" → "Nagpur" for a chip; the full string is what is
  /// saved on the invoice.
  static String _city(String s) {
    final i = s.indexOf(',');
    return (i > 0 ? s.substring(0, i) : s).trim();
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s2),
    child: Text(
      text,
      style: context.text.eyebrow.copyWith(color: context.colors.textDim),
    ),
  );
}

class _TripRow extends StatelessWidget {
  const _TripRow({
    required this.trip,
    required this.selected,
    required this.onChanged,
  });

  final InvoiceableTrip trip;
  final bool selected;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final tr = trip.trip;
    final when = tr.startDate == null ? null : shortDate(tr.startDate!);
    final sub = [
      ?tr.truckNo,
      ?when,
      if (trip.advances.paise != 0) 'advance ${trip.advances.format()}',
    ].join(' · ');

    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: selected,
      onChanged: onChanged == null ? null : (v) => onChanged!(v ?? false),
      title: Text(
        tr.referenceLabel,
        style: t.bodyStrong.copyWith(color: c.text),
      ),
      subtitle: sub.isEmpty
          ? null
          : Text(sub, style: t.caption.copyWith(color: c.textMuted).tnum),
      secondary: Text(
        (trip.freight + trip.charges).format(),
        style: t.bodyStrong.copyWith(color: c.text).tnum,
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.totals, required this.count});

  final InvoiceTotals totals;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget line(String label, Money value, {bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: (strong ? t.bodyStrong : t.body).copyWith(
                color: strong ? c.text : c.textMuted,
              ),
            ),
          ),
          Text(
            value.format(),
            style: (strong ? t.bodyStrong : t.body)
                .copyWith(color: c.text)
                .tnum,
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        children: [
          line(
            'Freight ($count ${count == 1 ? 'trip' : 'trips'})',
            totals.freight,
          ),
          line('Charges', totals.charges),
          line('Subtotal', totals.subtotal),
          line('GST (${totals.gstRate}%)', totals.gst),
          const Divider(height: Space.s4),
          line('Total', totals.total, strong: true),
          if (totals.advances.paise != 0) ...[
            line('Less advances', -totals.advances),
            line('Balance due', totals.balance, strong: true),
          ],
        ],
      ),
    );
  }
}

class _CreateBar extends StatelessWidget {
  const _CreateBar({
    required this.saving,
    required this.enabled,
    required this.label,
    required this.onTap,
  });

  final bool saving;
  final bool enabled;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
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
        child: FilledButton(
          onPressed: saving || !enabled ? null : onTap,
          child: saving
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.onPrimary,
                  ),
                )
              : Text(
                  enabled ? label : 'Tick at least one trip',
                  style: context.text.bodyStrong.copyWith(color: c.onPrimary),
                ),
        ),
      ),
    );
  }
}
