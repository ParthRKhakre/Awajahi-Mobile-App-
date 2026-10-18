import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/net/retry_token.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../books_repository.dart';
import '../models/bill_links.dart';
import '../models/books.dart';
import '../models/money_overview.dart';
import '../widgets/sheet_frame.dart';

/// Keyed by shop: null is every bill, a shop id is that shop's.
final _billsProvider = FutureProvider.autoDispose
    .family<List<VendorBill>, String?>(
      (ref, shopId) => ref.watch(booksRepositoryProvider).bills(shopId: shopId),
    );

/// Vendor bills (purchase invoices, new on the web): what the fleet owes a
/// lorry owner, a pump or a garage, and what has been paid against each.
///
/// Opened from a shop khata account with [shopId] and [shopName], it lists
/// that shop's bills and a new bill is filed under the shop.
class BillsScreen extends ConsumerStatefulWidget {
  const BillsScreen({super.key, this.shopId, this.shopName});

  final String? shopId;
  final String? shopName;

  @override
  ConsumerState<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends ConsumerState<BillsScreen> {
  bool _unpaidOnly = true;

  AutoDisposeFutureProvider<List<VendorBill>> get _bills =>
      _billsProvider(widget.shopId);

  Future<void> _add() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            BillFormScreen(shopId: widget.shopId, shopName: widget.shopName),
      ),
    );
    if (saved == true) ref.invalidate(_bills);
  }

  Future<void> _open(VendorBill b) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _BillSheet(bill: b),
    );
    if (changed == true) ref.invalidate(_bills);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final bills = ref.watch(_bills);
    final canCreate = ref
        .watch(permissionsProvider)
        .can(Res.invoices, Act.create);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          // maybePop rather than the router's pop: from a shop account this
          // screen is pushed on the Navigator, not routed.
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          widget.shopName == null
              ? 'Vendor bills'
              : 'Bills · ${widget.shopName}',
        ),
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: const Text('Add a bill'),
            )
          : null,
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.refresh(_bills.future),
        child: bills.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.5,
                child: e is ApiError && e.status == 403
                    ? const DeniedState(what: 'vendor bills')
                    : ErrorState(
                        message: "Couldn't load bills",
                        onRetry: () => ref.invalidate(_bills),
                      ),
              ),
            ],
          ),
          data: (all) {
            final rows = _unpaidOnly
                ? all.where((b) => b.canPay).toList()
                : all;
            final owed = all
                .where((b) => b.canPay)
                .fold<int>(0, (s, b) => s + b.balance.paise);
            return ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.gutter,
                Space.s2,
                Space.gutter,
                Space.s8 * 2,
              ),
              children: [
                Text(
                  owed == 0
                      ? 'Nothing owed to vendors'
                      : '${Money.fromPaise(owed).format()} to pay',
                  style: t.titleM.copyWith(color: c.text).tnum,
                ),
                const SizedBox(height: Space.s3),
                Wrap(
                  spacing: Space.s2,
                  children: [
                    ChoiceChip(
                      label: const Text('To pay'),
                      selected: _unpaidOnly,
                      onSelected: (_) => setState(() => _unpaidOnly = true),
                    ),
                    ChoiceChip(
                      label: const Text('All'),
                      selected: !_unpaidOnly,
                      onSelected: (_) => setState(() => _unpaidOnly = false),
                    ),
                  ],
                ),
                const SizedBox(height: Space.s3),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s6),
                    child: Text(
                      _unpaidOnly ? 'Every bill is paid.' : 'No bills yet.',
                      textAlign: TextAlign.center,
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                  ),
                for (final b in rows)
                  Card(
                    margin: const EdgeInsets.only(bottom: Space.s2),
                    color: c.card,
                    shape: RoundedRectangleBorder(
                      borderRadius: Radii.cardBorder,
                      side: BorderSide(color: c.border),
                    ),
                    child: InkWell(
                      borderRadius: Radii.cardBorder,
                      onTap: () => _open(b),
                      child: Padding(
                        padding: const EdgeInsets.all(Space.s4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    b.vendor,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.body.copyWith(color: c.text),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      b.category.label,
                                      if (widget.shopId == null &&
                                          b.shopId != null)
                                        'Shop khata',
                                      'Bill ${b.number}',
                                      if (b.date != null) shortDate(b.date!),
                                      if (b.truckNo != null) b.truckNo!,
                                    ].join('  ·  '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.caption.copyWith(color: c.textDim),
                                  ),
                                ],
                              ),
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  b.canPay
                                      ? b.balance.format()
                                      : b.total.format(),
                                  style: t.bodyStrong
                                      .copyWith(color: c.text)
                                      .tnum,
                                ),
                                const SizedBox(height: 3),
                                StatusPill(
                                  b.status.label,
                                  colour: b.status == BillStatus.paid
                                      ? c.success
                                      : b.status == BillStatus.cancelled
                                      ? c.textDim
                                      : c.warning,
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

/// A bill's figures and the one action the phone takes on it: pay.
class _BillSheet extends ConsumerStatefulWidget {
  const _BillSheet({required this.bill});

  final VendorBill bill;

  @override
  ConsumerState<_BillSheet> createState() => _BillSheetState();
}

class _BillSheetState extends ConsumerState<_BillSheet> {
  late final _amount = TextEditingController(text: _plain(widget.bill.balance));
  final _ref = TextEditingController();
  String _mode = 'bank_transfer';
  DateTime _date = DateTime.now();
  bool _paying = false;
  bool _busy = false;
  final _retry = RetryToken();

  /// Log the payment as an expense against the bill (create-expense), rather
  /// than only marking it paid. On whenever the role may log expenses.
  late bool _asExpense = ref
      .read(permissionsProvider)
      .can(Res.expenses, Act.create);
  late final Future<BillLinks> _links = ref
      .read(booksRepositoryProvider)
      .billLinks(widget.bill.id);

  static String _plain(Money m) {
    final r = m.paise / 100;
    return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _amount.dispose();
    _ref.dispose();
    super.dispose();
  }

  Money? get _money => Money.tryParse(_amount.text);

  bool get _ok {
    final m = _money;
    return !_busy &&
        (!_asExpense || expenseModeFor(_mode) != null) &&
        m != null &&
        m.paise > 0 &&
        m.paise <= widget.bill.balance.paise;
  }

  Future<void> _pay() async {
    if (_asExpense) return _payAsExpense();
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final rupees = _money!.paise / 100;
    final key = _retry
        .attempt(
          jsonEncode([
            rupees,
            _mode,
            _ref.text.trim(),
            _date.toIso8601String(),
          ]),
        )
        .key;
    try {
      await ref
          .read(booksRepositoryProvider)
          .payBill(
            widget.bill.id,
            amount: rupees,
            mode: _mode,
            date: _date,
            reference: _ref.text.trim(),
            idempotencyKey: key,
          );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('Paid ${_money!.format()} to ${widget.bill.vendor}.'),
        ),
      );
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was recorded.' : e.message,
          ),
        ),
      );
    }
  }

  /// create-expense has no idempotency key, so a timeout is not retried:
  /// the sheet closes and says to look before trying again.
  Future<void> _payAsExpense() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    final b = widget.bill;
    try {
      await ref
          .read(booksRepositoryProvider)
          .billToExpense(
            b.id,
            amount: _money!.paise / 100,
            mode: expenseModeFor(_mode)!,
            date: _date,
            notes: _ref.text.trim().isEmpty
                ? ''
                : 'Payment for bill ${b.number} (${b.vendor}) · '
                      'ref ${_ref.text.trim()}',
          );
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Paid ${_money!.format()} to ${b.vendor} and logged it as an '
            'expense.',
          ),
        ),
      );
      nav.pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      if (e.isTransport) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text(
              'No signal — it may or may not have gone through. Open the '
              'bill again and check what paid it before trying again.',
            ),
          ),
        );
        nav.pop(true);
        return;
      }
      setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _linkChange(Future<void> Function() call, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      await call();
      messenger.showSnackBar(SnackBar(content: Text(done)));
      nav.pop(true);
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

  Future<void> _unlink(LinkedExpense e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unlink this expense?'),
        content: Text(
          'The ${e.amount.format()} expense stays on the books; this bill '
          'just stops counting it as paid.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Unlink'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _linkChange(
      () =>
          ref.read(booksRepositoryProvider).unlinkExpense(widget.bill.id, e.id),
      'Unlinked.',
    );
  }

  Future<void> _link() async {
    final ids = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => LinkExpenseSheet(bill: widget.bill),
    );
    if (ids == null || ids.isEmpty || !mounted) return;
    await _linkChange(
      () => ref.read(booksRepositoryProvider).linkExpenses(widget.bill.id, ids),
      ids.length == 1 ? 'Expense linked.' : '${ids.length} expenses linked.',
    );
  }

  Widget _linked(BuildContext context, bool canEdit) {
    final c = context.colors;
    final t = context.text;
    return FutureBuilder<BillLinks>(
      future: _links,
      builder: (context, snap) {
        final links = snap.data;
        if (links == null) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (links.expenses.isNotEmpty) ...[
              const SizedBox(height: Space.s4),
              Text('PAID BY', style: t.eyebrow.copyWith(color: c.textMuted)),
              for (final e in links.expenses)
                ListTile(
                  key: ValueKey('linked-${e.id}'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    [?e.title, ?e.txnNo].join(' · '),
                    style: t.body.copyWith(
                      color: e.voided ? c.textDim : c.text,
                      decoration: e.voided ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  subtitle: e.date == null
                      ? null
                      : Text(
                          shortDate(e.date!),
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(e.amount.format(), style: t.bodyStrong),
                      if (canEdit)
                        IconButton(
                          tooltip: 'Unlink',
                          icon: const Icon(Icons.link_off, size: 18),
                          onPressed: _busy ? null : () => _unlink(e),
                        ),
                    ],
                  ),
                ),
            ],
            if (canEdit && widget.bill.canPay) ...[
              const SizedBox(height: Space.s2),
              TextButton.icon(
                onPressed: _busy ? null : _link,
                icon: const Icon(Icons.add_link, size: 18),
                label: const Text('Link an expense that paid it'),
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final b = widget.bill;
    final canLogExpense = ref
        .watch(permissionsProvider)
        .can(Res.expenses, Act.create);
    final canEditLinks = ref
        .watch(permissionsProvider)
        .can(Res.invoices, Act.update);
    final canPay =
        b.canPay &&
        ref.watch(permissionsProvider).can(Res.invoices, Act.update);
    final over = (_money?.paise ?? 0) > b.balance.paise;

    return SheetFrame(
      children: [
        Text(b.vendor, style: t.titleM),
        Text(
          '${b.category.label}  ·  Bill ${b.number}',
          style: t.body.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: Space.s4),
        if (b.gst.paise != 0) KeyValueLine('GST', b.gst.format()),
        KeyValueLine('Total', b.total.format(), strong: true),
        if (b.paid.paise != 0)
          KeyValueLine('Paid', '−${b.paid.format()}', colour: c.success),
        KeyValueLine(
          'To pay',
          b.balance.format(),
          strong: true,
          colour: b.balance.paise == 0 ? c.success : c.warning,
        ),
        if (b.date != null) KeyValueLine('Dated', longDate(b.date!)),
        if (b.dueDate != null) KeyValueLine('Due', longDate(b.dueDate!)),
        if (b.truckNo != null) KeyValueLine('Lorry', b.truckNo!),
        if (b.description != null) ...[
          const SizedBox(height: Space.s2),
          Text(b.description!, style: t.body.copyWith(color: c.textMuted)),
        ],
        if (!_paying) _linked(context, canEditLinks),
        if (canPay && !_paying) ...[
          const SizedBox(height: Space.s5),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => setState(() => _paying = true),
              child: Text(
                'Record a payment',
                style: t.bodyStrong.copyWith(color: c.onPrimary),
              ),
            ),
          ),
        ],
        if (_paying) ...[
          Divider(height: Space.s6, color: c.border),
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: '₹ ',
              errorText: over ? 'More than is owed on this bill' : null,
            ),
          ),
          const SizedBox(height: Space.s3),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final (wire, label) in billPaymentModes)
                if (!_asExpense || expenseModeFor(wire) != null)
                  ChoiceChip(
                    label: Text(label),
                    selected: wire == _mode,
                    onSelected: (_) => setState(() => _mode = wire),
                  ),
            ],
          ),
          if (canLogExpense)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _asExpense,
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                      _asExpense = v;
                      if (v && expenseModeFor(_mode) == null) {
                        _mode = 'bank_transfer';
                      }
                    }),
              title: const Text('Log it as an expense too'),
              subtitle: Text(
                "Filed under the bill's category, lorry and trip.",
                style: t.caption.copyWith(color: c.textMuted),
              ),
            ),
          const SizedBox(height: Space.s3),
          TextField(
            controller: _ref,
            decoration: const InputDecoration(
              labelText: 'Reference (optional)',
              hintText: 'UTR or cheque number',
            ),
          ),
          const SizedBox(height: Space.s3),
          OutlinedButton.icon(
            onPressed: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                context: context,
                initialDate: _date,
                firstDate: DateTime(now.year - 1),
                lastDate: now,
              );
              if (d != null) setState(() => _date = d);
            },
            icon: const Icon(Icons.event_outlined, size: 18),
            label: Text(longDate(_date)),
          ),
          const SizedBox(height: Space.s4),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _ok ? _pay : null,
              child: Text(
                'Record',
                style: t.bodyStrong.copyWith(color: c.onPrimary),
              ),
            ),
          ),
          const SizedBox(height: Space.s2),
          if (!_asExpense)
            Text(
              'This marks the bill paid. It does not log an expense; record '
              'the money going out in Transactions as usual.',
              style: t.caption.copyWith(color: c.textDim),
            ),
        ],
      ],
    );
  }
}

