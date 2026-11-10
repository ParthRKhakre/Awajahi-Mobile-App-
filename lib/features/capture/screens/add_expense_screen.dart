import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../compliance/compliance_controller.dart';
import '../../money/models/money_overview.dart';
import '../../money/money_controller.dart';
import '../../trips/trip_controller.dart';
import '../capture_controller.dart';
import '../expense_heads.dart';
import '../models/expense_draft.dart';

/// Boards 17, 18 and 19 — F5-01 … F5-04.
///
/// The camera opens first because the bill is the thing that gets lost: the
/// amount is still in your head five minutes later, the paper is not. Skip is
/// a real and prominent option, because forcing a photo to log a ₹300 toll
/// would make people stop logging ₹300 tolls.
class AddExpenseScreen extends ConsumerStatefulWidget {
  const AddExpenseScreen({
    super.key,
    this.skipCamera = false,
    this.initial,
    this.cameraFirst = false,
  });

  /// Start at the camera even though [initial] is set: the driver home
  /// presets "Diesel on this trip" but the bill still comes first.
  final bool cameraFirst;

  /// The harness opens straight on the form; the app always starts at the
  /// camera step.
  final bool skipCamera;

  /// A draft read off a bill by Quick Upload, with the bill already attached.
  /// Opens straight on the form, and pops `true` once it is saved so the
  /// batch can mark that file done.
  final ExpenseDraft? initial;

  @override
  ConsumerState<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends ConsumerState<AddExpenseScreen> {
  late bool _onForm =
      !widget.cameraFirst && (widget.skipCamera || widget.initial != null);
  late ExpenseDraft _draft = widget.initial ?? const ExpenseDraft();
  bool _saving = false;

  late final _amount = TextEditingController(
    text: _draft.amount.paise > 0 ? _plain(_draft.amount) : '',
  );
  late final _notes = TextEditingController(text: _draft.notes);

  /// "1200" or "1200.50" — what a person would have typed, not the wire's
  /// "1200.00".
  static String _plain(Money m) {
    final s = m.toJson();
    return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
  }

  @override
  void dispose() {
    _amount.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _set(ExpenseDraft d) => setState(() => _draft = d);

  /// A head typed in the picker is used for this expense at once, and saved
  /// to the company's list so the web and the next expense offer it too.
  /// Saving needs signal; without it the expense still goes up with the head
  /// written on it, and the list simply does not learn it this time.
  Future<void> _addHead(String name) async {
    _set(_draft.copyWith(subCategory: name));
    try {
      await ref
          .read(expenseHeadsRepositoryProvider)
          .addHead(_draft.categoryWire, name);
      ref.invalidate(expenseHeadsProvider);
    } catch (_) {}
  }

  Future<void> _shoot(ImageSource source) async {
    final shot = await ImagePicker().pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 2000,
    );
    if (shot == null) return;

    // Compressed into app storage before it is queued. A receipt sitting in
    // the outbox for a day should not be a 6 MB original.
    var file = File(shot.path);
    try {
      final dir = await getTemporaryDirectory();
      final out =
          '${dir.path}/receipt_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final result = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        out,
        quality: 75,
        minWidth: 1600,
        minHeight: 1600,
      );
      if (result != null) file = File(result.path);
    } catch (_) {
      // Compression is an optimisation, not a requirement. The original still
      // uploads fine.
    }

    if (!mounted) return;
    setState(() {
      _draft = _draft.copyWith(
        receiptPath: file.path,
        receiptMime: 'image/jpeg',
      );
      _onForm = true;
    });
  }

