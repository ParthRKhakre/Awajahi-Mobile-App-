import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../capture/models/expense_draft.dart';
import '../models/money_overview.dart';
import '../money_controller.dart';
import 'transaction_sheet.dart';

/// Board 15 — F6-02.
///
/// Direction is carried three ways so it survives sunlight and colour
/// blindness: the sign, the arrow, and green only on the incoming side.
/// **Money out is never red** — spending diesel is not an error. Red on this
/// screen means a voided entry and nothing else.
class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  final _scroll = ScrollController();

  TxDirection _direction = TxDirection.out;
  ExpenseCategory? _category;

  final _rows = <Transaction>[];
  int _page = 1;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // Reachable by deep link without the permission, and a fetch that is
    // certain to 403 is worse than no fetch: it burns a request and leaves a
    // failed list where the honest answer is "not yours".
    if (ref.read(accessProvider).canRead(Res.expenses)) {
      Future.microtask(_reload);
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  bool get _hasMore => _rows.length < _total;

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 500) {
      _more();
    }
  }

  Future<void> _reload() async {
    final gen = ++_generation;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await ref
          .read(moneyRepositoryProvider)
          .transactions(
            page: 1,
            direction: _direction,
            category: _category?.wire,
          );
      if (gen != _generation || !mounted) return;
      setState(() {
        _rows
          ..clear()
          ..addAll(page.rows);
        _total = page.total;
        _page = 1;
        _loading = false;
      });
    } catch (_) {
      if (gen != _generation || !mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _more() async {
    if (_loadingMore || _loading || !_hasMore) return;
    final gen = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await ref
          .read(moneyRepositoryProvider)
          .transactions(
            page: _page + 1,
            direction: _direction,
            category: _category?.wire,
          );
      if (gen != _generation || !mounted) return;
      // De-dupe by id: a row written between two fetches shifts the window.
      final seen = {for (final r in _rows) r.id};
      setState(() {
        _page += 1;
        _rows.addAll(page.rows.where((r) => seen.add(r.id)));
        _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      // A failed page is not a failed list. Stop paging, keep what is shown.
      setState(() {
        _loadingMore = false;
        _total = _rows.length;
      });
    }
  }

  Future<void> _open(Transaction tx) async {
    if (!await showTransactionSheet(context, tx) || !mounted) return;
    // Drop it locally rather than refetching: the list stays where it was
    // scrolled, and the server has already said it is gone. A split takes
    // its sibling lines with it.
    setState(() {
      final before = _rows.length;
      _rows.removeWhere(
        (r) =>
            r.id == tx.id ||
            (tx.splitGroupId != null && r.splitGroupId == tx.splitGroupId),
      );
      _total -= before - _rows.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    if (!ref.watch(accessProvider).canRead(Res.expenses)) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
          title: const Text('Transactions'),
        ),
        body: const DeniedState(what: 'the transaction list'),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Transactions'),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: _reload,
        child: Column(
          children: [
            _Filters(
              direction: _direction,
              category: _category,
              onDirection: (d) {
                setState(() => _direction = d);
                _reload();
              },
              onCategory: (cat) {
                setState(() => _category = cat);
                _reload();
              },
            ),
            Expanded(child: _body(c)),
          ],
        ),
      ),
    );
  }

  Widget _body(AppColors c) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
        children: const [
          SkeletonBox(width: double.infinity, height: 58),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 58),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 58),
        ],
      );
    }

    if (_failed && _rows.isEmpty) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.45,
            child: ErrorState(
              message: "Couldn't load transactions",
              onRetry: _reload,
            ),
          ),
        ],
      );
    }

    if (_rows.isEmpty) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.45,
            child: EmptyState(
              icon: Icons.receipt_long_outlined,
              title: _direction == TxDirection.out
                  ? 'Nothing spent here'
                  : 'Nothing received here',
              body: _category == null
                  ? 'Anything you log will show up here.'
                  : 'Nothing under ${_category!.label}. Try another filter.',
              action: _category == null
                  ? null
                  : OutlinedButton(
                      onPressed: () {
                        setState(() => _category = null);
                        _reload();
                      },
                      child: const Text('Show all'),
                    ),
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        0,
        Space.gutter,
        Space.s8 * 2,
      ),
      itemCount: _rows.length + (_hasMore ? 1 : 0),
      separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
      itemBuilder: (context, i) {
        if (i >= _rows.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s5),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.textDim,
                ),
              ),
            ),
          );
        }
        return _Row(tx: _rows[i], onTap: () => _open(_rows[i]));
      },
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.direction,
    required this.category,
    required this.onDirection,
    required this.onCategory,
  });

  final TxDirection direction;
  final ExpenseCategory? category;
  final ValueChanged<TxDirection> onDirection;
  final ValueChanged<ExpenseCategory?> onCategory;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s3,
          ),
          child: Container(
            height: 38,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.surface1,
              borderRadius: Radii.controlBorder,
            ),
            child: Row(
              children: [
                for (final d in TxDirection.values)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onDirection(d),
                      child: Container(
                        decoration: BoxDecoration(
                          color: d == direction
                              ? c.surface3
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          d.label,
                          style: t.label.copyWith(
                            color: d == direction ? c.text : c.textMuted,
                            fontWeight: d == direction
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        // Categories only apply to spend; income is not bucketed that way.
        if (direction == TxDirection.out)
          SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
              children: [
                _chip(context, 'All', category == null, () => onCategory(null)),
                for (final cat in ExpenseCategory.values)
                  _chip(
                    context,
                    cat.label,
                    category == cat,
                    () => onCategory(cat),
                  ),
              ],
            ),
          ),
        const SizedBox(height: Space.s3),
      ],
    );
  }

  Widget _chip(
    BuildContext context,
    String label,
    bool on,
    VoidCallback onTap,
  ) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(right: Space.s2),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: on ? c.tint(c.primary) : Colors.transparent,
            borderRadius: Radii.pillBorder,
            border: Border.all(
              color: on ? c.primary.withValues(alpha: 0.45) : c.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: t.label.copyWith(
                  color: on ? c.primary : c.textMuted,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.tx, required this.onTap});

  final Transaction tx;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // Green only on the incoming side. Out is plain — spending is not a fault.
    // Red is reserved for a voided entry.
    final colour = tx.voided ? c.danger : (tx.incoming ? c.success : c.text);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s3 + 1),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: c.tint(tx.incoming ? c.success : c.textMuted),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                // The arrow's direction, not just its colour.
                tx.incoming ? Icons.south_west : Icons.north_east,
                size: 16,
                color: tx.incoming ? c.success : c.textMuted,
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          tx.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(
                            color: c.text,
                            decoration: tx.voided
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                      if (tx.hasReceipt) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.attach_file, size: 13, color: c.textDim),
                      ],
                      if (tx.voided) ...[
                        const SizedBox(width: 6),
                        Text(
                          'Voided',
                          style: t.caption.copyWith(color: c.danger),
                        ),
                      ],
                      // Outside the Flexible so a long title truncates first —
                      // the ref is what people read out over the phone.
                      if (tx.txnNo != null) ...[
                        const SizedBox(width: 6),
                        Text(
                          tx.txnNo!,
                          style: t.caption.copyWith(color: c.textDim).tnum,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    // Always says what the money is attached to: "₹14,200
                    // diesel" three weeks later is useless without it.
                    [
                      if (tx.date != null) shortDate(tx.date!),
                      if (tx.attachedTo != null) tx.attachedTo!,
                      if (tx.onAccount) 'On account',
                      if (tx.mode != null) tx.mode!,
                      if (tx.bankAccount != null) tx.bankAccount!.label,
                    ].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.s3),
            Text(
              // The sign, as well as the arrow and the colour.
              tx.incoming
                  ? tx.amount.format(signed: true)
                  : '−${tx.amount.format()}',
              style: t.body.copyWith(color: colour).tnum,
            ),
          ],
        ),
      ),
    );
  }
}
