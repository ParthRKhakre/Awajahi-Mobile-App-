import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../capture_controller.dart';
import '../expense_heads.dart';
import '../models/expense_draft.dart';
import '../models/split_draft.dart';
import 'add_expense_screen.dart' show ExpenseHeadSheet, ExpenseLinkSheet;

/// F-143 — one bill, shared across lorries, trips or heads.
///
/// The bill's total, how it was paid and when, its photo, then a line per
/// share. "Share the rest equally" turns the common case — one diesel bill
/// for three lorries — into the total and three lorry taps. Whatever the
/// lines leave over is booked by the server as Unallocated, and the screen
/// says so before it is sent.
class SplitExpenseScreen extends ConsumerStatefulWidget {
  const SplitExpenseScreen({super.key});

  @override
  ConsumerState<SplitExpenseScreen> createState() => _SplitExpenseScreenState();
}

class _SplitExpenseScreenState extends ConsumerState<SplitExpenseScreen> {
  SplitDraft _draft = SplitDraft(date: DateTime.now());
  final _total = TextEditingController();
  final List<TextEditingController> _amounts = [
    TextEditingController(),
    TextEditingController(),
  ];
  bool _saving = false;
  bool _shooting = false;

  @override
  void dispose() {
    _total.dispose();
    for (final c in _amounts) {
      c.dispose();
    }
    super.dispose();
  }

  void _set(SplitDraft d) => setState(() => _draft = d);

  void _line(int i, SplitLine l) => _set(_draft.withLine(i, l));

  void _addLine() {
    if (_draft.lines.length >= SplitDraft.maxLines) return;
    _amounts.add(TextEditingController());
    _set(_draft.addLine());
  }

  void _removeLine(int i) {
    if (_draft.lines.length <= SplitDraft.minLines) return;
    _amounts.removeAt(i).dispose();
    _set(_draft.removeLine(i));
  }

  void _spread() {
    final next = _draft.spreadRemainder();
    for (final (i, l) in next.lines.indexed) {
      if (l.amount != _draft.lines[i].amount) {
        _amounts[i].text = l.amount.toJson();
      }
    }
    _set(next);
  }

