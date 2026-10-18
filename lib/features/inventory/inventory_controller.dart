import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../../core/time/ist.dart';
import '../auth/auth_controller.dart';
import 'models/inventory.dart';
import 'models/inventory_event.dart';

/// Phase 11 — the vehicle register, the audit at the truck, and the handover.
///
/// ## Why the writes queue
///
/// This is the first feature whose whole point is being used with no signal: a
/// yard, a highway dhaba, the inside of a workshop shed. So audits, handovers
/// and acknowledgements go through the outbox like every other write that
/// records something which already happened.
///
/// ## The one thing that is not like the rest of the app
///
/// **`/api/inventory/*` has no idempotency middleware.** Every other queued
/// write in this app lands on a route mounted with `requireIdempotency` +
/// `idempotency`, so a replay after a timeout returns the server's cached
/// response instead of writing twice. `inventoryRoutes.js` mounts none of it:
/// the `X-Idempotency-Key` the outbox always sends is read by nobody.
///
/// The exposure is narrow and real. [Outbox] returns a row to `pending`
/// without retrying when nothing reached the server, so a dead zone is safe;
/// the gap is a request that *did* land and whose response was lost — a
/// timeout on a bad connection. That replays, and writes a second audit.
///
/// Queuing anyway, deliberately. Losing a count taken in a dead zone is worse
/// than a rare duplicate: the count cannot be retaken without walking back to
/// the lorry, and a duplicate is visible on the list and removable with
/// `DELETE /inventory/audits/:id`. **BE-16** is the ticket to mount the
/// existing idempotency middleware on these routes, after which this comment
/// and the caveat on the review screen both come out.
class InventoryRepository {
  InventoryRepository(this._api, this._db, this._outbox, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final Outbox _outbox;
  final String _tenantId;

  static const vehiclesKey = 'inventory:vehicles';
  static const auditsKey = 'inventory:audits';
  static const handoversKey = 'inventory:handovers';
  static const dashboardKey = 'inventory:dashboard';

  /// Everything the landing screen needs, read from cache.
  ///
  /// Returns whatever is there rather than requiring all four: a cold install
  /// that has only ever reached the vehicle list should still render it.
  Future<InventoryCached> readCache() async {
    final vehicles = await _db.readCache(vehiclesKey, _tenantId);
    final audits = await _db.readCache(auditsKey, _tenantId);
    final handovers = await _db.readCache(handoversKey, _tenantId);
    final dashboard = await _db.readCache(dashboardKey, _tenantId);
    return InventoryCached(
      vehicles: vehicles == null
          ? const []
          : VehicleRegisterRow.decode(vehicles.data),
      audits: audits == null ? const [] : InventoryAudit.decode(audits.data),
      handovers: handovers == null
          ? const []
          : DriverHandover.decode(handovers.data),
      dashboard: dashboard?.data is Map
          ? InventoryDashboard.fromJson(dashboard!.data as Map)
          : null,
      fetchedAt: vehicles?.fetchedAt ?? dashboard?.fetchedAt,
    );
  }

  /// `GET /inventory/vehicles`, gated on `inventory:read`.
  ///
  /// Self-owned lorries only — see [VehicleRegisterRow]. Unpaginated, and a
  /// fleet is tens of rows, so it caches whole and searching is a local scan.
  Future<List<VehicleRegisterRow>> fetchVehicles() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/inventory/vehicles');
    final data = res['vehicles'];
    await _db.writeCache(vehiclesKey, _tenantId, data);
    return VehicleRegisterRow.decode(data);
  }

