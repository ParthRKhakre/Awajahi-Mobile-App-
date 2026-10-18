import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

/// What every PDF the app draws has in common: the fonts, the images, and
/// handing the file to WhatsApp or anywhere else.
abstract final class PrintKit {
  static pw.ThemeData? _theme;

  /// Static Inter cuts from `assets/fonts/pdf/` — the built-in Helvetica has
  /// no ₹, and the app's own Inter is variable, which the pdf package cannot
  /// pick a weight out of.
  static Future<pw.ThemeData> theme() async {
    final cached = _theme;
    if (cached != null) return cached;
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/pdf/Inter-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/pdf/Inter-Bold.ttf'),
    );
    return _theme = pw.ThemeData.withFont(base: regular, bold: bold);
  }

  /// A branding image, or null. The links `invoice-preview` sends are signed
  /// S3 URLs, so they are fetched bare — no cookies, no auth header, which
  /// S3 would refuse. A missing or expired image prints the fallback box
  /// rather than failing the whole document.
  static Future<pw.MemoryImage?> image(String? url) async {
    if (url == null || url.isEmpty) return null;
    try {
      final res = await Dio().get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 20),
        ),
      );
      final bytes = res.data;
      if (bytes == null || bytes.isEmpty) return null;
      return pw.MemoryImage(Uint8List.fromList(bytes));
    } catch (_) {
      return null;
    }
  }

  /// Writes [bytes] to the cache directory and opens the share sheet.
  static Future<File> share(
    Uint8List bytes,
    String fileName, {
    String mimeType = 'application/pdf',
  }) async {
    final file = await save(bytes, fileName);
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: mimeType)],
        subject: fileName.replaceAll(RegExp(r'\.(pdf|xlsx|csv)$'), ''),
      ),
    );
    return file;
  }

  static Future<File> save(Uint8List bytes, String fileName) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/${safeFileName(fileName)}');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}

/// `Bilty_MH-0042 / A.pdf` is a path on Android; keep letters, digits and a
/// few separators.
String safeFileName(String name) =>
    name.replaceAll(RegExp(r'[^A-Za-z0-9._ -]'), '_').replaceAll('  ', ' ');

/// The web's `numberToWordsIndian`, word for word, so an invoice made on the
/// phone reads exactly like one made on the web: crore, lakh, thousand.
String rupeesInWords(int rupees) {
  if (rupees <= 0) return 'Zero Only';
  const ones = [
    '',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
    'Seven',
    'Eight',
    'Nine',
    'Ten',
    'Eleven',
    'Twelve',
    'Thirteen',
    'Fourteen',
    'Fifteen',
    'Sixteen',
    'Seventeen',
    'Eighteen',
    'Nineteen',
  ];
  const tens = [
    '',
    '',
    'Twenty',
    'Thirty',
    'Forty',
    'Fifty',
    'Sixty',
    'Seventy',
    'Eighty',
    'Ninety',
  ];
  String below100(int n) => n < 20
      ? ones[n]
      : tens[n ~/ 10] + (n % 10 != 0 ? ' ${ones[n % 10]}' : '');
  String below1000(int n) => n < 100
      ? below100(n)
      : '${ones[n ~/ 100]} Hundred'
            '${n % 100 != 0 ? ' ${below100(n % 100)}' : ''}';

  var n = rupees;
  final parts = <String>[];
  if (n >= 10000000) {
    parts.add('${below1000(n ~/ 10000000)} Crore');
    n %= 10000000;
  }
  if (n >= 100000) {
    parts.add('${below1000(n ~/ 100000)} Lakh');
    n %= 100000;
  }
  if (n >= 1000) {
    parts.add('${below1000(n ~/ 1000)} Thousand');
    n %= 1000;
  }
  if (n > 0) parts.add(below1000(n));
  return '${parts.join(' ')} Rupees Only';
}
