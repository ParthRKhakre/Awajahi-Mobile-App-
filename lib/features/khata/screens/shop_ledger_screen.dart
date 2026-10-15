import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../money/screens/bills_screen.dart';
import '../khata_controller.dart';
import '../models/shop.dart';
import 'entry_sheet.dart';

/// One shop's account, newest line first.
class ShopLedgerScreen extends ConsumerWidget {
  const ShopLedgerScreen({super.key, required this.shopId});

  final String shopId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final shops = ref.watch(shopsProvider);
    final ledger = ref.watch(shopLedgerProvider(shopId));
    final canPost = ref.watch(accessProvider).can(Res.shopKhata, Act.create);

    Shop? shop;
    for (final s in shops.rows) {
      if (s.shopId == shopId) shop = s;
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(shop?.name ?? 'Shop'),
      ),
      floatingActionButton: canPost
          ? FloatingActionButton.extended(
              onPressed: () =>
                  context.push('/khata/${Uri.encodeComponent(shopId)}/entry'),
              icon: const Icon(Icons.add),
              label: const Text('Add entry'),
            )
          : null,
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () async {
          await ref.read(shopLedgerProvider(shopId).notifier).refresh();
          await ref.read(shopsProvider.notifier).refresh(background: true);
        },
        child: _body(context, ref, shop, ledger),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    Shop? shop,
    LedgerState ledger,
  ) {
    final c = context.colors;
    final t = context.text;

    const pad = EdgeInsets.fromLTRB(
      Space.gutter,
      Space.s3,
      Space.gutter,
      Space.s8 * 2,
    );

    if (ledger.loading && !ledger.hasData) {
      return ListView(
        padding: pad,
        children: const [
          SkeletonBox(width: double.infinity, height: 88, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 64, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 64, radius: 12),
        ],
      );
    }

    if (ledger.failed && !ledger.hasData) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ErrorState(
              message: "Couldn't load the ledger",
              onRetry: () =>
                  ref.read(shopLedgerProvider(shopId).notifier).refresh(),
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: pad,
      children: [
        if (ledger.offline && ledger.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: ledger.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],
        if (shop != null) ...[
          _ShopHeader(shop: shop),
          const SizedBox(height: Space.s3),
          if (ref.watch(accessProvider).canRead(Res.invoices)) ...[
            _BillsLink(shop: shop),
            const SizedBox(height: Space.s3),
          ],
        ],

        if (!ledger.hasData)
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.35,
            child: const EmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'Nothing on this account yet',
              body:
                  'Record what you take on credit and what you pay back. Both '
                  'work with no signal and send themselves later.',
            ),
          ),

        for (final e in ledger.entries) ...[
          _EntryRow(entry: e, onTap: () => showShopEntrySheet(context, e)),
          const SizedBox(height: Space.s2),
        ],

        if (ledger.hasMore) ...[
          const SizedBox(height: Space.s2),
          Center(
            child: ledger.loadingMore
                ? const Padding(
                    padding: EdgeInsets.all(Space.s3),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : OutlinedButton(
                    onPressed: () => ref
                        .read(shopLedgerProvider(shopId).notifier)
                        .loadMore(),
                    child: Text(
                      'Load older — ${ledger.entries.length} of ${ledger.total}',
                    ),
                  ),
          ),
        ] else if (ledger.hasData) ...[
          const SizedBox(height: Space.s3),
          Text(
            '${ledger.total} entr${ledger.total == 1 ? 'y' : 'ies'} in full.',
            style: t.caption.copyWith(color: c.textDim),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

class _ShopHeader extends StatelessWidget {
  const _ShopHeader({required this.shop});

  final Shop shop;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = shop.isSettled
        ? c.textMuted
        : (shop.shopOwesUs ? c.success : c.warning);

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
          Text(shop.balanceLabel, style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          Text(
            shop.balanceMagnitude.format(),
            style: t.titleL.copyWith(color: colour).tnum,
          ),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              Expanded(
                child: _Half(
                  label: 'Taken on credit',
                  value: shop.totalCredit.format(),
                ),
              ),
              Expanded(
                child: _Half(
                  label: 'Paid back',
                  value: shop.totalPayment.format(),
                ),
              ),
            ],
          ),
          if (shop.address != null) ...[
            const SizedBox(height: Space.s3),
            Text(shop.address!, style: t.caption.copyWith(color: c.textDim)),
          ],
        ],
      ),
    );
  }
}

/// The vendor bills filed under this shop. Backend 782e2fa links purchase
/// invoices to a shop khata account, so a bill and the credit it explains can
/// be read side by side.
class _BillsLink extends StatelessWidget {
  const _BillsLink({required this.shop});

  final Shop shop;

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
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                BillsScreen(shopId: shop.shopId, shopName: shop.name),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.s4,
            vertical: Space.s3,
          ),
          child: Row(
            children: [
              Icon(Icons.receipt_long_outlined, size: 18, color: c.textMuted),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Text(
                  'Bills from this shop',
                  style: t.body.copyWith(color: c.text),
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: c.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

class _Half extends StatelessWidget {
  const _Half({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: t.caption.copyWith(color: c.textMuted)),
        const SizedBox(height: 2),
        Text(value, style: t.bodyStrong.copyWith(color: c.text).tnum),
      ],
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, required this.onTap});

  final ShopEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // Green only on the side that reduces what we owe. Money out is never red
    // here for the same reason it is never red on the transactions list: red
    // has to keep meaning "something is wrong".
    final colour = entry.isPayment ? c.success : c.text;

    return Material(
      color: c.card,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.cardBorder,
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.s3 + 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                entry.isPayment ? Icons.south_west : Icons.north_east,
                size: 16,
                color: entry.isPayment ? c.success : c.textMuted,
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.reason ?? entry.kind.label,
                      style: t.bodyStrong.copyWith(color: c.text),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (entry.date != null) shortDate(entry.date!),
                        if (entry.paymentMode != null && entry.isPayment)
                          entry.paymentMode!.label,
                        if (entry.referenceNo != null) entry.referenceNo!,
                      ].join(' · '),
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                    if (_footnote(entry) case final note?) ...[
                      const SizedBox(height: 4),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            entry.lorryNumber != null
                                ? Icons.local_shipping_outlined
                                : Icons.receipt_outlined,
                            size: 12,
                            color: c.textDim,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              note,
                              style: t.caption.copyWith(
                                color: c.textDim,
                                fontSize: 11,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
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
                    entry.amount.format(),
                    style: t.bodyStrong.copyWith(color: colour).tnum,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.kind.shortLabel,
                    style: t.caption.copyWith(color: c.textMuted, fontSize: 11),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The small line under a ledger row: the lorry, and whether the server also
/// booked the payment in Expenses. A payment is mirrored there, so an owner
/// seeing it in the books has the explanation here rather than a duplicate.
String? _footnote(ShopEntry e) {
  final lorry = e.lorryNumber;
  if (e.bookedAsExpense) {
    return lorry != null
        ? '$lorry · also booked as an expense'
        : 'Also booked as an expense';
  }
  if (e.mayHaveBookedExpense) return '$lorry · also booked as a truck expense';
  return lorry;
}
