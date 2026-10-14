import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/net/retry_token.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../models/trip_ledger.dart';
import '../trip_controller.dart';

/// Which of the two editable trip ledgers a sheet is for.
enum TripMoneyKind {
  /// `TripCharge`: detention, halting, loading and the like, either added to
  /// the customer's bill or taken off the trip.
  charge,

  /// `SupplierPayment`: money paid to the owner of a hired lorry.
  hire,
}

/// Add, edit or delete one charge or lorry-hire payment. Pops true when
/// something changed on the server, so the caller can reload.
Future<bool> showTripMoneySheet(
  BuildContext context, {
  required String tripId,
  required TripMoneyKind kind,
  LedgerEntry? existing,
}) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        _TripMoneySheet(tripId: tripId, kind: kind, existing: existing),
  );
  return changed ?? false;
}

class _TripMoneySheet extends ConsumerStatefulWidget {
  const _TripMoneySheet({
    required this.tripId,
    required this.kind,
    this.existing,
  });

  final String tripId;
  final TripMoneyKind kind;
  final LedgerEntry? existing;

  @override
  ConsumerState<_TripMoneySheet> createState() => _TripMoneySheetState();
}

class _TripMoneySheetState extends ConsumerState<_TripMoneySheet> {
  late final Map<dynamic, dynamic> _src = widget.existing?.source ?? const {};
  late final _amount = TextEditingController(
    text: widget.existing == null ? '' : _rupees(widget.existing!.amount),
  );
  late final _notes = TextEditingController(
    text: _src['notes']?.toString() ?? '',
  );
  late final _ref = TextEditingController(
    text: _src['ref_no']?.toString() ?? '',
  );
  late String? _type = _initialType();
  late bool _onBill = _src['party_bill'] == true;
  late DateTime _date = widget.existing?.date?.toLocal() ?? DateTime.now();
  bool _busy = false;

  /// Same key while the body is unchanged, so a re-tap after a timeout is one
  /// row; a new one once anything is edited, since the server refuses a key
  /// reused with a different body.
  final _retry = RetryToken();

  bool get _isCharge => widget.kind == TripMoneyKind.charge;
  bool get _isEdit => widget.existing != null;

  List<String> get _types {
    final base = _isCharge ? chargeTypes : hirePaymentTypes;
    // A row typed on the web with a type not in this list keeps it.
    final own = _src[_isCharge ? 'expense_type' : 'payment_type']?.toString();
    return (own != null && own.isNotEmpty && !base.contains(own))
        ? [own, ...base]
        : base;
  }

  String? _initialType() {
    final own = _src[_isCharge ? 'expense_type' : 'payment_type']?.toString();
    if (own != null && own.isNotEmpty) return own;
    return _isCharge ? null : 'Cash';
  }

  static String _rupees(Money m) {
    final r = m.paise / 100;
    return r == r.roundToDouble() ? r.toInt().toString() : r.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    _ref.dispose();
    super.dispose();
  }

  Money? get _money => Money.tryParse(_amount.text);

  bool get _canSave =>
      !_busy && (_money?.paise ?? 0) > 0 && (_type?.isNotEmpty ?? false);

