import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../contacts_controller.dart';
import '../models/contact.dart';
import '../widgets/licence_photo_card.dart';

/// One customer, supplier or driver: who they are, where the money stands,
/// and (for a driver) where they are right now. Lorries have their own
/// screen, since what matters there is the lorry's state, not a ledger.
///
/// Opens on the row the list already holds, so it works with no signal, and
/// replaces it with a fresh read when the server answers.
class ContactDetailScreen extends ConsumerStatefulWidget {
  const ContactDetailScreen({super.key, required this.kind, required this.id});

  final ContactKind kind;
  final String id;

  @override
  ConsumerState<ContactDetailScreen> createState() =>
      _ContactDetailScreenState();
}

class _ContactDetailScreenState extends ConsumerState<ContactDetailScreen> {
  Contact? _fresh;
  bool _loading = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final c = await ref
          .read(contactsRepositoryProvider)
          .fetchOne(widget.kind, widget.id);
      if (mounted && c != null) setState(() => _fresh = c);
    } catch (_) {
      // Offline or gone: the list's copy still shows.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Contact? _fromList() {
    for (final c in ref.watch(contactsProvider(widget.kind)).rows) {
      if (c.id == widget.id) return c;
    }
    return null;
  }

  Future<void> _edit(Contact contact) async {
    final changed = await context.push<bool>(
      '/contacts/${widget.kind.key}/${Uri.encodeComponent(widget.id)}/edit',
      extra: contact,
    );
    if (changed == true) await _refresh();
  }

  Future<void> _setAvailability(DriverAvailability a) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(contactsRepositoryProvider).setAvailability(widget.id, a);
      ref.invalidate(contactsProvider(ContactKind.drivers));
      await _refresh();
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing changed.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final contact = _fresh ?? _fromList();
    final perms = ref.watch(permissionsProvider);
    final canEdit = perms.can(widget.kind.resource, Act.update);

    if (contact == null) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ErrorState(
                message: "Couldn't load this ${widget.kind.one}",
                onRetry: _refresh,
              ),
      );
    }

    final reading = contact.balanceReading;
    final rows = _details(contact);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(contact.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (canEdit)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _edit(contact),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s2,
            Space.gutter,
            Space.s8,
          ),
          children: [
            if (contact.inactive)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s3),
                child: Text(
                  contact.raw['status']?.toString() == 'blacklisted'
                      ? 'Blacklisted'
                      : 'Inactive',
                  style: t.label.copyWith(color: c.danger),
                ),
              ),
            if (reading != null && ref.watch(accessProvider).canSeeMoney)
              _Card(
                child: Row(
                  children: [
                    Text(reading.label, style: t.body.copyWith(color: c.text)),
                    const Spacer(),
                    Text(
                      contact.hasBalance
                          ? contact.balanceMagnitude.format()
                          : 'Settled',
                      style: t.display
                          .copyWith(
                            fontSize: 22,
                            color: !contact.hasBalance
                                ? c.success
                                : (reading.weOwe ? c.text : c.warning),
                          )
                          .tnum,
                    ),
                  ],
                ),
              ),
            if (contact.phone != null) ...[
              const SizedBox(height: Space.s3),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () =>
                          launchUrl(Uri(scheme: 'tel', path: contact.phone)),
                      icon: const Icon(Icons.phone_outlined, size: 18),
                      label: Text(contact.phone!),
                    ),
                  ),
                  const SizedBox(width: Space.s2),
                  IconButton.outlined(
                    tooltip: 'WhatsApp',
                    onPressed: () => launchUrl(
                      Uri.parse('https://wa.me/${_waNumber(contact.phone!)}'),
                      mode: LaunchMode.externalApplication,
                    ),
                    icon: const Icon(Icons.chat_outlined, size: 18),
                  ),
                ],
              ),
            ],
            if (ref.watch(accessProvider).canRead(Res.reports)) ...[
              const SizedBox(height: Space.s2),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => context.push(
                    Uri(
                      path:
                          '/statement/${switch (widget.kind) {
                            ContactKind.customers => 'party',
                            ContactKind.suppliers => 'supplier',
                            _ => 'driver',
                          }}/${widget.id}',
                      queryParameters: {'name': contact.name},
                    ).toString(),
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 18),
                  label: const Text('Statement'),
                ),
              ),
            ],
            if (widget.kind == ContactKind.drivers) ...[
              const SizedBox(height: Space.s4),
              Text('Right now', style: t.label.copyWith(color: c.textMuted)),
              const SizedBox(height: 9),
              Wrap(
                spacing: Space.s2,
                runSpacing: Space.s2,
                children: [
                  for (final a in DriverAvailability.values)
                    ChoiceChip(
                      label: Text(a.label),
                      selected: a == contact.availability,
                      onSelected: !canEdit || _busy || a == contact.availability
                          ? null
                          : (_) => _setAvailability(a),
                    ),
                ],
              ),
              const SizedBox(height: Space.s4),
              LicencePhotoCard(
                driver: contact,
                canEdit: canEdit,
                onUploaded: _refresh,
              ),
            ],
            if (rows.isNotEmpty) ...[
              const SizedBox(height: Space.s4),
              _Card(
                child: Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i != 0) const SizedBox(height: Space.s3 - 1),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            rows[i].$1,
                            style: t.label.copyWith(color: c.textMuted),
                          ),
                          const SizedBox(width: Space.s4),
                          Expanded(
                            child: Text(
                              rows[i].$2,
                              textAlign: TextAlign.right,
                              style: t.label
                                  .copyWith(color: rows[i].$3 ?? c.text)
                                  .tnum,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// India's numbers go to wa.me with the country code and no plus.
  static String _waNumber(String phone) {
    final d = phone.replaceAll(RegExp(r'\D'), '');
    return d.length == 10 ? '91$d' : d;
  }

  List<(String, String, Color?)> _details(Contact contact) {
    final c = context.colors;
    String? r(String key) {
      final v = contact.raw[key]?.toString().trim();
      return (v == null || v.isEmpty || v == 'null') ? null : v;
    }

    switch (widget.kind) {
      case ContactKind.customers:
        return [
          if (r('contact_person') != null)
            ('Contact', r('contact_person')!, null),
          if (contact.tripCount != null)
            ('Trips', '${contact.tripCount}', null),
          if (r('gst_number') != null) ('GSTIN', r('gst_number')!, null),
          if (r('pan_number') != null) ('PAN', r('pan_number')!, null),
          if (r('email') != null) ('Email', r('email')!, null),
          if (r('address') != null) ('Address', r('address')!, null),
        ];
      case ContactKind.suppliers:
        return [
          if (r('gst_number') != null) ('GSTIN', r('gst_number')!, null),
          if (r('pan_number') != null) ('PAN', r('pan_number')!, null),
        ];
      case ContactKind.drivers:
        final until = DateTime.tryParse(r('license_validity_date') ?? '');
        final days = until?.toLocal().difference(DateTime.now()).inDays;
        return [
          if (r('license_no') != null) ('Licence', r('license_no')!, null),
          if (until != null)
            (
              'Licence valid',
              days! < 0
                  ? 'Expired ${longDate(until)}'
                  : 'Until ${longDate(until)}',
              days < 0 ? c.danger : (days <= 30 ? c.warning : null),
            ),
          if (r('city') != null) ('Home town', r('city')!, null),
          if (contact.subtitle != null) ('Type', contact.subtitle!, null),
        ];
      case ContactKind.lorries:
        return const [];
    }
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: child,
    );
  }
}
