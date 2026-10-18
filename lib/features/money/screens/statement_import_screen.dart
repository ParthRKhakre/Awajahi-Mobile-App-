import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../models/money_overview.dart';
import '../models/statement_import.dart';
import '../money_controller.dart';

final _importAccountsProvider =
    FutureProvider.autoDispose<List<BankAccountSummary>>(
      (ref) => ref.watch(moneyRepositoryProvider).bankAccounts(),
    );

/// Picks the statement file. Its own function so a test can stand in.
typedef PickStatement = Future<File?> Function();

Future<File?> pickStatementFile() async {
  final picked = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: statementExtensions,
  );
  final path = picked?.path;
  return path == null ? null : File(path);
}

/// F-157 — the web's Import statement: the server reads a bank statement
/// (CSV, Excel or PDF), the person ticks the lines worth keeping, and each
/// becomes a draft in To approve — money out as an expense, money in as a
/// payment from an "Unassigned" customer. Nothing is on the books until it
/// is approved.
class StatementImportScreen extends ConsumerStatefulWidget {
  const StatementImportScreen({super.key, this.pick = pickStatementFile});

  final PickStatement pick;

  @override
  ConsumerState<StatementImportScreen> createState() =>
      _StatementImportScreenState();
}

class _StatementImportScreenState extends ConsumerState<StatementImportScreen> {
  String? _accountId;
  String? _fileName;
  List<StatementLine>? _lines;
  bool _reading = false;
  bool _saving = false;
  String? _error;

