import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../trips/trip_controller.dart';
import '../models/quick_upload.dart';
import '../quick_upload_controller.dart';

/// Quick Upload: pick up to twenty photos or PDFs, let the server say what
/// each one is, then file the papers and log the bills.
///
/// Nothing here is queued. Reading a file needs the server, so the screen is
/// honest that it is an online job, and every row can be retried on its own.
class QuickUploadScreen extends ConsumerWidget {
  const QuickUploadScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final items = ref.watch(quickUploadProvider);
    // Watched so the trip list starts loading now. A paper can only be
    // matched to a trip the phone already knows about.
    ref.watch(tripListProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Quick upload'),
      ),
      body: items.isEmpty
          ? const _Intro()
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                Space.gutter,
                Space.s2,
                Space.gutter,
                Space.s8,
              ),
              children: [
                for (final item in items) ...[
                  _ItemCard(item: item),
                  const SizedBox(height: Space.s3),
                ],
                if (ref.read(quickUploadProvider.notifier).room > 0)
                  const _AddMore()
                else
                  Text(
                    'That is the most one batch can hold '
                    '($quickUploadMaxFiles files).',
                    textAlign: TextAlign.center,
                    style: context.text.caption.copyWith(color: c.textDim),
                  ),
              ],
            ),
      bottomNavigationBar: items.isEmpty ? null : const _BottomBar(),
    );
  }
}

/// Opens one of the three pickers and hands the result to the batch.
Future<void> _pick(BuildContext context, WidgetRef ref, _Source source) async {
  final batch = ref.read(quickUploadProvider.notifier);
  final messenger = ScaffoldMessenger.of(context);
  final room = batch.room;
  if (room <= 0) return;

  final picked = <({String path, String name})>[];
  switch (source) {
    case _Source.camera:
      final shot = await ImagePicker().pickImage(source: ImageSource.camera);
      if (shot != null) {
        final n = DateTime.now();
        String two(int v) => v.toString().padLeft(2, '0');
        picked.add((
          path: shot.path,
          name: 'Photo ${two(n.hour)}${two(n.minute)}${two(n.second)}.jpg',
        ));
      }
    case _Source.gallery:
      // `limit` must be at least 2 on Android's photo picker.
      final shots = await ImagePicker().pickMultiImage(
        limit: room < 2 ? 2 : room,
      );
      for (final s in shots) {
        picked.add((path: s.path, name: s.name));
      }
    case _Source.files:
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
      );
      for (final f in files) {
        final path = f.path;
        if (path != null) picked.add((path: path, name: f.name));
      }
  }
  if (picked.isEmpty) return;

  final left = await batch.add(picked);
  if (left > 0) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          '$left left out. A batch holds $quickUploadMaxFiles files.',
        ),
      ),
    );
  }
}

enum _Source { camera, gallery, files }

class _Intro extends ConsumerWidget {
  const _Intro();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    return ListView(
      padding: const EdgeInsets.all(Space.s6),
      children: [
        const SizedBox(height: Space.s6),
        Icon(Icons.auto_awesome_outlined, size: 44, color: c.primary),
        const SizedBox(height: Space.s4),
        Text(
          'Drop in a pile of papers',
          textAlign: TextAlign.center,
          style: t.titleM,
        ),
        const SizedBox(height: Space.s2),
        Text(
          'Up to $quickUploadMaxFiles photos or PDFs. Each one is read and '
          'sorted: bilties, PODs, e-way bills and challans get filed, '
          'bills open as expenses for you to check.',
          textAlign: TextAlign.center,
          style: t.body.copyWith(color: c.textMuted, height: 1.5),
        ),
        const SizedBox(height: Space.s6),
        FilledButton.icon(
          onPressed: () => _pick(context, ref, _Source.camera),
          icon: const Icon(Icons.photo_camera_outlined),
          label: const Text('Take a photo'),
        ),
        const SizedBox(height: Space.s3),
        OutlinedButton.icon(
          onPressed: () => _pick(context, ref, _Source.gallery),
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Choose photos'),
        ),
        const SizedBox(height: Space.s3),
        OutlinedButton.icon(
          onPressed: () => _pick(context, ref, _Source.files),
          icon: const Icon(Icons.picture_as_pdf_outlined),
          label: const Text('Choose PDFs or files'),
        ),
      ],
    );
  }
}

