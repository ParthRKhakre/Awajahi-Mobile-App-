import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/outbox/outbox.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../documents/document_controller.dart';
import '../../documents/models/document.dart';
import '../../trips/models/trip.dart';
import '../bilty_pdf.dart';
import '../print_kit.dart';
import '../print_repository.dart';

final _tripPrintProvider = FutureProvider.autoDispose
    .family<TripPrintContext, String>((ref, tripId) {
      return ref.watch(printRepositoryProvider).tripContext(tripId);
    });

/// F-137 — the bilty (lorry receipt) for a trip, as a four-copy PDF.
///
/// The web's five-step form, as one screen. Filled from the trip and from
/// `invoice-preview` (the company, by the active tenant, and the customer);
/// every field can be changed before the PDF is made, and nothing typed
/// here is saved to the trip.
class BiltyScreen extends ConsumerWidget {
  const BiltyScreen({super.key, required this.trip});

  final Trip trip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final ctx = ref.watch(_tripPrintProvider(trip.id));
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Bilty'),
      ),
      body: ctx.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && !e.isTransport
              ? e.message
              : "Couldn't load the trip's details",
          onRetry: () => ref.invalidate(_tripPrintProvider(trip.id)),
        ),
        data: (p) => _BiltyForm(trip: trip, print: p),
      ),
    );
  }
}

/// The form's starting values. A pure function so the prefill rules are
/// tested without a screen.
///
/// The consignor is the customer who books the load and the consignee is left
/// for the person filling it in, with the destination as its address — the
/// web puts the transporter itself as consignor, which a lorry receipt is
/// not. Freight prints only for a role that may see it, and only when there
/// is some; otherwise the bilty says TO BE BILLED.
BiltyData biltyPrefill(
  Trip trip,
  TripPrintContext p, {
  required bool canSeeMoney,
  DateTime? today,
}) {
  final raw = p.raw;
  String rawStr(String k) {
    final v = raw[k]?.toString().trim();
    return (v == null || v == 'null') ? '' : v;
  }

  final material = raw['material'];
  final goods = material is List
      ? material
            .whereType<Map>()
            .map((m) => m['name']?.toString().trim() ?? '')
            .where((s) => s.isNotEmpty)
            .join(', ')
      : '';
  final cargo = raw['cargo'] is Map
      ? (raw['cargo'] as Map)['description']?.toString().trim() ?? ''
      : '';
  final rate = rawStr('rate');
  final billing = rawStr('billing_type');

  return BiltyData(
    company: p.company,
    lrNo: trip.lr ?? rawStr('lr'),
    date: today ?? DateTime.now(),
    from: trip.origin,
    to: trip.destination,
    consignorName: p.party?.name ?? trip.party?.name ?? '',
    consignorAddress: p.party?.address ?? '',
    consigneeAddress: trip.destination,
    goods: goods.isNotEmpty ? goods : cargo,
    actualWeight: trip.guaranteedWeight ?? '',
    rate: rate.isEmpty
        ? ''
        : (billing.isEmpty || billing == 'Fixed' ? rate : '$rate $billing'),
    freight: canSeeMoney && trip.freight.paise > 0 ? trip.freight : null,
    ewbNo: trip.ewbNumber ?? '',
    truckNo: trip.truckNo ?? '',
  );
}

class _BiltyForm extends ConsumerStatefulWidget {
  const _BiltyForm({required this.trip, required this.print});

  final Trip trip;
  final TripPrintContext print;

  @override
  ConsumerState<_BiltyForm> createState() => _BiltyFormState();
}

class _BiltyFormState extends ConsumerState<_BiltyForm> {
  late final BiltyData _start = biltyPrefill(
    widget.trip,
    widget.print,
    canSeeMoney: ref.read(accessProvider).canSeeMoney,
  );
  late final Map<String, TextEditingController> _c = {
    'lr': TextEditingController(text: _start.lrNo),
    'from': TextEditingController(text: _start.from),
    'to': TextEditingController(text: _start.to),
    'consignorName': TextEditingController(text: _start.consignorName),
    'consignorAddress': TextEditingController(text: _start.consignorAddress),
    'consigneeName': TextEditingController(text: _start.consigneeName),
    'consigneeAddress': TextEditingController(text: _start.consigneeAddress),
    'goods': TextEditingController(text: _start.goods),
    'packages': TextEditingController(text: _start.packages),
    'actual': TextEditingController(text: _start.actualWeight),
    'charged': TextEditingController(text: _start.chargedWeight),
    'rate': TextEditingController(text: _start.rate),
    'value': TextEditingController(text: _start.goodsValue),
    'invoice': TextEditingController(text: _start.invoiceNo),
    'ewb': TextEditingController(text: _start.ewbNo),
    'truck': TextEditingController(text: _start.truckNo),
  };
  late DateTime _date = _start.date ?? DateTime.now();
  late FreightPaidBy _paidBy = _start.paidBy;
  late bool _showFreight = _start.freight != null;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _v(String k) => _c[k]!.text.trim();

  BiltyData _data() => BiltyData(
    company: widget.print.company,
    lrNo: _v('lr'),
    date: _date,
    from: _v('from'),
    to: _v('to'),
    consignorName: _v('consignorName'),
    consignorAddress: _v('consignorAddress'),
    consigneeName: _v('consigneeName'),
    consigneeAddress: _v('consigneeAddress'),
    goods: _v('goods'),
    packages: _v('packages'),
    actualWeight: _v('actual'),
    chargedWeight: _v('charged'),
    rate: _v('rate'),
    freight: _showFreight ? _start.freight : null,
    goodsValue: _goodsValue(_v('value')),
    invoiceNo: _v('invoice'),
    ewbNo: _v('ewb'),
    truckNo: _v('truck'),
    paidBy: _paidBy,
  );