  void _say(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _choose() async {
    final file = await widget.pick();
    if (file == null || !mounted) return;
    if (await file.length() > statementMaxBytes) {
      setState(() => _error = 'That file is over 10 MB. Split it by month.');
      return;
    }
    setState(() {
      _fileName = file.path.split(Platform.pathSeparator).last;
      _lines = null;
      _error = null;
    });
    await _read(file);
  }

  Future<void> _read(File file, {String? password}) async {
    setState(() => _reading = true);
    try {
      final lines = await ref
          .read(moneyRepositoryProvider)
          .parseStatement(file, password: password);
      if (!mounted) return;
      setState(() {
        _lines = lines;
        _reading = false;
        if (lines.isEmpty) _error = 'No transactions found in that file.';
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _reading = false);
      if (e.code == ApiErrorCode.passwordRequired) {
        final pw = await _askPassword(wrong: password != null);
        if (pw != null && mounted) await _read(file, password: pw);
        return;
      }
      setState(
        () =>
            _error = e.isTransport ? 'No signal. Nothing was read.' : e.message,
      );
    }
  }

  Future<String?> _askPassword({required bool wrong}) => showDialog<String>(
    context: context,
    builder: (_) => _PasswordDialog(wrong: wrong),
  );

  Future<void> _import() async {
    final lines = _lines;
    final account = _accountId;
    if (lines == null || account == null) return;
    final ticked = lines.where((l) => l.included).toList();
    if (ticked.isEmpty) return;
    setState(() => _saving = true);
    try {
      await ref.read(moneyRepositoryProvider).confirmStatement(account, lines);
      if (!mounted) return;
      _say('${ticked.length} lines are waiting in To approve.');
      // The drafts are there to approve; that is the next step.
      if (GoRouter.maybeOf(context) != null) {
        context.pushReplacement('/money/approvals');
      } else {
        Navigator.of(context).pop(true);
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      // confirm-import cannot be safely repeated, so a dropped signal is
      // not retried blind.
      _say(
        e.isTransport
            ? 'No signal — it may have gone through. Check To approve before '
                  'importing again.'
            : e.message,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final accounts = ref.watch(_importAccountsProvider);
    final lines = _lines;
    final sums = lines == null ? null : statementTotals(lines);
    final allTicked = lines != null && lines.every((l) => l.included);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Import a bank statement'),
        actions: [
          if (lines != null && lines.isNotEmpty)
            TextButton(
              onPressed: _saving
                  ? null
                  : () => setState(() {
                      _lines = [
                        for (final l in lines)
                          l.included == !allTicked ? l : l.toggled(),
                      ];
                    }),
              child: Text(allTicked ? 'None' : 'All'),
            ),
        ],
      ),
      bottomNavigationBar: sums == null || sums.count == 0
          ? null
          : SafeArea(
              child: Container(
                color: c.surface1,
                padding: const EdgeInsets.fromLTRB(
                  Space.s4,
                  Space.s3,
                  Space.s4,
                  Space.s3,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      [
                        '${sums.count} ticked',
                        if (!sums.out.isZero) '${sums.out.format()} out',
                        if (!sums.inc.isZero) '${sums.inc.format()} in',
                      ].join(' · '),
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                    const SizedBox(height: Space.s2),
                    FilledButton(
                      onPressed: _saving || _accountId == null ? null : _import,
                      child: _saving
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _accountId == null
                                  ? 'Choose the account first'
                                  : 'Import ${sums.count} as drafts',
                            ),
                    ),
                  ],
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          accounts.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => Text(
              "Couldn't load the bank accounts.",
              style: t.body.copyWith(color: c.danger),
            ),
            data: (list) => list.isEmpty
                ? Text(
                    'Add the bank account first, under More → Bank accounts.',
                    style: t.body.copyWith(color: c.warning),
                  )
                : DropdownButtonFormField<String>(
                    initialValue: _accountId,
                    decoration: const InputDecoration(
                      labelText: 'Which account is this statement for?',
                    ),
                    items: [
                      for (final a in list)
                        DropdownMenuItem(value: a.id, child: Text(a.label)),
                    ],
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _accountId = v),
                  ),
          ),
          const SizedBox(height: Space.s3),
          OutlinedButton.icon(
            onPressed: _reading || _saving ? null : _choose,
            icon: const Icon(Icons.upload_file_outlined, size: 18),
            label: Text(
              _fileName ?? 'Choose the statement (CSV, Excel or PDF)',
            ),
          ),
          if (_reading)
            Padding(
              padding: const EdgeInsets.all(Space.s4),
              child: Column(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: Space.s2),
                  Text(
                    'Reading the statement — a scanned PDF can take a minute.',
                    textAlign: TextAlign.center,
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
          if (_error case final e?)
            Padding(
              padding: const EdgeInsets.only(top: Space.s3),
              child: Text(e, style: t.body.copyWith(color: c.danger)),
            ),
          if (lines != null && lines.isNotEmpty) ...[
            const SizedBox(height: Space.s3),
            Text(
              'Untick anything that is not the business\'s. Every ticked line '
              'becomes a draft; nothing is on the books until it is approved.',
              style: t.caption.copyWith(color: c.textMuted),
            ),
            for (var i = 0; i < lines.length; i++)
              CheckboxListTile(
                key: ValueKey('line-$i'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: lines[i].included,
                onChanged: _saving
                    ? null
                    : (_) => setState(() {
                        _lines = [...lines]..[i] = lines[i].toggled();
                      }),
                title: Text(
                  lines[i].description.isEmpty ? '—' : lines[i].description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.body.copyWith(color: c.text),
                ),
                subtitle: lines[i].date == null
                    ? null
                    : Text(
                        shortDate(lines[i].date!),
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                secondary: Text(
                  lines[i].incoming
                      ? lines[i].amount.format(signed: true)
                      : lines[i].amount.format(),
                  style: t.bodyStrong.copyWith(
                    color: lines[i].incoming ? c.success : c.text,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.wrong});

  final bool wrong;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.wrong ? 'That password did not open it' : 'This PDF is locked',
    ),
    content: TextField(
      controller: _c,
      autofocus: true,
      obscureText: true,
      decoration: const InputDecoration(
        labelText: 'Statement password',
        helperText: 'Banks often use your date of birth or customer ID',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _c.text),
        child: const Text('Open'),
      ),
    ],
  );
}