  /// `GET /inventory/audits`. Server default limit is 20; asked for explicitly
  /// so a server that changes its default does not change this screen.
  Future<List<InventoryAudit>> fetchAudits({int limit = 30}) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/inventory/audits',
      query: {'limit': limit},
    );
    final data = res['audits'];
    await _db.writeCache(auditsKey, _tenantId, data);
    return InventoryAudit.decode(data);
  }

  Future<List<DriverHandover>> fetchHandovers({int limit = 30}) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/inventory/handovers',
      query: {'limit': limit},
    );
    final data = res['handovers'];
    await _db.writeCache(handoversKey, _tenantId, data);
    return DriverHandover.decode(data);
  }

  /// `GET /inventory/dashboard`. The whole body is cached, not just the KPIs —
  /// the repeat-defaulter and frequently-missing lists are what make the
  /// screen worth opening when the counts are all zero.
  Future<InventoryDashboard> fetchDashboard() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/inventory/dashboard');
    await _db.writeCache(dashboardKey, _tenantId, res);
    return InventoryDashboard.fromJson(res);
  }

  /// `GET /inventory/audits/:id`. Read live: an audit opened from the list is
  /// being opened to read its lines, and the list payload carries them too but
  /// a draft may have moved on since.
  Future<InventoryAudit> fetchAudit(String auditId) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/inventory/audits/${Uri.encodeComponent(auditId)}',
    );
    return InventoryAudit.fromJson(res['audit'] as Map);
  }

  /// `GET /inventory/audits/prefill/:truck_id`.
  ///
  /// Not cached. The whole value of the prefill is that it reflects the
  /// template assigned *now*, and a checklist one template behind is a count
  /// of the wrong things.
  Future<AuditPrefill> prefill(String truckId) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/inventory/audits/prefill/${Uri.encodeComponent(truckId)}',
    );
    return AuditPrefill.fromJson(res);
  }

  /// `GET /inventory/templates`, gated on `inventory:read`.
  ///
  /// Read when the assign-template picker opens rather than held, the same way
  /// the role picker reads `/roles`: a fleet that never reassigns a template
  /// never asks for it.
  Future<List<InventoryTemplate>> templates() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/inventory/templates');
    return InventoryTemplate.decode(res['templates']);
  }

  /// F-161. The event log, newest first; for one lorry and one kind when
  /// asked.
  Future<List<InventoryEvent>> history({
    String? truckId,
    InventoryEventType? type,
    int limit = 100,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/inventory/history',
      query: {'truck_id': ?truckId, 'event_type': ?type?.wire, 'limit': limit},
    );
    return InventoryEvent.decodeAll(res['events']);
  }

  /// F-161. `POST /inventory/templates`, or `PUT …/:id` for [id].
  Future<void> saveTemplate(Map<String, Object?> body, {String? id}) =>
      id == null
      ? _api.post<dynamic>('/inventory/templates', body: body)
      : _api.put<dynamic>(
          '/inventory/templates/${Uri.encodeComponent(id)}',
          body: body,
        );

  Future<void> deleteTemplate(String id) =>
      _api.delete<dynamic>('/inventory/templates/${Uri.encodeComponent(id)}');

  /// `POST /inventory/vehicles/assign`, gated on `inventory:update`.
  ///
  /// Sent directly rather than queued. It is a settings change made at a desk
  /// with a connection, it is naturally idempotent — assigning the same
  /// template twice is one write and the same result — and the audit form
  /// immediately behind it needs the server to already know the answer.
  Future<void> assignTemplate(String truckId, String? templateId) async {
    await _api.post<dynamic>(
      '/inventory/vehicles/assign',
      body: {'truck_id': truckId, 'template_id': templateId},
    );
    await _db.evictCache(vehiclesKey, _tenantId);
  }

  /// `POST /inventory/audits`, gated on `inventory:create`.
  ///
  /// `status` is the server's own word: a `draft` counts towards nothing —
  /// not the dashboard, not the register's compliance column — until it is
  /// completed. Saving completed in one call is the ordinary path; the draft
  /// exists for a count interrupted halfway.
  ///
  /// `audit_date` goes through [apiDate] like every other date field in this
  /// app. A count taken at 01:30 IST belongs to that day, not to the one UTC
  /// thinks it is.
  Future<void> queueAudit({
    required String truckId,
    required String truckNo,
    required List<AuditItem> items,
    String? templateId,
    DateTime? auditDate,
    bool completed = true,
  }) {
    return _outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/inventory/audits',
      body: {
        'truck_id': truckId,
        'audit_date': apiDate(auditDate),
        'status': completed ? 'completed' : 'draft',
        if (templateId != null && templateId.isNotEmpty)
          'template_id': templateId,
        'items': items.map((i) => i.toJson()).toList(),
      },
      label: completed
          ? 'Inventory check · $truckNo'
          : 'Inventory draft · $truckNo',
    );
  }

  /// `POST /inventory/audits/:id/complete`, gated on `inventory:update`.
  ///
  /// Only a draft can be completed — the controller looks the audit up with
  /// `status: 'draft'` and 404s otherwise, which is also what a replayed queue
  /// row gets after the first one lands. Harmless, and the list refresh right
  /// after shows the real state.
  Future<void> queueCompleteAudit(String auditId, String truckNo) {
    return _outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/inventory/audits/${Uri.encodeComponent(auditId)}/complete',
      body: const {},
      label: 'Complete check · $truckNo',
    );
  }

  /// `DELETE /inventory/audits/:id`, gated on `inventory:delete`.
  ///
  /// Direct, not queued. Removing a record is a decision somebody makes while
  /// looking at it, and a delete that takes effect an hour later — after the
  /// row has been read and acted on — is worse than one that fails now and
  /// says so.
  Future<void> deleteAudit(String auditId) async {
    await _api.delete<dynamic>(
      '/inventory/audits/${Uri.encodeComponent(auditId)}',
    );
    await _db.evictCache(auditsKey, _tenantId);
    await _db.evictCache(dashboardKey, _tenantId);
  }

  /// `POST /inventory/handovers`, gated on `inventory:create`.
  Future<void> queueHandover({
    required String truckId,
    required String truckNo,
    required List<HandoverItem> checklist,
    String? outgoingDriverId,
    String? outgoingDriverName,
    String? incomingDriverId,
    String? incomingDriverName,
    String? location,
    String? notes,
    DateTime? handoverDate,
  }) {
    return _outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/inventory/handovers',
      body: {
        'truck_id': truckId,
        'handover_date': apiDate(handoverDate),
        'checklist': checklist.map((i) => i.toJson()).toList(),
        if (outgoingDriverId != null) 'outgoing_driver_id': outgoingDriverId,
        if (outgoingDriverName != null && outgoingDriverName.trim().isNotEmpty)
          'outgoing_driver_name': outgoingDriverName.trim(),
        if (incomingDriverId != null) 'incoming_driver_id': incomingDriverId,
        if (incomingDriverName != null && incomingDriverName.trim().isNotEmpty)
          'incoming_driver_name': incomingDriverName.trim(),
        if (location != null && location.trim().isNotEmpty)
          'location': location.trim(),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      },
      label: 'Handover · $truckNo',
    );
  }

  /// `POST /inventory/handovers/:id/acknowledge`, gated on `inventory:update`.
  ///
  /// **`role` is always sent.** `acknowledgeHandover` branches
  /// `if (role === 'outgoing') … else …`, so an omitted role is not a
  /// validation error — it takes the else branch, stamps the *incoming*
  /// signature and closes the handover. One missing field would sign for a
  /// driver who is not there.
  ///
  /// Safe to replay: a second acknowledge on a closed handover answers 409,
  /// which the outbox files as permanent and drops without writing anything.
  Future<void> queueAcknowledge({
    required String handoverId,
    required String truckNo,
    required bool outgoing,
  }) {
    return _outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path:
          '/inventory/handovers/${Uri.encodeComponent(handoverId)}'
          '/acknowledge',
      body: {'role': outgoing ? 'outgoing' : 'incoming'},
      label: outgoing
          ? 'Outgoing signature · $truckNo'
          : 'Incoming signature · $truckNo',
    );
  }
}

