import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/bilty.dart';
import '../trip_controller.dart';
import '../widgets/trip_bits.dart';

/// Every LR in one list: the web's Bilty center.
///
/// The question it answers is "which trip was LR 4417?". A customer rings
/// with a bilty number, not a trip number, and before this the only way to
/// find it from the phone was to open trips one by one.
final biltiesProvider = FutureProvider.autoDispose<List<Bilty>>(
  (ref) => ref.watch(tripRepositoryProvider).bilties(),
);

class BiltyListScreen extends ConsumerStatefulWidget {
  const BiltyListScreen({super.key});

  @override
  ConsumerState<BiltyListScreen> createState() => _BiltyListScreenState();
}

class _BiltyListScreenState extends ConsumerState<BiltyListScreen> {
  final _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _open(Bilty b) {
    if (b.tripId != null) {
      context.push('/trips/${Uri.encodeComponent(b.tripId!)}');
    } else if (b.documentId != null) {
      context.push('/documents/${Uri.encodeComponent(b.documentId!)}');
    }
  }

  Future<void> _delete(Bilty b) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove LR ${b.lr}?'),
        content: Text(
          b.linked
              ? 'The LR comes off trip ${b.tripNumber ?? ''}'
                    '${b.documentId != null ? ' and the bilty paper is deleted' : ''}. '
                    'The trip itself stays.'
              : 'The bilty paper is deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(tripRepositoryProvider).deleteBilty(b.id);
      ref.invalidate(biltiesProvider);
      messenger.showSnackBar(SnackBar(content: Text('LR ${b.lr} removed.')));
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was removed.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final bilties = ref.watch(biltiesProvider);
    final showMoney = ref.watch(accessProvider).canSeeMoney;
    final canDelete = ref
        .watch(permissionsProvider)
        .can(Res.trips, Act.delete);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Bilties'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s2,
              Space.gutter,
              Space.s3,
            ),
            child: TextField(
              controller: _search,
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'LR, customer, lorry or e-way bill',
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: c.primary,
              backgroundColor: c.surface2,
              onRefresh: () => ref.refresh(biltiesProvider.future),
              child: bilties.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(Space.s6),
                      child: e is ApiError && e.isTransport
                          ? const EmptyState(
                              icon: Icons.cloud_off_outlined,
                              title: 'No signal',
                              body: 'The bilty list needs a connection.',
                            )
                          : ErrorState(
                              message: "Couldn't load bilties",
                              onRetry: () => ref.invalidate(biltiesProvider),
                            ),
                    ),
                  ],
                ),
                data: (all) {
                  final rows = all.where((b) => b.matches(_query)).toList();
                  if (rows.isEmpty) {
                    return ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(Space.s6),
                          child: EmptyState(
                            icon: Icons.receipt_long_outlined,
                            title: all.isEmpty
                                ? 'No bilties yet'
                                : 'Nothing matches "${_query.trim()}"',
                            body: all.isEmpty
                                ? 'An LR typed on a trip, or a bilty paper '
                                      'filed, shows up here.'
                                : 'Try the LR number, the lorry or the '
                                      'customer.',
                          ),
                        ),
                      ],
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      Space.gutter,
                      0,
                      Space.gutter,
                      Space.s8,
                    ),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: Space.s2),
                    itemBuilder: (_, i) => _BiltyCard(
                      bilty: rows[i],
                      showMoney: showMoney,
                      onTap: () => _open(rows[i]),
                      onDelete: canDelete ? () => _delete(rows[i]) : null,
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BiltyCard extends StatelessWidget {
  const _BiltyCard({
    required this.bilty,
    required this.showMoney,
    required this.onTap,
    this.onDelete,
  });

  final Bilty bilty;
  final bool showMoney;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final b = bilty;
    final meta = [
      if (b.date != null) shortDate(b.date!),
      if (b.truckNo != null) b.truckNo!,
      if (b.tripNumber != null) b.tripNumber!,
    ].join('  ·  ');

    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.cardBorder,
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onDelete,
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'LR ${b.lr}',
                    style: t.bodyStrong.copyWith(color: c.text).tnum,
                  ),
                  if (b.documentId != null) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.attach_file, size: 14, color: c.textDim),
                  ],
                  const Spacer(),
                  if (b.status != null)
                    TripStatusBadge(status: b.status!, compact: true)
                  else if (!b.linked)
                    Text(
                      'Not on a trip',
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                ],
              ),
              if (b.partyName != null) ...[
                const SizedBox(height: 4),
                Text(
                  b.partyName!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.body.copyWith(color: c.textMuted),
                ),
              ],
              if (b.origin != null || b.destination != null) ...[
                const SizedBox(height: 4),
                RouteLine(
                  origin: b.origin ?? '',
                  destination: b.destination ?? '',
                  style: t.label.copyWith(color: c.textMuted),
                ),
              ],
              if (meta.isNotEmpty || (showMoney && b.freight.paise > 0)) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.caption.copyWith(color: c.textDim).tnum,
                      ),
                    ),
                    if (showMoney && b.freight.paise > 0)
                      Text(
                        b.freight.format(),
                        style: t.label.copyWith(color: c.text).tnum,
                      ),
                  ],
                ),
              ],
              if (b.ewbNumber != null) ...[
                const SizedBox(height: 4),
                Text(
                  'EWB ${b.ewbNumber}',
                  style: t.caption.copyWith(color: c.textDim).tnum,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
