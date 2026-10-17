import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/money/money.dart';
import 'print_kit.dart';
import 'print_repository.dart';

/// The four copies the web prints, one landscape A4 page each.
enum BiltyCopy {
  consignor('CONSIGNOR COPY'),
  consignee('CONSIGNEE COPY'),
  office('OFFICE COPY'),
  driver('DRIVER COPY');

  const BiltyCopy(this.label);
  final String label;
}

enum FreightPaidBy {
  consignor('Consignor'),
  consignee('Consignee'),
  signatory('Signatory');

  const FreightPaidBy(this.label);
  final String label;
}

/// Everything printed on a bilty (lorry receipt), as the person filling in
/// the form left it.
///
/// Every field may be blank, and blank prints blank. The web's `BiltyPDF`
/// fills an empty field with a sample — another transporter's name, GSTIN,
/// phone numbers and a ₹10,62,000 goods value (BE-27) — so a bilty made with
/// a field left empty goes out carrying someone else's details. Here an
/// empty field is a line to write on.
class BiltyData {
  const BiltyData({
    required this.company,
    this.lrNo = '',
    this.date,
    this.from = '',
    this.to = '',
    this.consignorName = '',
    this.consignorAddress = '',
    this.consigneeName = '',
    this.consigneeAddress = '',
    this.goods = '',
    this.packages = '',
    this.actualWeight = '',
    this.chargedWeight = '',
    this.rate = '',
    this.freight,
    this.goodsValue = '',
    this.invoiceNo = '',
    this.ewbNo = '',
    this.truckNo = '',
    this.paidBy = FreightPaidBy.consignee,
  });

  final PrintCompany? company;
  final String lrNo;
  final DateTime? date;
  final String from;
  final String to;
  final String consignorName;
  final String consignorAddress;
  final String consigneeName;
  final String consigneeAddress;
  final String goods;
  final String packages;
  final String actualWeight;
  final String chargedWeight;
  final String rate;

  /// Null prints "TO BE BILLED", which is also what is printed for a role
  /// that may not see the freight.
  final Money? freight;
  final String goodsValue;
  final String invoiceNo;
  final String ewbNo;
  final String truckNo;
  final FreightPaidBy paidBy;

  String get fileName => 'Bilty ${lrNo.isEmpty ? 'LR' : lrNo}.pdf';
}

/// `dd-MM-yyyy`, as the web's bilty prints it.
String biltyDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}-${d.month.toString().padLeft(2, '0')}-'
    '${d.year}';

Future<Uint8List> buildBiltyPdf(
  BiltyData data, {
  pw.MemoryImage? logo,
  List<BiltyCopy> copies = BiltyCopy.values,
}) async {
  final theme = await PrintKit.theme();
  final doc = pw.Document(
    title: 'Bilty ${data.lrNo}',
    author: data.company?.name,
  );
  for (final copy in copies) {
    doc.addPage(
      pw.Page(
        theme: theme,
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(18),
        build: (_) => _page(data, copy, logo),
      ),
    );
  }
  return doc.save();
}

const _red = PdfColor.fromInt(0xFFC0392B);
const _muted = PdfColor.fromInt(0xFF475569);