  Map<String, dynamic> get _body => {
    'amount': _money!.paise / 100,
    'date': _date.toUtc().toIso8601String(),
    'notes': _notes.text.trim(),
    if (_isCharge) ...{
      'expense_type': _type,
      'party_bill': _onBill,
    } else ...{
      'payment_type': _type,
      'ref_no': _ref.text.trim(),
    },
  };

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
            e.isTransport ? 'No signal. Nothing was saved.' : e.message,
          ),
        ),
      );
    }
  }

  Future<void> _save() {
    final repo = ref.read(tripRepositoryProvider);
    final id = widget.existing?.id;
    final body = _body;
    final key = _retry.attempt(jsonEncode(body)).key;
    final noun = _isCharge ? 'Charge' : 'Payment';
    if (_isCharge) {
      return _run(
        () => id == null
            ? repo.addCharge(widget.tripId, body, idempotencyKey: key)
            : repo.updateCharge(widget.tripId, id, body, idempotencyKey: key),
        _isEdit ? '$noun updated.' : '$noun added.',
      );
    }
    return _run(
      () => id == null
          ? repo.addHirePayment(widget.tripId, body, idempotencyKey: key)
          : repo.updateHirePayment(
              widget.tripId,
              id,
              body,
              idempotencyKey: key,
            ),
      _isEdit ? '$noun updated.' : '$noun recorded.',
    );
  }

  Future<void> _delete() async {
    final id = widget.existing!.id;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_isCharge ? 'Delete this charge?' : 'Delete this payment?'),
        content: const Text('It comes off the trip for everyone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final repo = ref.read(tripRepositoryProvider);
    await _run(
      () => _isCharge
          ? repo.deleteCharge(widget.tripId, id)
          : repo.deleteHirePayment(widget.tripId, id),
      _isCharge ? 'Charge deleted.' : 'Payment deleted.',
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _date.isAfter(now) ? now : _date,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
    );
    if (day != null && mounted) setState(() => _date = day);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final title = switch ((_isCharge, _isEdit)) {
      (true, false) => 'Add a charge',
      (true, true) => 'Edit charge',
      (false, false) => 'Pay the lorry owner',
      (false, true) => 'Edit payment',
    };

    return Container(
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.textMuted.withValues(alpha: 0.4),
                    borderRadius: Radii.pillBorder,
                  ),
                ),
              ),
              const SizedBox(height: Space.s5),
              Row(
                children: [
                  Expanded(child: Text(title, style: t.titleM)),
                  if (_isEdit)
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: _busy ? null : _delete,
                      icon: Icon(Icons.delete_outline, color: c.textMuted),
                    ),
                ],
              ),
              const SizedBox(height: Space.s3),
              TextField(
                controller: _amount,
                autofocus: !_isEdit,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                style: t.display.copyWith(fontSize: 32, color: c.text).tnum,
                decoration: InputDecoration(
                  prefixText: '₹ ',
                  prefixStyle: t.display.copyWith(
                    fontSize: 32,
                    color: c.textDim,
                  ),
                  hintText: '0',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              Divider(height: Space.s5, color: c.border),
              Text(
                _isCharge ? 'What for' : 'How',
                style: t.label.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 9),
              Wrap(
                spacing: Space.s2,
                runSpacing: Space.s2,
                children: [
                  for (final type in _types)
                    ChoiceChip(
                      label: Text(type),
                      selected: type == _type,
                      onSelected: (_) => setState(() => _type = type),
                    ),
                ],
              ),
              if (_isCharge) ...[
                const SizedBox(height: Space.s3),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _onBill,
                  onChanged: (v) => setState(() => _onBill = v),
                  title: const Text("Add to the customer's bill"),
                  subtitle: Text(
                    _onBill
                        ? 'The customer pays this on top of the freight.'
                        : 'Taken off the trip. The customer never sees it.',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
              ],
              const SizedBox(height: Space.s3),
              OutlinedButton.icon(
                onPressed: _pickDate,
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(longDate(_date)),
              ),
              if (!_isCharge) ...[
                const SizedBox(height: Space.s3),
                TextField(
                  controller: _ref,
                  decoration: const InputDecoration(
                    labelText: 'Reference (optional)',
                    hintText: 'UTR or cheque number',
                  ),
                ),
              ],
              const SizedBox(height: Space.s3),
              TextField(
                controller: _notes,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              const SizedBox(height: Space.s5),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _canSave ? _save : null,
                  child: _busy
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.onPrimary,
                          ),
                        )
                      : Text(
                          _isEdit ? 'Save' : (_isCharge ? 'Add' : 'Record'),
                          style: t.bodyStrong.copyWith(color: c.onPrimary),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
