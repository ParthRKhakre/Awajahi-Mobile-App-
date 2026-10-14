import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../auth/auth_controller.dart';
import '../fleet/fleet_repository.dart';
import 'models/contact.dart';

/// F7-01 … F7-04.
class ContactsRepository {
  ContactsRepository(this._api, this._db, this._tenantId, this._fleet);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;
  final FleetRepository _fleet;

  static String cacheKeyFor(ContactKind kind) => 'contacts:${kind.key}';

  Future<({List<Contact> rows, DateTime fetchedAt})?> readCache(
    ContactKind kind,
  ) async {
    // Lorries come from the fleet cache the challan and compliance screens
    // already keep, so this list needs no fetch of its own and is populated
    // from first launch.
    if (kind == ContactKind.lorries) {
      final row = await _db.readCache(FleetRepository.cacheKey, _tenantId);
      if (row == null) return null;
      return (rows: Contact.decode(row.data, kind), fetchedAt: row.fetchedAt);
    }
    final row = await _db.readCache(cacheKeyFor(kind), _tenantId);
    if (row == null) return null;
    return (rows: Contact.decode(row.data, kind), fetchedAt: row.fetchedAt);
  }

  /// These three answer unpaginated — BE-03 made paging opt-in, and a fleet's
  /// customer and driver lists are in the hundreds. One call, cached whole,
  /// and the list then works offline.
  Future<List<Contact>> fetch(ContactKind kind) async {
    if (kind == ContactKind.lorries) {
      final trucks = await _fleet.fetch();
      return Contact.decode(trucks, kind);
    }
    final res = await _api.get<Map<dynamic, dynamic>>(
      kind.path,
      query: kind == ContactKind.drivers ? const {'limit': 1000} : null,
    );
    // The mounted GET /drivers (routes/driverRoutes.js → driverService) is
    // the odd one out: it pages by default, 20 at a time, and answers
    // `{ drivers, total, page, total_pages }` with no `data` key at all. Read
    // as `data`, the driver list and every driver picker came up empty. Ask
    // for the whole list and read whichever key is there.
    final data = kind == ContactKind.drivers
        ? (res['drivers'] ?? res['data'])
        : res['data'];
    await _db.writeCache(cacheKeyFor(kind), _tenantId, data);
    return Contact.decode(data, kind);
  }
}

final contactsRepositoryProvider = Provider<ContactsRepository>((ref) {
  return ContactsRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
    ref.watch(fleetRepositoryProvider),
  );
});

class ContactsState {
  const ContactsState({
    this.rows = const [],
    this.loading = false,
    this.failed = false,
    this.fetchedAt,
    this.offline = false,
  });

  final List<Contact> rows;
  final bool loading;
  final bool failed;
  final DateTime? fetchedAt;
  final bool offline;

  bool get hasData => rows.isNotEmpty;
}

/// One list per kind, so switching tabs does not refetch what is already in
/// hand and each keeps its own staleness.
final contactsProvider =
    NotifierProvider.family<ContactsController, ContactsState, ContactKind>(
      ContactsController.new,
    );

class ContactsController extends FamilyNotifier<ContactsState, ContactKind> {
  @override
  ContactsState build(ContactKind arg) {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const ContactsState(loading: true);
  }

  Future<void> load() async {
    final repo = ref.read(contactsRepositoryProvider);
    final cached = await repo.readCache(arg);
    if (cached != null && cached.rows.isNotEmpty) {
      state = ContactsState(rows: cached.rows, fetchedAt: cached.fetchedAt);
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    if (!background) {
      state = ContactsState(
        rows: state.rows,
        loading: !state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
    try {
      final rows = await ref.read(contactsRepositoryProvider).fetch(arg);
      state = ContactsState(rows: rows, fetchedAt: DateTime.now().toUtc());
    } catch (_) {
      state = ContactsState(
        rows: state.rows,
        failed: !state.hasData,
        offline: state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
  }
}
