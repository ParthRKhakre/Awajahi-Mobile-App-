import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../auth/auth_controller.dart';
import '../fleet/fleet_repository.dart';
import 'models/contact.dart';
import 'models/telemetry.dart';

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

  String _one(ContactKind kind, String id) =>
      '${kind.path}/${Uri.encodeComponent(id)}';

  /// One record, fresh. Every kind answers `{ data }` here, drivers included.
  Future<Contact?> fetchOne(ContactKind kind, String id) async {
    final res = await _api.get<Map<dynamic, dynamic>>(_one(kind, id));
    final data = res['data'];
    return data is Map ? Contact.fromJson(data, kind) : null;
  }

  /// `POST /parties`, `/suppliers`, `/drivers` or `/trucks`. Returns the new
  /// record, or null if the server answered without one.
  Future<Contact?> create(ContactKind kind, Map<String, dynamic> body) async {
    final res = await _api.post<Map<dynamic, dynamic>>(kind.path, body: body);
    await _forget(kind);
    final data = res['data'];
    return data is Map ? Contact.fromJson(data, kind) : null;
  }

  /// The edit verb is not the same everywhere: drivers take PATCH, the other
  /// three PUT. All four copy only the keys sent, so [body] carries just what
  /// the form shows.
  Future<void> update(
    ContactKind kind,
    String id,
    Map<String, dynamic> body,
  ) async {
    if (kind == ContactKind.drivers) {
      await _api.patch<dynamic>(_one(kind, id), body: body);
    } else {
      await _api.put<dynamic>(_one(kind, id), body: body);
    }
    await _forget(kind);
  }

  /// A cached list that predates a write would show the old row on the next
  /// cold start, so it goes, and the next open refetches.
  Future<void> _forget(ContactKind kind) => kind == ContactKind.lorries
      ? _fleet.evict()
      : _db.evictCache(cacheKeyFor(kind), _tenantId);

  /// Where a driver is: `PATCH /drivers/:id` with just the one field.
  /// F-149. `POST /drivers/:id/license-photo`, multipart field `photo`.
  /// JPEG or PNG up to 5 MB, as the server checks; callers compress first.
  /// Uploading again replaces the photo — the key is fixed per driver.
  Future<void> uploadLicencePhoto(String driverId, File photo) =>
      _api.postMultipart<dynamic>(
        '/drivers/${Uri.encodeComponent(driverId)}/license-photo',
        file: photo,
        fileField: 'photo',
        fields: const {},
        filename: 'license-photo.jpg',
        contentType: 'image/jpeg',
      );

  Future<void> setAvailability(String driverId, DriverAvailability a) =>
      update(ContactKind.drivers, driverId, {'availability_status': a.wire});

  // ── lorry ───────────────────────────────────────────────────────────────

  String _truck(String truckNo, String path) =>
      '/trucks/${Uri.encodeComponent(truckNo)}/$path';

  /// `GET /fleet-edge/trucks/:truckNo` — the lorry's last telematics reading
  /// and its active trip, if it has a FleetEdge device. A lorry without one
  /// answers with a null `latest`, not an error.
  Future<Telemetry?> telemetry(String truckNo) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/fleet-edge/trucks/${Uri.encodeComponent(truckNo)}',
    );
    return Telemetry.fromJson(res['data']);
  }

  /// `GET /fleet-edge/trucks/:truckNo/daily-stats` for today, server time.
  Future<DailyStats?> dailyStats(String truckNo) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/fleet-edge/trucks/${Uri.encodeComponent(truckNo)}/daily-stats',
    );
    return DailyStats.fromJson(res['data']);
  }

  Future<List<MileageLog>> mileageLogs(String truckNo) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      _truck(truckNo, 'mileage-logs'),
    );
    return MileageLog.decodeAll(res['data']);
  }

  /// A fill-up: odometer and litres. The server works out km per litre from
  /// the previous log and keeps the lorry's running average.
  Future<void> addMileageLog(
    String truckNo, {
    required num odometer,
    required num litres,
    required DateTime date,
  }) => _api.post<dynamic>(
    _truck(truckNo, 'mileage-logs'),
    body: {
      'odometer_reading': odometer,
      'litres': litres,
      'date': date.toUtc().toIso8601String(),
    },
  );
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