  Future<void> _save({required bool another}) async {
    if (!_draft.canSubmit || _saving) return;
    setState(() => _saving = true);

    final online = ref.read(isOnlineProvider);
    final err = await ref.read(captureControllerProvider).logExpense(_draft);
    if (!mounted) return;

    if (err != null) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(err.message)));
      return;
    }

    HapticFeedback.mediumImpact();
    if (another) {
      // Expenses arrive in batches — a fuel stop is usually diesel and a toll
      // within a minute of each other. Keep the category and the linkage,
      // clear only what changes.
      setState(() {
        _saving = false;
        _onForm = false;
        _amount.clear();
        _notes.clear();
        _draft = _draft.copyWith(
          amount: Money.zero,
          notes: '',
          clearSubCategory: true,
          clearReceipt: true,
        );
      });
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => _SavedSheet(draft: _draft, online: online),
    );
    if (mounted) context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: _onForm ? c.bg : Colors.black,
      appBar: AppBar(
        backgroundColor: _onForm ? c.bg : Colors.black,
        // The camera step is black in both themes, so its title and close
        // button must be white; in light mode they were dark on black.
        foregroundColor: _onForm ? null : Colors.white,
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: Text(
          _onForm ? 'Add expense' : 'Snap the bill',
          // The theme fixes the title colour, which beats foregroundColor.
          style: _onForm ? null : const TextStyle(color: Colors.white),
        ),
      ),
      body: _onForm ? _form(c) : _camera(c),
      bottomNavigationBar: _onForm ? _bottomBar(c) : null,
    );
  }

  // ── Board 17 ─────────────────────────────────────────────────────────
  Widget _camera(AppColors c) {
    final t = context.text;
    return Column(
      children: [
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(Space.s6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.receipt_long_outlined, size: 46, color: c.textDim),
                  const SizedBox(height: Space.s4),
                  Text(
                    'Photograph the bill',
                    style: t.titleM.copyWith(color: Colors.white),
                  ),
                  const SizedBox(height: Space.s2),
                  Text(
                    'The amount is still in your head in five minutes. '
                    'The paper is not.',
                    textAlign: TextAlign.center,
                    style: t.body.copyWith(color: c.textMuted, height: 1.5),
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s6,
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _RoundButton(
                    icon: Icons.image_outlined,
                    size: 52,
                    onTap: () => _shoot(ImageSource.gallery),
                  ),
                  // 72dp, dead centre in the thumb arc.
                  _RoundButton(
                    icon: Icons.photo_camera,
                    size: 72,
                    filled: true,
                    onTap: () => _shoot(ImageSource.camera),
                  ),
                  const SizedBox(width: 52),
                ],
              ),
              const SizedBox(height: Space.s5),
              TextButton(
                onPressed: () => setState(() => _onForm = true),
                child: Text(
                  'Skip — no bill',
                  style: t.bodyStrong.copyWith(color: c.primary),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Board 18 ─────────────────────────────────────────────────────────
  Widget _form(AppColors c) {
    final t = context.text;
    // Built-in heads straight away; the company's join them when they load.
    final heads =
        ref.watch(expenseHeadsProvider).valueOrNull ?? ExpenseHeads.empty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s8,
      ),
      children: [
        // The one field that must be right, so it is the biggest thing on the
        // screen and it takes focus, which brings the numeric pad straight up.
        TextField(
          controller: _amount,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: t.display.copyWith(fontSize: 40).tnum,
          decoration: InputDecoration(
            prefixText: '₹ ',
            prefixStyle: t.display.copyWith(fontSize: 40, color: c.textDim),
            hintText: '0',
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            contentPadding: EdgeInsets.zero,
          ),
          onChanged: (v) =>
              _set(_draft.copyWith(amount: Money.tryParse(v) ?? Money.zero)),
        ),
        Divider(height: Space.s5, color: c.border),

        _Label('What was it for?'),
        // Keyed by the wire value, so a company category added on the web
        // (F-140) sits beside the built-in four.
        _Chips<String>(
          options: [
            for (final cat in ExpenseCategory.values) (cat.label, cat.wire),
            for (final custom in heads.categories) (custom, custom),
          ],
          selected: _draft.categoryWire,
          onSelect: (key) {
            final base = ExpenseCategory.values
                .where((c) => c.wire == key)
                .firstOrNull;
            _set(
              _draft.copyWith(
                category: base,
                customCategory: base == null ? key : null,
                clearCustomCategory: base != null,
                clearSubCategory: true,
                clearLink: true,
                inferredTripFromLorry: false,
              ),
            );
          },
        ),
        const SizedBox(height: Space.s4),
        _Label('Expense head'),
        _SubCategoryField(
          draft: _draft,
          heads: heads,
          onPicked: (s) => _set(_draft.copyWith(subCategory: s)),
          onAdded: _addHead,
        ),

        if (_draft.needsLink) ...[
          const SizedBox(height: Space.s5),
          _Label('Attach to which ${_draft.category.linkLabel}?'),
          _LinkPicker(
            draft: _draft,
            onPicked: (id, label, inferred) => _set(
              _draft.copyWith(
                linkId: id,
                linkLabel: label,
                inferredTripFromLorry: inferred,
              ),
            ),
          ),
        ],

        const SizedBox(height: Space.s5),
        _Label('Paid by'),
        _Chips(
          options: [for (final m in PaymentMode.values) (m.label, m)],
          selected: _draft.mode,
          onSelect: (m) => _set(_draft.copyWith(mode: m)),
        ),

        // Mobile sheet #32: which bank account paid, for bank, UPI and cheque.
        // Only for roles that may see the company's accounts.
        if (_draft.mode.usesBankAccount &&
            ref.watch(accessProvider).canSeeBankDetails) ...[
          const SizedBox(height: Space.s5),
          _Label('From which account?', optional: true),
          _BankAccountPicker(
            selectedId: _draft.bankAccountId,
            onPicked: (a) => _set(
              a == null
                  ? _draft.copyWith(clearBankAccount: true)
                  : _draft.copyWith(
                      bankAccountId: a.id,
                      bankAccountLabel: a.label,
                    ),
            ),
          ),
        ],

        const SizedBox(height: Space.s5),
        Row(
          children: [
            Expanded(child: _Label('Note', optional: true)),
            if (_draft.hasReceipt)
              Row(
                children: [
                  Icon(Icons.attach_file, size: 14, color: c.success),
                  const SizedBox(width: 4),
                  Text(
                    'Bill attached',
                    style: t.caption.copyWith(color: c.success),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => _set(_draft.copyWith(clearReceipt: true)),
                    child: Text(
                      'Remove',
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                  ),
                ],
              ),
          ],
        ),
        TextField(
          controller: _notes,
          decoration: const InputDecoration(hintText: 'Anything worth noting'),
          onChanged: (v) => _set(_draft.copyWith(notes: v)),
        ),

        // The form has no date field: an expense is logged as it happens.
        // A bill read later carries its own date, and a value that is sent
        // has to be one the person can see and undo.
        if (_draft.date != null) ...[
          const SizedBox(height: Space.s4),
          Row(
            children: [
              Icon(Icons.event_outlined, size: 14, color: c.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Dated ${shortDate(_draft.date!)}, from the bill',
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              ),
              GestureDetector(
                onTap: () => _set(_draft.copyWith(clearDate: true)),
                child: Text(
                  'Use today',
                  style: t.caption.copyWith(color: c.primary),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _bottomBar(AppColors c) {
    final t = context.text;
    final blocker = _draft.blocker;

    return SafeArea(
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (blocker != null) ...[
              Text(blocker, style: t.caption.copyWith(color: c.textDim)),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                // Not from Quick Upload: "another" means the camera, and the
                // next bill is already waiting back in the batch.
                if (widget.initial == null) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _draft.canSubmit && !_saving
                          ? () => _save(another: true)
                          : null,
                      child: const Text('Save & add another'),
                    ),
                  ),
                  const SizedBox(width: Space.s3),
                ],
                Expanded(
                  child: FilledButton(
                    onPressed: _draft.canSubmit && !_saving
                        ? () => _save(another: false)
                        : null,
                    child: _saving
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.onPrimary,
                            ),
                          )
                        : Text(
                            'Save',
                            style: t.bodyStrong.copyWith(color: c.onPrimary),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ── Board 19 ───────────────────────────────────────────────────────────

/// Says "Saved", not "Failed".
///
/// Being offline is the expected condition here and the write is genuinely
/// durable: the row is in the local outbox with an idempotency key and the
/// photo is in app storage. "Not sent yet" is amber, not red — it resolves
/// itself, and red would ask the user to do something there is nothing to do
/// about.
///
/// It deliberately never claims "Sent". At this moment the row has been
/// *queued*; the outbox drains after. And `isOnline` reports whether the
/// phone has a connection, not whether the server answered — against an
/// unreachable server it is true and the send has still not happened.
class _SavedSheet extends StatelessWidget {
  const _SavedSheet({required this.draft, required this.online});

  final ExpenseDraft draft;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s5,
        Space.gutter,
        Space.s5,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: c.tint(c.success),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.check, size: 22, color: c.success),
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Saved', style: t.titleM),
                      Text(
                        draft.outboxLabel,
                        style: t.caption.copyWith(color: c.textMuted).tnum,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.s4),
            Container(
              padding: const EdgeInsets.all(Space.s3 + 1),
              decoration: BoxDecoration(
                color: online ? c.tint(c.success) : c.tint(c.warning),
                borderRadius: Radii.controlBorder,
              ),
              child: Row(
                children: [
                  Icon(
                    online ? Icons.cloud_done_outlined : Icons.schedule,
                    size: 17,
                    color: online ? c.success : c.warning,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      online
                          ? 'Sending now. It is saved on this phone either way.'
                          : 'Not sent yet — it will go when you have signal. '
                                'It is saved on this phone.',
                      style: t.caption.copyWith(
                        color: online ? c.success : c.warning,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Space.s5),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(
                  'Done',
                  style: t.bodyStrong.copyWith(color: c.onPrimary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── bits ───────────────────────────────────────────────────────────────

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.size,
    required this.onTap,
    this.filled = false,
  });

  final IconData icon;
  final double size;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: filled ? Colors.white : Colors.white24,
          shape: BoxShape.circle,
        ),
        child: Icon(
          icon,
          size: size * 0.4,
          // Black, not the page colour: the camera step is always black,
          // but c.bg is near-white in light mode and the icon vanished.
          color: filled ? Colors.black : Colors.white,
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.optional = false});

  final String text;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          Text(text, style: t.label.copyWith(color: c.textMuted)),
          if (optional) ...[
            const SizedBox(width: 6),
            Text('optional', style: t.caption.copyWith(color: c.textDim)),
          ],
        ],
      ),
    );
  }
}

/// The company's active bank accounts. Not cached, like every other read of
/// `/bank-accounts`: the list carries full numbers.
final expenseBankAccountsProvider =
    FutureProvider.autoDispose<List<BankAccountSummary>>(
      (ref) => ref.watch(moneyRepositoryProvider).bankAccounts(),
    );

/// Mobile sheet #32 — pick the account an expense was paid from. The default
/// account is chosen for you the first time the list arrives, as the web
/// does; tapping the chosen one again clears it. With no signal the list
/// cannot load, and the expense simply goes up without an account.
class _BankAccountPicker extends ConsumerStatefulWidget {
  const _BankAccountPicker({required this.selectedId, required this.onPicked});

  final String? selectedId;
  final ValueChanged<BankAccountSummary?> onPicked;

  @override
  ConsumerState<_BankAccountPicker> createState() => _BankAccountPickerState();
}

class _BankAccountPickerState extends ConsumerState<_BankAccountPicker> {
  bool _defaulted = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final accounts = ref.watch(expenseBankAccountsProvider);

    return accounts.when(
      loading: () => Text(
        'Loading your bank accounts…',
        style: t.caption.copyWith(color: c.textDim),
      ),
      error: (_, _) => Row(
        children: [
          Expanded(
            child: Text(
              "Couldn't load bank accounts. The expense will save without one.",
              style: t.caption.copyWith(color: c.textDim),
            ),
          ),
          TextButton(
            onPressed: () => ref.invalidate(expenseBankAccountsProvider),
            child: const Text('Retry'),
          ),
        ],
      ),
      data: (list) {
        if (list.isEmpty) {
          return Text(
            'No bank accounts yet. Add one under Money → Bank accounts.',
            style: t.caption.copyWith(color: c.textDim),
          );
        }
        if (!_defaulted && widget.selectedId == null) {
          _defaulted = true;
          final preferred =
              list.where((a) => a.isDefault).firstOrNull ??
              (list.length == 1 ? list.first : null);
          if (preferred != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) widget.onPicked(preferred);
            });
          }
        }
        return _Chips<String?>(
          options: [for (final a in list) (a.label, a.id)],
          selected: widget.selectedId,
          onSelect: (id) => widget.onPicked(
            id == widget.selectedId ? null : list.firstWhere((a) => a.id == id),
          ),
        );
      },
    );
  }
}

/// Chips rather than a dropdown: at four options a picker has not earned its
/// extra tap.
class _Chips<T> extends StatelessWidget {
  const _Chips({
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  final List<(String, T)> options;
  final T selected;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Wrap(
      spacing: Space.s2,
      runSpacing: Space.s2,
      children: [
        for (final (label, value) in options)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelect(value),
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: value == selected
                    ? c.tint(c.primary)
                    : Colors.transparent,
                borderRadius: Radii.pillBorder,
                border: Border.all(
                  color: value == selected
                      ? c.primary.withValues(alpha: 0.45)
                      : c.border,
                ),
              ),
              // A min-sized Row, not `alignment:` — Wrap hands its children a
              // bounded maxWidth and an aligned Container fills it.
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: t.label.copyWith(
                      color: value == selected ? c.primary : c.textMuted,
                      fontWeight: value == selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SubCategoryField extends StatelessWidget {
  const _SubCategoryField({
    required this.draft,
    required this.heads,
    required this.onPicked,
    required this.onAdded,
  });

  final ExpenseDraft draft;
  final ExpenseHeads heads;
  final ValueChanged<String> onPicked;
  final ValueChanged<String> onAdded;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final picked = await showModalBottomSheet<(String, bool)>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => ExpenseHeadSheet(
            title: draft.categoryLabel,
            rows: heads.headsFor(draft.categoryWire),
            isCompany: (h) => heads.isCompanyHead(draft.categoryWire, h),
          ),
        );
        if (picked == null) return;
        final (name, isNew) = picked;
        isNew ? onAdded(name) : onPicked(name);
      },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                draft.subCategory ?? 'Choose',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(
                  color: draft.subCategory == null ? c.textDim : c.text,
                ),
              ),
            ),
            Icon(Icons.expand_more, size: 20, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

/// Pops `(head, isNew)`: a head from the list, or one just typed.
class ExpenseHeadSheet extends StatelessWidget {
  const ExpenseHeadSheet({
    super.key,
    required this.title,
    required this.rows,
    required this.isCompany,
  });

  final String title;
  final List<String> rows;
  final bool Function(String) isCompany;

  Future<void> _type(BuildContext context) async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New expense head'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. Adblue'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(ctl.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final n = name?.trim() ?? '';
    if (n.isEmpty || !context.mounted) return;
    final existing = rows.where((r) => r.toLowerCase() == n.toLowerCase());
    Navigator.of(
      context,
    ).pop(existing.isEmpty ? (n, true) : (existing.first, false));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.6,
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s4,
        Space.gutter,
        0,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Expense head · $title',
                  style: t.titleM,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close, size: 20, color: c.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Expanded(
            child: ListView.separated(
              itemCount: rows.length + 1,
              separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
              itemBuilder: (context, i) => i == rows.length
                  ? InkWell(
                      onTap: () => _type(context),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: Space.s3 + 2,
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.add, size: 18, color: c.primary),
                            const SizedBox(width: Space.s2),
                            Text(
                              'Add a head',
                              style: t.bodyStrong.copyWith(color: c.primary),
                            ),
                          ],
                        ),
                      ),
                    )
                  : InkWell(
                      onTap: () => Navigator.of(context).pop((rows[i], false)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: Space.s3 + 2,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                rows[i],
                                style: t.body.copyWith(color: c.text),
                              ),
                            ),
                            if (isCompany(rows[i]))
                              Text(
                                'yours',
                                style: t.caption.copyWith(color: c.textDim),
                              ),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Picks the trip, lorry or driver the expense hangs off.
///
/// Choosing a lorry infers the trip it is currently running, so the common
/// case costs no extra taps — and the helper line says so out loud rather
/// than doing it silently.
class _LinkPicker extends ConsumerWidget {
  const _LinkPicker({required this.draft, required this.onPicked});

  final ExpenseDraft draft;
  final void Function(String id, String label, bool inferred) onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _open(context, ref),
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: Space.s4),
            decoration: BoxDecoration(
              color: c.surface1,
              borderRadius: Radii.controlBorder,
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    draft.linkLabel ?? 'Choose a ${draft.category.linkLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(
                      color: draft.linkLabel == null ? c.textDim : c.text,
                    ),
                  ),
                ),
                Icon(Icons.expand_more, size: 20, color: c.textDim),
              ],
            ),
          ),
        ),
        if (draft.inferredTripFromLorry) ...[
          const SizedBox(height: 7),
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 13, color: c.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Attached to the trip this lorry is running now.',
                  style: t.caption.copyWith(color: c.primary),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    // The sheet reads the lists itself. Computing them here would snapshot
    // whatever had loaded at the moment of the tap -- and opening this screen
    // straight from the FAB, without ever visiting Trips, means that is
    // nothing at all.
    final picked = await showModalBottomSheet<(String, String, bool)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExpenseLinkSheet(category: draft.category),
    );
    if (picked != null) onPicked(picked.$1, picked.$2, picked.$3);
  }
}

