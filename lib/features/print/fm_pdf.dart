import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/money/money.dart';
import '../trips/models/fm_document.dart';
import '../trips/models/trip_ledger.dart';
import 'print_kit.dart';
import 'print_repository.dart';

/// F-150 — the freight memo as one A4 page, laid out as the web's
/// FMDocumentPDF: letterhead, vehicle and trip details side by side, the
/// driver's expense ledger with its summary, the timeline, notes and the
/// signature.
///
/// The company block prefers what the company record says over what was
/// typed into the memo, as the web does.
class FmPdfData {
  const FmPdfData({required this.form, this.company, this.expenses = const []});

  final Map<String, Object?> form;
  final PrintCompany? company;
  final List<LedgerEntry> expenses;

  String f(String k) => form[k]?.toString().trim() ?? '';

  String get fileName {
    final n = f('challan_no');
    return 'FreightMemo_${n.isEmpty ? 'FM' : n}.pdf';
  }
}

/// `dd/mm/yy`, and with the time when there is one, as the web prints them.
String fmDate(DateTime? d, {bool time = false}) {
  if (d == null) return '—';
  String p(int n) => n.toString().padLeft(2, '0');
  final day = '${p(d.day)}/${p(d.month)}/${p(d.year % 100)}';
  return time ? '$day ${p(d.hour)}:${p(d.minute)}' : day;
}

Money _num(String typed) => Money.tryParse(typed) ?? Money.zero;

/// Whole rupees, Indian grouping, as the web's `fmt` rounds them.
String _rs(Money m) {
  final rounded = Money.fromPaise(((m.paise + 50) ~/ 100) * 100);
  return rounded.format();
}

/// How many ledger lines fit beside the trip details on one page. The
/// summary on the right still totals every one.
const fmLedgerRows = 20;

Future<Uint8List> buildFmPdf(
  FmPdfData data, {
  pw.MemoryImage? logo,
  pw.MemoryImage? signature,
}) async {
  final theme = await PrintKit.theme();
  final co = data.company;
  final name =
      co?.name ??
      (data.f('company_name').isEmpty
          ? 'Company Name'
          : data.f('company_name'));
  final doc = pw.Document(title: data.fileName, author: name);
  doc.addPage(
    pw.Page(
      theme: theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(20, 18, 20, 14),
      build: (_) => _page(data, name, logo, signature),
    ),
  );
  return doc.save();
}

const _grey = PdfColor.fromInt(0xFFDDDDDD);
const _label = PdfColor.fromInt(0xFFF7F7F7);
const _muted = PdfColor.fromInt(0xFF555555);

pw.TextStyle _st(double size, {bool bold = false, PdfColor? colour}) =>
    pw.TextStyle(
      fontSize: size,
      fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      color: colour ?? PdfColors.black,
    );

pw.Widget _head(String s) => pw.Container(
  width: double.infinity,
  color: _grey,
  padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
  child: pw.Text(s.toUpperCase(), style: _st(7.5, bold: true)),
);

pw.Widget _row(String label, String value, {bool bold = false}) => pw.Container(
  decoration: const pw.BoxDecoration(
    border: pw.Border(
      bottom: pw.BorderSide(color: PdfColor.fromInt(0xFFE8E8E8)),
    ),
  ),
  child: pw.Row(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Container(
        width: 104,
        color: _label,
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: pw.Text(label, style: _st(8, colour: _muted)),
      ),
      pw.Expanded(
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: pw.Text(
            value.isEmpty ? '—' : value,
            style: _st(8.5, bold: bold),
          ),
        ),
      ),
    ],
  ),
);

