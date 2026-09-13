import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/challan.dart';
import 'pay_challan_sheet.dart';

/// Board 26 — F1-04, F1-13.
///
/// The official portal. Challans are settled here and nowhere else; the app
/// links out and never looks like it takes the money.
const _parivahanUrl = 'https://echallan.parivahan.gov.in/index/accused-challan';

Future<void> showChallanDetail(
  BuildContext context, {
  required TruckChallans truck,
  required Challan challan,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ChallanDetailSheet(truck: truck, challan: challan),
  );
}

class _ChallanDetailSheet extends StatelessWidget {
  const _ChallanDetailSheet({required this.truck, required this.challan});

  final TruckChallans truck;
  final Challan challan;

  Future<void> _openParivahan(BuildContext context) async {
    final number = challan.number;
    if (number != null) {
      await Clipboard.setData(ClipboardData(text: number));
    }

    // `payment_url` is frequently absent from the provider record, so the
    // fallback is the portal's own search page with the challan number already
    // on the clipboard — pasting 15 digits on a phone is otherwise miserable.
    final target = challan.paymentUrl ?? _parivahanUrl;
    final uri = Uri.tryParse(target);

    var opened = false;
    if (uri != null) {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    }

    if (!context.mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          opened
              ? (number == null
                    ? 'Opened Parivahan.'
                    : 'Opened Parivahan. Challan number copied.')
              : "Couldn't open Parivahan. The challan number is on your clipboard.",
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final unpaid = challan.isUnpaid;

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
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _StatusBadge(unpaid: unpaid, label: challan.status),
                  const Spacer(),
                  if ((challan.state ?? '').isNotEmpty)
                    Text(
                      challan.state!,
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                ],
              ),
              const SizedBox(height: Space.s2),
              Text(
                challan.offence ?? 'Offence not recorded',
                style: t.titleM.copyWith(
                  color: challan.offence == null ? c.textDim : c.text,
                ),
              ),
              const SizedBox(height: Space.s2),
              Text(
                challan.amount.format(),
                style: t.display.copyWith(color: c.text).tnum,
              ),
              const SizedBox(height: Space.s4),

              Container(
                padding: const EdgeInsets.all(Space.s4),
                decoration: BoxDecoration(
                  color: c.bg,
                  borderRadius: Radii.cardBorder,
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  children: [
                    if (challan.number != null)
                      _Row(label: 'Challan number', value: challan.number!),
                    if (challan.date != null)
                      _Row(label: 'Issued', value: longDate(challan.date!)),
                    _Row(label: 'Lorry', value: truck.truckNo),
                    if ((truck.model ?? '').isNotEmpty)
                      _Row(label: 'Model', value: truck.model!),
                    if (truck.lastChecked != null)
                      _Row(
                        label: 'Last checked',
                        value: relative(truck.lastChecked!),
                      ),
                  ],
                ),
              ),

              // `challans[]` is Schema.Types.Mixed — fields appear and vanish
              // between provider releases. Saying what is missing beats
              // rendering a confident blank row.
              if (challan.number == null || challan.date == null) ...[
                const SizedBox(height: Space.s3 + 2),
                _Note(
                  icon: Icons.help_outline,
                  text:
                      "The provider's record for this challan is incomplete. "
                      'Check the Parivahan page for the full details.',
                ),
              ],

              const SizedBox(height: Space.s3 + 2),
              _Note(
                icon: Icons.gavel_outlined,
                text:
                    "Court status isn't part of the provider's record. "
                    'Check Parivahan if this one has gone to court.',
              ),

              const SizedBox(height: Space.s5 - 2),
              if (unpaid)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _openParivahan(context),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('Pay on Parivahan'),
                  ),
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _openParivahan(context),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text('View on Parivahan'),
                  ),
                ),

              // Logging a challan as paid books a truck expense in the same
              // transaction (BE-04), so the gate is `expenses:create` and not
              // anything about challans. A role that may look a fine up is not
              // thereby a role that may write to the lorry's running costs.
              //
              // A Consumer rather than converting the sheet: this is the only
              // control on it that asks a permission question.
              if (unpaid)
                Consumer(
                  builder: (context, ref, _) {
                    final access = ref.watch(accessProvider);
                    if (!access.can(Res.expenses, Act.create)) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: Space.s2 + 2),
                      child: SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () => _logAsPaid(context),
                          icon: const Icon(
                            Icons.receipt_long_outlined,
                            size: 18,
                          ),
                          label: const Text('Already paid — log it'),
                        ),
                      ),
                    );
                  },
                ),
              const SizedBox(height: Space.s2),
            ],
          ),
        ),
      ),
    );
  }

  /// F1-14 — hands off to the pay sheet, which queues
  /// `POST /compliance/challan/:truckNo/pay` (BE-04) through the outbox.
  ///
  /// This detail sheet closes first so the confirmation is not stacked two
  /// sheets deep, and the messenger is captured before the await because the
  /// context this widget is built in goes away with it.
  Future<void> _logAsPaid(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final rootContext = navigator.context;

    navigator.pop();

    final logged = await showPayChallanSheet(
      rootContext,
      truck: truck,
      challan: challan,
    );

    if (logged != true) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Logged ${challan.amount.format()} against ${truck.truckNo}.',
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.unpaid, this.label});

  final bool unpaid;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = unpaid ? c.danger : c.success;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: c.tint(fg),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            // The provider's own word where we have it — "Disposed" is not the
            // same as "Paid" and should not be flattened into it.
            (label ?? '').trim().isEmpty
                ? (unpaid ? 'Unpaid' : 'Paid')
                : label!.trim(),
            style: context.text.caption.copyWith(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2 + 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(width: Space.s4),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: t.label.copyWith(color: c.text).tnum,
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 16, color: c.textDim),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: context.text.caption.copyWith(
              color: c.textMuted,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}