class _AddMore extends ConsumerWidget {
  const _AddMore();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _pick(context, ref, _Source.camera),
            icon: const Icon(Icons.photo_camera_outlined, size: 18),
            label: const Text('Photo'),
          ),
        ),
        const SizedBox(width: Space.s2),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _pick(context, ref, _Source.gallery),
            icon: const Icon(Icons.photo_library_outlined, size: 18),
            label: const Text('Gallery'),
          ),
        ),
        const SizedBox(width: Space.s2),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => _pick(context, ref, _Source.files),
            icon: const Icon(Icons.attach_file, size: 18),
            label: const Text('Files'),
          ),
        ),
      ],
    );
  }
}

class _ItemCard extends ConsumerWidget {
  const _ItemCard({required this.item});

  final QuickItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final batch = ref.read(quickUploadProvider.notifier);
    final busy =
        item.status == QuickStatus.analysing ||
        item.status == QuickStatus.saving;
    final kind = item.kind;

    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.s4,
        Space.s3,
        Space.s2,
        Space.s3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                item.isPdf
                    ? Icons.picture_as_pdf_outlined
                    : Icons.image_outlined,
                size: 20,
                color: c.textMuted,
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 2),
                    _StatusLine(item: item),
                  ],
                ),
              ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.all(Space.s3),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (item.status != QuickStatus.saved &&
                  item.status != QuickStatus.handedOff)
                IconButton(
                  tooltip: 'Remove',
                  icon: Icon(Icons.close, size: 18, color: c.textDim),
                  onPressed: () => batch.remove(item.id),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: Space.s2),
            child: switch (item.status) {
              QuickStatus.failed when !item.tooBig => _Actions(
                children: [
                  TextButton(
                    onPressed: () => batch.retry(item.id),
                    child: const Text('Try again'),
                  ),
                ],
              ),
              QuickStatus.duplicate => _Actions(
                children: [
                  TextButton(
                    onPressed: () => batch.remove(item.id),
                    child: const Text('Skip it'),
                  ),
                  TextButton(
                    onPressed: () => batch.save(item.id, allowDuplicate: true),
                    child: const Text('File again anyway'),
                  ),
                ],
              ),
              QuickStatus.ready when kind != null && kind.isPaper =>
                _PaperControls(item: item),
              QuickStatus.ready when kind == QuickKind.expense =>
                _ReceiptControls(item: item),
              QuickStatus.ready when kind != null && kind.isList => _Hint(
                icon: Icons.computer_outlined,
                text:
                    '${kind.label}'
                    '${(item.analysis?.rows ?? 0) > 0 ? ', ${item.analysis!.rows} rows' : ''}. '
                    'Import lists from the web app — the columns need '
                    'matching on a big screen.',
              ),
              QuickStatus.ready => _UnknownControls(item: item),
              _ => const SizedBox.shrink(),
            },
          ),
        ],
      ),
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.item});

  final QuickItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final kind = item.kind;

    final (String text, Color colour) = switch (item.status) {
      QuickStatus.preparing => ('Getting it ready…', c.textDim),
      QuickStatus.waiting => ('Waiting its turn…', c.textDim),
      QuickStatus.analysing => ('Reading…', c.textMuted),
      QuickStatus.ready => (
        kind == null || kind == QuickKind.unknown
            ? "Couldn't tell what this is"
            : kind.label,
        kind == null || kind == QuickKind.unknown ? c.warning : c.text,
      ),
      QuickStatus.saving => ('Filing…', c.textMuted),
      QuickStatus.saved => (
        'Filed as ${kind?.label ?? 'a document'}'
            '${item.tripLabel == null ? '' : ' on ${item.tripLabel}'}',
        c.success,
      ),
      QuickStatus.duplicate => (item.message ?? 'Already uploaded.', c.warning),
      QuickStatus.handedOff => ('Logged as an expense', c.success),
      QuickStatus.failed => (item.message ?? 'Something went wrong.', c.danger),
    };

    return Text(
      text,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: t.caption.copyWith(color: colour),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisAlignment: MainAxisAlignment.end, children: children);
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(top: Space.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: c.textDim),
          const SizedBox(width: Space.s2),
          Expanded(
            child: Text(
              text,
              style: t.caption.copyWith(color: c.textMuted, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// Which kind of paper, which trip, and File.
class _PaperControls extends ConsumerWidget {
  const _PaperControls({required this.item});

  final QuickItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final batch = ref.read(quickUploadProvider.notifier);
    final summary = item.analysis?.paper.summary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (summary != null) ...[
          const SizedBox(height: Space.s2),
          Text(summary, style: t.caption.copyWith(color: c.textMuted).tnum),
        ],
        const SizedBox(height: Space.s3),
        _KindChips(
          selected: item.kind,
          onSelect: (k) => batch.setKind(item.id, k),
        ),
        const SizedBox(height: Space.s3),
        InkWell(
          borderRadius: Radii.controlBorder,
          onTap: () => _chooseTrip(context, ref),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.s3,
              vertical: Space.s3,
            ),
            decoration: BoxDecoration(
              color: c.surface1,
              borderRadius: Radii.controlBorder,
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: [
                Icon(Icons.route_outlined, size: 16, color: c.textMuted),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.tripLabel ?? 'Not on a trip — tap to attach',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(
                          color: item.tripLabel == null ? c.textDim : c.text,
                        ),
                      ),
                      if (item.tripSuggested)
                        Text(
                          'Matched from the paper. Check it is the right one.',
                          style: t.caption.copyWith(color: c.primary),
                        ),
                    ],
                  ),
                ),
                Icon(Icons.expand_more, size: 18, color: c.textDim),
              ],
            ),
          ),
        ),
        _Actions(
          children: [
            TextButton(
              onPressed: () => batch.save(item.id),
              child: const Text('File it'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _chooseTrip(BuildContext context, WidgetRef ref) async {
    final picked = await showModalBottomSheet<(String?, String?)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _TripSheet(),
    );
    if (picked == null) return;
    ref
        .read(quickUploadProvider.notifier)
        .setTrip(item.id, tripId: picked.$1, label: picked.$2);
  }
}

class _KindChips extends StatelessWidget {
  const _KindChips({required this.selected, required this.onSelect});

  final QuickKind? selected;
  final ValueChanged<QuickKind> onSelect;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Wrap(
      spacing: Space.s2,
      runSpacing: Space.s2,
      children: [
        for (final k in QuickKind.papers)
          GestureDetector(
            onTap: () => onSelect(k),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: k == selected ? c.tint(c.primary) : c.surface1,
                borderRadius: Radii.pillBorder,
                border: Border.all(color: k == selected ? c.primary : c.border),
              ),
              child: Text(
                k.label,
                style: t.label.copyWith(
                  color: k == selected ? c.primary : c.textMuted,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// A receipt: what was read off it, and a way into Add expense.
class _ReceiptControls extends ConsumerWidget {
  const _ReceiptControls({required this.item});

  final QuickItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final r = item.analysis!.receipt;
    final canLog = ref.watch(permissionsProvider).can(Res.expenses, Act.create);
    final read = [
      if (r.amount.paise > 0) r.amount.format(),
      ?r.category,
      ?r.vendor,
      if (r.date != null) shortDate(r.date!),
    ].join('  ·  ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (read.isNotEmpty) ...[
          const SizedBox(height: Space.s2),
          Text(read, style: t.caption.copyWith(color: c.textMuted).tnum),
        ],
        if (canLog)
          _Actions(
            children: [
              TextButton(
                onPressed: () => _open(context, ref),
                child: const Text('Check & log expense'),
              ),
            ],
          )
        else
          const _Hint(
            icon: Icons.lock_outline,
            text:
                'Your role cannot log expenses. Someone who can will '
                'need this bill.',
          ),
      ],
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final draft = item.analysis!.receipt.toDraft(
      receiptPath: item.path!,
      receiptMime: item.mime ?? 'image/jpeg',
    );
    final saved = await context.push<bool>('/capture/expense', extra: draft);
    if (saved == true) {
      ref.read(quickUploadProvider.notifier).markHandedOff(item.id);
    }
  }
}

/// The server could not say. The person can, for the papers at least.
class _UnknownControls extends ConsumerWidget {
  const _UnknownControls({required this.item});

  final QuickItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final why = item.analysis?.reasoning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (why != null) _Hint(icon: Icons.info_outline, text: why),
        const SizedBox(height: Space.s3),
        Text(
          'If it is one of these, pick it to file it:',
          style: t.caption.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: Space.s2),
        _KindChips(
          selected: null,
          onSelect: (k) =>
              ref.read(quickUploadProvider.notifier).setKind(item.id, k),
        ),
        const SizedBox(height: Space.s2),
      ],
    );
  }
}

/// Every trip the phone knows, newest first as the list holds them.
class _TripSheet extends ConsumerWidget {
  const _TripSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(tripListProvider);
    final trips = state.trips;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.6,
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: Radii.sheetBorder,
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
              Text('Attach to a trip', style: t.titleM),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close, size: 20, color: c.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          InkWell(
            onTap: () => Navigator.of(context).pop((null, null)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.s3 + 2),
              child: Row(
                children: [
                  Text('No trip', style: t.body.copyWith(color: c.textMuted)),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: c.border),
          Expanded(
            child: trips.isEmpty
                ? Center(
                    child: state.loading
                        ? const CircularProgressIndicator()
                        : Text(
                            'No trips on this phone yet.',
                            style: t.body.copyWith(color: c.textMuted),
                          ),
                  )
                : ListView.separated(
                    itemCount: trips.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: c.border),
                    itemBuilder: (context, i) {
                      final trip = trips[i];
                      final label = '${trip.referenceLabel}  ·  ${trip.route}';
                      return InkWell(
                        onTap: () =>
                            Navigator.of(context).pop((trip.id, label)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: Space.s3 + 2,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                trip.route,
                                style: t.body.copyWith(color: c.text),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  trip.referenceLabel,
                                  ?trip.truckNo,
                                  if (trip.lr != null) 'LR ${trip.lr}',
                                  trip.status.label,
                                ].join('  ·  '),
                                style: t.caption.copyWith(color: c.textDim),
                              ),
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

class _BottomBar extends ConsumerWidget {
  const _BottomBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final items = ref.watch(quickUploadProvider);

    final reading = items
        .where(
          (i) =>
              i.status == QuickStatus.preparing ||
              i.status == QuickStatus.waiting ||
              i.status == QuickStatus.analysing,
        )
        .length;
    final papers = items
        .where(
          (i) => i.status == QuickStatus.ready && (i.kind?.isPaper ?? false),
        )
        .length;
    final saving = items.any((i) => i.status == QuickStatus.saving);
    final done = items
        .where(
          (i) =>
              i.status == QuickStatus.saved ||
              i.status == QuickStatus.handedOff,
        )
        .length;

    final line = [
      if (reading > 0) 'Reading $reading',
      if (done > 0) '$done done',
      '${items.length} in this batch',
    ].join('  ·  ');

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
            Text(line, style: t.caption.copyWith(color: c.textDim).tnum),
            const SizedBox(height: Space.s2),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: papers > 0 && !saving
                    ? () =>
                          ref.read(quickUploadProvider.notifier).saveAllPapers()
                    : null,
                child: Text(
                  papers > 1 ? 'File all $papers papers' : 'File paper',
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
