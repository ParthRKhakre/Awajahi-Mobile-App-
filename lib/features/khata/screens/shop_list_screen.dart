import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../khata_controller.dart';
import '../models/shop.dart';
import '../../contacts/bulk_import.dart';
import '../../contacts/screens/bulk_import_screen.dart';

/// Phase 12 — every shop we hold an account with, and what each one comes to.
///
/// The screen answers one question first: who do we owe, and how much. So the
/// list is sorted by balance rather than by name, and the total sits above it.
class ShopListScreen extends ConsumerStatefulWidget {
  const ShopListScreen({super.key});

  @override
  ConsumerState<ShopListScreen> createState() => _ShopListScreenState();
}

class _ShopListScreenState extends ConsumerState<ShopListScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = ref.watch(shopsProvider);
    final canAdd = ref.watch(accessProvider).can(Res.shopKhata, Act.create);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Shop khata'),
        actions: [
          if (canAdd)
            IconButton(
              tooltip: 'Add a shop',
              icon: const Icon(Icons.add_business_outlined),
              onPressed: () => context.push('/khata/new'),
            ),
          // F-158.
          if (canAdd)
            IconButton(
              tooltip: 'Import shops from Excel',
              icon: const Icon(Icons.upload_file_outlined),
              onPressed: () async {
                final added = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) =>
                        const BulkImportScreen(kind: BulkKind.shops),
                  ),
                );
                if (added == true) {
                  await ref.read(shopsProvider.notifier).refresh();
                }
              },
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(shopsProvider.notifier).refresh(),
        child: _body(state, canAdd),
      ),
    );
  }

  Widget _body(ShopsState state, bool canAdd) {
    final c = context.colors;
    final t = context.text;

    const pad = EdgeInsets.fromLTRB(
      Space.gutter,
      Space.s3,
      Space.gutter,
      Space.s8,
    );

    if (state.loading && !state.hasData) {
      return ListView(
        padding: pad,
        children: const [
          SkeletonBox(width: double.infinity, height: 72, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 72, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 72, radius: 12),
        ],
      );
    }

    if (state.failed && !state.hasData) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ErrorState(
              message: "Couldn't load the shops",
              onRetry: () => ref.read(shopsProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (!state.hasData) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: EmptyState(
              icon: Icons.storefront_outlined,
              title: 'No shops yet',
              body:
                  'Add the fuel pump, the tyre shop, the dhaba — anywhere you '
                  'run an account — and record what you take and what you pay.',
              action: canAdd
                  ? FilledButton(
                      onPressed: () => context.push('/khata/new'),
                      child: const Text('Add a shop'),
                    )
                  : null,
            ),
          ),
        ],
      );
    }

    final query = _search.text.trim().toLowerCase();
    final rows = state.sorted
        .where((s) => query.isEmpty || s.name.toLowerCase().contains(query))
        .toList();

    return ListView(
      padding: pad,
      children: [
        if (state.offline && state.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],
        _TotalCard(state: state),
        const SizedBox(height: Space.s3),
        if (state.rows.length > 6) ...[
          TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Find a shop',
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              filled: true,
              fillColor: c.surface2,
              border: const OutlineInputBorder(
                borderRadius: Radii.controlBorder,
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: Space.s3),
        ],
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s6),
            child: Text(
              'No shop matches "${_search.text.trim()}".',
              style: t.body.copyWith(color: c.textMuted),
              textAlign: TextAlign.center,
            ),
          ),
        for (final s in rows) ...[
          _ShopRow(shop: s),
          const SizedBox(height: Space.s2),
        ],
      ],
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.state});

  final ShopsState state;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final total = state.totalOwed;

    // Net across every shop. A shop that owes us nets off, which is the sum an
    // owner does in their head anyway — and the caption says how many shops
    // are actually behind the figure so a net of zero cannot read as "nothing
    // outstanding anywhere".
    final weOwe = !total.isNegative;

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
          Text(
            weOwe ? 'You owe, across all shops' : 'Shops owe you, on balance',
            style: t.eyebrow.copyWith(color: c.textDim),
          ),
          const SizedBox(height: Space.s2),
          Text(
            total.abs.format(),
            style: t.titleL
                .copyWith(
                  color: total.isZero
                      ? c.text
                      : (weOwe ? c.warning : c.success),
                )
                .tnum,
          ),
          const SizedBox(height: 2),
          Text(
            state.owingCount == 0
                ? '${state.rows.length} shop'
                      '${state.rows.length == 1 ? '' : 's'}, nothing outstanding'
                : '${state.owingCount} of ${state.rows.length} '
                      'shop${state.rows.length == 1 ? '' : 's'} outstanding',
            style: t.caption.copyWith(color: c.textMuted),
          ),
        ],
      ),
    );
  }
}

class _ShopRow extends StatelessWidget {
  const _ShopRow({required this.shop});

  final Shop shop;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // The direction is the label, and the figure is unsigned. Positive means
    // we owe the shop here — the opposite of a customer's balance — so a bare
    // signed number would be read backwards by anyone who knows the other
    // screen.
    final colour = shop.isSettled
        ? c.textMuted
        : (shop.shopOwesUs ? c.success : c.warning);

    return InkWell(
      onTap: () => context.push('/khata/${Uri.encodeComponent(shop.shopId)}'),
      borderRadius: Radii.cardBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s3 + 2),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    shop.name,
                    style: t.bodyStrong.copyWith(color: c.text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (shop.contactNumber != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      shop.contactNumber!,
                      style: t.caption.copyWith(color: c.textMuted).tnum,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Space.s2),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  shop.isSettled ? 'Settled' : shop.balanceMagnitude.format(),
                  style: t.bodyStrong.copyWith(color: colour).tnum,
                ),
                if (!shop.isSettled) ...[
                  const SizedBox(height: 2),
                  Text(
                    shop.balanceLabel,
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
