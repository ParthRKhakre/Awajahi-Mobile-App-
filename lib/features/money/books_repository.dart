import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import 'models/books.dart';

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

  /// Unlocks the invoice's trips so they can be billed again.
  Future<void> voidInvoice(String id, String reason) => _api.post<dynamic>(
    '/invoices/${Uri.encodeComponent(id)}/void',
    body: {'reason': reason},
    idempotencyKey: ApiClient.newIdempotencyKey(),
  );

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

  Future<void> rejectAi(String id, {String? reason}) => _api.post<dynamic>(
    '/ai-queue/${Uri.encodeComponent(id)}/reject',
    body: {'reason': ?reason},
  );
}

final booksRepositoryProvider = Provider<BooksRepository>(
  (ref) => BooksRepository(ref.watch(apiClientProvider)),
);
