import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../contacts_controller.dart';
import '../models/contact.dart';
import '../models/lorry_purchase.dart';
import '../models/telemetry.dart';

final _telemetryProvider = FutureProvider.autoDispose
    .family<Telemetry?, String>(
      (ref, truckNo) =>
          ref.watch(contactsRepositoryProvider).telemetry(truckNo),
    );

final _dailyProvider = FutureProvider.autoDispose.family<DailyStats?, String>(
  (ref, truckNo) => ref.watch(contactsRepositoryProvider).dailyStats(truckNo),
);

final _mileageProvider = FutureProvider.autoDispose
    .family<List<MileageLog>, String>(
      (ref, truckNo) =>
          ref.watch(contactsRepositoryProvider).mileageLogs(truckNo),
    );

/// One lorry: where it is and how much fuel it has (FleetEdge, new on the
/// web), how far it has driven today, and the fill-ups logged against it.
///
/// Each panel fetches on its own and fails on its own. A lorry with no
/// telematics device still has fill-ups; a role without fuel figures still
/// sees the lorry.
class LorryDetailScreen extends ConsumerWidget {
  const LorryDetailScreen({super.key, required this.truckNo});

  final String truckNo;

  Contact? _row(WidgetRef ref) {
    for (final c in ref.watch(contactsProvider(ContactKind.lorries)).rows) {
      if (c.id == truckNo) return c;
    }
    return null;
  }

