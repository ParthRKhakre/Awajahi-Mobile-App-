import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/saved_trip_draft.dart';
import '../trip_controller.dart';

final tripDraftsProvider = FutureProvider.autoDispose<List<SavedTripDraft>>((
  ref,
) {
  return ref.watch(tripRepositoryProvider).drafts();
});

/// F-144. Unfinished trips saved on the server, the web's included. Pops the
/// [SavedTripDraft] to resume, or null.
class DraftsSheet extends ConsumerStatefulWidget {
  const DraftsSheet({super.key, this.currentId});

  /// The draft the form is already editing, marked in the list.
  final String? currentId;

  @override
  ConsumerState<DraftsSheet> createState() => _DraftsSheetState();
}

class _DraftsSheetState extends ConsumerState<DraftsSheet> {
  bool _busy = false;

  Future<void> _delete(SavedTripDraft d) async {
    setState(() => _busy = true);
    try {
      await ref.read(tripRepositoryProvider).deleteDraft(d.id);
      ref.invalidate(tripDraftsProvider);
    } on ApiError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.isTransport ? 'No signal. Nothing was deleted.' : e.message,
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(tripDraftsProvider);
    final canDelete = ref.watch(accessProvider).can(Res.trips, Act.delete);

    return Material(
      color: c.surface3,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.6,
        child: Padding(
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
                  Expanded(child: Text('Drafts', style: t.titleM)),
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close, size: 20, color: c.textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              Text(
                'Unfinished trips, from the phone or the web. Each is kept 30 '
                'days after it was last saved.',
                style: t.caption.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: Space.s2),
              Expanded(
                child: list.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => ErrorState(
                    message: e is ApiError && e.isTransport
                        ? 'Drafts need signal'
                        : "Couldn't load drafts",
                    onRetry: () => ref.invalidate(tripDraftsProvider),
                  ),
                  data: (rows) => rows.isEmpty
                      ? const EmptyState(
                          icon: Icons.edit_note,
                          title: 'No drafts',
                          body:
                              'Leave a trip half-filled and it can be saved '
                              'here to finish later.',
                        )
                      : ListView.separated(
                          itemCount: rows.length,
                          separatorBuilder: (_, _) =>
                              Divider(height: 1, color: c.border),
                          itemBuilder: (_, i) {
                            final d = rows[i];
                            final title = [
                              if (d.routeLabel.isNotEmpty) d.routeLabel,
                              if (d.fmNo != null) d.fmNo!,
                            ].join(' · ');
                            final sub = [
                              if (d.truckNo != null) d.truckNo!,
                              if (d.savedAt != null)
                                'saved ${shortDate(d.savedAt!)}',
                              if (d.id == widget.currentId) 'open now',
                            ].join(' · ');
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              enabled: !_busy,
                              title: Text(
                                title.isEmpty ? 'Untitled trip' : title,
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
                                      tooltip: 'Delete draft',
                                      icon: Icon(
                                        Icons.delete_outline,
                                        size: 20,
                                        color: c.textDim,
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _delete(d),
                                    )
                                  : null,
                              onTap: () => Navigator.of(context).pop(d),
                            );
                          },
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
