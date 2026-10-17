import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../money/models/books.dart';
import 'invoice_pdf.dart';
import 'print_kit.dart';
import 'print_repository.dart';

/// One `invoice-preview` per trip on the invoice, in the invoice's order.
///
/// The first trip's answer supplies the company, customer and GST split;
/// they are the same for every trip on one invoice. A trip the preview can
/// no longer find (deleted since) is left off the table rather than failing
/// the document — the totals come from the invoice itself either way.
Future<InvoicePrint> loadInvoicePrint(
  PrintRepository repo,
  Invoice invoice,
) async {
  final contexts = <TripPrintContext>[];
  for (final id in invoice.tripIds) {
    try {
      contexts.add(await repo.tripContext(id));
    } on ApiError catch (e) {
      if (e.isTransport) rethrow;
    }
  }
  final first = contexts.isEmpty ? null : contexts.first;
  return InvoicePrint(
    invoice: invoice,
    company: first?.company,
    party: first?.party,
    interstate: first?.interstate ?? false,
    lines: [for (final c in contexts) c.line],
  );
}

/// Draws the invoice and opens the share sheet, with a progress dialog while
/// the trips and images come down.
Future<void> shareInvoicePdf(
  BuildContext context,
  WidgetRef ref,
  Invoice invoice,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final repo = ref.read(printRepositoryProvider);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 16),
          Expanded(child: Text('Making the PDF…')),
        ],
      ),
    ),
  );
  var open = true;
  void close() {
    if (open) navigator.pop();
    open = false;
  }

  try {
    final data = await loadInvoicePrint(repo, invoice);
    final co = data.company;
    final images = await Future.wait([
      PrintKit.image(co?.logoUrl),
      PrintKit.image(co?.signatureUrl),
      PrintKit.image(co?.stampUrl),
    ]);
    final bytes = await buildInvoicePdf(
      data,
      logo: images[0],
      signature: images[1],
      stamp: images[2],
    );
    close();
    if (co == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'The company details are not filled in yet, so the PDF has no '
            'letterhead. The owner can add them under More → Company.',
          ),
        ),
      );
    }
    await PrintKit.share(bytes, data.fileName);
  } on ApiError catch (e) {
    close();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          e.isTransport
              ? 'No signal. The PDF needs the trips from the server.'
              : e.message,
        ),
      ),
    );
  } catch (_) {
    close();
    messenger.showSnackBar(
      const SnackBar(content: Text("Couldn't make the PDF. Try again.")),
    );
  }
}
