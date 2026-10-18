import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/money/money.dart';
import '../../core/net/retry_token.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/time/ist.dart';
import '../../ui/widgets/states.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'emi.dart';
import 'tools_repository.dart';

/// Saving needs `tools:write` on the server, which only the owner's and the
/// admin's `*` grant gives today — every other built-in role has
/// `tools: ['read']`. Anyone may still work a loan out.
bool canSaveLoans(SessionAccess a) => a.can(Res.tools, 'write');

const maxQuotes = 3;

/// F-156 — a lorry loan's EMI, and up to three lenders' quotes side by
/// side: the true reducing rate behind a flat quote, the total each costs,
/// and the year-by-year split. Saved quotes are shared with the web.
class EmiScreen extends ConsumerStatefulWidget {
  const EmiScreen({super.key, this.initial});

  /// A saved quote or comparison, reopened.
  final List<LoanQuote>? initial;

  @override
  ConsumerState<EmiScreen> createState() => _EmiScreenState();
}

class _EmiScreenState extends ConsumerState<EmiScreen> {
  late final List<LoanQuote> _quotes = [
    ...?widget.initial,
    if (widget.initial == null || widget.initial!.isEmpty) const LoanQuote(),
  ];
  int _shown = 0;
  final _retry = RetryToken();
  bool _saving = false;

  LoanQuote get _q => _quotes[_shown];
  void _set(LoanQuote q) => setState(() => _quotes[_shown] = q);

  int? get _cheapest {
    int? best;
    for (var i = 0; i < _quotes.length; i++) {
      final r = _quotes[i].result;
      if (r == null) continue;
      if (best == null || r.totalPayable < _quotes[best].result!.totalPayable) {
        best = i;
      }
    }
    return _quotes.where((q) => q.valid).length < 2 ? null : best;
  }

  Future<void> _save() async {
    final valid = _quotes.where((q) => q.valid).toList();
    if (valid.isEmpty) return;
    final name = await _askName(valid.length > 1);
    if (name == null || !mounted) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(toolsRepositoryProvider);
    try {
      if (valid.length == 1) {
        final body = valid.single.body(name: name);
        await repo.saveLoan(
          body,
          idempotencyKey: _retry.attempt(jsonEncode(body)).key,
        );
      } else {
        final bodies = [for (final q in valid) q.body(name: name)];
        await repo.saveComparison(
          bodies,
          idempotencyKey: _retry.attempt(jsonEncode(bodies)).key,
        );
      }
      ref.invalidate(savedLoansProvider);
      messenger.showSnackBar(const SnackBar(content: Text('Saved.')));
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was saved.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<String?> _askName(bool comparison) => showDialog<String>(
    context: context,
    builder: (_) =>
        _NameDialog(comparison: comparison, initial: _quotes.first.lender),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final canSave = canSaveLoans(ref.watch(accessProvider));
    final r = _q.result;
    final cheapest = _cheapest;

    Widget line(String k, String v, {bool strong = false, Color? colour}) =>
        Padding(
          padding: const EdgeInsets.only(top: Space.s2),
          child: Row(
            children: [
              Expanded(
                child: Text(k, style: t.body.copyWith(color: c.textMuted)),
              ),
              Text(
                v,
                style: (strong ? t.titleM : t.bodyStrong)
                    .copyWith(color: colour ?? c.text)
                    .tnum,
              ),
            ],
          ),
        );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Loan EMI'),
        actions: [
          IconButton(
            tooltip: 'Saved',
            icon: const Icon(Icons.bookmarks_outlined),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const SavedLoansScreen()),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          // One tab per quote; add up to three to compare.
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < _quotes.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s2),
                    child: InputChip(
                      label: Text(
                        _quotes[i].lender.isEmpty
                            ? 'Quote ${i + 1}'
                            : _quotes[i].lender,
                      ),
                      avatar: i == cheapest
                          ? Icon(Icons.star, size: 16, color: c.success)
                          : null,
                      selected: i == _shown,
                      onPressed: () => setState(() => _shown = i),
                      onDeleted: _quotes.length == 1
                          ? null
                          : () => setState(() {
                              _quotes.removeAt(i);
                              _shown = _shown.clamp(0, _quotes.length - 1);
                            }),
                    ),
                  ),
                if (_quotes.length < maxQuotes)
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 16),
                    label: const Text('Compare another'),
                    onPressed: () => setState(() {
                      // Start from this quote: usually only the lender and
                      // the rate differ.
                      _quotes.add(_q.copyWith(lender: ''));
                      _shown = _quotes.length - 1;
                    }),
                  ),
              ],
            ),
          ),
          const SizedBox(height: Space.s3),
          _QuoteForm(
            key: ValueKey('quote-$_shown-${_quotes.length}'),
            quote: _q,
            onChanged: _set,
          ),
          const SizedBox(height: Space.s4),
          if (r != null)
            Container(
              padding: const EdgeInsets.all(Space.s4),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: Radii.cardBorder,
                border: Border.all(color: c.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  line(
                    'EMI',
                    '${r.emi.format()} / month',
                    strong: true,
                    colour: c.primary,
                  ),
                  line('Total interest', r.totalInterest.format()),
                  line('Total to pay', r.totalPayable.format()),
                  if (r.reducingEquivalent case final eq?)
                    Padding(
                      padding: const EdgeInsets.only(top: Space.s3),
                      child: Text(
                        '${_pct(_q.rate)} flat is really ${_pct(eq)} on a '
                        'reducing balance — compare lenders on that.',
                        style: t.body.copyWith(color: c.warning),
                      ),
                    ),
                ],
              ),
            )
          else
            Text(
              'Enter the loan amount, rate and months to see the EMI.',
              style: t.body.copyWith(color: c.textMuted),
            ),
          if (_quotes.where((q) => q.valid).length > 1) ...[
            const SizedBox(height: Space.s4),
            Text('Side by side', style: t.titleM.copyWith(color: c.text)),
            const SizedBox(height: Space.s2),
            _Comparison(quotes: _quotes, cheapest: cheapest),
          ],
          if (r != null) ...[
            const SizedBox(height: Space.s4),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text(
                'Year by year',
                style: t.bodyStrong.copyWith(color: c.text),
              ),
              children: [
                for (final y in _q.byYear)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 64,
                          child: Text(
                            'Year ${y.year}',
                            style: t.caption.copyWith(color: c.textMuted),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            'Principal ${y.principal.format()} · interest ${y.interest.format()}',
                            style: t.caption.copyWith(color: c.text).tnum,
                          ),
                        ),
                        Text(
                          y.balance.format(),
                          style: t.caption.copyWith(color: c.textDim).tnum,
                        ),
                      ],
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Right: still owed at the year\'s end',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
              ],
            ),
          ],
          if (canSave && _quotes.any((q) => q.valid)) ...[
            const SizedBox(height: Space.s4),
            OutlinedButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.bookmark_add_outlined, size: 18),
              label: Text(
                _quotes.where((q) => q.valid).length > 1
                    ? 'Save the comparison'
                    : 'Save this quote',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Owns its controller, so the field outlives the dialog's closing
/// animation — disposing it as soon as the dialog returned did not.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.comparison, required this.initial});

  final bool comparison;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.comparison ? 'Save these quotes' : 'Save this quote'),
    content: TextField(
      controller: _c,
      autofocus: true,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        labelText: 'Name',
        hintText: 'New Tata 4825, Oct 2026',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _c.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}

