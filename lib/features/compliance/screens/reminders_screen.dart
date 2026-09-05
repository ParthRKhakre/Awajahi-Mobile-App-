import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../compliance_controller.dart';

/// Board 34 — F2-06, F2-07.
///
/// The fields already exist on `Truck.data` (`next_emi_date`,
/// `next_emi_repetition`, `next_emi_custom_days`, and the same three for
/// service), so nothing is needed server-side. These are the owner's own
/// reminders: no provider call, nothing syncs them, nothing overwrites them.
class RemindersScreen extends ConsumerStatefulWidget {
  const RemindersScreen({super.key, required this.truckNo});

  final String truckNo;

  @override
  ConsumerState<RemindersScreen> createState() => _RemindersScreenState();
}

/// `ENUMS.REPETITION` is Daily / Weekly / Monthly / Yearly / Custom / None.
///
/// **Daily is deliberately absent.** Nobody services a lorry daily or pays an
/// EMI daily, and offering it invites a mis-tap that generates 365
/// notifications. It stays valid in the API for anything that needs it.
const _repetitions = ['Weekly', 'Monthly', 'Yearly', 'Custom', 'None'];

class _RemindersScreenState extends ConsumerState<RemindersScreen> {
  DateTime? _emiDate;
  String _emiRep = 'Monthly';
  final _emiDays = TextEditingController();

  DateTime? _serviceDate;
  String _serviceRep = 'Custom';
  final _serviceDays = TextEditingController(text: '90');

  bool _loaded = false;
  bool _busy = false;

  @override
  void dispose() {
    _emiDays.dispose();
    _serviceDays.dispose();
    super.dispose();
  }

  void _hydrate() {
    if (_loaded) return;
    final t = ref.read(truckComplianceProvider(widget.truckNo));
    if (t == null) return;
    _loaded = true;
    _emiDate = t.nextEmiDate;
    _emiRep = _repetitions.contains(t.emiRepetition)
        ? t.emiRepetition!
        : 'Monthly';
    if (t.emiCustomDays != null) _emiDays.text = '${t.emiCustomDays}';
    _serviceDate = t.nextServiceDate;
    _serviceRep = _repetitions.contains(t.serviceRepetition)
        ? t.serviceRepetition!
        : 'Custom';
    if (t.serviceCustomDays != null) {
      _serviceDays.text = '${t.serviceCustomDays}';
    }
  }