class InventoryCached {
  const InventoryCached({
    required this.vehicles,
    required this.audits,
    required this.handovers,
    this.dashboard,
    this.fetchedAt,
  });

  final List<VehicleRegisterRow> vehicles;
  final List<InventoryAudit> audits;
  final List<DriverHandover> handovers;
  final InventoryDashboard? dashboard;
  final DateTime? fetchedAt;

  bool get isEmpty => vehicles.isEmpty && audits.isEmpty && handovers.isEmpty;
}

final inventoryRepositoryProvider = Provider<InventoryRepository>((ref) {
  return InventoryRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(outboxProvider),
    ref.watch(tenantIdProvider),
  );
});

/// The template list, read when a picker opens.
final inventoryTemplatesProvider =
    FutureProvider.autoDispose<List<InventoryTemplate>>((ref) {
      return ref.watch(inventoryRepositoryProvider).templates();
    });

/// One lorry's checklist, seeded from whatever template it holds now.
final auditPrefillProvider = FutureProvider.autoDispose
    .family<AuditPrefill, String>((ref, truckId) {
      return ref.watch(inventoryRepositoryProvider).prefill(truckId);
    });

class InventoryState {
  const InventoryState({
    this.vehicles = const [],
    this.audits = const [],
    this.handovers = const [],
    this.dashboard,
    this.loading = false,
    this.failed = false,
    this.fetchedAt,
    this.offline = false,
  });

