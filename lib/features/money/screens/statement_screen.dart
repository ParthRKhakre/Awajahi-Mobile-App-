import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../books_repository.dart';
import '../models/books.dart';

/// The books' entries for one customer, supplier, driver or lorry:
/// `GET /ledgers?entity_type&entity_id`, the web's linked-transactions list.
///
/// Fifty at a time, newest first, with "Load more" rather than an endless
/// scroll; a statement is read from the top.
class StatementScreen extends ConsumerStatefulWidget {
  const StatementScreen({
    super.key,
    required this.of,
    required this.id,
    required this.name,
  });

  final StatementOf of;
  final String id;
  final String name;

  @override
  ConsumerState<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends ConsumerState<StatementScreen> {
  final List<StatementLine> _lines = [];
  int _total = 0;
  int _page = 0;
  bool _loading = false;
  ApiError? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_more);
  }

  Future<void> _more() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final next = await ref
          .read(booksRepositoryProvider)
          .statement(widget.of, widget.id, page: _page + 1);
      if (!mounted) return;
      setState(() {
        _page += 1;
        _lines.addAll(next.lines);
        _total = next.total;
      });
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _reload() async {
    setState(() {
      _lines.clear();
      _page = 0;
      _total = 0;
    });
    await _more();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget body;
    if (_lines.isEmpty && _loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_lines.isEmpty && _error != null) {
      body = ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: _error!.status == 403
                ? const DeniedState(what: 'statements')
                : ErrorState(
                    message: "Couldn't load the statement",
                    onRetry: _reload,
                  ),
          ),
        ],
      );
    } else if (_lines.isEmpty) {
      body = ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: const EmptyState(
              icon: Icons.menu_book_outlined,
              title: 'No entries',
              body:
                  'Expenses, advances and invoices against this account '
                  'show up here.',
            ),
          ),
        ],
      );
    } else {
      body = ListView.separated(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s2,
          Space.gutter,
          Space.s8,
        ),
        itemCount: _lines.length + 1,
        separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
        itemBuilder: (_, i) {
          if (i == _lines.length) {
            if (_lines.length >= _total) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s4),
                child: Text(
                  '$_total ${_total == 1 ? 'entry' : 'entries'}',
                  textAlign: TextAlign.center,
                  style: t.caption.copyWith(color: c.textDim),
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.s3),
              child: Center(
                child: TextButton(
                  onPressed: _loading ? null : _more,
                  child: Text(
                    _loading
                        ? 'Loading…'
                        : 'Load more (${_total - _lines.length} left)',
                  ),
                ),
              ),
            );
          }
          final l = _lines[i];
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 54,
                  child: Text(
                    shortDate(l.date),
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l.description ?? l.category ?? l.kindLabel,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(color: c.text),
                      ),
                      Text(
                        [l.kindLabel, ?l.category].join('  ·  '),
                        style: t.caption.copyWith(color: c.textDim),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.s3),
                Text(
                  l.credit
                      ? l.amount.format(signed: true)
                      : '−${l.amount.format()}',
                  style: t.body
                      .copyWith(color: l.credit ? c.success : c.text)
                      .tnum,
                ),
              ],
            ),
          );
        },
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
        title: Text(
          'Statement · ${widget.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: _reload,
        child: body,
      ),
    );
  }
}
