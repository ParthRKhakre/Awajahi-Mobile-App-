import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../challan_controller.dart';
import '../models/challan.dart';

/// Board 30, second sheet — F1-14.
///
/// Backed by `POST /api/compliance/challan/:truckNo/pay` (BE-04), which marks
/// the challan paid and books the matching truck expense in one transaction.
///
/// Awajahi never takes the money. This only records that the user already paid
/// it on Parivahan, so the fine lands in the lorry's running costs instead of
/// vanishing.
Future<bool?> showPayChallanSheet(
  BuildContext context, {
  required TruckChallans truck,
  required Challan challan,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _PaySheet(truck: truck, challan: challan),
  );
}

/// A subset of ENUMS.PAYMENT_MODE. `fastag` and `fuel_card` are omitted
/// because you cannot settle a challan with either.
const _modes = <(String, String, IconData)>[
  ('cash', 'Cash', Icons.payments_outlined),
  ('upi', 'UPI', Icons.qr_code_2),
  ('bank', 'Bank', Icons.account_balance_outlined),
  ('cheque', 'Cheque', Icons.receipt_outlined),
];

class _PaySheet extends ConsumerStatefulWidget {
  const _PaySheet({required this.truck, required this.challan});

  final TruckChallans truck;
  final Challan challan;

  @override
  ConsumerState<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends ConsumerState<_PaySheet> {
  String _mode = 'cash';
  DateTime _paidOn = DateTime.now();
  bool _busy = false;
  String? _error;

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _paidOn,
      // A challan cannot have been paid before it was issued, and not in the
      // future either.
      firstDate: widget.challan.date ?? DateTime(now.year - 2),
      lastDate: now,
    );
    if (picked != null) setState(() => _paidOn = picked);
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final err = await ref
        .read(challanControllerProvider.notifier)
        .payChallan(
          truckNo: widget.truck.truckNo,
          challan: widget.challan,
          paymentMode: _mode,
          paidOn: _paidOn,
        );

    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _error = err.message;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final online = ref.watch(isOnlineProvider);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s4,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Did you pay it?', style: t.titleM.copyWith(color: c.text)),
              const SizedBox(height: 6),
              Text(
                "Recording it puts the ${widget.challan.amount.format()} into "
                "this lorry's running costs, where it belongs.",
                style: t.body.copyWith(color: c.textMuted, height: 1.55),
              ),
              const SizedBox(height: Space.s4 + 2),

              Container(
                padding: const EdgeInsets.all(Space.s4),
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: Radii.cardBorder,
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  children: [
                    _Row(
                      label: 'Category',
                      value: 'Challan / Fine',
                      leading: Icons.receipt_long_outlined,
                    ),
                    _Row(label: 'Lorry', value: widget.truck.truckNo),
                    _Row(
                      label: 'Amount',
                      value: widget.challan.amount.format(),
                    ),
                    _Row(
                      label: 'Date paid',
                      value: longDate(_paidOn),
                      onTap: _busy ? null : _pickDate,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: Space.s4 + 2),
              Text('Paid by', style: t.label.copyWith(color: c.textMuted)),
              const SizedBox(height: Space.s2 + 2),
              Wrap(
                spacing: Space.s2,
                runSpacing: Space.s2,
                children: [
                  for (final (value, label, icon) in _modes)
                    _ModeChip(
                      label: label,
                      icon: icon,
                      selected: _mode == value,
                      onTap: _busy ? null : () => setState(() => _mode = value),
                    ),
                ],
              ),

              if (!online) ...[
                const SizedBox(height: Space.s4 + 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Icon(Icons.wifi_off, size: 16, color: c.textDim),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        "You're offline. This will be queued and sent when you "
                        'have signal.',
                        style: t.caption.copyWith(
                          color: c.textMuted,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              if (_error != null) ...[
                const SizedBox(height: Space.s3),
                Text(_error!, style: t.label.copyWith(color: c.danger)),
              ],

              const SizedBox(height: Space.s5),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: c.onPrimary,
                        ),
                      )
                    : Text(
                        'Mark paid and log ${widget.challan.amount.format()}',
                      ),
              ),
              const SizedBox(height: Space.s2 + 2),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: Text(
                  'Not yet',
                  style: t.label.copyWith(color: c.textMuted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeChip extends StatelessWidget {
  const _ModeChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = selected ? c.primary : c.textMuted;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2),
        decoration: BoxDecoration(
          color: selected ? c.tint(c.primary) : Colors.transparent,
          borderRadius: Radii.pillBorder,
          border: Border.all(
            color: selected ? c.primary.withValues(alpha: 0.45) : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 7),
            Text(
              label,
              style: context.text.label.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.value,
    this.leading,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s2 - 1),
        child: Row(
          children: [
            if (leading != null) ...[
              Icon(leading, size: 16, color: c.primary),
              const SizedBox(width: Space.s2),
            ],
            Text(label, style: t.label.copyWith(color: c.textMuted)),
            const Spacer(),
            Text(value, style: t.label.copyWith(color: c.text).tnum),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.edit_calendar_outlined, size: 15, color: c.textDim),
            ],
          ],
        ),
      ),
    );
  }
}
