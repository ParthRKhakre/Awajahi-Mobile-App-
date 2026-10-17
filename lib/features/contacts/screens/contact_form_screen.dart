import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../contacts_controller.dart';
import '../models/contact.dart';
import '../models/lorry_purchase.dart';

/// The server's own patterns (`models/_common.js`), checked here so a typo is
/// caught under the field rather than as a 400 after the tap.
abstract final class ContactRules {
  static final phone = RegExp(r'^\+?[1-9]\d{7,14}$');
  static final gstin = RegExp(
    r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$',
  );
  static final pan = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]{1}$');
  static final truckNo = RegExp(r'^[A-Z]{2}[0-9]{1,2}[A-Z]{0,3}[0-9]{4}$');
  static final chassis5 = RegExp(r'^[A-Z0-9]{5}$');

  /// Spaces and dashes are how people type numbers; the server keeps neither.
  static String compact(String s) => s.replaceAll(RegExp(r'[\s-]'), '');

  static String? check(String value, RegExp rule, String what) {
    final v = compact(value);
    if (v.isEmpty) return null;
    return rule.hasMatch(v) ? null : 'Not a valid $what';
  }
}

/// Add or edit a customer, supplier, driver or lorry.
///
/// Only the fields the web's own forms lead with are here. Everything else on
/// a record (bank accounts, compliance dates, a driver's licence photo) stays
/// on the web, and an edit sends only the keys shown, so it cannot blank
/// anything this form does not know about.
class ContactFormScreen extends ConsumerStatefulWidget {
  const ContactFormScreen({super.key, required this.kind, this.existing});

  final ContactKind kind;

  /// Null to add one.
  final Contact? existing;

  @override
  ConsumerState<ContactFormScreen> createState() => _ContactFormScreenState();
}

class _ContactFormScreenState extends ConsumerState<ContactFormScreen> {
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _c = {};
  bool _saving = false;

  // Lorry and driver extras that are not free text.
  late String _ownership = _raw('ownership') ?? 'Self';
  late String? _supplierId = _raw('supplier_id');
  late DriverAvailability _availability =
      widget.existing?.availability ?? DriverAvailability.onboard;
  late DateTime? _licenceUntil = DateTime.tryParse(
    _raw('license_validity_date') ?? '',
  )?.toLocal();

  /// F-139. Seeded from the record; the value lives in a controller like the
  /// other text fields.
  late final LorryPurchase _purchase = LorryPurchase.of(
    widget.existing?.raw ?? const {},
  );
  late DateTime? _purchaseDate = _purchase.date;

  /// A lorry's price is company money, so it is shown, edited and sent only
  /// for a role that may see money. Left out of the body otherwise, so an
  /// edit by anyone else cannot clear it.
  bool get _withPurchase =>
      _kind == ContactKind.lorries && ref.read(accessProvider).canSeeMoney;

  ContactKind get _kind => widget.kind;
  bool get _isEdit => widget.existing != null;

  String? _raw(String key) {
    final v = widget.existing?.raw[key]?.toString().trim();
    return (v == null || v.isEmpty || v == 'null') ? null : v;
  }

  TextEditingController _ctl(String key) => _c.putIfAbsent(
    key,
    () => TextEditingController(
      text: key == 'purchase_value' ? _purchase.typed : (_raw(key) ?? ''),
    ),
  );

