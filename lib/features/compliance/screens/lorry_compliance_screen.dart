import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../challan/challan_controller.dart';
import '../compliance_controller.dart';
import '../compliance_share_controller.dart';
import '../models/compliance.dart';
import '../widgets/compliance_bits.dart';

/// Board 32 — F2-03, F2-04, F2-05.
///
/// Everything here reads from the cached fleet payload, so it opens instantly
/// and works with no connection. The only network call on the screen is the
/// RC re-sync, which costs a paid lookup and says so.
class LorryComplianceScreen extends ConsumerWidget {
  const LorryComplianceScreen({super.key, required this.truckNo});

  final String truckNo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final truck = ref.watch(truckComplianceProvider(truckNo));
    final saving = ref
        .watch(complianceControllerProvider)
        .saving
        .contains(truckNo);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(truckNo, style: t.plate.copyWith(fontSize: 16)),
        actions: [
          // Absent rather than disabled for a role that may not publish — and
          // absent for an outside party whatever their grants say. See
          // `canShareCompliance`.
          if (ref.watch(canShareComplianceProvider))
            IconButton(
              tooltip: 'Share these papers',
              icon: const Icon(Icons.ios_share),
              onPressed: () => context.push(
                '/compliance/${Uri.encodeComponent(truckNo)}/share',
              ),
            ),
          IconButton(
            tooltip: 'Reminders',
            icon: const Icon(Icons.notifications_none),
            onPressed: () => context.push(
              '/compliance/${Uri.encodeComponent(truckNo)}/reminders',
            ),
          ),
        ],
      ),
      body: truck == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.gutter,
                0,
                Space.gutter,
                Space.s8,
              ),
              children: [
                if (truck.blacklisted) ...[
                  BlacklistCard(reasons: truck.blacklistReasons),
                  const SizedBox(height: Space.s3),
                ],
                _sectionHead(
                  context,
                  'Validity',
                  truck.neverSynced
                      ? 'Never synced'
                      : 'Synced ${relativePhrase(truck.lastApiCheck!)}',
                ),
                Container(
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: Radii.cardBorder,
                    border: Border.all(color: c.border),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2),
                  child: Column(
                    children: [
                      for (var i = 0; i < truck.dates.length; i++) ...[
                        _DateRow(truckNo: truckNo, entry: truck.dates[i]),
                        if (i != truck.dates.length - 1)
                          Divider(height: 1, color: c.border),
                      ],
                    ],
                  ),
                ),
                if (_hasPolicy(truck)) ...[
                  _sectionHead(context, 'Policy & permit', null),
                  Container(
                    padding: const EdgeInsets.all(Space.s4),
                    decoration: BoxDecoration(
                      color: c.card,
                      borderRadius: Radii.cardBorder,
                      border: Border.all(color: c.border),
                    ),
                    child: Column(
                      children: [
                        if (truck.insurerName != null)
                          _kv(context, 'Insurer', truck.insurerName!),
                        if (truck.policyNumber != null)
                          _kv(context, 'Policy no.', truck.policyNumber!),
                        if (truck.permitNumber != null)
                          _kv(context, 'Permit no.', truck.permitNumber!),
                        if (truck.permitType != null)
                          _kv(context, 'Permit type', truck.permitType!),
                        if (truck.nationalPermitNumber != null)
                          _kv(
                            context,
                            'National permit',
                            truck.nationalPermitNumber!,
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
      bottomNavigationBar: truck == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  0,
                  Space.gutter,
                  Space.s3,
                ),
                child: OutlinedButton.icon(
                  onPressed: saving || truck.checkFrozen
                      ? null
                      : () => _rcSync(context, ref, truck),
                  icon: saving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.textMuted,
                          ),
                        )
                      : const Icon(Icons.sync, size: 18),
                  label: Text(
                    truck.checkFrozen
                        ? 'Sync cap reached for this lorry'
                        : 'Re-sync from RC',
                  ),
                ),
              ),
            ),
    );
  }

  static bool _hasPolicy(TruckCompliance t) =>
      t.insurerName != null ||
      t.policyNumber != null ||
      t.permitNumber != null ||
      t.permitType != null ||
      t.nationalPermitNumber != null;

  static Widget _sectionHead(BuildContext context, String title, String? note) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, Space.s5, 0, Space.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(title, style: t.titleM.copyWith(color: c.text)),
          const Spacer(),
          if (note != null)
            Text(note, style: t.caption.copyWith(color: c.textDim)),
        ],
      ),
    );
  }

  static Widget _kv(BuildContext context, String k, String v) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3 - 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(width: Space.s4),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: t.label.copyWith(color: c.text).tnum,
            ),
          ),
        ],
      ),
    );
  }

  /// A paid provider call, so it confirms first — and it is the same endpoint
  /// the challan feature uses, reached through that controller so the two
  /// screens share one in-flight state.
  Future<void> _rcSync(
    BuildContext context,
    WidgetRef ref,
    TruckCompliance truck,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _PaidLookupSheet(truck: truck),
    );
    if (ok != true) return;

    final err = await ref
        .read(challanControllerProvider.notifier)
        .rcSync(truckNo);
    if (!context.mounted) return;
    await ref
        .read(complianceControllerProvider.notifier)
        .refresh(background: true);
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err.message)));
    }
  }
}

