import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/money/money.dart';
import '../../core/time/ist.dart';
import '../money/models/books.dart';
import 'print_kit.dart';
import 'print_repository.dart';

/// What an invoice page is drawn from: the saved invoice for every figure,
/// and `invoice-preview` for the company, the customer and one line per trip.
class InvoicePrint {
  const InvoicePrint({
    required this.invoice,
    required this.company,
    required this.party,
    required this.lines,
    required this.interstate,
  });

  final Invoice invoice;
  final PrintCompany? company;
  final PrintParty? party;
  final List<PrintTripLine> lines;
  final bool interstate;

  bool get proForma => invoice.status == InvoiceStatus.proForma;

  String get title => proForma ? 'PRO FORMA INVOICE' : 'FREIGHT INVOICE';

  /// What the customer is asked to pay on the day it was raised: the total
  /// less the trips' advances, as the web prints it. Payments since then are
  /// the statement's business, not the invoice's.
  Money get balance => invoice.total - invoice.advance;

  /// "IGST 18%" across states, "CGST 9% + SGST 9%" within one — the server's
  /// own split (`getInvoicePreview`).
  String get gstLabel {
    String pct(num x) => x == x.roundToDouble() ? '${x.toInt()}' : '$x';
    final r = invoice.gstRate;
    if (r == 0) return 'GST';
    if (interstate) return 'IGST (${pct(r)}%)';
    final h = pct(r / 2);
    return 'CGST $h% + SGST $h%';
  }

  String get fileName =>
      '${proForma ? 'Proforma' : 'Invoice'} ${invoice.label.replaceAll(RegExp(r'^(INV|Pro forma) '), '')}'
      '${party == null ? '' : ' ${party!.name}'}.pdf';
}

