import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/trip_draft.dart';
import '../models/trip_template.dart';
import '../trip_controller.dart';

final _templatesProvider = FutureProvider.autoDispose<List<TripTemplate>>((
  ref,
) {
  return ref.watch(tripRepositoryProvider).templates();
});

/// F-141. The saved templates, and saving the form as a new one.
///
/// Pops the chosen [TripTemplate], or null. Saving happens inside the sheet
/// and keeps it open, so the new template shows in the list straight away.
class TemplateSheet extends ConsumerStatefulWidget {
  const TemplateSheet({super.key, required this.draft});

  /// The form as it stands, for "Save this as a template".
  final TripDraft draft;

  @override
  ConsumerState<TemplateSheet> createState() => _TemplateSheetState();
}

class _TemplateSheetState extends ConsumerState<TemplateSheet> {
  bool _busy = false;

  /// Worth saving once it names at least a customer or a route.
  bool get _canSave =>
      widget.draft.partyId != null ||
      (widget.draft.origin.trim().isNotEmpty &&
          widget.draft.destination.trim().isNotEmpty);

  Future<void> _save() async {
    final name = TextEditingController(
      text: [
        if (widget.draft.partyName != null) widget.draft.partyName!,
        if (widget.draft.destination.trim().isNotEmpty)
          widget.draft.destination.split(',').first.trim(),
      ].join(' – '),
    );
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save as a template'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              maxLength: 50,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: note,
              maxLength: 200,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            Text(
              'Keeps the customer, route, lorry, driver, rate and notes. '
              'The date and the FM, LR and e-way bill numbers are typed '
              'fresh each time.',
              style: context.text.caption.copyWith(
                color: context.colors.textMuted,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (name.text.trim().isEmpty) {
      _say('A template needs a name.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(tripRepositoryProvider)
          .saveTemplate(
            name: name.text,
            description: note.text,
            formData: templateFormData(widget.draft),
          );
      ref.invalidate(_templatesProvider);
      _say('Template "${name.text.trim()}" saved.');
    } on ApiError catch (e) {
      _say(
        e.isTransport
            ? 'No signal. The template was not saved.'
            : (e.status == 409 || e.message.contains('duplicate')
                  ? 'There is already a template called that.'
                  : e.message),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(TripTemplate t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${t.name}"?'),
        content: const Text('Trips already made from it are not affected.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(tripRepositoryProvider).deleteTemplate(t.id);
      ref.invalidate(_templatesProvider);
    } on ApiError catch (e) {
      _say(e.isTransport ? 'No signal. Nothing was deleted.' : e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(_templatesProvider);
    final canDelete = ref.watch(accessProvider).can(Res.trips, Act.delete);

    // A Material, not a coloured box, so the rows' ink shows on it.
    return Material(
      color: c.surface3,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: Container(
        height: MediaQuery.sizeOf(context).height * 0.7,
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s4,
          Space.gutter,
          0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text('Trip templates', style: t.titleM)),
                IconButton(
                  tooltip: 'Close',
                  icon: Icon(Icons.close, size: 20, color: c.textMuted),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Expanded(
              child: list.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => ErrorState(
                  message: e is ApiError && e.isTransport
                      ? 'Templates need signal'
                      : "Couldn't load templates",
                  onRetry: () => ref.invalidate(_templatesProvider),
                ),
                data: (rows) => rows.isEmpty
                    ? const EmptyState(
                        icon: Icons.bookmark_border,
                        title: 'No templates yet',
                        body:
                            'Fill in a regular trip and save it here, and next '
                            'time it is one tap.',
                      )
                    : ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: c.border),
                        itemBuilder: (_, i) {
                          final tpl = rows[i];
                          final sub = [
                            if (tpl.routeLabel.isNotEmpty) tpl.routeLabel,
                            if (tpl.truckNo != null) tpl.truckNo!,
                            if (tpl.useCount > 0) 'used ${tpl.useCount}×',
                          ].join(' · ');
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            enabled: !_busy,
                            title: Text(
                              tpl.name,
                              style: t.bodyStrong.copyWith(color: c.text),
                            ),
                            subtitle: sub.isEmpty
                                ? null
                                : Text(
                                    sub,
                                    style: t.caption.copyWith(
                                      color: c.textMuted,
                                    ),
                                  ),
                            trailing: canDelete
                                ? IconButton(
                                    tooltip: 'Delete template',
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                      color: c.textDim,
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : () => _delete(tpl),
                                  )
                                : null,
                            onTap: () => Navigator.of(context).pop(tpl),
                          );
                        },
                      ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s3),
                child: OutlinedButton.icon(
                  onPressed: _busy || !_canSave ? null : _save,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: Text(
                    _canSave
                        ? 'Save this trip as a template'
                        : 'Choose a customer or route to save a template',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
