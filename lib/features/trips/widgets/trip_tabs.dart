import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../documents/document_controller.dart';
import '../../documents/models/document.dart';
import '../models/trip_ledger.dart';
import '../trip_controller.dart';
import 'trip_money_sheets.dart';

/// Board 12's segmented control and the panel under it.
class TripTabs extends ConsumerStatefulWidget {
  const TripTabs({
    super.key,
    required this.tripId,
    this.documentCount,
    this.hired = false,
    this.onChanged,
  });

  final String tripId;

  /// A hired lorry's trip gets the Hire tab: what was paid to its owner.
  final bool hired;

  /// Called after a charge or hire payment is added, edited or deleted, so
  /// the screen can refetch the balance and profit those change.
  final VoidCallback? onChanged;

  /// `document_count` off `GET /trips/:id`, or null until that has answered.
  final int? documentCount;

  @override
  ConsumerState<TripTabs> createState() => _TripTabsState();
}

class _TripTabsState extends ConsumerState<TripTabs> {
  /// Charges itemises the freight, so it is dropped for a role that cannot see
  /// what the trip is worth — leaving it would have shown a driver the rate
  /// broken down line by line under a card with no total on it.
  ///
  /// The other three are not filtered here: each ledger is gated on its own
  /// resource server-side, and the 403 becomes a tab that says so. A tab that
  /// is silently absent and one that is permanently empty make different
  /// claims, and "you cannot see this" is the true one.
  late final List<TripTab> _tabs;
  late TripTab _tab;

  @override
  void initState() {
    super.initState();
    final showMoney = ref.read(accessProvider).canSeeMoney;
    _tabs = [
      for (final tab in TripTab.values)
        if (switch (tab) {
          TripTab.charges => showMoney,
          TripTab.hire => showMoney && widget.hired,
          _ => true,
        })
          tab,
    ];
    _tab = _tabs.first;
    Future.microtask(
      () => ref.read(tripLedgersProvider(widget.tripId).notifier).ensure(_tab),
    );
  }

  void _select(TripTab tab) {
    setState(() => _tab = tab);
    ref.read(tripLedgersProvider(widget.tripId).notifier).ensure(tab);
  }

  /// Charges and hire payments are the two ledgers the app edits. Both are
  /// gated on `trips:update` server-side.
  TripMoneyKind? get _editable => switch (_tab) {
    TripTab.charges => TripMoneyKind.charge,
    TripTab.hire => TripMoneyKind.hire,
    _ => null,
  };

  Future<void> _edit(LedgerEntry? entry) async {
    final kind = _editable;
    if (kind == null) return;
    final changed = await showTripMoneySheet(
      context,
      tripId: widget.tripId,
      kind: kind,
      existing: entry,
    );
    if (!changed || !mounted) return;
    ref
        .read(tripLedgersProvider(widget.tripId).notifier)
        .ensure(_tab, force: true);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final states = ref.watch(tripLedgersProvider(widget.tripId));
    final canEdit =
        _editable != null &&
        ref.watch(permissionsProvider).can(Res.trips, Act.update);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Segments(
          tabs: _tabs,
          selected: _tab,
          onSelect: _select,
          docCount: widget.documentCount,
        ),
        const SizedBox(height: Space.s3),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          padding: const EdgeInsets.symmetric(horizontal: Space.s4),
          child: _tab == TripTab.docs
              ? _DocsPanel(
                  tripId: widget.tripId,
                  serverCount: widget.documentCount,
                )
              : _LedgerPanel(
                  tab: _tab,
                  state: states[_tab],
                  onTap: canEdit ? _edit : null,
                  onAdd: canEdit ? () => _edit(null) : null,
                ),
        ),
      ],
    );
  }
}

class _Segments extends StatelessWidget {
  const _Segments({
    required this.tabs,
    required this.selected,
    required this.onSelect,
    this.docCount,
  });

  /// Which tabs this role gets. Not `TripTab.values` — see `_TripTabsState`.
  final List<TripTab> tabs;