  String _val(String key) => _ctl(key).text.trim();

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// The keys this form owns, and nothing else. Blank optional fields go up
  /// as null on an edit (to clear them) and are left out on an add.
  Map<String, dynamic> _body() {
    Object? opt(String key, {bool upper = false, bool compact = false}) {
      var v = _val(key);
      if (compact) v = ContactRules.compact(v);
      if (upper) v = v.toUpperCase();
      return v.isEmpty ? null : v;
    }

    final Map<String, Object?> fields = switch (_kind) {
      ContactKind.customers => {
        'name': _val('name'),
        'contact_person': opt('contact_person'),
        'contact_number': opt('contact_number', compact: true),
        'gst_number': opt('gst_number', upper: true, compact: true),
        'pan_number': opt('pan_number', upper: true, compact: true),
        'email': opt('email'),
        'address': opt('address'),
      },
      ContactKind.suppliers => {
        'name': _val('name'),
        'contact_number': opt('contact_number', compact: true),
        'gst_number': opt('gst_number', upper: true, compact: true),
        'pan_number': opt('pan_number', upper: true, compact: true),
      },
      ContactKind.drivers => {
        'name': _val('name'),
        'contact_number': opt('contact_number', compact: true),
        'license_no': opt('license_no', upper: true, compact: true),
        'license_validity_date': _licenceUntil?.toUtc().toIso8601String(),
        'city': opt('city'),
        'availability_status': _availability.wire,
      },
      ContactKind.lorries => {
        if (!_isEdit) 'truck_no': opt('truck_no', upper: true, compact: true),
        'model': opt('model'),
        'truck_type': opt('truck_type'),
        'capacity': opt('capacity'),
        'chassis_last5': opt('chassis_last5', upper: true, compact: true),
        'ownership': _ownership,
        'supplier_id': _ownership == 'Market' ? _supplierId : null,
        if (_withPurchase) ...{
          'purchase_value': purchaseValueBody(_val('purchase_value')),
          'purchase_date': purchaseDateBody(_purchaseDate),
        },
      },
    };
    if (!_isEdit) fields.removeWhere((_, v) => v == null);
    return fields;
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    if (_kind == ContactKind.lorries &&
        _ownership == 'Market' &&
        _supplierId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A hired lorry needs its supplier.')),
      );
      return;
    }
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    final repo = ref.read(contactsRepositoryProvider);
    try {
      if (_isEdit) {
        await repo.update(_kind, widget.existing!.routeId, _body());
      } else {
        await repo.create(_kind, _body());
      }
      ref.invalidate(contactsProvider(_kind));
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _isEdit
                ? 'Saved.'
                : '${_kind.one[0].toUpperCase()}${_kind.one.substring(1)} '
                      'added.',
          ),
        ),
      );
      context.pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was saved.' : e.message,
          ),
        ),
      );
    }
  }

  Widget _text(
    String key,
    String label, {
    String? hint,
    bool required = false,
    TextInputType? keyboard,
    TextCapitalization caps = TextCapitalization.none,
    String? Function(String)? check,
    List<TextInputFormatter>? formatters,
    bool enabled = true,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s3),
    child: TextFormField(
      controller: _ctl(key),
      enabled: enabled,
      keyboardType: keyboard,
      textCapitalization: caps,
      inputFormatters: formatters,
      decoration: InputDecoration(
        labelText: required ? label : '$label (optional)',
        hintText: hint,
      ),
      validator: (v) {
        final s = v?.trim() ?? '';
        if (required && s.isEmpty) return 'Required';
        return check?.call(s);
      },
    ),
  );

  Widget _phone({required bool required}) => _text(
    'contact_number',
    'Phone',
    hint: '10-digit mobile',
    required: required,
    keyboard: TextInputType.phone,
    check: (v) => ContactRules.check(v, ContactRules.phone, 'phone number'),
  );

  Widget _tax() => Column(
    children: [
      _text(
        'gst_number',
        'GSTIN',
        caps: TextCapitalization.characters,
        check: (v) =>
            ContactRules.check(v.toUpperCase(), ContactRules.gstin, 'GSTIN'),
      ),
      _text(
        'pan_number',
        'PAN',
        caps: TextCapitalization.characters,
        check: (v) =>
            ContactRules.check(v.toUpperCase(), ContactRules.pan, 'PAN'),
      ),
    ],
  );

  List<Widget> _fields(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    switch (_kind) {
      case ContactKind.customers:
        return [
          _text('name', 'Name', required: true, caps: TextCapitalization.words),
          _text(
            'contact_person',
            'Contact person',
            caps: TextCapitalization.words,
          ),
          _phone(required: false),
          _tax(),
          _text('email', 'Email', keyboard: TextInputType.emailAddress),
          _text('address', 'Address', caps: TextCapitalization.sentences),
        ];
      case ContactKind.suppliers:
        return [
          _text('name', 'Name', required: true, caps: TextCapitalization.words),
          _phone(required: false),
          _tax(),
        ];
      case ContactKind.drivers:
        return [
          _text('name', 'Name', required: true, caps: TextCapitalization.words),
          // The server keys a driver on their number, so it is required.
          _phone(required: true),
          _text(
            'license_no',
            'Licence number',
            caps: TextCapitalization.characters,
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s3),
            child: OutlinedButton.icon(
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                  context: context,
                  initialDate: _licenceUntil ?? now,
                  firstDate: DateTime(now.year - 5),
                  lastDate: DateTime(now.year + 25),
                  helpText: 'Licence valid until',
                );
                if (d != null) setState(() => _licenceUntil = d);
              },
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(
                _licenceUntil == null
                    ? 'Licence valid until (optional)'
                    : 'Licence valid until ${longDate(_licenceUntil!)}',
              ),
            ),
          ),
          _text('city', 'Home town', caps: TextCapitalization.words),
          Text('Right now', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 9),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final a in DriverAvailability.values)
                ChoiceChip(
                  label: Text(a.label),
                  selected: a == _availability,
                  onSelected: (_) => setState(() => _availability = a),
                ),
            ],
          ),
        ];
      case ContactKind.lorries:
        final suppliers = ref.watch(contactsProvider(ContactKind.suppliers));
        return [
          _text(
            'truck_no',
            'Lorry number',
            hint: 'MH40AB1234',
            required: true,
            enabled: !_isEdit,
            caps: TextCapitalization.characters,
            check: (v) => ContactRules.check(
              v.toUpperCase(),
              ContactRules.truckNo,
              'lorry number',
            ),
          ),
          _text('model', 'Make and model', caps: TextCapitalization.words),
          _text('truck_type', 'Body type', hint: 'Open, container, trailer'),
          _text('capacity', 'Capacity', hint: '25 MT'),
          _text(
            'chassis_last5',
            'Chassis, last 5',
            caps: TextCapitalization.characters,
            formatters: [LengthLimitingTextInputFormatter(5)],
            check: (v) => ContactRules.check(
              v.toUpperCase(),
              ContactRules.chassis5,
              'chassis ending (5 letters or digits)',
            ),
          ),
          Text('Whose lorry', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 9),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 'Self', label: Text('Ours')),
              ButtonSegment(value: 'Market', label: Text('Hired')),
            ],
            selected: {_ownership},
            onSelectionChanged: (v) => setState(() => _ownership = v.first),
          ),
          if (_ownership == 'Market') ...[
            const SizedBox(height: Space.s3),
            DropdownButtonFormField<String>(
              initialValue: suppliers.rows.any((s) => s.id == _supplierId)
                  ? _supplierId
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Supplier'),
              items: [
                for (final s in suppliers.rows)
                  DropdownMenuItem(value: s.id, child: Text(s.name)),
              ],
              onChanged: (v) => setState(() => _supplierId = v),
              validator: (v) => v == null ? 'Choose the supplier' : null,
            ),
          ],
          if (_withPurchase) ...[
            const SizedBox(height: Space.s4),
            _text(
              'purchase_value',
              'Purchase value (₹)',
              hint: '2500000',
              keyboard: const TextInputType.numberWithOptions(decimal: true),
              check: (v) {
                try {
                  purchaseValueBody(v);
                  return null;
                } on FormatException {
                  return 'Not an amount';
                }
              },
            ),
            OutlinedButton.icon(
              onPressed: () async {
                final now = DateTime.now();
                final d = await showDatePicker(
                  context: context,
                  initialDate: _purchaseDate ?? now,
                  firstDate: DateTime(1980),
                  lastDate: now,
                  helpText: 'Bought on',
                );
                if (d != null) setState(() => _purchaseDate = d);
              },
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(
                _purchaseDate == null
                    ? 'Purchase date (optional)'
                    : 'Bought on ${longDate(_purchaseDate!)}',
              ),
            ),
            if (_purchaseDate != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _purchaseDate = null),
                  child: const Text('Clear the date'),
                ),
              ),
          ],
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final noun = _kind.one;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: Text(_isEdit ? 'Edit $noun' : 'Add a $noun'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s8,
          ),
          children: _fields(context),
        ),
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
            onPressed: _saving ? null : _save,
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
                    _isEdit ? 'Save' : 'Add $noun',
                    style: t.bodyStrong.copyWith(color: c.onPrimary),
                  ),
          ),
        ),
      ),
    );
  }
}
