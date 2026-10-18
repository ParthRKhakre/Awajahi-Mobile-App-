import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import 'models/bill_links.dart';
import 'models/books.dart';
import 'models/money_overview.dart';
import 'models/new_invoice.dart';

/// Customer invoices, vendor bills, statements and the AI inbox.
///
/// All online. These are office records the phone looks at and nudges along,
/// not things logged at a fuel stop, so none of them go through the outbox.
class BooksRepository {
  BooksRepository(this._api);

  final ApiClient _api;

  // ── customer invoices (invoices:*) ─────────────────────────────────────

  /// `GET /invoices`, newest first, with the customer's name and what has
  /// been received against the invoice's trips.
  Future<List<Invoice>> invoices({InvoiceStatus? status}) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/invoices',
      query: {'status': ?status?.wire},
    );
    return Invoice.decodeAll(res['data']);
  }

  Future<Invoice?> invoice(String id) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/invoices/${Uri.encodeComponent(id)}',
    );
    return Invoice.fromJson(res['data']);
  }

  /// A pro forma becomes a numbered, due invoice.
  Future<void> approveInvoice(String id) => _api.post<dynamic>(
    '/invoices/${Uri.encodeComponent(id)}/approve',
    body: const <String, dynamic>{},
    idempotencyKey: ApiClient.newIdempotencyKey(),
  );

  /// The customer's on-account payments with money left to apply, oldest
  /// first. `GET /payments/party/:id` pages at most 100 rows, newest first,
  /// so an old unapplied payment can sit a few pages back.
  Future<List<OpenPayment>> openPayments(String partyId) async {
    final rows = <Object?>[];
    for (var page = 1; page <= maxPaymentPages; page++) {
      final res = await _api.get<Map<dynamic, dynamic>>(
        '/payments/party/${Uri.encodeComponent(partyId)}',
        query: {'page': page, 'limit': 100},
      );
      final data = res['data'];
      if (data is! List) break;
      rows.addAll(data);
      final total = res['total'];
      if (data.length < 100 || (total is num && rows.length >= total)) break;
    }
    return OpenPayment.decodeAll(rows);
  }

  static const maxPaymentPages = 5;

  /// An on-account receipt, sent now rather than queued: the settlement that
  /// follows needs its `payment_id`. Returns that id.
  Future<String> recordOnAccount(
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/payments',
      body: body,
      idempotencyKey: idempotencyKey,
    );
    final data = res['data'];
    final id = data is Map ? data['payment_id']?.toString() : null;
    if (id == null || id.isEmpty) {
      throw const FormatException('The server did not return a payment id');
    }
    return id;
  }

  /// Applies a payment to an invoice. [body] comes from `settlementBody`.
  Future<void> settleInvoice(String invoiceId, Map<String, dynamic> body) =>
      _api.post<dynamic>(
        '/invoices/${Uri.encodeComponent(invoiceId)}/settle',
        body: body,
        idempotencyKey: body['idempotency_key'] as String?,
      );

  /// Unlocks the invoice's trips so they can be billed again.
  Future<void> voidInvoice(String id, String reason) => _api.post<dynamic>(
    '/invoices/${Uri.encodeComponent(id)}/void',
    body: {'reason': reason},
    idempotencyKey: ApiClient.newIdempotencyKey(),
  );

  /// `GET /trips/invoiceable?party_id=` — the customer's unloaded, ACTIVE
  /// trips not yet on a tax invoice, each with the server's freight, charges
  /// and advance figures. Gated on `trips:read`.
  Future<List<InvoiceableTrip>> invoiceableTrips(String partyId) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trips/invoiceable',
      query: {'party_id': partyId},
    );
    return InvoiceableTrip.decodeAll(res['data']);
  }

  /// `POST /invoices`, gated on `invoices:create`; the server requires an
  /// idempotency key. Answers with the saved invoice.
  ///
  /// Sent directly, not queued: the server numbers a tax invoice from a
  /// counter when it is saved, and a number the phone could not show until
  /// later is no use to the person printing it.
  Future<Invoice?> createInvoice(
    Map<String, Object?> body, {
    required String idempotencyKey,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/invoices',
      body: body,
      idempotencyKey: idempotencyKey,
    );
    return Invoice.fromJson(res['data']);
  }

  // ── vendor bills (invoices:* on /purchase-invoices) ────────────────────

  /// [shopId] narrows to one shop khata account. The server matches it
  /// against `shop_id` or `supplier_id`, so bills filed before the field
  /// existed still come back.
  Future<List<VendorBill>> bills({BillStatus? status, String? shopId}) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/purchase-invoices',
      query: {'status': ?status?.wire, 'shop_id': ?shopId},
    );
    return VendorBill.decodeAll(res['data']);
  }

  /// Reads a bill photo with the server's LLM. The image goes up as base64
  /// inside JSON, and the server's JSON limit is 2 MB, so callers compress
  /// first; [maxBytes] refuses anything that would not fit.
  Future<BillDraft> readBill(File photo, {String mime = 'image/jpeg'}) async {
    final bytes = await photo.readAsBytes();
    if (bytes.length > maxPhotoBytes) {
      throw const FormatException('Photo too large to read');
    }
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/purchase-invoices/ai-extract',
      body: {'image_base64': base64Encode(bytes), 'mime_type': mime},
    );
    return BillDraft.fromJson(res['data']);
  }

  /// Base64 grows by a third; 1.4 MB of JPEG stays under the 2 MB body cap
  /// with room for the JSON around it.
  static const maxPhotoBytes = 1400 * 1024;

  /// `POST /purchase-invoices` with flat amounts. The server builds one line
  /// item from `taxable_amount` and `gst_rate` and works out GST, total and
  /// balance itself.
  Future<VendorBill?> createBill(
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/purchase-invoices',
      body: body,
      idempotencyKey: idempotencyKey,
    );
    return VendorBill.fromJson(res['data']);
  }

  Future<void> payBill(
    String id, {
    required num amount,
    required String mode,
    required DateTime date,
    String reference = '',
    required String idempotencyKey,
  }) => _api.post<dynamic>(
    '/purchase-invoices/${Uri.encodeComponent(id)}/payment',
    body: {
      'amount': amount,
      'payment_mode': mode,
      'payment_reference': reference,
      'payment_date': date.toUtc().toIso8601String(),
    },
    idempotencyKey: idempotencyKey,
  );

  // ── F-148: what hangs off a bill ─────────────────────────────────────

  /// An earlier bill with this number from this vendor, or null. Asked before
  /// saving; a failed check is no reason to stop someone saving, so callers
  /// treat an error as "not a duplicate".
  Future<BillDuplicate?> checkDuplicate({
    required String vendor,
    required String number,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/purchase-invoices/check-duplicate',
      query: {'vendor_name': vendor, 'invoice_no': number},
    );
    return BillDuplicate.fromJson(res['data']);
  }

  /// The expenses linked to a bill and the trips it is for.
  Future<BillLinks> billLinks(String id) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/purchase-invoices/${Uri.encodeComponent(id)}',
    );
    return BillLinks.fromJson(res['data']);
  }

  /// Recent money-out expenses that could have paid a bill: on the books,
  /// not voided, and not already linked to one. The newest hundred — the
  /// expense a bill is matched with is almost always recent.
  Future<List<Transaction>> linkableExpenses() async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/expenses',
      query: {
        'type': 'debit',
        'limit': 100,
        'exclude_statement_drafts': 'true',
      },
    );
    return [
      for (final t in TransactionPage.fromJson(res).rows)
        if (t.kind == TxKind.expense &&
            !t.draft &&
            !t.voided &&
            t.purchaseInvoiceId == null)
          t,
    ];
  }

  /// `POST /purchase-invoices/:id/link-expense`. The server adds the
  /// expenses to what the bill counts as paid. Linking an id twice is a no-op.
  Future<void> linkExpenses(String billId, List<String> expenseIds) =>
      _api.post<dynamic>(
        '/purchase-invoices/${Uri.encodeComponent(billId)}/link-expense',
        body: {'expense_ids': expenseIds},
      );

  /// `POST /purchase-invoices/:id/unlink-expense`. The expense stays on the
  /// books; the bill just stops counting it.
  Future<void> unlinkExpense(String billId, String expenseId) =>
      _api.post<dynamic>(
        '/purchase-invoices/${Uri.encodeComponent(billId)}/unlink-expense',
        body: {'expense_id': expenseId},
      );

  /// `POST /purchase-invoices/:id/create-expense` — pays the bill by logging
  /// an expense against it, filed under the bill's category, lorry and first
  /// trip.
  ///
  /// **Not idempotent on the server**: no key is accepted, and sending this
  /// twice logs two expenses. Callers must not retry it blind.
  Future<void> billToExpense(
    String billId, {
    required num amount,
    required String mode,
    required DateTime date,
    String notes = '',
  }) => _api.post<dynamic>(
    '/purchase-invoices/${Uri.encodeComponent(billId)}/create-expense',
    body: {
      'amount': amount,
      'payment_mode': mode,
      'date': date.toUtc().toIso8601String(),
      if (notes.isNotEmpty) 'notes': notes,
    },
  );

  /// Hired-lorry trips, newest first, at most a hundred.
  Future<List<MarketTrip>> marketTrips() async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/purchase-invoices/market-trips',
    );
    return MarketTrip.decodeAll(res['data']);
  }

  // ── statements (reports:read) ──────────────────────────────────────────

  Future<StatementPage> statement(
    StatementOf of,
    String id, {
    int page = 1,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/ledgers',
      query: {
        'entity_type': of.wire,
        'entity_id': id,
        'page': page,
        'limit': 50,
      },
    );
    return StatementPage.fromJson(res);
  }

  // ── AI inbox ───────────────────────────────────────────────────────────

  Future<List<AiQueueItem>> aiInbox() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/ai-queue/inbox');
    return AiQueueItem.decodeAll(res['data']);
  }

  /// Files the item exactly as the AI read it. Corrections are a web job:
  /// the edit form there knows every document type's fields.
  Future<void> approveAi(String id) => _api.post<dynamic>(
    '/ai-queue/${Uri.encodeComponent(id)}/approve',
    body: const <String, dynamic>{},
  );

  /// F-154. Everything decided, newest decision first.
  Future<List<AiQueueItem>> aiHistory() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/ai-queue/review');
    return AiQueueItem.decodeAll(res['data']);
  }

  /// F-154. Sends a decided item back to the inbox — and, for an approved
  /// one, first removes what approving made.
  ///
  /// The server's `/reverse` only resets the queue item: the expense or
  /// document it created stays, and `result_ref` (the only link to it) is
  /// wiped, so approving again books it twice (BE-34). Deleting first, and
  /// treating a 404 as already gone, means a retry after a dropped signal
  /// picks up where it stopped.
  Future<void> undoAi(AiQueueItem item) async {
    final ref = item.resultRef;
    if (item.approved && ref != null) {
      final path = ref.startsWith('DOC-')
          ? '/documents/${Uri.encodeComponent(ref)}'
          : '/expenses/${Uri.encodeComponent(ref)}';
      try {
        await _api.delete<dynamic>(path);
      } on ApiError catch (e) {
        if (e.status != 404) rethrow;
      }
    }
    await _api.post<dynamic>(
      '/ai-queue/${Uri.encodeComponent(item.id)}/reverse',
    );
  }

  Future<void> rejectAi(String id, {String? reason}) => _api.post<dynamic>(
    '/ai-queue/${Uri.encodeComponent(id)}/reject',
    body: {'reason': ?reason},
  );
}

final booksRepositoryProvider = Provider<BooksRepository>(
  (ref) => BooksRepository(ref.watch(apiClientProvider)),
);