class ExpenseLinkSheet extends ConsumerWidget {
  const ExpenseLinkSheet({super.key, required this.category});

  final ExpenseCategory category;

  /// Everything comes from caches the app already keeps -- the trip list and
  /// the fleet -- so the picker works with no signal, which is the whole
  /// point of logging an expense at a fuel stop. Watched rather than read, so
  /// a list still loading fills in underneath the open sheet.
  List<(String, String, String?, bool)> _options(WidgetRef ref) {
    switch (category) {
      case ExpenseCategory.trip:
        return [
          for (final t in ref.watch(tripListProvider).trips)
            if (t.isActive)
              (
                t.id,
                t.route,
                '${t.number}  ·  ${t.truckNo ?? ""}'.trim(),
                false,
              ),
        ];
      case ExpenseCategory.truck:
        final fleet = ref.watch(complianceControllerProvider).fleet;
        return [
          for (final truck in fleet?.trucks ?? [])
            (truck.truckNo, truck.truckNo, null, false),
        ];
      case ExpenseCategory.driverAdvance:
        // Drivers are only known through the trips they are on until the
        // contacts phase lands, so this offers the ones actually driving.
        final seen = <String>{};
        final out = <(String, String, String?, bool)>[];
        for (final t in ref.watch(tripListProvider).trips) {
          final d = t.driver;
          if (d == null || !seen.add(d.id)) continue;
          out.add((d.id, d.name, t.truckNo, false));
        }
        return out;
      case ExpenseCategory.office:
        return const [];
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final options = _options(ref);
    final title = 'Choose a ${category.linkLabel}';
    final loading = ref.watch(tripListProvider).loading;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.6,
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s4,
        Space.gutter,
        0,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text(title, style: t.titleM),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close, size: 20, color: c.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Expanded(
            child: options.isEmpty
                ? Center(
                    child: loading
                        ? const CircularProgressIndicator()
                        : Text(
                            'Nothing to choose from yet.',
                            style: t.body.copyWith(color: c.textMuted),
                          ),
                  )
                : ListView.separated(
                    itemCount: options.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: c.border),
                    itemBuilder: (context, i) {
                      final (id, label, sub, inferred) = options[i];
                      return InkWell(
                        onTap: () =>
                            Navigator.of(context).pop((id, label, inferred)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: Space.s3 + 2,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                label,
                                style: t.body.copyWith(color: c.text),
                              ),
                              if (sub != null && sub.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  sub,
                                  style: t.caption.copyWith(color: c.textDim),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
