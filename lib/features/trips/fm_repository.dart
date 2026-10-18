import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import 'models/fm_document.dart';

/// F-150. `/fm-documents`, scoped to the active tenant on the server.
///
/// Sent directly, not through the outbox: a memo is made at a desk with the
/// trip open, and "saved" should mean the server has it.
class FmRepository {
  FmRepository(this._api);

  final ApiClient _api;

  Future<List<FmDocument>> forTrip(String tripId) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/fm-documents',
      query: {'trip_id': tripId, 'limit': 50},
    );
    return FmDocument.decodeList(res['data']);
  }

  /// `POST /fm-documents` requires an idempotency key; a retry of the same
  /// tap reuses it, so a timeout does not leave two drafts.
  Future<FmDocument?> create(
    Map<String, Object?> body, {
    required String idempotencyKey,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/fm-documents',
      body: body,
      idempotencyKey: idempotencyKey,
    );
    return FmDocument.fromJson(res['data']);
  }

  Future<FmDocument?> update(String id, Map<String, Object?> body) async {
    final res = await _api.patch<Map<dynamic, dynamic>>(
      '/fm-documents/${Uri.encodeComponent(id)}',
      body: body,
    );
    return FmDocument.fromJson(res['data']);
  }

  /// Locks the memo and marks its trip's FM as done (`fm_status`).
  Future<FmDocument?> finalize(String id) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/fm-documents/${Uri.encodeComponent(id)}/finalize',
    );
    return FmDocument.fromJson(res['data']);
  }

  /// Soft delete. A finalized memo's trip goes back to "no FM".
  Future<void> remove(String id) =>
      _api.delete<dynamic>('/fm-documents/${Uri.encodeComponent(id)}');
}

final fmRepositoryProvider = Provider<FmRepository>(
  (ref) => FmRepository(ref.watch(apiClientProvider)),
);
