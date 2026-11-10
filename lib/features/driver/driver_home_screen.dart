import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import '../capture/models/expense_draft.dart';
import '../trips/models/trip.dart';
import '../trips/trip_controller.dart';
import 'driver_lang.dart';

/// Drivers first. The screen a driver's login opens on.
///
/// One current trip as a big card, then the things a trip asks of him: log
/// what he spent, send the papers, show the lorry's papers, get help. Big
/// targets, Hindi by default, and nothing about the company's money. Every
/// button checks the role's own grant, so what the server has not given a
/// driver yet (status updates, uploads: backend items B2 in the driver plan)
/// simply does not show.
class DriverHomeScreen extends ConsumerWidget {
  const DriverHomeScreen({super.key});

  /// Statuses in Hindi, matching TripStatus order.
  static String statusLabel(TripStatus s, DriverLang lang) {
    if (lang == DriverLang.en) return s.label;
    return switch (s) {
      TripStatus.loading => 'लोडिंग',
      TripStatus.loaded => 'लोड हो गया',
      TripStatus.inTransit => 'रास्ते में',
      TripStatus.unloading => 'उतराई',
      TripStatus.unloaded => 'खाली हो गया',
      TripStatus.podReceived => 'POD मिल गया',
    };
  }

  /// His trips, newest first. The server limits a driver's list to his own
  /// trips once BE-14 is deployed; filtering here as well means a server
  /// without that fix still shows him only what is his.
  static List<Trip> mine(List<Trip> all, String? driverId) {
    if (driverId == null) return all;
    return [
      for (final t in all)
        if (t.driver == null || t.driver!.id == driverId) t,
    ];
  }

  /// The trip he is on: the first one not yet unloaded.
  static Trip? current(List<Trip> mine) {
    for (final t in mine) {
      if (t.status.isActive) return t;
    }
    return null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final lang = ref.watch(driverLangProvider);
    final s = DriverText(lang);
    final access = ref.watch(accessProvider);
    final session = ref.watch(sessionProvider);
    final list = ref.watch(tripListProvider);
    final trips = mine(list.trips, access.linkedEntityId);
    final now = current(trips);
    final recent = [
      for (final x in trips)
        if (x.id != now?.id) x,
    ].take(5).toList();

    final canSpend = access.can(Res.expenses, Act.create);
    final canUpload = access.can(Res.documents, Act.create);
    final canSeePapers = access.canRead(Res.documents);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(s.hello(session?.name.split(' ').first ?? '')),
        actions: [
          TextButton(
            onPressed: () => ref.read(driverLangProvider.notifier).toggle(),
            child: Text(s.langButton),
          ),
          IconButton(
            tooltip: s.more,
            icon: const Icon(Icons.menu),
            onPressed: () => context.push('/more'),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(tripListProvider.notifier).refresh(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s2,
            Space.gutter,
            Space.s8,
          ),
          children: [
            if (list.offline) ...[
              _Banner(text: s.offline, colour: c.warning),
              const SizedBox(height: Space.s3),
            ],
            if (list.error != null && list.trips.isEmpty) ...[
              _Banner(text: s.loadError, colour: c.danger),
              const SizedBox(height: Space.s3),
            ],
            Text(s.myTrip, style: t.titleM.copyWith(color: c.text)),
            const SizedBox(height: Space.s2),
            if (list.loading && list.trips.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Space.s6),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (now == null)
              _Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.noTrip, style: t.bodyStrong.copyWith(color: c.text)),
                    const SizedBox(height: 4),
                    Text(
                      s.noTripBody,
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              )
            else
              _CurrentTrip(trip: now, s: s, lang: lang),

            if (canSpend) ...[
              const SizedBox(height: Space.s5),
              Text(s.spend, style: t.titleM.copyWith(color: c.text)),
              const SizedBox(height: Space.s2),
              _SpendGrid(trip: now, s: s),
            ],

            if (canUpload || (canSeePapers && now?.truckNo != null)) ...[
              const SizedBox(height: Space.s5),
              Text(s.papers, style: t.titleM.copyWith(color: c.text)),
              const SizedBox(height: Space.s2),
              if (canUpload)
                _BigRow(
                  icon: Icons.photo_camera_outlined,
                  title: s.sendPapers,
                  body: s.sendPapersBody,
                  onTap: () => context.push('/documents/quick'),
                ),
              if (canSeePapers && now?.truckNo != null)
                _BigRow(
                  icon: Icons.folder_shared_outlined,
                  title: s.lorryPapers,
                  body: '${now!.truckNo} · ${s.lorryPapersBody}',
                  onTap: () => context.push(
                    '/documents/folder/lorry/${Uri.encodeComponent(now.truckNo!)}',
                  ),
                ),
            ],

            const SizedBox(height: Space.s5),
            _BigRow(
              icon: Icons.support_agent,
              title: s.help,
              body: '${s.emergency} · ${s.highway}',
              colour: c.danger,
              onTap: () => _showHelp(context, s),
            ),

            if (recent.isNotEmpty) ...[
              const SizedBox(height: Space.s5),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      s.recent,
                      style: t.titleM.copyWith(color: c.text),
                    ),
                  ),
                  TextButton(
                    onPressed: () => context.push('/trips'),
                    child: Text(s.allTrips),
                  ),
                ],
              ),
              for (final x in recent)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${x.origin} → ${x.destination}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${x.referenceLabel} · ${statusLabel(x.status, lang)}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/trips/${x.id}'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  static Future<void> _showHelp(BuildContext context, DriverText s) {
    Future<void> call(String number) =>
        launchUrl(Uri(scheme: 'tel', path: number));
    return showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.local_hospital_outlined),
              title: Text(s.emergency),
              onTap: () => call('112'),
            ),
            ListTile(
              leading: const Icon(Icons.add_road),
              title: Text(s.highway),
              onTap: () => call('1033'),
            ),
            ListTile(
              leading: const Icon(Icons.headset_mic_outlined),
              title: Text(s.support),
              subtitle: const Text('1800 419 2020'),
              onTap: () => call('18004192020'),
            ),
          ],
        ),
      ),
    );
  }
}

