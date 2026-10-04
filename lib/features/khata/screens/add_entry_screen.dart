import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../khata_controller.dart';
import '../models/shop.dart';

/// Add a line to a shop's account.
///
/// Two kinds, one form. The kind is the first control because everything under
/// it reads differently depending on the answer — and because the server has no
/// "kind" field at all: it infers from which of `credit` and `payment` is above
/// zero, and throws a raw `Error` if that is not exactly one of them. The
/// segmented control is what guarantees it.
class AddEntryScreen extends ConsumerStatefulWidget {
  const AddEntryScreen({super.key, required this.shopId});

  final String shopId;

  @override
  ConsumerState<AddEntryScreen> createState() => _AddEntryScreenState();
}

class _AddEntryScreenState extends ConsumerState<AddEntryScreen> {
  EntryKind _kind = EntryKind.credit;
  ShopPaymentMode _mode = ShopPaymentMode.cash;
  DateTime _date = DateTime.now();

  final _amount = TextEditingController();
  final _reason = TextEditingController();
  final _lorry = TextEditingController();
  final _reference = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    _lorry.dispose();
    _reference.dispose();
    super.dispose();
  }

  Money? get _parsedAmount {
    final raw = _amount.text.trim();
    if (raw.isEmpty) return null;
    return Money.tryParse(raw);
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 2),
      // No future-dating. A khata line records something that has happened.
      lastDate: now,
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _save() async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.of(context);
    final amount = _parsedAmount;

    if (amount == null || amount.paise <= 0) {
      // The server cannot say this: its check throws rather than answering,
      // so a zero would come back as a server fault with no message worth
      // showing.
      messenger.showSnackBar(
        const SnackBar(content: Text('Enter an amount above zero.')),
      );
      return;
    }

    setState(() => _saving = true);
    final draft = ShopEntryDraft(
      kind: _kind,
      amount: amount,
      reason: _reason.text,
      date: _date,
      lorryNumber: _kind == EntryKind.payment ? _lorry.text : null,
      paymentMode: _kind == EntryKind.payment ? _mode : null,
      referenceNo: _kind == EntryKind.payment ? _reference.text : null,
    );

    try {
      await ref.read(khataRepositoryProvider).postEntry(widget.shopId, draft);
      if (!mounted) return;
      ref.read(shopLedgerProvider(widget.shopId).notifier).refresh(
        background: true,
      );
      ref.read(shopsProvider.notifier).refresh(background: true);
      messenger.showSnackBar(
        SnackBar(content: Text('${draft.outboxLabel} recorded.')),
      );
      context.pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final isPayment = _kind == EntryKind.payment;

    InputDecoration field(String hint, {String? prefix}) => InputDecoration(
      hintText: hint,
      prefixText: prefix,
      isDense: true,
      filled: true,
      fillColor: c.surface2,
      border: const OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide.none,
      ),
    );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Add entry'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s4,
          Space.gutter,
          Space.s6,
        ),
        children: [
          _KindPicker(
            kind: _kind,
            onChanged: (k) => setState(() => _kind = k),
          ),
          const SizedBox(height: Space.s4),

          Text('Amount', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            onChanged: (_) => setState(() {}),
            style: t.titleM.copyWith(color: c.text).tnum,
            decoration: field('0', prefix: '₹ '),
          ),
          const SizedBox(height: Space.s4),

          Text(
            isPayment ? 'What for' : 'What you took',
            style: t.eyebrow.copyWith(color: c.textDim),
          ),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _reason,
            textCapitalization: TextCapitalization.sentences,
            decoration: field(
              isPayment ? 'Weekly settlement' : 'Diesel, tyre, food',
            ),
          ),
          const SizedBox(height: Space.s4),

          _DateRow(date: _date, onTap: _pickDate),

          if (isPayment) ...[
            const SizedBox(height: Space.s4),
            Text('How you paid', style: t.eyebrow.copyWith(color: c.textDim)),
            const SizedBox(height: Space.s2),
            Wrap(
              spacing: Space.s2,
              runSpacing: Space.s2,
              children: [
                for (final m in ShopPaymentMode.values)
                  _ModeChip(
                    mode: m,
                    selected: _mode == m,
                    onTap: () => setState(() => _mode = m),
                  ),
              ],
            ),
            const SizedBox(height: Space.s4),
            TextField(
              controller: _reference,
              textCapitalization: TextCapitalization.characters,
              decoration: field('Reference number (optional)'),
            ),
            const SizedBox(height: Space.s4),

            Text(
              'Against a lorry',
              style: t.eyebrow.copyWith(color: c.textDim),
            ),
            const SizedBox(height: Space.s2),
            TextField(
              controller: _lorry,
              textCapitalization: TextCapitalization.characters,
              onChanged: (_) => setState(() {}),
              decoration: field('MH12AB1234 (optional)'),
            ),
            const SizedBox(height: Space.s2),
            _LorryWarning(active: _lorry.text.trim().isNotEmpty),
          ],

          const SizedBox(height: Space.s6),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      _kind == EntryKind.credit
                          ? 'Record what you took'
                          : 'Record the payment',
                    ),
            ),
          ),
          const SizedBox(height: Space.s3),
          Text(
            'Saved on the phone and sent when you have signal.',
            style: t.caption.copyWith(color: c.textDim),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}