/// Add a vendor bill, optionally by photographing it first: the server's
/// LLM reads the vendor, number, dates, lorry and amounts, and the form opens
/// filled in for a person to check.
class BillFormScreen extends ConsumerStatefulWidget {
  const BillFormScreen({super.key, this.shopId, this.shopName});

  /// Files the bill under this shop khata account (`shop_id`).
  final String? shopId;
  final String? shopName;

  @override
  ConsumerState<BillFormScreen> createState() => _BillFormScreenState();
}

class _BillFormScreenState extends ConsumerState<BillFormScreen> {
  final _form = GlobalKey<FormState>();
  final _vendor = TextEditingController();
  final _number = TextEditingController();
  final _truck = TextEditingController();
  final _taxable = TextEditingController();
  final _notes = TextEditingController();
  BillCategory _category = BillCategory.truckHire;

  /// Hired-lorry trips the bill is for — `trip_ids`. Truck hire only.
  List<MarketTrip> _trips = const [];
  num _gstRate = 0;
  DateTime _date = DateTime.now();
  DateTime? _due;
  bool _reading = false;
  bool _saving = false;
  String? _readNote;
  final _retry = RetryToken();

  static const _rates = [0, 5, 12, 18, 28];

  @override
  void initState() {
    super.initState();
    if (widget.shopName case final name?) _vendor.text = name;
  }

