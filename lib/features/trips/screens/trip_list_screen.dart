import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/trip.dart';
import '../trip_controller.dart';
import '../widgets/trip_bits.dart';

/// Board 11 — F4-01, 02, 03.
///
/// Six facts per card, ordered so the eye lands on the badge, then the route,
/// then the balance: the three things a scanning owner actually wants.
class TripListScreen extends ConsumerStatefulWidget {
  const TripListScreen({super.key});

  @override
  ConsumerState<TripListScreen> createState() => _TripListScreenState();
}

class _TripListScreenState extends ConsumerState<TripListScreen> {
  final _scroll = ScrollController();
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    // Fetch a screen early rather than at the very bottom, so the next page
    // is usually already there by the time the thumb gets to it.
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 600) {
      ref.read(tripListProvider.notifier).loadMore();
    }
  }

  void _onSearchChanged(String q) {
    // One request per pause, not per keystroke: the server runs a regex over
    // trip number, LR, both route ends, plate and party name for each one.
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      ref.read(tripListProvider.notifier).setSearch(q);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = ref.watch(tripListProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Trips'),
        actions: [
          IconButton(
            tooltip: 'Bilties',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: () => context.push('/trips/bilties'),
          ),
          if (ref.watch(permissionsProvider).can(Res.trips, Act.create))
            IconButton(
              tooltip: 'Upload trips',
              icon: const Icon(Icons.upload_file_outlined),
              onPressed: () => context.push('/trips/upload'),
            ),
          if (ref.watch(permissionsProvider).can(Res.trips, Act.create))
            IconButton(
              tooltip: 'New trip',
              icon: const Icon(Icons.add),
              onPressed: () => context.push('/trips/new'),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(tripListProvider.notifier).refresh(),
        child: Column(
          children: [
            _Header(
              controller: _searchCtrl,
              onSearch: _onSearchChanged,
              state: state,
            ),
            Expanded(child: _body(state)),
          ],
        ),
      ),
    );
  }

  Widget _body(TripListState state) {
    final c = context.colors;

    if (state.loading && !state.hasData) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s2,
          Space.gutter,
          Space.s8,
        ),
        children: const [
          SkeletonBox(width: double.infinity, height: 132, radius: 12),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 132, radius: 12),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 132, radius: 12),
        ],
      );
    }

    if (!state.hasData && state.error != null) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ErrorState(
              message: "Couldn't load trips",
              onRetry: () => ref.read(tripListProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (!state.hasData) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: EmptyState(
              icon: state.isFiltered ? Icons.search_off : Icons.route_outlined,
              title: state.isFiltered
                  ? 'No ${state.filter.label.toLowerCase()} trips'
                  : 'No trips yet',
              body: state.isFiltered
                  ? 'Nothing under this filter. There may be trips under '
                        'another one.'
                  : 'Trips you create will show up here, newest first.',
              action: state.isFiltered
                  ? OutlinedButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        _debounce?.cancel();
                        ref.read(tripListProvider.notifier)
                          ..setSearch('')
                          ..setFilter(TripFilter.all);
                      },
                      child: const Text('Show all trips'),
                    )
                  : null,
            ),
          ),
        ],
      );
    }

    return ListView.separated(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s2,
        Space.gutter,
        Space.s8 * 2,
      ),
      itemCount: state.trips.length + (state.hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
      itemBuilder: (context, i) {
        if (i >= state.trips.length) {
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
        final trip = state.trips[i];
        return TripCard(
          trip: trip,
          onTap: () => context.push('/trips/${Uri.encodeComponent(trip.id)}'),
        );
      },
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({
    required this.controller,
    required this.onSearch,
    required this.state,
  });

  final TextEditingController controller;
  final ValueChanged<String> onSearch;
  final TripListState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final notifier = ref.read(tripListProvider.notifier);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s3,
          ),
          child: TextField(
            controller: controller,
            onChanged: onSearch,
            textInputAction: TextInputAction.search,
            style: t.body.copyWith(color: c.text),
            decoration: InputDecoration(
              hintText: 'LR number, party, lorry',
              prefixIcon: Icon(Icons.search, size: 20, color: c.textDim),
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: Icon(Icons.close, size: 18, color: c.textDim),
                      onPressed: () {
                        controller.clear();
                        onSearch('');
                      },
                    ),
            ),
          ),
        ),
        // Scrolls horizontally and must never wrap to a second line.
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
            children: [
              for (final f in TripFilter.values)
                Padding(
                  padding: const EdgeInsets.only(right: Space.s2),
                  child: FilterChipPill(
                    label: f.label,
                    // Only the selected chip carries a count, because it is
                    // the only one the server has told us the size of.
                    count: f == state.filter ? state.total : null,
                    colour: f.rung == null ? c.primary : c.status[f.rung!.wire],
                    selected: f == state.filter,
                    onTap: () => notifier.setFilter(f),
                  ),
                ),
            ],
          ),
        ),
        if (state.offline && state.fetchedAt != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              0,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: StaleChip(fetchedAt: state.fetchedAt!),
            ),
          ),
        const SizedBox(height: Space.s2),
      ],
    );
  }
}