class _PaidLookupSheet extends StatelessWidget {
  const _PaidLookupSheet({required this.truck});

  final TruckCompliance truck;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final left = 5 - truck.apiCheckCount;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Re-sync from the RC?',
              style: t.titleM.copyWith(color: c.text),
            ),
            const SizedBox(height: 6),
            Text(
              'This refetches all six dates for ${truck.truckNo} straight from '
              'the RTO, and overwrites anything typed in by hand.',
              style: t.body.copyWith(color: c.textMuted, height: 1.55),
            ),
            const SizedBox(height: Space.s4),
            Container(
              padding: const EdgeInsets.all(Space.s3),
              decoration: BoxDecoration(
                color: c.tint(c.warning),
                borderRadius: Radii.controlBorder,
                border: Border.all(color: c.warning.withValues(alpha: 0.30)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: c.warning),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      left > 0
                          ? 'Costs one paid lookup. $left of 5 left for this '
                                'lorry, for its lifetime.'
                          : 'This lorry has used all 5 of its lifetime lookups.',
                      style: t.caption.copyWith(color: c.warning, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s5),
            FilledButton(
              onPressed: left > 0
                  ? () => Navigator.of(context).pop(true)
                  : null,
              child: const Text('Re-sync'),
            ),
            const SizedBox(height: Space.s2 + 2),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(
                'Cancel',
                style: t.label.copyWith(color: c.textMuted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateRow extends ConsumerWidget {
  const _DateRow({required this.truckNo, required this.entry});

  final String truckNo;
  final ComplianceDate entry;

  static const _icons = {
    ComplianceDoc.rc: Icons.description_outlined,
    ComplianceDoc.insurance: Icons.verified_user_outlined,
    ComplianceDoc.roadTax: Icons.payments_outlined,
    ComplianceDoc.puc: Icons.eco_outlined,
    ComplianceDoc.permit: Icons.badge_outlined,
    ComplianceDoc.nationalPermit: Icons.public_outlined,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final colour = expiryColour(context, entry.state);
    final days = entry.daysLeft;

    return InkWell(
      onTap: () => _edit(context, ref),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s3),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: c.tint(entry.isRecorded ? colour : c.textMuted),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                _icons[entry.doc],
                size: 18,
                color: entry.isRecorded ? colour : c.textDim,
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.doc.label,
                    style: t.bodyStrong.copyWith(
                      color: entry.isRecorded ? c.text : c.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (entry.isRecorded)
                    Row(
                      children: [
                        Text(
                          longDate(entry.date!),
                          style: t.caption.copyWith(color: c.textDim).tnum,
                        ),
                        const SizedBox(width: 6),
                        SourceChip(source: entry.source),
                      ],
                    )
                  else
                    Text(
                      'Not on record',
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                ],
              ),
            ),
            const SizedBox(width: Space.s2),
            if (!entry.isRecorded)
              Text(
                'Add',
                style: t.label.copyWith(
                  color: c.primary,
                  fontWeight: FontWeight.w600,
                ),
              )
            else if (entry.isExpired)
              Container(
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: c.tint(c.danger),
                  borderRadius: Radii.pillBorder,
                ),
                alignment: Alignment.center,
                child: Text(
                  'Expired',
                  style: t.caption.copyWith(
                    color: c.danger,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else
              // Days-remaining beats a bare date under a year: "96 days" is
              // actionable, "30 Nov 2026" needs arithmetic. The absolute date
              // is on the line above, so both are available.
              Text('$days days', style: t.caption.copyWith(color: colour).tnum),
          ],
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _DateSheet(entry: entry),
    );
    if (picked == null || !context.mounted) return;

    final err = await ref
        .read(complianceControllerProvider.notifier)
        .saveDate(truckNo, entry.doc, picked);
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          err == null
              ? '${entry.doc.label} updated to ${shortDate(picked)}.'
              : err.message,
        ),
      ),
    );
  }
}

