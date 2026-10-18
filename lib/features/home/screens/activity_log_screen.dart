import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../activity_log.dart';
import '../models/dashboard.dart';
import '../widgets/home_bits.dart';

/// F-153 — the web's Activity logs: every recorded action, searchable and
/// filtered by kind, loading more as the list scrolls. Opened from Home's
/// Recent activity.
class ActivityLogScreen extends ConsumerStatefulWidget {
  const ActivityLogScreen({super.key});

  @override
  ConsumerState<ActivityLogScreen> createState() => _ActivityLogScreenState();
}

class _ActivityLogScreenState extends ConsumerState<ActivityLogScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  String _entity = '';
  final _items = <ActivityItem>[];
  int _total = 0;
  int _page = 0;
  bool _loading = false;
  ApiError? _error;

  /// Bumped on every new query, so a slow answer to an old one is dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _more();
    });
    Future.microtask(_restart);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _hasMore => _items.length < _total;

  Future<void> _restart() async {
    _generation++;
    setState(() {
      _items.clear();
      _total = 0;
      _page = 0;
      _error = null;
      _loading = false;
    });
    await _more();
  }

  Future<void> _more() async {
    if (_loading || (_page > 0 && !_hasMore)) return;
    final gen = _generation;
    setState(() => _loading = true);
    try {
      final p = await ref
          .read(activityLogRepositoryProvider)
          .page(page: _page + 1, search: _search.text, entity: _entity);
      if (!mounted || gen != _generation) return;
      setState(() {
        _page++;
        _items.addAll(p.items);
        _total = p.total;
        _loading = false;
      });
    } on ApiError catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _typed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _restart);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final filtered = _entity.isNotEmpty || _search.text.trim().isNotEmpty;

    Widget body;
    if (_items.isEmpty && _loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_items.isEmpty && _error != null) {
      body = ErrorState(
        message: _error!.isTransport ? 'No signal' : "Couldn't load the log",
        onRetry: _restart,
      );
    } else if (_items.isEmpty) {
      body = EmptyState(
        icon: Icons.history,
        title: filtered ? 'Nothing matches' : 'Nothing recorded yet',
        // Today only invoices write to this log on the server. Saying so
        // stops an owner hunting for trips that were never recorded here.
        body: _entity.isNotEmpty && _entity != 'invoice'
            ? 'The server records invoice events here so far — creating, '
                  'approving, paying and voiding them. Other kinds will '
                  'appear once it records them.'
            : filtered
            ? 'Try fewer words, or All.'
            : 'Invoice events show up here as they happen.',
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _restart,
        child: ListView.separated(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s2,
            Space.gutter,
            Space.s8,
          ),
          itemCount: _items.length + 1,
          separatorBuilder: (_, i) => i < _items.length - 1
              ? Divider(height: 1, color: c.border)
              : const SizedBox.shrink(),
          itemBuilder: (context, i) {
            if (i == _items.length) {
              return Padding(
                padding: const EdgeInsets.all(Space.s4),
                child: Center(
                  child: _loading
                      ? const CircularProgressIndicator()
                      : _error != null
                      ? TextButton(
                          onPressed: _more,
                          child: const Text('Couldn\'t load more — try again'),
                        )
                      : Text(
                          _hasMore ? '' : 'That is everything — $_total in all',
                          style: t.caption.copyWith(color: c.textDim),
                        ),
                ),
              );
            }
            final item = _items[i];
            return GestureDetector(
              onLongPress: item.at == null
                  ? null
                  : () => ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(longDate(item.at!)))),
              child: ActivityRow(item: item),
            );
          },
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Activity log')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s2,
              Space.gutter,
              0,
            ),
            child: TextField(
              controller: _search,
              onChanged: _typed,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search what happened or who did it',
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          _search.clear();
                          _restart();
                        },
                      ),
              ),
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: Space.gutter,
                vertical: Space.s2,
              ),
              children: [
                for (final (id, label) in activityEntities)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s2),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: id == _entity,
                      onSelected: (_) {
                        if (id == _entity) return;
                        _entity = id;
                        _restart();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}