  final TripTab selected;
  final ValueChanged<TripTab> onSelect;

  /// Drawn as a count beside "Docs" so a trip with papers on it says so
  /// without the tab being opened. Hidden at 0 and while unknown — a "0"
  /// badge is noise, and a guessed one is a claim.
  final int? docCount;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surface1,
        borderRadius: Radii.controlBorder,
      ),
      child: Row(
        children: [
          for (final tab in tabs)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(tab),
                child: Container(
                  decoration: BoxDecoration(
                    color: tab == selected ? c.surface3 : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          tab.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.label.copyWith(
                            color: tab == selected ? c.text : c.textMuted,
                            fontWeight: tab == selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (tab == TripTab.docs && (docCount ?? 0) > 0) ...[
                        const SizedBox(width: 5),
                        _CountPill(count: docCount!),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Semantics(
      label: '$count ${count == 1 ? 'paper' : 'papers'}',
      excludeSemantics: true,
      child: Container(
        constraints: const BoxConstraints(minWidth: 18),
        height: 18,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: c.border),
        ),
        child: Text(
          count > 99 ? '99+' : '$count',
          style: t.caption
              .copyWith(color: c.textMuted, fontWeight: FontWeight.w600)
              .tnum,
        ),
      ),
    );
  }
}

class _LedgerPanel extends StatelessWidget {
  const _LedgerPanel({
    required this.tab,
    required this.state,
    this.onTap,
    this.onAdd,
  });

  final TripTab tab;
  final LedgerState? state;

  /// Null where the ledger is read-only, or the role may not edit it.
  final ValueChanged<LedgerEntry>? onTap;
  final VoidCallback? onAdd;

  Widget _addButton() => Padding(
    padding: const EdgeInsets.only(bottom: Space.s3),
    child: Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: onAdd,
        icon: const Icon(Icons.add, size: 18),
        label: Text(
          tab == TripTab.hire ? 'Pay the lorry owner' : 'Add a charge',
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    if (state == null || state!.loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Space.s5),
        child: Column(
          children: [
            SkeletonBox(width: double.infinity, height: 16),
            SizedBox(height: Space.s3),
            SkeletonBox(width: double.infinity, height: 16),
          ],
        ),
      );
    }

    if (state!.denied) {
      return _Note(
        icon: Icons.lock_outline,
        // Not "nothing here" — this role is not allowed to see it, which is a
        // different fact and one the reader can act on.
        text: 'Your role cannot see ${tab.label.toLowerCase()} on a trip.',
      );
    }

    if (state!.failed) {
      return _Note(
        icon: Icons.cloud_off_outlined,
        text: "Couldn't load ${tab.label.toLowerCase()}.",
      );
    }

    final ledger = state!.ledger ?? Ledger.empty;
    if (ledger.isEmpty) {
      final note = _Note(
        icon: Icons.receipt_long_outlined,
        text: switch (tab) {
          TripTab.charges => 'No charges on this trip.',
          TripTab.payments => 'Nothing received against this trip yet.',
          TripTab.expenses => 'No expenses logged for this trip.',
          TripTab.hire => 'Nothing paid to the lorry owner yet.',
          TripTab.docs => 'No papers filed against this trip.',
        },
      );
      if (onAdd == null) return note;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [note, _addButton()],
      );
    }

    return Column(
      children: [
        for (var i = 0; i < ledger.entries.length; i++) ...[
          if (i != 0) Divider(height: 1, color: c.border),
          onTap == null
              ? _Row(entry: ledger.entries[i])
              : InkWell(
                  onTap: () => onTap!(ledger.entries[i]),
                  child: _Row(entry: ledger.entries[i]),
                ),
        ],
        Divider(height: 1, color: c.border),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s3 + 1),
          child: Row(
            children: [
              Text(
                '${ledger.entries.length} '
                '${ledger.entries.length == 1 ? "entry" : "entries"}',
                style: t.caption.copyWith(color: c.textDim),
              ),
              const Spacer(),
              Text(
                ledger.total.format(),
                style: t.bodyStrong.copyWith(color: c.text).tnum,
              ),
            ],
          ),
        ),
        if (onAdd != null) ...[
          Divider(height: 1, color: c.border),
          const SizedBox(height: Space.s2),
          _addButton(),
        ],
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.entry});

  final LedgerEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(color: c.text),
                      ),
                    ),
                    if (entry.hasAttachment) ...[
                      const SizedBox(width: 6),
                      Icon(Icons.attach_file, size: 13, color: c.textDim),
                    ],
                    if (entry.txnNo != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        entry.txnNo!,
                        style: t.caption.copyWith(color: c.textDim).tnum,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  [
                    if (entry.date != null) shortDate(entry.date!),
                    if (entry.tag != null) entry.tag!,
                    if (entry.note != null) entry.note!,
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
            entry.signPositive
                ? entry.amount.format(signed: true)
                : entry.amount.format(),
            style: t.body
                .copyWith(color: entry.signPositive ? c.success : c.text)
                .tnum,
          ),
        ],
      ),
    );
  }
}