String _pct(double p) =>
    '${p == p.roundToDouble() ? p.toInt() : p.toStringAsFixed(2)}%';

class _QuoteForm extends StatefulWidget {
  const _QuoteForm({super.key, required this.quote, required this.onChanged});

  final LoanQuote quote;
  final ValueChanged<LoanQuote> onChanged;

  @override
  State<_QuoteForm> createState() => _QuoteFormState();
}

class _QuoteFormState extends State<_QuoteForm> {
  static String _n(num v) =>
      v == 0 ? '' : (v == v.roundToDouble() ? '${v.toInt()}' : '$v');

  late final _lender = TextEditingController(text: widget.quote.lender);
  late final _amount = TextEditingController(text: _n(widget.quote.amount));
  late final _rate = TextEditingController(text: _n(widget.quote.rate));
  late final _months = TextEditingController(text: _n(widget.quote.months));

  @override
  void dispose() {
    for (final c in [_lender, _amount, _rate, _months]) {
      c.dispose();
    }
    super.dispose();
  }

  void _push() => widget.onChanged(
    widget.quote.copyWith(
      lender: _lender.text.trim(),
      amount: (Money.tryParse(_amount.text)?.paise ?? 0) / 100,
      rate: double.tryParse(_rate.text.trim()) ?? 0,
      months: int.tryParse(_months.text.trim()) ?? 0,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final q = widget.quote;
    final digits = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _lender,
          textCapitalization: TextCapitalization.words,
          onChanged: (_) => _push(),
          decoration: const InputDecoration(labelText: 'Lender (optional)'),
        ),
        const SizedBox(height: Space.s3),
        DropdownButtonFormField<String>(
          initialValue: loanAssets.any((a) => a.$1 == q.asset)
              ? q.asset
              : 'truck',
          decoration: const InputDecoration(labelText: 'For'),
          items: [
            for (final (id, label) in loanAssets)
              DropdownMenuItem(value: id, child: Text(label)),
          ],
          onChanged: (v) => widget.onChanged(q.copyWith(asset: v)),
        ),
        const SizedBox(height: Space.s3),
        TextField(
          key: const Key('emi-amount'),
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: digits,
          onChanged: (_) => _push(),
          decoration: const InputDecoration(
            labelText: 'Loan amount',
            prefixText: '₹ ',
          ),
        ),
        const SizedBox(height: Space.s3),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('emi-rate'),
                controller: _rate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: digits,
                onChanged: (_) => _push(),
                decoration: const InputDecoration(
                  labelText: 'Interest',
                  suffixText: '% a year',
                ),
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: TextField(
                key: const Key('emi-months'),
                controller: _months,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => _push(),
                decoration: const InputDecoration(
                  labelText: 'Term',
                  suffixText: 'months',
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.s3),
        SegmentedButton<RateType>(
          showSelectedIcon: false,
          segments: [
            for (final r in RateType.values)
              ButtonSegment(value: r, label: Text(r.label)),
          ],
          selected: {q.rateType},
          onSelectionChanged: (v) =>
              widget.onChanged(q.copyWith(rateType: v.first)),
        ),
        const SizedBox(height: Space.s1),
        Text(
          q.rateType == RateType.flat
              ? 'Flat: interest on the whole amount for the whole term.'
              : 'Reducing: interest only on what is still owed — what banks quote.',
          style: t.caption.copyWith(color: c.textDim),
        ),
      ],
    );
  }
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.quotes, required this.cheapest});

  final List<LoanQuote> quotes;
  final int? cheapest;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final rows = <(String, String Function(LoanQuote, LoanResult))>[
      ('EMI', (q, r) => r.emi.format()),
      ('Real rate', (q, r) => _pct(r.reducingEquivalent ?? q.rate)),
      ('Interest', (q, r) => r.totalInterest.format()),
      ('Total', (q, r) => r.totalPayable.format()),
    ];
    final cols = [
      for (var i = 0; i < quotes.length; i++)
        if (quotes[i].result case final r?) (i, quotes[i], r),
    ];
    final best = cheapest == null
        ? null
        : quotes[cheapest!].result!.totalPayable;
    return Table(
      columnWidths: const {0: IntrinsicColumnWidth()},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          children: [
            const SizedBox.shrink(),
            for (final (i, q, _) in cols)
              Padding(
                padding: const EdgeInsets.all(4),
                child: Text(
                  q.lender.isEmpty ? 'Quote ${i + 1}' : q.lender,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.caption.copyWith(
                    color: i == cheapest ? c.success : c.textMuted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
          ],
        ),
        for (final (label, value) in rows)
          TableRow(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 8, 4),
                child: Text(
                  label,
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              ),
              for (final (i, q, r) in cols)
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    value(q, r),
                    textAlign: TextAlign.right,
                    style: t.label
                        .copyWith(color: i == cheapest ? c.success : c.text)
                        .tnum,
                  ),
                ),
            ],
          ),
        if (best != null)
          TableRow(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 4, 8, 4),
                child: Text(
                  'Costs more by',
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              ),
              for (final (i, _, r) in cols)
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    i == cheapest
                        ? 'cheapest'
                        : (r.totalPayable - best).format(),
                    textAlign: TextAlign.right,
                    style: t.caption
                        .copyWith(color: i == cheapest ? c.success : c.warning)
                        .tnum,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