  Future<void> _refresh(WidgetRef ref) async {
    ref
      ..invalidate(_telemetryProvider(truckNo))
      ..invalidate(_dailyProvider(truckNo))
      ..invalidate(_mileageProvider(truckNo));
    await ref.read(_telemetryProvider(truckNo).future).catchError((_) => null);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final row = _row(ref);
    final perms = ref.watch(permissionsProvider);
    final access = ref.watch(accessProvider);
    final canEdit = perms.can(Res.trucks, Act.update);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(truckNo, style: t.plate.copyWith(color: c.text)),
        actions: [
          if (canEdit && row != null)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => context.push(
                '/contacts/lorries/${Uri.encodeComponent(truckNo)}/edit',
                extra: row,
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => _refresh(ref),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s2,
            Space.gutter,
            Space.s8,
          ),
          children: [
            if (row?.subtitle?.isNotEmpty ?? false)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s3),
                child: Text(
                  row!.subtitle!,
                  style: t.body.copyWith(color: c.textMuted),
                ),
              ),
            if (access.canSeeMoney && row != null)
              _PurchasePanel(purchase: LorryPurchase.of(row.raw)),
            _LivePanel(truckNo: truckNo),
            const SizedBox(height: Space.s3),
            _TodayPanel(truckNo: truckNo),
            const SizedBox(height: Space.s3),
            _MileagePanel(truckNo: truckNo, canLog: canEdit),
            // The ledger keys a lorry by truck_id, not by plate.
            if (access.canRead(Res.reports) &&
                row?.raw['truck_id'] != null) ...[
              const SizedBox(height: Space.s3),
              OutlinedButton.icon(
                onPressed: () => context.push(
                  Uri(
                    path: '/statement/truck/${row!.raw['truck_id']}',
                    queryParameters: {'name': truckNo},
                  ).toString(),
                ),
                icon: const Icon(Icons.menu_book_outlined, size: 18),
                label: const Text('Statement'),
              ),
            ],
            if (access.canRead(Res.compliance)) ...[
              const SizedBox(height: Space.s3),
              OutlinedButton.icon(
                onPressed: () =>
                    context.push('/compliance/${Uri.encodeComponent(truckNo)}'),
                icon: const Icon(Icons.verified_outlined, size: 18),
                label: const Text('Papers and expiry dates'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// F-139 — what the lorry cost. Money, so only for a role that may see it;
/// absent when neither figure is on the record.
class _PurchasePanel extends StatelessWidget {
  const _PurchasePanel({required this.purchase});

  final LorryPurchase purchase;

  @override
  Widget build(BuildContext context) {
    if (purchase.isEmpty) return const SizedBox.shrink();
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: _Panel(
        title: 'Purchase',
        child: Row(
          children: [
            if (purchase.value != null)
              Expanded(
                child: Text(
                  purchase.value!.format(),
                  style: t.titleM.copyWith(color: c.text).tnum,
                ),
              ),
            if (purchase.date != null)
              Text(
                'Bought ${longDate(purchase.date!)}',
                style: t.body.copyWith(color: c.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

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
              Text(title, style: t.label.copyWith(color: c.textMuted)),
              const Spacer(),
              ?trailing,
            ],
          ),
          const SizedBox(height: Space.s3),
          child,
        ],
      ),
    );
  }
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.text.body.copyWith(color: context.colors.textMuted),
  );
}

String _fmt(num n, {int places = 0}) =>
    places == 0 ? n.round().toString() : n.toStringAsFixed(places);

class _LivePanel extends ConsumerWidget {
  const _LivePanel({required this.truckNo});

  final String truckNo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final live = ref.watch(_telemetryProvider(truckNo));

    return _Panel(
      title: 'Live',
      trailing: live.valueOrNull?.at == null
          ? null
          : Text(
              'as of ${shortDate(live.valueOrNull!.at!)}, '
              '${timeOfDay(live.valueOrNull!.at!)}',
              style: t.caption.copyWith(color: c.textDim).tnum,
            ),
      child: live.when(
        loading: () => const LinearProgressIndicator(minHeight: 2),
        error: (e, _) => _Muted(
          e is ApiError && e.isTransport
              ? 'Needs signal.'
              : "Couldn't reach the tracking service.",
        ),
        data: (tel) {
          if (tel == null || (!tel.hasReading && tel.trip == null)) {
            return const _Muted('No tracking device reporting for this lorry.');
          }
          final fuel = tel.fuelPercent;
          final def = tel.defPercent;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (tel.hasReading) ...[
                Row(
                  children: [
                    Icon(
                      tel.moving ? Icons.local_shipping : Icons.pause_circle,
                      size: 18,
                      color: tel.moving ? c.success : c.textMuted,
                    ),
                    const SizedBox(width: Space.s2),
                    Text(
                      tel.moving
                          ? 'Moving, ${_fmt(tel.speedKmh!)} km/h'
                          : (tel.ignitionOn ?? false)
                          ? 'Standing, engine on'
                          : 'Parked',
                      style: t.body.copyWith(color: c.text),
                    ),
                    const Spacer(),
                    if (tel.hasPosition)
                      TextButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse(
                            'https://www.google.com/maps/search/?api=1'
                            '&query=${tel.lat},${tel.lng}',
                          ),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.map_outlined, size: 18),
                        label: const Text('Map'),
                      ),
                  ],
                ),
                const SizedBox(height: Space.s3),
                Row(
                  children: [
                    Expanded(
                      child: _Gauge(
                        label: 'Fuel',
                        percent: fuel,
                        detail: tel.fuelLitres == null
                            ? null
                            : '${_fmt(tel.fuelLitres!)} L',
                      ),
                    ),
                    const SizedBox(width: Space.s4),
                    Expanded(
                      // Below 10% AdBlue the engine derates; amber well
                      // before that.
                      child: _Gauge(label: 'AdBlue', percent: def, warnAt: 20),
                    ),
                  ],
                ),
                if (tel.odometerKm != null) ...[
                  const SizedBox(height: Space.s3),
                  Text(
                    'Odometer ${_fmt(tel.odometerKm!)} km',
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ],
              ],
              if (tel.trip != null) ...[
                if (tel.hasReading) Divider(height: Space.s5, color: c.border),
                InkWell(
                  onTap: () => context.push(
                    '/trips/${Uri.encodeComponent(tel.trip!.tripId)}',
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${tel.trip!.origin}  →  ${tel.trip!.destination}',
                        style: t.body.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 6),
                      if (tel.trip!.percent != null) ...[
                        LinearProgressIndicator(
                          value: tel.trip!.percent! / 100,
                          minHeight: 6,
                          borderRadius: Radii.pillBorder,
                        ),
                        const SizedBox(height: 6),
                      ],
                      Text(
                        [
                          tel.trip!.number,
                          if (tel.trip!.coveredKm != null &&
                              tel.trip!.totalKm != null &&
                              tel.trip!.totalKm! > 0)
                            '${_fmt(tel.trip!.coveredKm!)} of '
                                '${_fmt(tel.trip!.totalKm!)} km',
                        ].join('  ·  '),
                        style: t.caption.copyWith(color: c.textDim).tnum,
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge({
    required this.label,
    required this.percent,
    this.detail,
    this.warnAt = 15,
  });

  final String label;
  final num? percent;
  final String? detail;
  final num warnAt;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final p = percent?.clamp(0, 100);
    final colour = p == null
        ? c.textDim
        : p < warnAt / 2
        ? c.danger
        : p < warnAt
        ? c.warning
        : c.success;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(label, style: t.caption.copyWith(color: c.textMuted)),
            const Spacer(),
            Text(
              p == null ? '—' : '${_fmt(p)}%',
              style: t.label.copyWith(color: colour).tnum,
            ),
          ],
        ),
        const SizedBox(height: 5),
        LinearProgressIndicator(
          value: p == null ? 0.0 : p / 100,
          minHeight: 6,
          color: colour,
          backgroundColor: c.surface2,
          borderRadius: Radii.pillBorder,
        ),
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(detail!, style: t.caption.copyWith(color: c.textDim).tnum),
        ],
      ],
    );
  }
}

class _TodayPanel extends ConsumerWidget {
  const _TodayPanel({required this.truckNo});

  final String truckNo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final today = ref.watch(_dailyProvider(truckNo));

    return _Panel(
      title: 'Today',
      child: today.when(
        loading: () => const LinearProgressIndicator(minHeight: 2),
        error: (_, _) => const _Muted('Not available.'),
        data: (s) {
          if (s == null || s.isEmpty) {
            return const _Muted('No driving recorded today.');
          }
          final cells = <(String, String)>[
            ('Driven', '${_fmt(s.km)} km'),
            ('Engine', '${_fmt(s.hours, places: 1)} h'),
            ('Diesel used', '${_fmt(s.fuelLitres, places: 1)} L'),
            if (s.kmpl > 0) ('Mileage', '${_fmt(s.kmpl, places: 1)} km/L'),
            if (s.idleMins > 0) ('Idling', '${_fmt(s.idleMins)} min'),
            if (s.refillLitres > 0)
              ('Refilled', '${_fmt(s.refillLitres, places: 1)} L'),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: Space.s5,
                runSpacing: Space.s3,
                children: [
                  for (final (k, v) in cells)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(k, style: t.caption.copyWith(color: c.textDim)),
                        Text(
                          v,
                          style: t.bodyStrong.copyWith(color: c.text).tnum,
                        ),
                      ],
                    ),
                ],
              ),
              if (s.theftLitres > 0) ...[
                const SizedBox(height: Space.s3),
                Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 16,
                      color: c.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${_fmt(s.theftLitres, places: 1)} L dropped while '
                        'standing with the engine off',
                        style: t.label.copyWith(color: c.danger),
                      ),
                    ),
                  ],
                ),
              ],
              if (s.harshEvents > 0) ...[
                const SizedBox(height: Space.s2),
                Text(
                  '${_fmt(s.harshEvents)} harsh braking, acceleration or '
                  'turns',
                  style: t.caption.copyWith(color: c.warning),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _MileagePanel extends ConsumerWidget {
  const _MileagePanel({required this.truckNo, required this.canLog});

  final String truckNo;
  final bool canLog;

  Future<void> _log(BuildContext context, WidgetRef ref) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FillUpSheet(truckNo: truckNo),
    );
    if (saved == true) ref.invalidate(_mileageProvider(truckNo));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final logs = ref.watch(_mileageProvider(truckNo));

    return _Panel(
      title: 'Fill-ups',
      trailing: canLog
          ? TextButton.icon(
              onPressed: () => _log(context, ref),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Log one'),
            )
          : null,
      child: logs.when(
        loading: () => const LinearProgressIndicator(minHeight: 2),
        error: (_, _) => const _Muted('Not available.'),
        data: (list) {
          if (list.isEmpty) {
            return const _Muted(
              'None logged. Log the odometer and litres at each fill-up and '
              'the km per litre works itself out.',
            );
          }
          final shown = list.take(6).toList();
          return Column(
            children: [
              for (final l in shown)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(
                    children: [
                      Text(
                        shortDate(l.date),
                        style: t.label.copyWith(color: c.textMuted).tnum,
                      ),
                      const SizedBox(width: Space.s3),
                      Expanded(
                        child: Text(
                          '${_fmt(l.litres, places: 1)} L at '
                          '${_fmt(l.odometerKm)} km',
                          style: t.label.copyWith(color: c.text).tnum,
                        ),
                      ),
                      Text(
                        l.kmpl == null
                            ? '—'
                            : '${_fmt(l.kmpl!, places: 2)} km/L',
                        style: t.label.copyWith(color: c.text).tnum,
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _FillUpSheet extends ConsumerStatefulWidget {
  const _FillUpSheet({required this.truckNo});

  final String truckNo;

  @override
  ConsumerState<_FillUpSheet> createState() => _FillUpSheetState();
}

class _FillUpSheetState extends ConsumerState<_FillUpSheet> {
  final _odo = TextEditingController();
  final _litres = TextEditingController();
  DateTime _date = DateTime.now();
  bool _busy = false;

  @override
  void dispose() {
    _odo.dispose();
    _litres.dispose();
    super.dispose();
  }

  num? get _o => num.tryParse(_odo.text.trim());
  num? get _l => num.tryParse(_litres.text.trim());
  bool get _ok => !_busy && (_o ?? 0) > 0 && (_l ?? 0) > 0;

  Future<void> _save() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(contactsRepositoryProvider)
          .addMileageLog(
            widget.truckNo,
            odometer: _o!,
            litres: _l!,
            date: _date,
          );
      if (!mounted) return;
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

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s5,
            Space.gutter,
            Space.s5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Log a fill-up', style: t.titleM),
              const SizedBox(height: Space.s4),
              TextField(
                controller: _odo,
                autofocus: true,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Odometer',
                  suffixText: 'km',
                ),
              ),
              const SizedBox(height: Space.s3),
              TextField(
                controller: _litres,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Diesel filled',
                  suffixText: 'L',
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
              const SizedBox(height: Space.s5),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _ok ? _save : null,
                  child: Text(
                    'Save',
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