/// Board 33 — F2-04.
class _DateSheet extends StatefulWidget {
  const _DateSheet({required this.entry});

  final ComplianceDate entry;

  @override
  State<_DateSheet> createState() => _DateSheetState();
}

class _DateSheetState extends State<_DateSheet> {
  late DateTime _date =
      widget.entry.date ?? DateTime.now().add(const Duration(days: 365));

  Future<void> _pick() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 20),
    );
    if (picked != null) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final now = DateTime.now();

    // Road tax and permits renew in fixed terms, and typing a date five years
    // out on a phone keypad is miserable.
    Widget quick(String label, Duration d) => GestureDetector(
      onTap: () => setState(
        () => _date = DateTime(now.year, now.month + (d.inDays ~/ 30), now.day),
      ),
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: Radii.pillBorder,
          border: Border.all(color: c.border),
        ),
        alignment: Alignment.center,
        child: Text(label, style: t.label.copyWith(color: c.textMuted)),
      ),
    );

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.entry.doc.label} valid until',
              style: t.titleM.copyWith(color: c.text),
            ),
            const SizedBox(height: 6),
            Text(
              'From the paperwork or the RC book.',
              style: t.body.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: Space.s5),
            InkWell(
              onTap: _pick,
              borderRadius: Radii.controlBorder,
              child: Container(
                height: Space.touch,
                padding: const EdgeInsets.symmetric(horizontal: Space.s3),
                decoration: BoxDecoration(
                  color: c.isLight ? c.surface2 : c.surface1,
                  borderRadius: Radii.controlBorder,
                  border: Border.all(color: c.primary, width: 1.6),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.calendar_today_outlined,
                      size: 18,
                      color: c.primary,
                    ),
                    const SizedBox(width: Space.s2),
                    Text(
                      longDate(_date),
                      style: t.body.copyWith(color: c.text).tnum,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.s4),
            Row(
              children: [
                quick('+6 months', const Duration(days: 182)),
                const SizedBox(width: Space.s2),
                quick('+1 year', const Duration(days: 365)),
                const SizedBox(width: Space.s2),
                quick('+5 years', const Duration(days: 1825)),
              ],
            ),
            const SizedBox(height: Space.s4 + 2),
            Container(
              padding: const EdgeInsets.all(Space.s3),
              decoration: BoxDecoration(
                color: c.tint(c.warning),
                borderRadius: Radii.controlBorder,
                border: Border.all(color: c.warning.withValues(alpha: 0.30)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: c.warning),
                  const SizedBox(width: 9),
                  Expanded(
                    // buildRCPatch sets sources.<field> = 'API' on every sync,
                    // so a typed value really is replaced. Saying so prevents
                    // the "I fixed that and it changed back" support call.
                    child: Text(
                      "This replaces the RTO's value and will be marked typed "
                      'in. The next RC sync will overwrite it.',
                      style: t.caption.copyWith(color: c.warning, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s5),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_date),
              child: const Text('Save date'),
            ),
            const SizedBox(height: Space.s2 + 2),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                'Cancel',
                style: t.label.copyWith(color: c.textMuted),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