/// The kind of line, and what it does to the balance said out loud.
class _KindPicker extends StatelessWidget {
  const _KindPicker({required this.kind, required this.onChanged});

  final EntryKind kind;
  final ValueChanged<EntryKind> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget option(EntryKind k) {
      final isOn = k == kind;
      final colour = k == EntryKind.credit ? c.warning : c.success;
      return Expanded(
        child: InkWell(
          onTap: () => onChanged(k),
          borderRadius: Radii.controlBorder,
          child: Container(
            padding: const EdgeInsets.symmetric(
              vertical: Space.s3,
              horizontal: Space.s2,
            ),
            decoration: BoxDecoration(
              color: isOn ? c.tint(colour) : c.surface2,
              borderRadius: Radii.controlBorder,
              border: Border.all(
                color: isOn ? colour : c.border,
                width: isOn ? 1.5 : 1,
              ),
            ),
            child: Column(
              children: [
                Text(
                  k.label,
                  textAlign: TextAlign.center,
                  style: t.bodyStrong.copyWith(
                    color: isOn ? colour : c.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  k == EntryKind.credit
                      ? 'Adds to what you owe'
                      : 'Reduces what you owe',
                  textAlign: TextAlign.center,
                  style: t.caption.copyWith(color: c.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        option(EntryKind.credit),
        const SizedBox(width: Space.s2),
        option(EntryKind.payment),
      ],
    );
  }
}

class _DateRow extends StatelessWidget {
  const _DateRow({required this.date, required this.onTap});

  final DateTime date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return InkWell(
      onTap: onTap,
      borderRadius: Radii.controlBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s3 + 2),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: Radii.controlBorder,
        ),
        child: Row(
          children: [
            Icon(Icons.event, size: 18, color: c.textMuted),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Text(
                longDate(date),
                style: t.body.copyWith(color: c.text),
              ),
            ),
            Icon(Icons.chevron_right, size: 20, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final ShopPaymentMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: Radii.pillBorder,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.s3,
          vertical: 7,
        ),
        decoration: BoxDecoration(
          color: selected ? c.tint(c.primary) : c.surface2,
          borderRadius: Radii.pillBorder,
          border: Border.all(
            color: selected ? c.primary : c.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              mode.label,
              style: context.text.caption.copyWith(
                color: selected ? c.primary : c.textMuted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the lorry field really does.
///
/// It is not a note. `postTransaction` mirrors a payment carrying a
/// `lorry_number` into an `Expense` against that truck — fire and forget, no
/// rollback, no report — so an owner who does not know that will find a truck
/// expense they did not type and assume something is double-counting.
///
/// The wording hedges on purpose: the mirror only happens if a truck with that
/// plate exists, and the app cannot see whether one does.
class _LorryWarning extends StatelessWidget {
  const _LorryWarning({required this.active});

  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = active ? c.info : c.textDim;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 14, color: colour),
        const SizedBox(width: Space.s2),
        Expanded(
          child: Text(
            active
                ? 'This payment will also be booked as a truck expense against '
                      'that lorry, if the plate matches one in your fleet.'
                : 'Naming a lorry also books this payment as a truck expense '
                      'against it.',
            style: t.caption.copyWith(color: colour, height: 1.4),
          ),
        ),
      ],
    );
  }
}