  /// A typed number prints as rupees ("₹10,62,000"); anything else prints as
  /// typed.
  static String _goodsValue(String typed) {
    final m = Money.tryParse(typed);
    return m == null || m.paise == 0 ? typed : m.format();
  }

  Future<File?> _make() async {
    if (_v('lr').isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('The LR number is needed.')));
      return null;
    }
    final data = _data();
    final logo = await PrintKit.image(widget.print.company?.logoUrl);
    final bytes = await buildBiltyPdf(data, logo: logo);
    return PrintKit.save(bytes, data.fileName);
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await _make();
      if (file == null) return;
      await PrintKit.share(await file.readAsBytes(), _data().fileName);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't make the PDF. Try again.")),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The web's "Save": the PDF filed under the trip as a `bilty` document.
  /// Through the outbox, like every document upload, so it lands when there
  /// is signal.
  Future<void> _saveToTrip() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await _make();
      if (file == null) return;
      await ref
          .read(documentRepositoryProvider)
          .enqueueUpload(
            ref.read(outboxProvider),
            file: file,
            ownerType: DocOwner.trip,
            ownerId: widget.trip.id,
            displayName: 'Bilty - ${_v('lr')}',
            docType: 'bilty',
            mimeType: 'application/pdf',
          );
      messenger.showSnackBar(
        const SnackBar(content: Text("Filed under the trip's documents.")),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't make the PDF. Try again.")),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    String key,
    String label, {
    String? hint,
    TextInputType? keyboard,
    TextCapitalization caps = TextCapitalization.words,
    int lines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s3),
    child: TextField(
      controller: _c[key],
      enabled: !_busy,
      keyboardType: keyboard,
      textCapitalization: caps,
      minLines: lines,
      maxLines: lines,
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final access = ref.watch(accessProvider);
    final canFile = access.can(Res.documents, Act.create);
    final co = widget.print.company;

    Widget heading(String s) => Padding(
      padding: const EdgeInsets.only(bottom: Space.s2, top: Space.s2),
      child: Text(s, style: t.eyebrow.copyWith(color: c.textDim)),
    );

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              Space.s8,
            ),
            children: [
              if (co == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s3),
                  child: Text(
                    'No company details yet, so the bilty prints without a '
                    'letterhead, GSTIN or PAN. The owner can add them under '
                    'More → Company.',
                    style: t.caption.copyWith(color: c.warning),
                  ),
                ),
              heading('Consignment'),
              _field('lr', 'LR number', caps: TextCapitalization.characters),
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s3),
                child: OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () async {
                          final now = DateTime.now();
                          final d = await showDatePicker(
                            context: context,
                            initialDate: _date,
                            firstDate: DateTime(now.year - 1),
                            lastDate: DateTime(now.year + 1),
                          );
                          if (d != null) setState(() => _date = d);
                        },
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text('Date ${biltyDate(_date)}'),
                ),
              ),
              _field('from', 'From'),
              _field('to', 'To'),
              heading('Consignor (sender)'),
              _field('consignorName', 'Name'),
              _field('consignorAddress', 'Address', lines: 2),
              heading('Consignee (receiver)'),
              _field('consigneeName', 'Name'),
              _field('consigneeAddress', 'Address', lines: 2),
              heading('Goods'),
              _field(
                'goods',
                'Description (said to contain)',
                caps: TextCapitalization.sentences,
              ),
              _field('packages', 'Packages', keyboard: TextInputType.number),
              _field('actual', 'Actual weight', hint: '25 MT'),
              _field('charged', 'Charged weight', hint: '25 MT'),
              _field('rate', 'Rate'),
              _field(
                'value',
                'Value of goods',
                hint: '1062000',
                keyboard: TextInputType.number,
              ),
              heading('Papers'),
              _field(
                'invoice',
                "Consignor's invoice no.",
                caps: TextCapitalization.characters,
              ),
              _field('ewb', 'E-way bill no.', keyboard: TextInputType.number),
              _field(
                'truck',
                'Lorry number',
                caps: TextCapitalization.characters,
              ),
              heading('Freight'),
              Text(
                'To be paid by',
                style: t.label.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: Space.s2),
              SegmentedButton<FreightPaidBy>(
                showSelectedIcon: false,
                segments: [
                  for (final p in FreightPaidBy.values)
                    ButtonSegment(value: p, label: Text(p.label)),
                ],
                selected: {_paidBy},
                onSelectionChanged: _busy
                    ? null
                    : (v) => setState(() => _paidBy = v.first),
              ),
              if (_start.freight != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _showFreight,
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _showFreight = v),
                  title: Text(
                    'Print the freight (${_start.freight!.format()})',
                  ),
                  subtitle: const Text('Off prints TO BE BILLED'),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: Space.s2),
                  child: Text(
                    'Prints TO BE BILLED.',
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ),
              const SizedBox(height: Space.s2),
              Text(
                'Four copies: consignor, consignee, office and driver.',
                style: t.caption.copyWith(color: c.textDim),
              ),
            ],
          ),
        ),
        SafeArea(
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
            child: Row(
              children: [
                if (canFile) ...[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : _saveToTrip,
                      child: const Text('Save to trip'),
                    ),
                  ),
                  const SizedBox(width: Space.s3),
                ],
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _share,
                    icon: _busy
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.onPrimary,
                            ),
                          )
                        : Icon(Icons.ios_share, size: 18, color: c.onPrimary),
                    label: Text(
                      'Share PDF',
                      style: t.bodyStrong.copyWith(color: c.onPrimary),
                    ),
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