class _CurrentTrip extends ConsumerWidget {
  const _CurrentTrip({required this.trip, required this.s, required this.lang});

  final Trip trip;
  final DriverText s;
  final DriverLang lang;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final days = trip.ewbDaysLeft(DateTime.now());
    final canUpdate = ref.watch(accessProvider).can(Res.trips, Act.update);

    Widget fact(String label, String? value) => value == null || value.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    label,
                    style: t.body.copyWith(color: c.textMuted),
                  ),
                ),
                Expanded(
                  child: Text(
                    value,
                    style: t.bodyStrong.copyWith(color: c.text),
                  ),
                ),
              ],
            ),
          );

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            trip.origin,
            style: t.titleM.copyWith(color: c.text, fontSize: 20),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Icon(Icons.arrow_downward, color: c.textDim, size: 20),
          ),
          Text(
            trip.destination,
            style: t.titleM.copyWith(color: c.text, fontSize: 20),
          ),
          const SizedBox(height: Space.s2),
          fact(s.status, DriverHomeScreen.statusLabel(trip.status, lang)),
          fact(s.lorry, trip.truckNo),
          fact(s.lr, trip.lr ?? trip.referenceLabel),
          fact(s.weight, trip.guaranteedWeight),
          if (days != null) ...[
            const SizedBox(height: Space.s3),
            _Banner(
              text: s.ewbLeft(days),
              colour: days <= 0
                  ? c.danger
                  : days <= 1
                  ? c.warning
                  : c.success,
            ),
          ],
          const SizedBox(height: Space.s4),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.navigation_outlined),
                    label: Text(s.navigate),
                    onPressed: () => launchUrl(
                      Uri.https('www.google.com', '/maps/dir/', {
                        'api': '1',
                        'destination': trip.destination,
                      }),
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: SizedBox(
                  height: 56,
                  child: OutlinedButton.icon(
                    icon: Icon(
                      canUpdate ? Icons.check_circle_outline : Icons.receipt,
                    ),
                    label: Text(canUpdate ? s.updateStatus : s.openTrip),
                    onPressed: () => context.push('/trips/${trip.id}'),
                  ),
                ),
              ),
            ],
          ),
          if (!canUpdate) ...[
            const SizedBox(height: Space.s2),
            Text(s.askOffice, style: t.caption.copyWith(color: c.textDim)),
          ],
        ],
      ),
    );
  }
}

/// Four big tiles and Other. Each opens the camera for the bill first, with
/// the expense already set to that head on the current trip.
class _SpendGrid extends StatelessWidget {
  const _SpendGrid({required this.trip, required this.s});

  final Trip? trip;
  final DriverText s;

  void _open(BuildContext context, String? head) {
    final t = trip;
    if (head == null || t == null) {
      context.push('/capture/expense');
      return;
    }
    context.push(
      '/capture/expense',
      extra: ExpenseStart(
        ExpenseDraft(
          category: ExpenseCategory.trip,
          subCategory: head,
          linkId: t.id,
          linkLabel: t.referenceLabel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tiles = [
      (Icons.local_gas_station_outlined, s.diesel, 'Diesel / Fuel'),
      (Icons.toll_outlined, s.toll, 'Toll'),
      (Icons.restaurant_outlined, s.food, 'Food / Lodging'),
      (Icons.build_outlined, s.repair, 'Repair on Trip'),
    ];
    return Column(
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: Space.s3,
          crossAxisSpacing: Space.s3,
          childAspectRatio: 1.9,
          children: [
            for (final (icon, label, head) in tiles)
              _Tile(
                icon: icon,
                label: label,
                onTap: () => _open(context, head),
              ),
          ],
        ),
        const SizedBox(height: Space.s3),
        _BigRow(
          icon: Icons.receipt_long_outlined,
          title: s.otherSpend,
          body: '',
          onTap: () => _open(context, null),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.cardBorder,
        side: BorderSide(color: c.border),
      ),
      child: InkWell(
        borderRadius: Radii.cardBorder,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 30, color: c.primary),
            const SizedBox(height: 6),
            Text(label, style: t.bodyStrong.copyWith(color: c.text)),
          ],
        ),
      ),
    );
  }
}

class _BigRow extends StatelessWidget {
  const _BigRow({
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
    this.colour,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.cardBorder,
          side: BorderSide(color: c.border),
        ),
        child: InkWell(
          borderRadius: Radii.cardBorder,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: Space.s4,
                vertical: Space.s3,
              ),
              child: Row(
                children: [
                  Icon(icon, size: 28, color: colour ?? c.primary),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: t.bodyStrong.copyWith(color: c.text),
                        ),
                        if (body.isNotEmpty)
                          Text(
                            body,
                            style: t.caption.copyWith(color: c.textMuted),
                          ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, color: c.textDim),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: child,
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, required this.colour});

  final String text;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.s3,
        vertical: Space.s2,
      ),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.12),
        borderRadius: Radii.cardBorder,
        border: Border.all(color: colour.withValues(alpha: 0.4)),
      ),
      child: Text(text, style: context.text.bodyStrong.copyWith(color: colour)),
    );
  }
}
