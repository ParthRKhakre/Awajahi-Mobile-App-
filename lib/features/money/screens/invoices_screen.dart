import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../books_repository.dart';
import '../models/books.dart';
import '../models/new_invoice.dart';
import '../../print/print_actions.dart';
import '../widgets/sheet_frame.dart';
import 'new_invoice_screen.dart';
import 'settle_invoice_screen.dart';

/// Which slice of the invoice list is showing.
enum _Filter {
  open('Open'),
  proForma('Pro forma'),
  paid('Paid'),
  voided('Voided'),
  all('All');

  const _Filter(this.label);
  final String label;

  bool keeps(Invoice i) => switch (this) {
    _Filter.open => i.status.isOpen,
    _Filter.proForma => i.status == InvoiceStatus.proForma,
    _Filter.paid => i.status == InvoiceStatus.paid,
    _Filter.voided => i.status == InvoiceStatus.voided,
    _Filter.all => true,
  };
}

final _invoicesProvider = FutureProvider.autoDispose<List<Invoice>>(
  (ref) => ref.watch(booksRepositoryProvider).invoices(),
);

/// Customer invoices: who owes what, and which are overdue.
///
/// Raising an invoice stays on the web, where the trip picker lives. Money
/// received on a trip from this app already counts here: an invoice's
/// outstanding figure is its balance less every payment on its trips. Money
/// held on the customer's account is applied from the invoice's sheet
/// ([SettleInvoiceScreen]).
class InvoicesScreen extends ConsumerStatefulWidget {
  const InvoicesScreen({super.key});

  @override
  ConsumerState<InvoicesScreen> createState() => _InvoicesScreenState();
}

class _InvoicesScreenState extends ConsumerState<InvoicesScreen> {
  _Filter _filter = _Filter.open;
  String _query = '';

  Color _colour(BuildContext context, Invoice i) {
    final c = context.colors;
    return switch (i.status) {
      InvoiceStatus.paid => c.success,
      InvoiceStatus.voided => c.textDim,
      InvoiceStatus.proForma => c.textMuted,
      _ => i.overdue(DateTime.now()) ? c.danger : c.warning,
    };
  }