  Future<void> _photo() async {
    setState(() => _shooting = true);
    try {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 2000,
      );
      if (shot == null) return;
      var file = File(shot.path);
      try {
        final dir = await getTemporaryDirectory();
        final result = await FlutterImageCompress.compressAndGetFile(
          file.absolute.path,
          '${dir.path}/split_${DateTime.now().millisecondsSinceEpoch}.jpg',
          quality: 75,
          minWidth: 1600,
          minHeight: 1600,
        );
        if (result != null) file = File(result.path);
      } catch (_) {
        // Compression is an optimisation; the original still uploads.
      }
      _set(_draft.copyWith(receiptPath: file.path, receiptMime: 'image/jpeg'));
    } finally {
      if (mounted) setState(() => _shooting = false);
    }
  }

  Future<void> _save() async {
    if (!_draft.canSubmit || _saving) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final err = await ref.read(captureControllerProvider).logSplit(_draft);
    if (!mounted) return;
    if (err != null) {
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(err.message)));
      return;
    }
    HapticFeedback.mediumImpact();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '${_draft.outboxLabel} saved. It goes up as soon as there is '
          'signal.',
        ),
      ),
    );
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final heads =
        ref.watch(expenseHeadsProvider).valueOrNull ?? ExpenseHeads.empty;
    final d = _draft;
    final blocker = d.blocker;
    final left = d.total - d.allocated;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Split a bill'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          TextField(
            controller: _total,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: t.display.copyWith(fontSize: 32, color: c.text).tnum,
            decoration: const InputDecoration(
              labelText: 'Bill total',
              prefixText: '₹ ',
            ),
            onChanged: (v) =>
                _set(d.copyWith(total: Money.tryParse(v) ?? Money.zero)),
          ),
          const SizedBox(height: Space.s3),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final m in PaymentMode.values)
                ChoiceChip(
                  label: Text(m.label),
                  selected: d.mode == m,
                  onSelected: (_) => _set(d.copyWith(mode: m)),
                ),
            ],
          ),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: d.date ?? now,
                      firstDate: DateTime(now.year - 1),
                      lastDate: now,
                    );
                    if (picked != null) _set(d.copyWith(date: picked));
                  },
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text(longDate(d.date ?? DateTime.now())),
                ),
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _shooting ? null : _photo,
                  icon: Icon(
                    d.hasReceipt
                        ? Icons.check_circle_outline
                        : Icons.photo_camera_outlined,
                    size: 18,
                  ),
                  label: Text(d.hasReceipt ? 'Bill photo added' : 'Bill photo'),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.s5),
          Text('Shares', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          for (final (i, line) in d.lines.indexed) ...[
            _LineCard(
              index: i,
              line: line,
              heads: heads,
              amount: _amounts[i],
              canRemove: d.lines.length > SplitDraft.minLines,
              onChanged: (l) => _line(i, l),
              onRemove: () => _removeLine(i),
            ),
            const SizedBox(height: Space.s3),
          ],
          Row(
            children: [
              if (d.lines.length < SplitDraft.maxLines)
                TextButton.icon(
                  onPressed: _addLine,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add a share'),
                ),
              const Spacer(),
              if (left.paise > 0 && d.lines.any((l) => l.amount.paise == 0))
                TextButton(
                  onPressed: _spread,
                  child: const Text('Share the rest equally'),
                ),
            ],
          ),
          const SizedBox(height: Space.s2),
          _Totals(draft: d),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: c.bg,
            border: Border(top: BorderSide(color: c.border)),
          ),
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s3,
          ),
          child: FilledButton(
            onPressed: blocker == null && !_saving ? _save : null,
            child: Text(
              blocker ?? 'Save the split',
              style: t.bodyStrong.copyWith(
                color: blocker == null ? c.onPrimary : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Totals extends StatelessWidget {
  const _Totals({required this.draft});

  final SplitDraft draft;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final over = draft.allocated > draft.total;
    Widget row(String k, Money v, {Color? colour}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(k, style: t.body.copyWith(color: c.textMuted)),
          ),
          Text(
            v.format(),
            style: t.bodyStrong.copyWith(color: colour ?? c.text).tnum,
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(Space.s3 + 2),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row('Bill', draft.total),
          row('Shared out', draft.allocated, colour: over ? c.danger : null),
          if (draft.unallocated.paise > 0) ...[
            row('Left over', draft.unallocated, colour: c.warning),
            const SizedBox(height: Space.s1),
            Text(
              'The rest is booked as Unallocated under Office, to sort out '
              'later.',
              style: t.caption.copyWith(color: c.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}

class _LineCard extends StatelessWidget {
  const _LineCard({
    required this.index,
    required this.line,
    required this.heads,
    required this.amount,
    required this.canRemove,
    required this.onChanged,
    required this.onRemove,
  });

  final int index;
  final SplitLine line;
  final ExpenseHeads heads;
  final TextEditingController amount;
  final bool canRemove;
  final ValueChanged<SplitLine> onChanged;
  final VoidCallback onRemove;

  Future<void> _pickHead(BuildContext context) async {
    final picked = await showModalBottomSheet<(String, bool)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExpenseHeadSheet(
        title: line.categoryLabel,
        rows: heads.headsFor(line.categoryWire),
        isCompany: (h) => heads.isCompanyHead(line.categoryWire, h),
      ),
    );
    if (picked != null) onChanged(line.copyWith(subCategory: picked.$1));
  }

  Future<void> _pickLink(BuildContext context) async {
    final picked = await showModalBottomSheet<(String, String, bool)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExpenseLinkSheet(category: line.category),
    );
    if (picked != null) {
      onChanged(line.copyWith(linkId: picked.$1, linkLabel: picked.$2));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final options = [
      for (final cat in splitLineCategories) (cat.label, cat.wire),
      for (final custom in heads.categories) (custom, custom),
    ];

    Widget picker(String text, bool empty, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: Radii.controlBorder,
      child: Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: Space.s3),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(color: empty ? c.textDim : c.text),
              ),
            ),
            Icon(Icons.expand_more, size: 20, color: c.textDim),
          ],
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: line.isComplete ? c.border : c.borderStrong),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'Share ${index + 1}',
                style: t.label.copyWith(color: c.textMuted),
              ),
              const Spacer(),
              if (canRemove)
                IconButton(
                  tooltip: 'Remove share ${index + 1}',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.close, size: 18, color: c.textDim),
                  onPressed: onRemove,
                ),
            ],
          ),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final (label, key) in options)
                ChoiceChip(
                  label: Text(label),
                  selected: line.categoryWire == key,
                  onSelected: (_) {
                    final base = ExpenseCategory.values
                        .where((x) => x.wire == key)
                        .firstOrNull;
                    onChanged(
                      line.copyWith(
                        category: base,
                        customCategory: base == null ? key : null,
                        clearCustomCategory: base != null,
                        clearSubCategory: true,
                        clearLink: true,
                      ),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: Space.s2),
          picker(
            line.subCategory ?? 'Expense head',
            line.subCategory == null,
            () => _pickHead(context),
          ),
          if (line.needsLink) ...[
            const SizedBox(height: Space.s2),
            picker(
              line.linkLabel ?? 'Choose a ${line.category.linkLabel}',
              line.linkLabel == null,
              () => _pickLink(context),
            ),
          ],
          const SizedBox(height: Space.s2),
          TextField(
            controller: amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Amount',
              prefixText: '₹ ',
            ),
            onChanged: (v) => onChanged(
              line.copyWith(amount: Money.tryParse(v) ?? Money.zero),
            ),
          ),
        ],
      ),
    );
  }
}
