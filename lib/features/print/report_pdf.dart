import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../money/models/report.dart';
import '../money/models/report_insights.dart';
import 'print_kit.dart';

/// F-152 — a report as a PDF: landscape A4, the company and report on top,
/// the headline figures, then every row as a table that runs on to as many
/// pages as it needs, totals last.
///
/// The web's PDF asks for 2,000 rows in one request, but the report engine
/// caps a page at 200, so its PDF stops at 200 rows without saying so. The
/// phone fetches page by page (MoneyRepository.allRows) and says plainly
/// when it stopped at the cap.
Future<Uint8List> buildReportPdf({
  required ReportResult report,
  required List<Map<String, Object?>> rows,
  String? companyName,
  DateTime? printedAt,
}) async {
  final theme = await PrintKit.theme();
  final columns = report.visibleColumns;
  final insights = reportInsights(report);
  final at = printedAt ?? DateTime.now();
  final period = reportPeriods
      .where((p) => p.$1 == report.period)
      .map((p) => p.$2)
      .firstOrNull;
  final cut = report.totalRows > rows.length;

  pw.TextStyle st(double size, {bool bold = false, PdfColor? colour}) =>
      pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: colour ?? PdfColors.black,
      );

  final numeric = {
    for (var i = 0; i < columns.length; i++)
      if (columns[i].isNumeric) i: pw.Alignment.centerRight,
  };

  final doc = pw.Document(title: report.label, author: companyName);
  doc.addPage(
    pw.MultiPage(
      theme: theme,
      pageFormat: PdfPageFormat.a4.landscape,
      margin: const pw.EdgeInsets.fromLTRB(28, 24, 28, 24),
      header: (ctx) => pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 10),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  if (companyName != null)
                    pw.Text(
                      companyName.toUpperCase(),
                      style: st(9, bold: true, colour: PdfColors.grey700),
                    ),
                  pw.Text(report.label, style: st(15, bold: true)),
                ],
              ),
            ),
            pw.Text(
              [?period, 'printed ${_d(at)}'].join(' · '),
              style: st(8, colour: PdfColors.grey700),
            ),
          ],
        ),
      ),
      footer: (ctx) => pw.Row(
        children: [
          pw.Text('Awajahi', style: st(7, colour: PdfColors.grey500)),
          pw.Spacer(),
          pw.Text(
            'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: st(7, colour: PdfColors.grey600),
          ),
        ],
      ),
      build: (ctx) => [
        if (insights.headlines.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 10),
            child: pw.Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final h in insights.headlines)
                  pw.Container(
                    width: 150,
                    padding: const pw.EdgeInsets.all(6),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(
                        color: PdfColors.grey400,
                        width: 0.5,
                      ),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          h.label,
                          style: st(7, colour: PdfColors.grey700),
                        ),
                        pw.Text(h.value, style: st(11, bold: true)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        pw.TableHelper.fromTextArray(
          headers: [for (final c in columns) c.label],
          data: [
            for (final r in rows) [for (final c in columns) c.format(r[c.key])],
            if (report.totals case final t?)
              [
                for (var i = 0; i < columns.length; i++)
                  i == 0
                      ? 'Total'
                      : (columns[i].isNumeric && t[columns[i].key] != null
                            ? columns[i].format(t[columns[i].key])
                            : ''),
              ],
          ],
          headerStyle: st(8, bold: true, colour: PdfColors.white),
          headerDecoration: const pw.BoxDecoration(color: PdfColors.grey800),
          cellStyle: st(8),
          cellAlignments: numeric,
          headerAlignments: numeric,
          cellPadding: const pw.EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 3,
          ),
          oddRowDecoration: const pw.BoxDecoration(color: PdfColors.grey100),
          border: const pw.TableBorder(
            horizontalInside: pw.BorderSide(
              color: PdfColors.grey300,
              width: 0.4,
            ),
          ),
        ),
        if (cut)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 8),
            child: pw.Text(
              'The first ${rows.length} of ${report.totalRows} rows. '
              'Download Excel for all of them.',
              style: st(8, colour: PdfColors.red800),
            ),
          ),
      ],
    ),
  );
  return doc.save();
}

String _d(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

/// `trip_pl-2026-10-18.pdf`, the server's naming for its own files.
String reportFileName(String key, String ext, {DateTime? on}) {
  final d = on ?? DateTime.now();
  String p(int n) => n.toString().padLeft(2, '0');
  return '$key-${d.year}-${p(d.month)}-${p(d.day)}.$ext';
}