/// Draws [data] as one A4 page in the layout of the web's `InvoiceDocument`:
/// title, company header, bill-to and route, the freight table, bank details
/// beside the totals, the amount in words, then signature and stamp.
Future<Uint8List> buildInvoicePdf(
  InvoicePrint data, {
  pw.MemoryImage? logo,
  pw.MemoryImage? signature,
  pw.MemoryImage? stamp,
}) async {
  final theme = await PrintKit.theme();
  final doc = pw.Document(title: data.title, author: data.company?.name);
  final i = data.invoice;
  final co = data.company;
  const line = PdfColors.black;
  const grey = PdfColor.fromInt(0xFFD1D5DB);
  const muted = PdfColor.fromInt(0xFF4B5563);

  pw.Widget cell(
    String text, {
    bool bold = false,
    pw.TextAlign align = pw.TextAlign.left,
    PdfColor? colour,
    double size = 9,
  }) => pw.Padding(
    padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
    child: pw.Text(
      text,
      textAlign: align,
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: colour,
      ),
    ),
  );

  pw.Widget head(String text, {pw.TextAlign align = pw.TextAlign.left}) =>
      pw.Container(
        color: grey,
        child: cell(text, bold: true, align: align),
      );

  final border = pw.TableBorder.all(color: line, width: 0.6);

  String money(Money m) => m.format();

  pw.Widget kv(String k, String? v) => v == null
      ? pw.SizedBox()
      : pw.Padding(
          padding: const pw.EdgeInsets.only(bottom: 2),
          child: pw.RichText(
            text: pw.TextSpan(
              children: [
                pw.TextSpan(
                  text: '$k  ',
                  style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                ),
                pw.TextSpan(text: v),
              ],
              style: const pw.TextStyle(fontSize: 9),
            ),
          ),
        );

  pw.Widget imageBox(pw.MemoryImage? img, String fallback, double h) =>
      pw.Container(
        height: h,
        alignment: pw.Alignment.center,
        child: img == null
            ? pw.Text(
                fallback,
                style: const pw.TextStyle(fontSize: 8, color: muted),
              )
            : pw.Image(img, height: h, fit: pw.BoxFit.contain),
      );

  doc.addPage(
    pw.Page(
      theme: theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Center(
            child: pw.Text(
              data.title,
              style: pw.TextStyle(
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
                letterSpacing: 1.5,
              ),
            ),
          ),
          pw.SizedBox(height: 8),
          // ── company header
          pw.Container(
            decoration: pw.BoxDecoration(border: pw.Border.all(color: line)),
            padding: const pw.EdgeInsets.all(8),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.SizedBox(
                  width: 64,
                  height: 52,
                  child: logo == null
                      ? pw.Center(
                          child: pw.Text(
                            (co?.name ?? '?').substring(0, 1),
                            style: pw.TextStyle(
                              fontSize: 26,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        )
                      : pw.Image(logo, fit: pw.BoxFit.contain),
                ),
                pw.SizedBox(width: 10),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        (co?.name ?? 'Company name not set').toUpperCase(),
                        style: pw.TextStyle(
                          fontSize: 16,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      if (co?.address != null)
                        pw.Text(
                          co!.address!,
                          style: const pw.TextStyle(fontSize: 9, color: muted),
                        ),
                    ],
                  ),
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    if (co?.phone != null)
                      pw.Text(
                        'Phone: ${co!.phone}',
                        style: const pw.TextStyle(fontSize: 9),
                      ),
                    if (co?.gstin != null)
                      pw.Text(
                        'GSTIN: ${co!.gstin}',
                        style: pw.TextStyle(
                          fontSize: 9,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          // ── bill number, date, party and route
          pw.Table(
            border: border,
            columnWidths: const {
              0: pw.FlexColumnWidth(1),
              1: pw.FlexColumnWidth(1),
            },
            children: [
              pw.TableRow(
                children: [
                  cell(
                    '${data.proForma ? 'Pro Forma No.' : 'Bill No.'} '
                    '${i.label.replaceAll(RegExp(r'^(INV|Pro forma) '), '')}',
                    bold: true,
                  ),
                  cell(
                    [
                      if (i.date != null) 'Date: ${longDate(i.date!)}',
                      if (i.dueDate != null) 'Due: ${longDate(i.dueDate!)}',
                    ].join('    '),
                    bold: true,
                    align: pw.TextAlign.right,
                  ),
                ],
              ),
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'BILL TO',
                          style: const pw.TextStyle(fontSize: 8, color: muted),
                        ),
                        pw.Text(
                          data.party?.name ?? i.partyName ?? '',
                          style: pw.TextStyle(
                            fontSize: 10,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                        if (data.party?.address != null)
                          pw.Text(
                            data.party!.address!,
                            style: const pw.TextStyle(fontSize: 9),
                          ),
                        if (data.party?.gstin != null)
                          pw.Text(
                            'GSTIN: ${data.party!.gstin}',
                            style: const pw.TextStyle(fontSize: 9),
                          ),
                      ],
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(5),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'ROUTE',
                          style: const pw.TextStyle(fontSize: 8, color: muted),
                        ),
                        pw.Text(
                          'From: ${i.origin ?? ''}',
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                        pw.Text(
                          'To: ${i.destination ?? ''}',
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Text(
            'Freight Charges',
            style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 3),
          // ── freight table
          pw.Table(
            border: border,
            columnWidths: const {
              0: pw.FixedColumnWidth(30),
              1: pw.FlexColumnWidth(1.3),
              2: pw.FlexColumnWidth(1.4),
              3: pw.FlexColumnWidth(2.4),
              4: pw.FlexColumnWidth(1.2),
              5: pw.FlexColumnWidth(1.4),
              6: pw.FlexColumnWidth(1.3),
            },
            children: [
              pw.TableRow(
                children: [
                  head('S.N', align: pw.TextAlign.center),
                  head('LR No.'),
                  head('Lorry No.'),
                  head('Particulars'),
                  head('Rate', align: pw.TextAlign.center),
                  head('Amount', align: pw.TextAlign.right),
                  head('Advance', align: pw.TextAlign.right),
                ],
              ),
              for (final (n, l) in data.lines.indexed)
                pw.TableRow(
                  children: [
                    cell('${n + 1}', align: pw.TextAlign.center),
                    cell(l.lr ?? '—'),
                    cell(l.truckNo ?? '—'),
                    cell(
                      [
                        l.description ?? '',
                        if (l.units != null && l.billingType != null)
                          '${l.units} (${l.billingType})',
                      ].where((s) => s.isNotEmpty).join('\n'),
                    ),
                    cell(l.rate ?? '', align: pw.TextAlign.center),
                    cell(
                      money(l.amount),
                      bold: true,
                      align: pw.TextAlign.right,
                    ),
                    cell(
                      l.advance.paise == 0 ? '' : money(l.advance),
                      align: pw.TextAlign.right,
                      colour: PdfColors.red700,
                    ),
                  ],
                ),
              for (var k = data.lines.length; k < 3; k++)
                pw.TableRow(children: [for (var c = 0; c < 7; c++) cell(' ')]),
            ],
          ),
          // ── bank details and totals
          pw.Table(
            border: border,
            columnWidths: const {
              0: pw.FlexColumnWidth(1.25),
              1: pw.FlexColumnWidth(1),
            },
            children: [
              pw.TableRow(
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(6),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        kv('GSTIN', co?.gstin),
                        kv('PAN No.', co?.pan),
                        kv('Account holder', co?.accountHolder),
                        kv('Bank Acc No.', co?.accountNumber),
                        kv('IFSC Code', co?.ifsc),
                        kv('Bank Name', co?.bankName),
                      ],
                    ),
                  ),
                  pw.Table(
                    border: pw.TableBorder.symmetric(
                      inside: const pw.BorderSide(color: line, width: 0.6),
                    ),
                    children: [
                      for (final (k, v, strong) in [
                        ('FREIGHT', money(i.freight), false),
                        if (i.charges.paise != 0)
                          ('CHARGES', money(i.charges), false),
                        ('TOTAL', money(i.freight + i.charges), true),
                        if (i.gstRate != 0)
                          (data.gstLabel, money(i.gst), false),
                        ('ADVANCE', money(i.advance), false),
                        ('BALANCE', money(data.balance), true),
                      ])
                        pw.TableRow(
                          children: [
                            cell(k, bold: strong, size: strong ? 10 : 9),
                            cell(
                              v,
                              bold: strong,
                              align: pw.TextAlign.right,
                              size: strong ? 10 : 9,
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          pw.Container(
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: line, width: 0.6),
            ),
            padding: const pw.EdgeInsets.all(6),
            child: pw.Text(
              'Total amount in words :- '
              '${rupeesInWords((data.balance.paise / 100).round())}',
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.SizedBox(height: 14),
          // ── signature and stamp
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Column(
                children: [
                  imageBox(stamp, 'Company Stamp', 70),
                  pw.Text(
                    'Verified Stamp',
                    style: const pw.TextStyle(fontSize: 8),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    'For, ${co?.name ?? 'Company'}',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  imageBox(signature, 'Signature', 50),
                  pw.Text(
                    'Bill Incharge',
                    style: const pw.TextStyle(fontSize: 8),
                  ),
                ],
              ),
            ],
          ),
          if (i.notes != null) ...[
            pw.SizedBox(height: 10),
            pw.RichText(
              text: pw.TextSpan(
                style: const pw.TextStyle(fontSize: 9),
                children: [
                  pw.TextSpan(
                    text: 'NOTE: ',
                    style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                  ),
                  pw.TextSpan(text: i.notes),
                ],
              ),
            ),
          ],
          pw.Spacer(),
          pw.Center(
            child: pw.Text(
              'Powered by Awajahi',
              style: const pw.TextStyle(fontSize: 7, color: muted),
            ),
          ),
        ],
      ),
    ),
  );
  return doc.save();
}