pw.Widget _page(BiltyData d, BiltyCopy copy, pw.MemoryImage? logo) {
  final co = d.company;
  const b = pw.BorderSide(color: PdfColors.black, width: 0.8);

  pw.TextStyle st(double size, {bool bold = false, PdfColor? colour}) =>
      pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: colour,
      );

  pw.Widget filled(String label, String value, {double width = 70}) =>
      pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 3),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.SizedBox(
              width: width,
              child: pw.Text(label, style: st(8, bold: true)),
            ),
            pw.Expanded(
              child: pw.Container(
                decoration: const pw.BoxDecoration(
                  border: pw.Border(bottom: pw.BorderSide(width: 0.4)),
                ),
                child: pw.Text(value, style: st(9, bold: true, colour: _red)),
              ),
            ),
          ],
        ),
      );

  pw.Widget box(pw.Widget child, {PdfColor colour = PdfColors.black}) =>
      pw.Container(
        padding: const pw.EdgeInsets.all(4),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: colour, width: 0.6),
        ),
        child: child,
      );

  final jurisdiction = (co?.city ?? '').toUpperCase();

  return pw.Container(
    decoration: pw.BoxDecoration(border: pw.Border.all(width: 1.5)),
    padding: const pw.EdgeInsets.all(6),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.stretch,
      children: [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              jurisdiction.isEmpty
                  ? 'SUBJECT TO ........................ JURISDICTION'
                  : 'SUBJECT TO $jurisdiction JURISDICTION',
              style: st(8, bold: true),
            ),
            pw.Text('Mob. : ${co?.phone ?? ''}', style: st(8, bold: true)),
          ],
        ),
        // ── banner
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(vertical: 4),
          decoration: const pw.BoxDecoration(border: pw.Border(bottom: b)),
          child: pw.Row(
            children: [
              pw.SizedBox(
                width: 64,
                height: 56,
                child: logo == null
                    ? pw.SizedBox()
                    : pw.Image(logo, fit: pw.BoxFit.contain),
              ),
              pw.Expanded(
                child: pw.Column(
                  children: [
                    pw.Text(
                      (co?.name ?? '').toUpperCase(),
                      style: st(20, bold: true, colour: _red),
                    ),
                    pw.Text(
                      'FLEET OWNERS & TRANSPORT CONTRACTOR',
                      style: st(8, bold: true),
                    ),
                    if (co?.address != null)
                      pw.Text(co!.address!, style: st(8, colour: _muted)),
                  ],
                ),
              ),
              pw.SizedBox(width: 64),
            ],
          ),
        ),
        // ── body: left 72%, right 28%
        pw.Expanded(
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Expanded(
                flex: 72,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Container(
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(bottom: b, right: b),
                      ),
                      child: pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Expanded(
                            flex: 30,
                            child: pw.Padding(
                              padding: const pw.EdgeInsets.all(4),
                              child: pw.Column(
                                crossAxisAlignment: pw.CrossAxisAlignment.start,
                                children: [
                                  pw.Text(
                                    'SCHEDULE OF DEMURRAGE',
                                    style: st(7.5, bold: true),
                                  ),
                                  pw.Text(
                                    'Demurrage chargeable after ........ days from today '
                                    '@ Rs. ........ per day per Qtl. on weight charged',
                                    style: st(6.5),
                                  ),
                                  pw.SizedBox(height: 4),
                                  box(
                                    pw.Column(
                                      children: [
                                        pw.Text(
                                          'NOTICE',
                                          style: st(
                                            7,
                                            bold: true,
                                            colour: _red,
                                          ),
                                        ),
                                        pw.Text(
                                          'The consignment covered by this lorry receipt shall be '
                                          'stored at the destination under the control of the '
                                          'transport operator and shall be delivered to or to the '
                                          'order of the consignee bank.',
                                          style: st(6, colour: _red),
                                        ),
                                      ],
                                    ),
                                    colour: _red,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          pw.Expanded(
                            flex: 32,
                            child: pw.Container(
                              padding: const pw.EdgeInsets.all(4),
                              decoration: const pw.BoxDecoration(
                                border: pw.Border(left: b, right: b),
                              ),
                              child: pw.Column(
                                children: [
                                  pw.Text(
                                    copy.label,
                                    style: st(10, bold: true, colour: _red),
                                  ),
                                  pw.SizedBox(height: 2),
                                  pw.Text(
                                    "AT CARRIER'S RISK",
                                    style: st(8, bold: true),
                                  ),
                                  pw.SizedBox(height: 4),
                                  pw.Text(
                                    'INSURANCE',
                                    style: st(8, bold: true),
                                  ),
                                  box(
                                    pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text(
                                          'The customer has stated that he has insured the consignment',
                                          style: st(6.5),
                                        ),
                                        pw.Text(
                                          'Company ..................................',
                                          style: st(6.5),
                                        ),
                                        pw.Text(
                                          'Policy No. ............ Date ............',
                                          style: st(6.5),
                                        ),
                                        pw.Text(
                                          'Amount ............... Date ............',
                                          style: st(6.5),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          pw.Expanded(
                            flex: 38,
                            child: pw.Padding(
                              padding: const pw.EdgeInsets.all(4),
                              child: pw.Column(
                                crossAxisAlignment:
                                    pw.CrossAxisAlignment.stretch,
                                children: [
                                  box(
                                    pw.Text(
                                      "CAUTION: This consignment will not be detained, diverted, "
                                      "rerouted or rebooked without the consignee bank's written "
                                      'permission.',
                                      style: st(6.5),
                                    ),
                                  ),
                                  pw.SizedBox(height: 4),
                                  box(
                                    pw.Column(
                                      crossAxisAlignment:
                                          pw.CrossAxisAlignment.start,
                                      children: [
                                        pw.Text(
                                          'CONSIGNMENT NOTE',
                                          style: st(7.5, bold: true),
                                        ),
                                        pw.Row(
                                          mainAxisAlignment:
                                              pw.MainAxisAlignment.spaceBetween,
                                          children: [
                                            pw.Text('No.', style: st(8)),
                                            pw.Text(
                                              d.lrNo,
                                              style: st(
                                                11,
                                                bold: true,
                                                colour: _red,
                                              ),
                                            ),
                                          ],
                                        ),
                                        pw.Row(
                                          mainAxisAlignment:
                                              pw.MainAxisAlignment.spaceBetween,
                                          children: [
                                            pw.Text('Date :', style: st(8)),
                                            pw.Text(
                                              d.date == null
                                                  ? ''
                                                  : biltyDate(d.date!),
                                              style: st(
                                                9,
                                                bold: true,
                                                colour: _red,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  pw.SizedBox(height: 4),
                                  filled(
                                    'From',
                                    d.from.toUpperCase(),
                                    width: 32,
                                  ),
                                  filled('To', d.to.toUpperCase(), width: 32),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.Container(
                      padding: const pw.EdgeInsets.all(5),
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(bottom: b, right: b),
                      ),
                      child: _party(
                        "Consignor's Name & Address :",
                        d.consignorName,
                        d.consignorAddress,
                        st,
                      ),
                    ),
                    pw.Container(
                      padding: const pw.EdgeInsets.all(5),
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(bottom: b, right: b),
                      ),
                      child: _party(
                        "Consignee's Name & Address :",
                        d.consigneeName,
                        d.consigneeAddress,
                        st,
                      ),
                    ),
                    // ── goods
                    pw.Expanded(
                      child: pw.Container(
                        decoration: const pw.BoxDecoration(
                          border: pw.Border(right: b),
                        ),
                        // Columns rather than a table, so each runs down to
                        // the footer the way the printed form's do.
                        child: pw.Row(
                          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                          children: [
                            for (final (flex, head, value) in [
                              (10, 'Packages', d.packages),
                              (32, 'Description (said to contain)', d.goods),
                              (12, 'Actual weight', d.actualWeight),
                              (12, 'Charged weight', d.chargedWeight),
                              (11, 'Rate', d.rate),
                            ])
                              pw.Expanded(
                                flex: flex,
                                child: pw.Container(
                                  decoration: head == 'Rate'
                                      ? null
                                      : const pw.BoxDecoration(
                                          border: pw.Border(
                                            right: pw.BorderSide(width: 0.6),
                                          ),
                                        ),
                                  child: pw.Column(
                                    crossAxisAlignment:
                                        pw.CrossAxisAlignment.stretch,
                                    children: [
                                      pw.Container(
                                        padding: const pw.EdgeInsets.all(3),
                                        decoration: const pw.BoxDecoration(
                                          border: pw.Border(
                                            bottom: pw.BorderSide(width: 0.6),
                                          ),
                                        ),
                                        child: pw.Text(
                                          head,
                                          style: st(7.5, bold: true),
                                          textAlign: pw.TextAlign.center,
                                        ),
                                      ),
                                      pw.Padding(
                                        padding: const pw.EdgeInsets.all(5),
                                        child: pw.Text(
                                          value,
                                          style: st(
                                            9,
                                            bold: true,
                                            colour: _red,
                                          ),
                                          textAlign: pw.TextAlign.center,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // ── right column
              pw.Expanded(
                flex: 28,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                  children: [
                    pw.Container(
                      padding: const pw.EdgeInsets.all(4),
                      decoration: const pw.BoxDecoration(
                        border: pw.Border(bottom: b),
                      ),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'FREIGHT TO BE PAID BY',
                            style: st(7.5, bold: true),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Row(
                            mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
                            children: [
                              for (final p in FreightPaidBy.values)
                                pw.Column(
                                  children: [
                                    pw.Text(
                                      p.label.toUpperCase(),
                                      style: st(6.5),
                                    ),
                                    pw.Container(
                                      width: 14,
                                      height: 14,
                                      alignment: pw.Alignment.center,
                                      decoration: pw.BoxDecoration(
                                        border: pw.Border.all(width: 0.6),
                                      ),
                                      child: pw.Text(
                                        p == d.paidBy ? '✓' : '',
                                        style: st(9, bold: true),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'GSTIN : ${co?.gstin ?? ''}',
                            style: st(8, bold: true),
                          ),
                          pw.Text(
                            'PAN No. : ${co?.pan ?? ''}',
                            style: st(8, bold: true),
                          ),
                          pw.SizedBox(height: 6),
                          filled('INV No.', d.invoiceNo, width: 46),
                          filled('E-Way Bill', d.ewbNo, width: 46),
                          filled('Lorry No.', d.truckNo, width: 46),
                        ],
                      ),
                    ),
                    pw.Expanded(
                      child: pw.Container(
                        margin: const pw.EdgeInsets.all(4),
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(width: 0.6),
                        ),
                        alignment: pw.Alignment.center,
                        child: pw.Column(
                          mainAxisAlignment: pw.MainAxisAlignment.center,
                          children: [
                            pw.Text(
                              'AMOUNT TO PAY / PAID',
                              style: st(7.5, bold: true),
                            ),
                            pw.SizedBox(height: 6),
                            d.freight == null
                                ? pw.Text(
                                    'TO BE BILLED',
                                    style: st(14, bold: true, colour: _red),
                                  )
                                : pw.Text(
                                    d.freight!.format(),
                                    style: st(16, bold: true, colour: _red),
                                  ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // ── footer
        pw.Container(
          padding: const pw.EdgeInsets.only(top: 5),
          decoration: const pw.BoxDecoration(border: pw.Border(top: b)),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Row(
                children: [
                  pw.Text('Value : ', style: st(9, bold: true)),
                  pw.Text(
                    d.goodsValue.isEmpty
                        ? '............................'
                        : d.goodsValue,
                    style: st(10, bold: true, colour: _red),
                  ),
                ],
              ),
              pw.Text(
                'Signature of Transport Operator : ............................',
                style: st(9, bold: true),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

pw.Widget _party(
  String label,
  String name,
  String address,
  pw.TextStyle Function(double, {bool bold, PdfColor? colour}) st,
) => pw.Row(
  crossAxisAlignment: pw.CrossAxisAlignment.start,
  children: [
    pw.SizedBox(width: 150, child: pw.Text(label, style: st(8, bold: true))),
    pw.Expanded(
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(name, style: st(9, bold: true, colour: _red)),
          if (address.isNotEmpty)
            pw.Text(address, style: st(8, bold: true, colour: _red)),
        ],
      ),
    ),
  ],
);