  @override
  void dispose() {
    for (final c in [_vendor, _number, _truck, _taxable, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<File?> _shrink(File file) async {
    try {
      final dir = await getTemporaryDirectory();
      final out = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        '${dir.path}/bill_${DateTime.now().millisecondsSinceEpoch}.jpg',
        quality: 70,
        minWidth: 1600,
        minHeight: 1600,
      );
      return out == null ? file : File(out.path);
    } catch (_) {
      return file;
    }
  }

  Future<void> _read(ImageSource source) async {
    final shot = await ImagePicker().pickImage(source: source, maxWidth: 2200);
    if (shot == null || !mounted) return;
    setState(() {
      _reading = true;
      _readNote = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await _shrink(File(shot.path));
      if (file == null || !mounted) return;
      if (await file.length() > BooksRepository.maxPhotoBytes) {
        if (!mounted) return;
        setState(
          () => _readNote =
              'That photo is too large to read. Fill it in by hand.',
        );
        return;
      }
      final d = await ref.read(booksRepositoryProvider).readBill(file);
      if (!mounted) return;
      setState(() {
        if (d.vendor != null) _vendor.text = d.vendor!;
        if (d.number != null) _number.text = d.number!;
        if (d.truckNo != null) _truck.text = d.truckNo!;
        final base = d.taxable ?? d.total;
        if (base != null) _taxable.text = base.toString();
        if (d.taxable != null &&
            d.gstRate != null &&
            _rates.contains(d.gstRate)) {
          _gstRate = d.gstRate!;
        }
        if (d.description != null) _notes.text = d.description!;
        if (d.date != null) _date = d.date!;
        _due = d.dueDate;
        _category = d.category;
        _readNote = (d.confidence ?? 1) < 0.6
            ? 'Read with low confidence. Check every field.'
            : 'Read from the photo. Check it before saving.';
      });
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Fill it in by hand.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  Money? get _base => Money.tryParse(_taxable.text);

  Money get _total {
    final b = _base?.paise ?? 0;
    return Money.fromPaise((b + b * _gstRate / 100).round());
  }

  /// Asks the server whether this bill is already in. A failed check never
  /// blocks the save — it only exists to catch a slip.
  Future<bool> _notADuplicate() async {
    final number = _number.text.trim();
    if (number.isEmpty) return true;
    BillDuplicate? dup;
    try {
      dup = await ref
          .read(booksRepositoryProvider)
          .checkDuplicate(vendor: _vendor.text.trim(), number: number);
    } on ApiError {
      return true;
    }
    if (dup == null || !mounted) return true;
    final d = dup;
    final again = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Already added?'),
        content: Text(
          [
            'Bill ${d.number} from ${d.vendor} is already saved',
            if (d.date case final on?) ', dated ${longDate(on)}',
            ', for ${d.total.format()}. Saving again counts it twice.',
          ].join(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Don't save"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save anyway'),
          ),
        ],
      ),
    );
    return again == true;
  }

  Future<void> _pickTrips() async {
    final picked = await showModalBottomSheet<List<MarketTrip>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => MarketTripSheet(initial: {for (final t in _trips) t.id}),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _trips = picked;
      // Fill what the trips settle, but never over something typed.
      final hire = Money.sum(picked.map((t) => t.hireCost));
      if (_taxable.text.trim().isEmpty && hire.paise > 0) {
        _taxable.text = hire.toJson().replaceAll(RegExp(r'\.00$'), '');
      }
      final lorries = {for (final t in picked) ?t.truckNo};
      if (_truck.text.trim().isEmpty && lorries.length == 1) {
        _truck.text = lorries.single;
      }
    });
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    if (!await _notADuplicate()) {
      if (mounted) setState(() => _saving = false);
      return;
    }
    final rupees = _base!.paise / 100;
    final body = <String, dynamic>{
      'vendor_name': _vendor.text.trim(),
      'shop_id': ?widget.shopId,
      if (_number.text.trim().isNotEmpty) 'invoice_no': _number.text.trim(),
      'invoice_date': _date.toUtc().toIso8601String(),
      'due_date': ?_due?.toUtc().toIso8601String(),
      'category': _category.wire,
      if (_category == BillCategory.truckHire && _trips.isNotEmpty)
        'trip_ids': [for (final t in _trips) t.id],
      if (_truck.text.trim().isNotEmpty)
        'truck_no': _truck.text.trim().toUpperCase().replaceAll(' ', ''),
      // No line items: the server builds one from these.
      'subtotal': rupees,
      'taxable_amount': rupees,
      'gst_rate': _gstRate,
      if (_notes.text.trim().isNotEmpty) 'description': _notes.text.trim(),
    };
    try {
      await ref
          .read(booksRepositoryProvider)
          .createBill(
            body,
            idempotencyKey: _retry.attempt(jsonEncode(body)).key,
          );
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Bill from ${_vendor.text.trim()} added.')),
      );
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was saved.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Add a vendor bill'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s8,
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _reading
                        ? null
                        : () => _read(ImageSource.camera),
                    icon: const Icon(Icons.document_scanner_outlined, size: 18),
                    label: const Text('Photograph it'),
                  ),
                ),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _reading
                        ? null
                        : () => _read(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('From gallery'),
                  ),
                ),
              ],
            ),
            if (_reading) ...[
              const SizedBox(height: Space.s3),
              const LinearProgressIndicator(minHeight: 2),
              const SizedBox(height: 6),
              Text(
                'Reading the bill…',
                style: t.caption.copyWith(color: c.textDim),
              ),
            ],
            if (_readNote != null) ...[
              const SizedBox(height: Space.s3),
              Text(_readNote!, style: t.label.copyWith(color: c.warning)),
            ],
            const SizedBox(height: Space.s4),
            TextFormField(
              controller: _vendor,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Vendor'),
              validator: (v) =>
                  (v?.trim().isEmpty ?? true) ? 'Who is the bill from?' : null,
            ),
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _number,
              decoration: const InputDecoration(
                labelText: 'Bill number (optional)',
                hintText: 'Left blank, one is made up',
              ),
            ),
            const SizedBox(height: Space.s3),
            Text('What for', style: t.label.copyWith(color: c.textMuted)),
            const SizedBox(height: 9),
            Wrap(
              spacing: Space.s2,
              runSpacing: Space.s2,
              children: [
                for (final cat in BillCategory.values)
                  ChoiceChip(
                    label: Text(cat.label),
                    selected: cat == _category,
                    onSelected: (_) => setState(() => _category = cat),
                  ),
              ],
            ),
            if (_category == BillCategory.truckHire) ...[
              const SizedBox(height: Space.s2),
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickTrips,
                icon: const Icon(Icons.local_shipping_outlined, size: 18),
                label: Text(
                  _trips.isEmpty
                      ? 'Pick the hired-lorry trips (optional)'
                      : _trips.length == 1
                      ? 'For trip ${_trips.single.number ?? _trips.single.id}'
                      : 'For ${_trips.length} trips',
                ),
              ),
            ],
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _taxable,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Amount before GST',
                prefixText: '₹ ',
              ),
              validator: (v) => (Money.tryParse(v ?? '')?.paise ?? 0) > 0
                  ? null
                  : 'Enter the amount',
            ),
            const SizedBox(height: Space.s3),
            Text('GST', style: t.label.copyWith(color: c.textMuted)),
            const SizedBox(height: 9),
            Wrap(
              spacing: Space.s2,
              children: [
                for (final r in _rates)
                  ChoiceChip(
                    label: Text(r == 0 ? 'None' : '$r%'),
                    selected: r == _gstRate,
                    onSelected: (_) => setState(() => _gstRate = r),
                  ),
              ],
            ),
            if ((_base?.paise ?? 0) > 0) ...[
              const SizedBox(height: Space.s2),
              Text(
                'Total ${_total.format()}',
                style: t.bodyStrong.copyWith(color: c.text).tnum,
              ),
            ],
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _truck,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Lorry (optional)',
                hintText: 'MH40AB1234',
              ),
            ),
            const SizedBox(height: Space.s3),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final now = DateTime.now();
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _date.isAfter(now) ? now : _date,
                        firstDate: DateTime(now.year - 2),
                        lastDate: now,
                        helpText: 'Bill date',
                      );
                      if (d != null) setState(() => _date = d);
                    },
                    child: Text('Dated ${shortDate(_date)}'),
                  ),
                ),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final now = DateTime.now();
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _due ?? now,
                        firstDate: DateTime(now.year - 1),
                        lastDate: DateTime(now.year + 1),
                        helpText: 'Due by',
                      );
                      if (d != null) setState(() => _due = d);
                    },
                    child: Text(
                      _due == null
                          ? 'Due (optional)'
                          : 'Due ${shortDate(_due!)}',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _notes,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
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
            onPressed: _saving || _reading ? null : _save,
            child: Text(
              'Add bill',
              style: t.bodyStrong.copyWith(color: c.onPrimary),
            ),
          ),
        ),
      ),
    );
  }
}