  Future<DateTime?> _pick(DateTime? current) {
    final now = DateTime.now();
    return showDatePicker(
      context: context,
      initialDate: current ?? now.add(const Duration(days: 30)),
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: DateTime(now.year + 10),
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);

    final err = await ref
        .read(complianceControllerProvider.notifier)
        .saveReminders(
          widget.truckNo,
          emiDate: _emiDate,
          emiRepetition: _emiRep,
          emiCustomDays: _emiRep == 'Custom'
              ? int.tryParse(_emiDays.text.trim())
              : null,
          serviceDate: _serviceDate,
          serviceRepetition: _serviceRep,
          serviceCustomDays: _serviceRep == 'Custom'
              ? int.tryParse(_serviceDays.text.trim())
              : null,
        );

    if (!mounted) return;
    setState(() => _busy = false);
    messenger.showSnackBar(
      SnackBar(content: Text(err == null ? 'Reminders saved.' : err.message)),
    );
    if (err == null) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    _hydrate();
    final c = context.colors;
    final t = context.text;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Reminders'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8 * 2,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, Space.s3 + 2),
            child: Text.rich(
              TextSpan(
                style: t.caption.copyWith(color: c.textMuted, height: 1.5),
                children: [
                  const TextSpan(text: 'For '),
                  TextSpan(
                    text: widget.truckNo,
                    style: t.plate.copyWith(color: c.text, fontSize: 12),
                  ),
                  const TextSpan(
                    text:
                        ". These are yours, not the RTO's — nothing syncs them.",
                  ),
                ],
              ),
            ),
          ),
          _Block(
            icon: Icons.payments_outlined,
            accent: c.secondary,
            title: 'Loan EMI',
            subtitle: 'Next payment due',
            date: _emiDate,
            onPickDate: () async {
              final d = await _pick(_emiDate);
              if (d != null) setState(() => _emiDate = d);
            },
            repetition: _emiRep,
            onRepetition: (v) => setState(() => _emiRep = v),
            customDays: _emiDays,
            footnote: 'Reminds you 3 days before, then on the day',
          ),
          const SizedBox(height: Space.s3 + 2),
          _Block(
            icon: Icons.build_outlined,
            accent: const Color(0xFFA78BFA),
            title: 'Service',
            subtitle: 'Next due',
            date: _serviceDate,
            onPickDate: () async {
              final d = await _pick(_serviceDate);
              if (d != null) setState(() => _serviceDate = d);
            },
            repetition: _serviceRep,
            onRepetition: (v) => setState(() => _serviceRep = v),
            customDays: _serviceDays,
            customHelper:
                'Most fleets service on distance, not date — pick the interval '
                'that matches your run.',
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s3,
          ),
          child: FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: c.onPrimary,
                    ),
                  )
                : const Text('Save reminders'),
          ),
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.date,
    required this.onPickDate,
    required this.repetition,
    required this.onRepetition,
    required this.customDays,
    this.footnote,
    this.customHelper,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final DateTime? date;
  final VoidCallback onPickDate;
  final String repetition;
  final ValueChanged<String> onRepetition;
  final TextEditingController customDays;
  final String? footnote;
  final String? customHelper;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 20, color: accent),
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.bodyStrong.copyWith(color: c.text)),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.s4),
          InkWell(
            onTap: onPickDate,
            borderRadius: Radii.controlBorder,
            child: Container(
              height: Space.touch,
              padding: const EdgeInsets.symmetric(horizontal: Space.s3),
              decoration: BoxDecoration(
                color: c.isLight ? c.surface2 : c.surface1,
                borderRadius: Radii.controlBorder,
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_today_outlined,
                    size: 18,
                    color: c.textDim,
                  ),
                  const SizedBox(width: Space.s2),
                  Text(
                    date == null ? 'Not set' : longDate(date!),
                    style: t.body
                        .copyWith(color: date == null ? c.textDim : c.text)
                        .tnum,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.s3 + 2),
          Text('Repeats', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 9),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final r in _repetitions)
                GestureDetector(
                  onTap: () => onRepetition(r),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: r == repetition
                          ? c.tint(c.primary)
                          : Colors.transparent,
                      borderRadius: Radii.pillBorder,
                      border: Border.all(
                        color: r == repetition
                            ? c.primary.withValues(alpha: 0.45)
                            : c.border,
                      ),
                    ),
                    // No `alignment:` — Wrap gives children a bounded
                    // maxWidth, and an aligned Container fills it, so each
                    // chip would take a line to itself.
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          r,
                          style: t.label.copyWith(
                            color: r == repetition ? c.primary : c.textMuted,
                            fontWeight: r == repetition
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          if (repetition == 'Custom') ...[
            const SizedBox(height: Space.s3),
            Row(
              children: [
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: customDays,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    style: t.body.copyWith(color: c.text).tnum,
                    decoration: const InputDecoration(labelText: 'Every'),
                  ),
                ),
                const SizedBox(width: Space.s3),
                Text('days', style: t.label.copyWith(color: c.textMuted)),
              ],
            ),
            if (customHelper != null) ...[
              const SizedBox(height: 6),
              Text(
                customHelper!,
                style: t.caption.copyWith(color: c.textDim, height: 1.5),
              ),
            ],
          ],
          if (footnote != null) ...[
            const SizedBox(height: Space.s3 + 1),
            Divider(height: 1, color: c.border),
            const SizedBox(height: Space.s2 + 2),
            Row(
              children: [
                Icon(Icons.notifications_none, size: 14, color: accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    footnote!,
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