final savedLoansProvider = FutureProvider.autoDispose<List<SavedLoan>>(
  (ref) => ref.watch(toolsRepositoryProvider).savedLoans(),
);

/// The company's saved quotes and comparisons, newest first.
class SavedLoansScreen extends ConsumerWidget {
  const SavedLoansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(savedLoansProvider);
    final canDelete = ref.watch(accessProvider).can(Res.tools, Act.delete);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Saved quotes')),
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load them",
          onRetry: () => ref.invalidate(savedLoansProvider),
        ),
        data: (rows) => rows.isEmpty
            ? const EmptyState(
                icon: Icons.bookmarks_outlined,
                title: 'Nothing saved yet',
                body:
                    'Save a quote, or a comparison of a few, to come back to it.',
              )
            : ListView.separated(
                padding: const EdgeInsets.all(Space.gutter),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
                itemBuilder: (context, i) {
                  final s = rows[i];
                  final first = s.quotes.first.quote;
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      onTap: () => Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (_) => EmiScreen(
                            initial: [for (final q in s.quotes) q.quote],
                          ),
                        ),
                      ),
                      title: Text(
                        s.isComparison
                            ? '${s.quotes.length} quotes compared'
                            : (s.name.isEmpty
                                  ? (first.lender.isEmpty
                                        ? 'Quote'
                                        : first.lender)
                                  : s.name),
                        style: t.bodyStrong,
                      ),
                      subtitle: Text(
                        [
                          Money.fromPaise(
                            (first.amount * 100).round(),
                          ).format(),
                          '${first.months} months',
                          if (s.isComparison)
                            s.quotes
                                .map((q) => q.quote.lender)
                                .where((l) => l.isNotEmpty)
                                .join(' / ')
                          else
                            '${_pct(first.rate)} ${first.rateType.label.toLowerCase()}',
                          if (s.at case final at?) shortDate(at),
                        ].where((x) => x.isNotEmpty).join(' · '),
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                      trailing: canDelete
                          ? IconButton(
                              tooltip: 'Delete',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () async {
                                final messenger = ScaffoldMessenger.of(context);
                                try {
                                  await ref
                                      .read(toolsRepositoryProvider)
                                      .deleteLoan(
                                        s.id,
                                        cascade: s.isComparison,
                                      );
                                  ref.invalidate(savedLoansProvider);
                                } on ApiError catch (e) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        e.isTransport
                                            ? 'No signal.'
                                            : e.message,
                                      ),
                                    ),
                                  );
                                }
                              },
                            )
                          : null,
                    ),
                  );
                },
              ),
      ),
    );
  }
}