  Future<void> _open(Invoice i) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _InvoiceSheet(invoice: i),
    );
    if (changed == true) ref.invalidate(_invoicesProvider);
  }

  /// Full screen, over the tab bar, like settling. Comes back `true` once an
  /// invoice was made, and the list reloads to show it.
  Future<void> _newInvoice() async {
    final made = await Navigator.of(
      context,
      rootNavigator: true,
    ).push<bool>(MaterialPageRoute(builder: (_) => const NewInvoiceScreen()));
    if (made == true && mounted) ref.invalidate(_invoicesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final all = ref.watch(_invoicesProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Customer invoices'),
        actions: [
          if (canCreateInvoice(
            ref.watch(sessionProvider),
            ref.watch(accessProvider),
          ))
            IconButton(
              tooltip: 'New invoice',
              icon: const Icon(Icons.add),
              onPressed: _newInvoice,
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.refresh(_invoicesProvider.future),
        child: all.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.5,
                child: e is ApiError && e.status == 403
                    ? const DeniedState(what: 'invoices')
                    : ErrorState(
                        message: "Couldn't load invoices",
                        onRetry: () => ref.invalidate(_invoicesProvider),
                      ),
              ),
            ],
          ),
          data: (list) {
            final q = _query.trim().toLowerCase();
            final rows = list
                .where(_filter.keeps)
                .where(
                  (i) =>
                      q.isEmpty ||
                      i.label.toLowerCase().contains(q) ||
                      (i.partyName ?? '').toLowerCase().contains(q),
                )
                .toList();
            final owed = list
                .where((i) => i.status.isOpen)
                .fold<int>(0, (s, i) => s + i.outstanding.paise);
            final overdue = list.where((i) => i.overdue(DateTime.now())).length;

            return ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.gutter,
                Space.s2,
                Space.gutter,
                Space.s8,
              ),
              children: [
                Text(
                  owed == 0
                      ? 'Nothing outstanding'
                      : '${Money.fromPaise(owed).format()} outstanding',
                  style: t.titleM.copyWith(color: c.text).tnum,
                ),
                if (overdue > 0)
                  Text(
                    '$overdue overdue',
                    style: t.label.copyWith(color: c.danger),
                  ),
                const SizedBox(height: Space.s3),
                TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Customer or invoice number',
                  ),
                ),
                const SizedBox(height: Space.s3),
                Wrap(
                  spacing: Space.s2,
                  runSpacing: Space.s2,
                  children: [
                    for (final f in _Filter.values)
                      ChoiceChip(
                        label: Text(f.label),
                        selected: f == _filter,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                  ],
                ),
                const SizedBox(height: Space.s3),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s6),
                    child: Text(
                      'No ${_filter.label.toLowerCase()} invoices.',
                      textAlign: TextAlign.center,
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                  ),
                for (final i in rows)
                  Card(
                    margin: const EdgeInsets.only(bottom: Space.s2),
                    color: c.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: Radii.cardBorder,
                      side: BorderSide(color: c.border),
                    ),
                    child: InkWell(
                      borderRadius: Radii.cardBorder,
                      onTap: () => _open(i),
                      child: Padding(
                        padding: const EdgeInsets.all(Space.s4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    i.partyName ?? 'Customer',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.body.copyWith(color: c.text),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      i.label,
                                      if (i.date != null) shortDate(i.date!),
                                      '${i.tripIds.length} '
                                          '${i.tripIds.length == 1 ? 'trip' : 'trips'}',
                                    ].join('  ·  '),
                                    style: t.caption
                                        .copyWith(color: c.textDim)
                                        .tnum,
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  i.status.isOpen
                                      ? i.outstanding.format()
                                      : i.total.format(),
                                  style: t.bodyStrong
                                      .copyWith(color: c.text)
                                      .tnum,
                                ),
                                const SizedBox(height: 3),
                                StatusPill(
                                  i.overdue(DateTime.now())
                                      ? 'Overdue'
                                      : i.status.label,
                                  colour: _colour(context, i),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _InvoiceSheet extends ConsumerStatefulWidget {
  const _InvoiceSheet({required this.invoice});

  final Invoice invoice;

  @override
  ConsumerState<_InvoiceSheet> createState() => _InvoiceSheetState();
}

class _InvoiceSheetState extends ConsumerState<_InvoiceSheet> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() call, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await call();
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(done)));
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing changed.' : e.message,
          ),
        ),
      );
    }
  }

  /// Over the sheet, which closes with `true` once money was applied so the
  /// list reloads.
  Future<void> _settle() async {
    final navigator = Navigator.of(context);
    final applied = await navigator.push<bool>(
      MaterialPageRoute(
        builder: (_) => SettleInvoiceScreen(invoice: widget.invoice),
      ),
    );
    if (applied == true && mounted) navigator.pop(true);
  }

  Future<void> _void() async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Void ${widget.invoice.label}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Its trips can be billed again. The invoice stays on record '
              'as voided.',
            ),
            const SizedBox(height: Space.s3),
            TextField(
              controller: reason,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Why'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Void'),
          ),
        ],
      ),
    );
    final why = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    await _run(
      () => ref
          .read(booksRepositoryProvider)
          .voidInvoice(
            widget.invoice.id,
            why.isEmpty ? 'Voided from the app' : why,
          ),
      '${widget.invoice.label} voided.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final i = widget.invoice;
    final canUpdate = ref
        .watch(permissionsProvider)
        .can(Res.invoices, Act.update);

    return SheetFrame(
      children: [
        Row(
          children: [
            Expanded(child: Text(i.label, style: t.titleM)),
            StatusPill(
              i.overdue(DateTime.now()) ? 'Overdue' : i.status.label,
              colour: i.status == InvoiceStatus.paid ? c.success : c.warning,
            ),
          ],
        ),
        if (i.partyName != null)
          Text(i.partyName!, style: t.body.copyWith(color: c.textMuted)),
        if (i.origin != null && i.destination != null)
          Text(
            '${i.origin}  →  ${i.destination}',
            style: t.caption.copyWith(color: c.textDim),
          ),
        const SizedBox(height: Space.s4),
        KeyValueLine('Freight', i.freight.format()),
        if (i.charges.paise != 0) KeyValueLine('Charges', i.charges.format()),
        if (i.gst.paise != 0) KeyValueLine('GST ${i.gstRate}%', i.gst.format()),
        KeyValueLine('Total', i.total.format(), strong: true),
        if (i.advance.paise != 0)
          KeyValueLine(
            'Advance',
            '−${i.advance.format()}',
            colour: c.textMuted,
          ),
        if (i.settled.paise != 0)
          KeyValueLine('Settled', '−${i.settled.format()}', colour: c.success),
        if (i.received.paise != 0)
          KeyValueLine(
            'Received on trips',
            '−${i.received.format()}',
            colour: c.success,
          ),
        Divider(height: Space.s5, color: c.border),
        KeyValueLine(
          'Outstanding',
          i.outstanding.format(),
          strong: true,
          colour: i.outstanding.paise == 0 ? c.success : c.warning,
        ),
        if (i.date != null) KeyValueLine('Raised', longDate(i.date!)),
        if (i.dueDate != null)
          KeyValueLine(
            'Due',
            longDate(i.dueDate!),
            colour: i.overdue(DateTime.now()) ? c.danger : null,
          ),
        if (i.notes != null) ...[
          const SizedBox(height: Space.s2),
          Text(i.notes!, style: t.body.copyWith(color: c.textMuted)),
        ],
        if (i.tripIds.isNotEmpty) ...[
          const SizedBox(height: Space.s4),
          Text('Trips', style: t.label.copyWith(color: c.textMuted)),
          Wrap(
            spacing: Space.s2,
            children: [
              for (final id in i.tripIds)
                ActionChip(
                  label: Text(id),
                  onPressed: () {
                    // The sheet's context is gone once it pops; take the
                    // router first.
                    final router = GoRouter.of(context);
                    Navigator.of(context).pop();
                    router.push('/trips/${Uri.encodeComponent(id)}');
                  },
                ),
            ],
          ),
        ],
        if (i.status != InvoiceStatus.voided && i.tripIds.isNotEmpty) ...[
          const SizedBox(height: Space.s4),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => shareInvoicePdf(context, ref, i),
              icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
              label: const Text('Share as PDF'),
            ),
          ),
        ],
        if (canUpdate &&
            i.status != InvoiceStatus.voided &&
            i.status != InvoiceStatus.paid) ...[
          const SizedBox(height: Space.s5),
          if (i.canSettle)
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : _settle,
                icon: Icon(Icons.payments_outlined, color: c.onPrimary),
                label: Text(
                  'Record payment',
                  style: t.bodyStrong.copyWith(color: c.onPrimary),
                ),
              ),
            ),
          if (i.status == InvoiceStatus.proForma)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy
                    ? null
                    : () => _run(
                        () => ref
                            .read(booksRepositoryProvider)
                            .approveInvoice(i.id),
                        'Approved. It now has a number and is due.',
                      ),
                child: Text(
                  'Approve',
                  style: t.bodyStrong.copyWith(color: c.onPrimary),
                ),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              onPressed: _busy ? null : _void,
              child: Text('Void', style: TextStyle(color: c.danger)),
            ),
          ),
        ],
      ],
    );
  }
}