/// The Docs tab reads the document library the app already keeps rather than
/// asking the server again: papers are filed against a trip by `owner_type`
/// and `owner_id`, so the rows are already in hand and the tab works offline.
class _DocsPanel extends ConsumerWidget {
  const _DocsPanel({required this.tripId, this.serverCount});

  final String tripId;

  /// What the server says it holds. Can be more than the library has: it also
  /// counts freight memos, which this app does not list, and anything filed
  /// since the library last synced.
  final int? serverCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(documentControllerProvider);

    if (state.library == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: Space.s5),
        child: SkeletonBox(width: double.infinity, height: 16),
      );
    }

    final docs = ref
        .read(documentControllerProvider.notifier)
        .all
        .where((d) => d.ownerType == DocOwner.trip && d.ownerId == tripId)
        .toList();

    final unseen = (serverCount ?? 0) - docs.length;

    if (docs.isEmpty) {
      // "No papers" under a badge that says 2 would be the tab contradicting
      // itself.
      return _Note(
        icon: Icons.folder_open_outlined,
        text: unseen > 0
            ? '${_papers(unseen)} on this trip, none of them here yet — '
                  'freight memos, or papers added since the last sync.'
            : 'No papers filed against this trip.',
      );
    }

    return Column(
      children: [
        for (var i = 0; i < docs.length; i++) ...[
          if (i != 0) Divider(height: 1, color: c.border),
          // These rows listed a trip's papers but had no tap target at all, so
          // the only way to open one was to leave the trip and find it again
          // in the library. The detail screen owns open, rename, share and
          // delete, so it is the right destination rather than a second viewer.
          InkWell(
            onTap: () =>
                context.push('/documents/${Uri.encodeComponent(docs[i].id)}'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.s3),
              child: Row(
                children: [
                  Icon(
                    docs[i].isPdf
                        ? Icons.picture_as_pdf_outlined
                        : Icons.image_outlined,
                    size: 18,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          docs[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.body.copyWith(color: c.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          docs[i].subtitle,
                          style: t.caption.copyWith(color: c.textDim).tnum,
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 18, color: c.textDim),
                ],
              ),
            ),
          ),
        ],
        if (unseen > 0) ...[
          Divider(height: 1, color: c.border),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s3),
            child: Text(
              '+ ${_papers(unseen)} not shown here — freight memos, or '
              'papers added since the last sync.',
              style: t.caption.copyWith(color: c.textDim),
            ),
          ),
        ],
      ],
    );
  }

  static String _papers(int n) => n == 1 ? '1 paper' : '$n papers';
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s5),
      child: Row(
        children: [
          Icon(icon, size: 17, color: c.textDim),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Text(text, style: t.body.copyWith(color: c.textMuted)),
          ),
        ],
      ),
    );
  }
}