pw.Widget _page(
  FmPdfData d,
  String name,
  pw.MemoryImage? logo,
  pw.MemoryImage? signature,
) {
  final co = d.company;
  String pick(String? fromCompany, String key) =>
      (fromCompany?.isNotEmpty ?? false) ? fromCompany! : d.f(key);

  final gst = pick(co?.gstin, 'company_gst');
  final pan = pick(co?.pan, 'company_pan');
  final phone = pick(co?.phone, 'company_contact');
  final email = pick(co?.email, 'company_email');
  final address = (co?.address?.isNotEmpty ?? false)
      ? co!.address!
      : [
          d.f('company_address'),
          d.f('company_city'),
          d.f('company_pincode'),
        ].where((s) => s.isNotEmpty).join(', ');

  final freight = _num(d.f('total_freight'));
  final advance = _num(d.f('advance'));
  final weight = d.f('weight').isEmpty
      ? ''
      : '${d.f('weight')} ${d.f('unit')}'.trim();
  final materials = fmMaterials(
    d.form,
  ).map((m) => m.name.trim()).where((s) => s.isNotEmpty).join(', ');
  final fmAt = fmParse(d.form['fm_date']);
  final ledger = [...d.expenses]
    ..sort((a, b) => (a.date ?? DateTime(0)).compareTo(b.date ?? DateTime(0)));
  final summary = fmExpenseSummary(d.expenses);
  final totalExp = Money.sum(summary.map((s) => s.$2));
  const outer = pw.BorderSide(width: 1.5);
  const inner = pw.BorderSide(width: 0.6, color: PdfColor.fromInt(0xFF666666));

  pw.Widget block(pw.Widget child, {bool top = false}) => pw.Container(
    decoration: pw.BoxDecoration(
      border: pw.Border(
        left: outer,
        right: outer,
        bottom: outer,
        top: top ? outer : pw.BorderSide.none,
      ),
    ),
    child: child,
  );

  // A table, not a row, so the divider runs the full height of whichever
  // half is taller.
  pw.Widget halves(pw.Widget left, pw.Widget right) => pw.Table(
    border: const pw.TableBorder(verticalInside: inner),
    columnWidths: const {0: pw.FlexColumnWidth(), 1: pw.FlexColumnWidth()},
    children: [
      pw.TableRow(
        verticalAlignment: pw.TableCellVerticalAlignment.top,
        children: [left, right],
      ),
    ],
  );

  final initial = name.isEmpty ? '?' : name[0].toUpperCase();

  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      // Letterhead.
      block(
        top: true,
        pw.Column(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.all(8),
              child: pw.Row(
                children: [
                  pw.SizedBox(
                    width: 48,
                    height: 48,
                    child: logo != null
                        ? pw.Image(logo, fit: pw.BoxFit.contain)
                        : pw.Container(
                            color: PdfColor.fromInt(0xFF222222),
                            alignment: pw.Alignment.center,
                            child: pw.Text(
                              initial,
                              style: _st(
                                20,
                                bold: true,
                                colour: PdfColors.white,
                              ),
                            ),
                          ),
                  ),
                  pw.SizedBox(width: 10),
                  pw.Expanded(
                    child: pw.Column(
                      children: [
                        pw.Text(
                          name.toUpperCase(),
                          style: _st(14, bold: true),
                          textAlign: pw.TextAlign.center,
                        ),
                        pw.Text(
                          'FLEET OWNERS & TRANSPORT CONTRACTORS',
                          style: _st(7, bold: true, colour: _muted),
                        ),
                        if (address.isNotEmpty)
                          pw.Text(
                            address,
                            style: _st(7.5, colour: _muted),
                            textAlign: pw.TextAlign.center,
                          ),
                        if (phone.isNotEmpty || email.isNotEmpty)
                          pw.Text(
                            [
                              if (phone.isNotEmpty) 'Ph: $phone',
                              if (email.isNotEmpty) 'Email: $email',
                            ].join('  |  '),
                            style: _st(7.5, colour: _muted),
                          ),
                      ],
                    ),
                  ),
                  pw.SizedBox(width: 10),
                  pw.SizedBox(
                    width: 110,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        if (gst.isNotEmpty)
                          pw.Text('GSTIN: $gst', style: _st(7.5)),
                        if (pan.isNotEmpty)
                          pw.Text('PAN: $pan', style: _st(7.5)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            pw.Container(
              width: double.infinity,
              color: PdfColors.black,
              padding: const pw.EdgeInsets.symmetric(vertical: 4),
              alignment: pw.Alignment.center,
              child: pw.Text(
                'F R E I G H T   M E M O',
                style: _st(9.5, bold: true, colour: PdfColors.white),
              ),
            ),
          ],
        ),
      ),
      // Vehicle and ledger | trip details and summary.
      block(
        halves(
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              _head('Vehicle information'),
              _row('Trailer No.', d.f('truck_no'), bold: true),
              _row('Vehicle Owner', d.f('vehicle_owner')),
              _row('Driver (Dasti to Driver)', d.f('driver_name'), bold: true),
              _row('Driver Mobile No.', d.f('driver_mobile')),
              if (d.f('supplier_name').isNotEmpty)
                _row('Supplier Name', d.f('supplier_name')),
              _head('Dasti to driver — expense ledger'),
              if (ledger.isEmpty)
                pw.Padding(
                  padding: const pw.EdgeInsets.all(6),
                  child: pw.Text(
                    'No expense records found for this trip.',
                    style: _st(8, colour: PdfColors.grey600),
                  ),
                )
              else ...[
                pw.Container(
                  color: const PdfColor.fromInt(0xFFEFEFEF),
                  child: pw.Row(
                    children: [
                      for (final (h, flex) in [
                        ('Amount', 34),
                        ('Type', 40),
                        ('Date', 26),
                      ])
                        pw.Expanded(
                          flex: flex,
                          child: pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: pw.Text(h, style: _st(7.5, bold: true)),
                          ),
                        ),
                    ],
                  ),
                ),
                for (final e in ledger.take(fmLedgerRows))
                  pw.Row(
                    children: [
                      pw.Expanded(
                        flex: 34,
                        child: pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: pw.Text(
                            _rs(e.amount),
                            style: _st(8, bold: true),
                          ),
                        ),
                      ),
                      for (final (text, flex) in [
                        (fmExpenseLabel(e), 40),
                        (fmDate(e.date), 26),
                      ])
                        pw.Expanded(
                          flex: flex,
                          child: pw.Padding(
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            child: pw.Text(text, style: _st(7.5)),
                          ),
                        ),
                    ],
                  ),
                if (ledger.length > fmLedgerRows)
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Text(
                      'and ${ledger.length - fmLedgerRows} more — all are in '
                      'the summary.',
                      style: _st(7.5, colour: _muted),
                    ),
                  ),
              ],
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              _head('Trip details'),
              _row('Challan Number', d.f('challan_no'), bold: true),
              _row('FM Number', d.f('challan_no'), bold: true),
              _row('FM Date', fmDate(fmAt, time: true)),
              _row('Origin', d.f('from'), bold: true),
              _row('Destination', d.f('to'), bold: true),
              _row('Material', materials),
              _row('Weight', weight),
              _row('Billing Type', d.f('billing_type')),
              _row('Total Freight', _rs(freight), bold: true),
              if (advance.paise > 0) ...[
                _row('Advance Paid', _rs(advance)),
                _row('Balance Freight', _rs(freight - advance), bold: true),
              ],
              if (d.f('mileage').isNotEmpty)
                _row('Mileage', '${d.f('mileage')} km'),
              if (_num(d.f('spare_parts')).paise > 0)
                _row('Spare Parts', _rs(_num(d.f('spare_parts')))),
              if (_num(d.f('bachat')).paise > 0)
                _row('Bachat', _rs(_num(d.f('bachat')))),
              if (d.f('rto_entry').isNotEmpty)
                _row('RTO Entry', d.f('rto_entry')),
              if (summary.isNotEmpty) ...[
                _head('Expense summary'),
                for (final (label, total) in summary) _row(label, _rs(total)),
              ],
              pw.Container(
                color: PdfColors.black,
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 6,
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'TOTAL EXPENSES',
                      style: _st(9, bold: true, colour: PdfColors.white),
                    ),
                    pw.Text(
                      _rs(totalExp),
                      style: _st(12, bold: true, colour: PdfColors.white),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      // Timeline | notes.
      block(
        halves(
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              _head('Trip timeline'),
              for (final (label, key) in const [
                ('LR Received Date', 'lr_rec_date'),
                ('Loading Arrival', 'loading_arrival'),
                ('Loading Date', 'loading_date'),
                ('LS Date', 'ls_date'),
                ('FM Date', 'fm_date'),
                ('Unloading Arrival', 'unloading_arrival'),
                ('Unloading Date', 'unloading_date'),
              ])
                _row(label, fmDate(fmParse(d.form[key]), time: true)),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              _head('Notes / remarks'),
              pw.Padding(
                padding: const pw.EdgeInsets.all(6),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    for (final (label, key) in const [
                      ('TRIP NOTES', 'notes'),
                      ('DRIVER NOTES', 'driver_notes'),
                      ('FM REMARKS', 'fm_remarks'),
                    ])
                      if (d.f(key).isNotEmpty) ...[
                        pw.Text(
                          label,
                          style: _st(6.5, bold: true, colour: _muted),
                        ),
                        pw.Text(d.f(key), style: _st(8)),
                        pw.SizedBox(height: 5),
                      ],
                    if (d.f('notes').isEmpty &&
                        d.f('driver_notes').isEmpty &&
                        d.f('fm_remarks').isEmpty)
                      pw.Text(
                        'No notes or remarks.',
                        style: _st(8, colour: PdfColors.grey500),
                      ),
                    pw.Divider(color: _grey, height: 8),
                    pw.Text(
                      'TERMS & CONDITIONS',
                      style: _st(6.5, bold: true, colour: _muted),
                    ),
                    pw.Text(
                      'Vehicle owner is responsible for the safe and timely '
                      'delivery of the consignment. Any damage or delay shall '
                      'be subject to deduction from freight amount. All '
                      'disputes subject to local jurisdiction.',
                      style: _st(7.5, colour: _muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      // Signature.
      block(
        pw.Padding(
          padding: const pw.EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.end,
            children: [
              pw.Column(
                children: [
                  pw.SizedBox(
                    width: 140,
                    height: 40,
                    child: signature != null
                        ? pw.Image(signature, fit: pw.BoxFit.contain)
                        : pw.Container(
                            decoration: const pw.BoxDecoration(
                              border: pw.Border(bottom: pw.BorderSide()),
                            ),
                          ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'FOR ${name.toUpperCase()}',
                    style: _st(8.5, bold: true),
                  ),
                  pw.Text(
                    'Fleet Manager / Authorized Signatory',
                    style: _st(7.5, colour: _muted),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      pw.SizedBox(height: 5),
      pw.Center(
        child: pw.Text(
          'Powered by Awajahi',
          style: _st(7, colour: PdfColors.grey500),
        ),
      ),
    ],
  );
}
