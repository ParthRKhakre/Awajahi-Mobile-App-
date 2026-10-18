import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../contacts_controller.dart';
import '../bulk_import.dart';
import '../models/contact.dart';
import 'bulk_import_screen.dart';

/// F7-01 … F7-04 — the last "Coming soon" card.
///
/// Four lists behind one screen, because they answer the same question:
/// "who is this, and where do we stand." Only the balance differs, and it
/// differs in a way that matters — see [BalanceMeaning].
class ContactsScreen extends ConsumerStatefulWidget {
  const ContactsScreen({super.key, this.initial = ContactKind.customers});

  final ContactKind initial;

  @override
  ConsumerState<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends ConsumerState<ContactsScreen> {
  /// The lists this role may read, in the order the chips show them.
  ///
  /// Resolved once. The permission map does not change while a screen is up —
  /// only a tenant switch changes it, and that rebuilds the route.
  late final List<ContactKind> _kinds;

  late ContactKind _kind;

  String _query = '';
  final _search = TextEditingController();

  /// Drivers only: where they are right now. Null shows everyone.
  DriverAvailability? _availability;

  @override
  void initState() {
    super.initState();
    final access = ref.read(accessProvider);
    _kinds = [
      for (final k in ContactKind.values)
        if (access.canRead(k.resource)) k,
    ];
    // Home's Fleet card arrives with `?kind=lorries`, and a link can name any
    // of the four. Falling back rather than honouring it keeps a role off a
    // list it cannot read — and off the request for it, which would 403.
    _kind = _kinds.contains(widget.initial)
        ? widget.initial
        : (_kinds.isEmpty ? widget.initial : _kinds.first);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  static BulkKind _bulkKindOf(ContactKind k) => switch (k) {
    ContactKind.customers => BulkKind.customers,
    ContactKind.suppliers => BulkKind.suppliers,
    ContactKind.drivers => BulkKind.drivers,
    ContactKind.lorries => BulkKind.lorries,
  };

  Future<void> _bulkImport() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BulkImportScreen(kind: _bulkKindOf(_kind)),
      ),
    );
    if (added == true) {
      await ref.read(contactsProvider(_kind).notifier).refresh();
    }
  }

  Future<void> _bulkDelete(List<String> truckNos) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => LorryBulkDeleteSheet(truckNos: truckNos),
    );
    if (changed == true) {
      await ref.read(contactsProvider(ContactKind.lorries).notifier).refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    // The router's guard makes this unreachable in the app — it needs one of
    // the four to let you in. Here so the screen answers for itself rather
    // than fetching a list it has no business asking for.
    if (_kinds.isEmpty) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
          title: const Text('Contacts'),
        ),
        body: const DeniedState(what: 'the contact book'),
      );
    }

    final state = ref.watch(contactsProvider(_kind));

    // Filtered here rather than on the server: these lists arrive whole, so
    // a round trip per keystroke would be slower than a scan of a few hundred
    // rows, and it keeps searching working with no signal.
    final q = _query.trim().toLowerCase();
    final byAvailability = _kind == ContactKind.drivers && _availability != null
        ? state.rows.where((r) => r.availability == _availability).toList()
        : state.rows;
    final rows = q.isEmpty
        ? byAvailability
        : byAvailability
              .where(
                (r) =>
                    r.name.toLowerCase().contains(q) ||
                    (r.phone ?? '').contains(q) ||
                    (r.subtitle ?? '').toLowerCase().contains(q),
              )
              .toList();
    final canAdd = ref
        .watch(permissionsProvider)
        .can(_kind.resource, Act.create);
    final canDeleteLorries = ref
        .watch(permissionsProvider)
        .can(Res.trucks, Act.delete);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Contacts & fleet'),
        actions: [
          // F-158.
          if (canAdd || (_kind == ContactKind.lorries && canDeleteLorries))
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (v) => v == 'import'
                  ? _bulkImport()
                  : _bulkDelete(state.rows.map((r) => r.id).toList()),
              itemBuilder: (_) => [
                if (canAdd)
                  PopupMenuItem(
                    value: 'import',
                    child: Text(
                      'Import ${_kind.label.toLowerCase()} from Excel',
                    ),
                  ),
                if (_kind == ContactKind.lorries &&
                    canDeleteLorries &&
                    state.rows.isNotEmpty)
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete several lorries'),
                  ),
              ],
            ),
        ],
      ),
      floatingActionButton: canAdd
          ? FloatingActionButton.extended(
              onPressed: () => context.push('/contacts/new/${_kind.key}'),
              icon: const Icon(Icons.add),
              label: Text('Add ${_kind.one}'),
            )
          : null,
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(contactsProvider(_kind).notifier).refresh(),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.gutter,
                0,
                Space.gutter,
                Space.s3,
              ),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  hintText: 'Search ${_kind.label.toLowerCase()}',
                  prefixIcon: Icon(Icons.search, size: 20, color: c.textDim),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: Icon(Icons.close, size: 18, color: c.textDim),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
              ),
            ),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
                children: [
                  for (final k in _kinds)
                    Padding(
                      padding: const EdgeInsets.only(right: Space.s2),
                      child: _Chip(
                        label: k.label,
                        // Only the selected list's size is known for certain;
                        // the others may not have loaded yet.
                        count: k == _kind ? state.rows.length : null,
                        selected: k == _kind,
                        onTap: () => setState(() {
                          _kind = k;
                          _availability = null;
                        }),
                      ),
                    ),
                ],
              ),
            ),
            if (_kind == ContactKind.drivers)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  Space.s3,
                  Space.gutter,
                  0,
                ),
                child: Wrap(
                  spacing: Space.s2,
                  children: [
                    for (final a in DriverAvailability.values)
                      FilterChip(
                        label: Text(a.label),
                        selected: _availability == a,
                        onSelected: (on) =>
                            setState(() => _availability = on ? a : null),
                      ),
                  ],
                ),
              ),
            if (state.offline && state.fetchedAt != null)
              Padding(
                padding: const EdgeInsets.only(top: Space.s3),
                child: StaleChip(fetchedAt: state.fetchedAt!),
              ),
            const SizedBox(height: Space.s3),
            Expanded(child: _body(state, rows)),
          ],
        ),
      ),
    );
  }

  Widget _body(ContactsState state, List<Contact> rows) {
    final c = context.colors;

    if (state.loading && !state.hasData) {
      return ListView(
        padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
        children: const [
          SkeletonBox(width: double.infinity, height: 56),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 56),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 56),
        ],
      );
    }

    if (state.failed && !state.hasData) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.4,
            child: ErrorState(
              message: "Couldn't load ${_kind.label.toLowerCase()}",
              onRetry: () =>
                  ref.read(contactsProvider(_kind).notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (rows.isEmpty) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.4,
            child: EmptyState(
              icon: _query.isEmpty ? Icons.people_outline : Icons.search_off,
              title: _query.isEmpty
                  ? 'No ${_kind.label.toLowerCase()} yet'
                  : 'No match',
              body: _query.isEmpty
                  ? 'Add a ${_kind.one} and it will show up here.'
                  : 'Nothing matches "$_query".',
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
        Space.s8 * 2,
      ),
      itemCount: rows.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
      itemBuilder: (context, i) => InkWell(
        onTap: () => context.push(
          '/contacts/${rows[i].kind.key}/${Uri.encodeComponent(rows[i].routeId)}',
        ),
        child: _Row(contact: rows[i]),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: selected ? c.tint(c.primary) : Colors.transparent,
          borderRadius: Radii.pillBorder,
          border: Border.all(
            color: selected ? c.primary.withValues(alpha: 0.45) : c.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: t.label.copyWith(
                color: selected ? c.primary : c.textMuted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 6),
              Text(
                '$count',
                style: t.label
                    .copyWith(color: c.primary, fontWeight: FontWeight.w600)
                    .tnum,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.contact});

  final Contact contact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final reading = contact.balanceReading;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s3 + 1),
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
                        contact.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: contact.kind == ContactKind.lorries
                            ? t.plate.copyWith(color: c.text)
                            : t.body.copyWith(color: c.text),
                      ),
                    ),
                    if (contact.inactive) ...[
                      const SizedBox(width: 7),
                      Text(
                        contact.kind == ContactKind.lorries
                            ? 'Blacklisted'
                            : 'Inactive',
                        style: t.caption.copyWith(color: c.danger),
                      ),
                    ],
                  ],
                ),
                if (contact.subtitle != null ||
                    contact.phone != null ||
                    contact.availability != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (contact.availability != null)
                        contact.availability!.label,
                      if (contact.subtitle != null) contact.subtitle!,
                      if (contact.phone != null) contact.phone!,
                    ].join('  ·  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ],
              ],
            ),
          ),
          if (reading != null) ...[
            const SizedBox(width: Space.s3),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  // The label carries the direction, so the figure is shown
                  // without a sign — "You owe −₹5,000" reads as a puzzle.
                  contact.hasBalance ? contact.balanceMagnitude.format() : '—',
                  style: t.body
                      .copyWith(
                        color: !contact.hasBalance
                            ? c.textDim
                            : (reading.weOwe ? c.text : c.warning),
                      )
                      .tnum,
                ),
                const SizedBox(height: 1),
                Text(
                  reading.label,
                  style: t.caption.copyWith(color: c.textDim),
                ),
              ],
            ),
          ],
          // The slot is always there, filled or not: money reads down a
          // column, and a row without a phone number would otherwise push its
          // figure further right than the rows above it.
          const SizedBox(width: Space.s2),
          SizedBox(
            width: 40,
            child: contact.phone == null
                ? null
                : IconButton(
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.phone_outlined,
                      size: 18,
                      color: c.primary,
                    ),
                    tooltip: 'Call ${contact.name}',
                    onPressed: () => launchUrl(
                      Uri(
                        scheme: 'tel',
                        path: contact.phone!.replaceAll(RegExp(r'\s+'), ''),
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
