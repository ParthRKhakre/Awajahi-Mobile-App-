import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../features/contacts/contacts_controller.dart';
import '../../features/contacts/models/contact.dart';

/// Pick a driver, from the contacts list the app already caches.
///
/// Reads `contactsProvider(ContactKind.drivers)` rather than fetching, so the
/// picker opens in a yard with no signal — which is where a handover is
/// recorded and where a lorry's papers get shared.
///
/// Shared between features rather than owned by one: inventory reaches for it
/// when a lorry changes hands, compliance when a share link names the driver
/// at the wheel.
Future<Contact?> pickDriver(BuildContext context, String title) {
  return showModalBottomSheet<Contact>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (_) => _DriverPicker(title: title),
  );
}

class _DriverPicker extends ConsumerStatefulWidget {
  const _DriverPicker({required this.title});

  final String title;

  @override
  ConsumerState<_DriverPicker> createState() => _DriverPickerState();
}

class _DriverPickerState extends ConsumerState<_DriverPicker> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(contactsProvider(ContactKind.drivers));

    final q = _query.text.trim().toLowerCase();
    final rows = state.rows
        .where((d) => q.isEmpty || d.name.toLowerCase().contains(q))
        .toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s5,
          Space.gutter,
          MediaQuery.viewInsetsOf(context).bottom + Space.s4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title, style: t.titleM.copyWith(color: c.text)),
            const SizedBox(height: Space.s3),
            TextField(
              controller: _query,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                hintText: 'Find a driver',
                prefixIcon: const Icon(Icons.search, size: 20),
                isDense: true,
                filled: true,
                fillColor: c.surface2,
                border: const OutlineInputBorder(
                  borderRadius: Radii.controlBorder,
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: Space.s3),
            if (state.loading && state.rows.isEmpty)
              const Padding(
                padding: EdgeInsets.all(Space.s5),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (rows.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s5),
                child: Text(
                  state.rows.isEmpty
                      ? 'No drivers on record yet.'
                      : 'No driver matches that.',
                  style: t.body.copyWith(color: c.textMuted),
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final d in rows)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(d.name),
                        subtitle: d.phone == null ? null : Text(d.phone!),
                        onTap: () => Navigator.of(context).pop(d),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