  final List<VehicleRegisterRow> vehicles;
  final List<InventoryAudit> audits;
  final List<DriverHandover> handovers;
  final InventoryDashboard? dashboard;

  final bool loading;
  final bool failed;
  final DateTime? fetchedAt;
  final bool offline;

  bool get hasData =>
      vehicles.isNotEmpty || audits.isNotEmpty || handovers.isNotEmpty;

  /// Worst first, never-audited last, then by plate.
  List<VehicleRegisterRow> get sortedVehicles =>
      [...vehicles]..sort(VehicleRegisterRow.compare);

  /// Lorries with no checklist assigned. Not an error and not an exception —
  /// a job for whoever sets the fleet up, and invisible unless it is named.
  List<VehicleRegisterRow> get withoutTemplate =>
      vehicles.where((v) => !v.hasTemplate).toList();

  /// Handovers still waiting on a signature.
  List<DriverHandover> get openHandovers =>
      handovers.where((h) => !h.isClosed).toList();

  InventoryState copyWith({
    List<VehicleRegisterRow>? vehicles,
    List<InventoryAudit>? audits,
    List<DriverHandover>? handovers,
    InventoryDashboard? dashboard,
    bool? loading,
    bool? failed,
    DateTime? fetchedAt,
    bool? offline,
  }) => InventoryState(
    vehicles: vehicles ?? this.vehicles,
    audits: audits ?? this.audits,
    handovers: handovers ?? this.handovers,
    dashboard: dashboard ?? this.dashboard,
    loading: loading ?? false,
    failed: failed ?? false,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    offline: offline ?? false,
  );
}

final inventoryProvider = NotifierProvider<InventoryController, InventoryState>(
  InventoryController.new,
);

class InventoryController extends Notifier<InventoryState> {
  @override
  InventoryState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const InventoryState(loading: true);
  }

  Future<void> load() async {
    final repo = ref.read(inventoryRepositoryProvider);
    final cached = await repo.readCache();
    if (!cached.isEmpty) {
      state = InventoryState(
        vehicles: cached.vehicles,
        audits: cached.audits,
        handovers: cached.handovers,
        dashboard: cached.dashboard,
        fetchedAt: cached.fetchedAt,
      );
    }
    await refresh(background: !cached.isEmpty);
  }

  /// All four in parallel.
  ///
  /// The register and the dashboard answer different halves of the same
  /// glance — what to walk round next, and what the fleet is short of — and
  /// the two lists behind the tabs are twenty rows each. Firing them together
  /// means one spinner rather than four, and one failure state rather than a
  /// screen that fills in by quarters.
  Future<void> refresh({bool background = false}) async {
    if (!background) {
      state = state.copyWith(loading: !state.hasData);
    }
    final repo = ref.read(inventoryRepositoryProvider);
    try {
      final results = await Future.wait([
        repo.fetchVehicles(),
        repo.fetchAudits(),
        repo.fetchHandovers(),
        repo.fetchDashboard(),
      ]);
      state = InventoryState(
        vehicles: results[0] as List<VehicleRegisterRow>,
        audits: results[1] as List<InventoryAudit>,
        handovers: results[2] as List<DriverHandover>,
        dashboard: results[3] as InventoryDashboard,
        fetchedAt: DateTime.now().toUtc(),
      );
    } catch (_) {
      state = InventoryState(
        vehicles: state.vehicles,
        audits: state.audits,
        handovers: state.handovers,
        dashboard: state.dashboard,
        failed: !state.hasData,
        offline: state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
  }
}