/// Recent expenses that could have paid [bill], to tick and link. The same
/// vendor's come first, since that is nearly always the one.
class LinkExpenseSheet extends ConsumerStatefulWidget {
  const LinkExpenseSheet({super.key, required this.bill});

  final VendorBill bill;

  @override
  ConsumerState<LinkExpenseSheet> createState() => _LinkExpenseSheetState();
}

class _LinkExpenseSheetState extends ConsumerState<LinkExpenseSheet> {
  late final Future<List<Transaction>> _rows = ref
      .read(booksRepositoryProvider)
      .linkableExpenses();
  final _picked = <String>{};

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return FutureBuilder<List<Transaction>>(
      future: _rows,
      builder: (context, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(Space.s6),
            child: Text(
              "Couldn't load the expenses.",
              style: t.body.copyWith(color: c.textMuted),
            ),
          );
        }
        final rows = snap.data;
        if (rows == null) {
          return const Padding(
            padding: EdgeInsets.all(Space.s6),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final ordered = rankForBill(rows, widget.bill);
        final total = Money.sum(
          rows.where((r) => _picked.contains(r.id)).map((r) => r.amount),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.s4,
                0,
                Space.s4,
                Space.s2,
              ),
              child: Text(
                'Which expense paid ${widget.bill.vendor}?',
                style: t.titleM.copyWith(color: c.text),
              ),
            ),
            if (ordered.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Space.s6),
                child: Text(
                  'No recent expense is free to link. Each can pay one bill.',
                  style: t.body.copyWith(color: c.textMuted),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in ordered)
                      CheckboxListTile(
                        key: ValueKey('linkable-${r.id}'),
                        value: _picked.contains(r.id),
                        onChanged: (v) => setState(() {
                          v == true ? _picked.add(r.id) : _picked.remove(r.id);
                        }),
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(r.title),
                        subtitle: Text(
                          [
                            if (r.date case final d?) shortDate(d),
                            ?r.attachedTo,
                            ?r.txnNo,
                          ].join(' · '),
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                        secondary: Text(r.amount.format(), style: t.bodyStrong),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(Space.s4),
              child: FilledButton(
                onPressed: _picked.isEmpty
                    ? null
                    : () => Navigator.pop(context, _picked.toList()),
                child: Text(
                  _picked.isEmpty
                      ? 'Pick an expense'
                      : 'Link ${_picked.length} · ${total.format()}',
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Hired-lorry trips to put on a truck-hire bill. Returns the ticked ones.
class MarketTripSheet extends ConsumerStatefulWidget {
  const MarketTripSheet({super.key, this.initial = const {}});

  final Set<String> initial;

  @override
  ConsumerState<MarketTripSheet> createState() => _MarketTripSheetState();
}

class _MarketTripSheetState extends ConsumerState<MarketTripSheet> {
  late final Future<List<MarketTrip>> _trips = ref
      .read(booksRepositoryProvider)
      .marketTrips();
  late final _picked = {...widget.initial};

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return FutureBuilder<List<MarketTrip>>(
      future: _trips,
      builder: (context, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(Space.s6),
            child: Text(
              "Couldn't load the trips.",
              style: t.body.copyWith(color: c.textMuted),
            ),
          );
        }
        final trips = snap.data;
        if (trips == null) {
          return const Padding(
            padding: EdgeInsets.all(Space.s6),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.s4,
                0,
                Space.s4,
                Space.s2,
              ),
              child: Text(
                'Which trips is this bill for?',
                style: t.titleM.copyWith(color: c.text),
              ),
            ),
            if (trips.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Space.s6),
                child: Text(
                  'No trips on a hired lorry yet.',
                  style: t.body.copyWith(color: c.textMuted),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final trip in trips)
                      CheckboxListTile(
                        key: ValueKey('market-${trip.id}'),
                        value: _picked.contains(trip.id),
                        onChanged: (v) => setState(() {
                          v == true
                              ? _picked.add(trip.id)
                              : _picked.remove(trip.id);
                        }),
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text([?trip.number, ?trip.truckNo].join(' · ')),
                        subtitle: Text(
                          [
                            ?trip.route,
                            if (trip.date case final d?) shortDate(d),
                          ].join(' · '),
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                        secondary: trip.hireCost.isZero
                            ? null
                            : Text(trip.hireCost.format(), style: t.bodyStrong),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(Space.s4),
              child: FilledButton(
                onPressed: () => Navigator.pop(context, [
                  for (final trip in trips)
                    if (_picked.contains(trip.id)) trip,
                ]),
                child: Text(
                  _picked.isEmpty ? 'No trips' : 'Use ${_picked.length}',
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
