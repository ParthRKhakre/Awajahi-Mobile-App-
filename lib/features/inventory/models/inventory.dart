/// Phase 11 — what is on the lorry, and who signed for it.
///
/// Decoded from `/api/inventory/*`, whose four collections are
/// `inventory_templates`, `inventory_audits`, `driver_handovers` and the
/// append-only `inventory_event_logs`.
///
/// ## The one thing to know before reading further
///
/// The server's compliance roll-up reads **`condition` and nothing else**.
/// `inventoryController.computeCompliance` walks the items, counts how many
/// carry each condition, and never looks at a quantity. So an item recorded as
/// `standard_qty: 4, actual_qty: 1, condition: 'good'` produces a
/// `shortage_qty` of 3 **and a green lorry**.
///
/// That is why [AuditItem.withActualQty] exists and why the form never lets an
/// auditor leave a short count sitting on `good`. See [AuditItem.lies].
library;

import '../../../core/time/ist.dart';

/// What state one item is in. The server's enum, exactly.
///
/// There is deliberately no "short" member: the backend does not have one, and
/// inventing one here would produce a value its enum validator rejects.
enum ItemCondition {
  good('good', 'Good'),
  damaged('damaged', 'Damaged'),
  missing('missing', 'Missing'),
  needsReplacement('needs_replacement', 'Needs replacement');

  const ItemCondition(this.wire, this.label);

  final String wire;
  final String label;

  /// Anything the server adds later reads as [good] rather than throwing. A
  /// new condition should not empty the screen.
  static ItemCondition parse(Object? raw) {
    final s = raw?.toString();
    for (final c in ItemCondition.values) {
      if (c.wire == s) return c;
    }
    return ItemCondition.good;
  }

  /// Whether this condition is one the fleet owner has to act on.
  bool get isException => this != ItemCondition.good;
}

/// The three-colour roll-up the server puts on an audit and on a vehicle row.
///
/// [unknown] is not a server value. It is the app's word for a lorry that has
/// never been audited, which the wire sends as `null` — and which must never
/// render as green. "We have not looked" is not "it is fine".
enum ComplianceRating {
  green('green', 'All present'),
  orange('orange', 'Damaged'),
  red('red', 'Missing'),
  unknown('', 'Never audited');

  const ComplianceRating(this.wire, this.label);

  final String wire;
  final String label;

  static ComplianceRating parse(Object? raw) {
    final s = raw?.toString();
    if (s == null || s.isEmpty) return ComplianceRating.unknown;
    for (final r in ComplianceRating.values) {
      if (r.wire == s && r != ComplianceRating.unknown) return r;
    }
    return ComplianceRating.unknown;
  }

  /// Worst first, with never-audited last. Used to sort the register: a lorry
  /// nobody has checked is a job to do, not an emergency.
  int get rank => switch (this) {
    ComplianceRating.red => 0,
    ComplianceRating.orange => 1,
    ComplianceRating.green => 2,
    ComplianceRating.unknown => 3,
  };
}

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

String _str(Object? v) => v?.toString() ?? '';

String? _strOrNull(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

DateTime? _date(Object? v) {
  final s = v?.toString();
  if (s == null || s.isEmpty) return null;
  return DateTime.tryParse(s)?.toUtc();
}

/// One line of a checklist, as the template defines it.
class TemplateItem {
  const TemplateItem({
    required this.itemId,
    required this.name,
    required this.standardQty,
    this.sortOrder = 0,
  });

  final String itemId;
  final String name;
  final int standardQty;
  final int sortOrder;

  factory TemplateItem.fromJson(Map<dynamic, dynamic> j) => TemplateItem(
    itemId: _str(j['item_id']),
    name: _str(j['item_name']),
    standardQty: _int(j['standard_qty']),
    sortOrder: _int(j['sort_order']),
  );

  static List<TemplateItem> decodeList(Object? data) {
    if (data is! List) return const [];
    return data.whereType<Map>().map(TemplateItem.fromJson).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
  }
}

/// A named checklist, assignable to any number of lorries.
///
/// Authored on the web. The app reads templates so an audit can prefill and so
/// a lorry with none can be told what it is missing, but it does not offer to
/// write one: a twenty-item checklist typed on a phone in a yard is a worse
/// version of a job that is already done at a desk.
class InventoryTemplate {
  const InventoryTemplate({
    required this.templateId,
    required this.name,
    required this.items,
    this.vehicleType,
    this.description,
    this.vehicleCount = 0,
    this.isActive = true,
  });

  final String templateId;
  final String name;
  final List<TemplateItem> items;
  final String? vehicleType;
  final String? description;

  /// Annotated by `listTemplates` from a `Truck` aggregate. Absent on the
  /// template returned by the prefill endpoint, where it decodes to zero.
  final int vehicleCount;

  final bool isActive;

  factory InventoryTemplate.fromJson(Map<dynamic, dynamic> j) =>
      InventoryTemplate(
        templateId: _str(j['template_id']),
        name: _str(j['name']),
        items: TemplateItem.decodeList(j['items']),
        vehicleType: _strOrNull(j['vehicle_type']),
        description: _strOrNull(j['description']),
        vehicleCount: _int(j['vehicle_count']),
        isActive: j['is_active'] != false,
      );

  static List<InventoryTemplate> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(InventoryTemplate.fromJson)
        .where((t) => t.templateId.isNotEmpty)
        .toList();
  }
}

/// One counted line of an audit.
class AuditItem {
  const AuditItem({
    required this.itemId,
    required this.name,
    required this.standardQty,
    required this.actualQty,
    required this.condition,
    this.shortageQty = 0,
    this.remarks = '',
  });

  final String itemId;
  final String name;
  final int standardQty;
  final int actualQty;
  final ItemCondition condition;

  /// Computed by the server on write as `max(0, standard - actual)`, so the
  /// value sent from here is advisory and the value read back is authoritative.
  final int shortageQty;

  final String remarks;

  bool get isShort => actualQty < standardQty;

  /// Whether this line would be counted as an exception by the server.
  ///
  /// **Reads the condition, not the count**, because that is what
  /// `computeCompliance` does. A line can be short and still not count.
  bool get isException => condition.isException;

  /// The trap, stated as a predicate: a short count parked on `good`.
  ///
  /// The server would file this lorry green while the audit itself records
  /// three missing tyres. The form will not save in this state — see
  /// [withActualQty], which is how the count and the condition are kept
  /// honest as the auditor types.
  bool get lies => isShort && condition == ItemCondition.good;

  /// Change the count and keep the condition truthful.
  ///
  /// Dropping below the standard moves a `good` line to `missing`, because
  /// `missing` is the only word the server's enum has for "fewer than there
  /// should be" and green is the alternative. Raising it back to standard
  /// returns a line that was auto-flagged to `good`; a line the auditor
  /// explicitly marked damaged or needs-replacement keeps what they chose,
  /// since that judgement is about the item's state and not its count.
  AuditItem withActualQty(int qty) {
    final next = qty < 0 ? 0 : qty;
    final wasAuto =
        condition == ItemCondition.missing || condition == ItemCondition.good;
    final settled = !wasAuto
        ? condition
        : next < standardQty
        ? ItemCondition.missing
        : ItemCondition.good;
    return copyWith(actualQty: next, condition: settled);
  }

  AuditItem copyWith({
    int? actualQty,
    ItemCondition? condition,
    String? remarks,
  }) => AuditItem(
    itemId: itemId,
    name: name,
    standardQty: standardQty,
    actualQty: actualQty ?? this.actualQty,
    condition: condition ?? this.condition,
    shortageQty: shortageQty,
    remarks: remarks ?? this.remarks,
  );

  factory AuditItem.fromJson(Map<dynamic, dynamic> j) => AuditItem(
    itemId: _str(j['item_id']),
    name: _str(j['item_name']),
    standardQty: _int(j['standard_qty']),
    actualQty: _int(j['actual_qty']),
    condition: ItemCondition.parse(j['condition']),
    shortageQty: _int(j['shortage_qty']),
    remarks: _str(j['remarks']),
  );

  /// A fresh line from a template, counted as fully present until somebody
  /// says otherwise. Mirrors `getAuditPrefill`, which seeds `actual_qty` with
  /// `standard_qty` rather than with zero — an auditor confirms a full lorry
  /// far more often than an empty one.
  factory AuditItem.fromTemplateItem(TemplateItem t) => AuditItem(
    itemId: t.itemId,
    name: t.name,
    standardQty: t.standardQty,
    actualQty: t.standardQty,
    condition: ItemCondition.good,
  );

  static List<AuditItem> decodeList(Object? data) {
    if (data is! List) return const [];
    return data.whereType<Map>().map(AuditItem.fromJson).toList();
  }

  /// `shortage_qty` is deliberately not sent: the server recomputes it on
  /// write and a client value would only ever be the one that disagreed.
  Map<String, dynamic> toJson() => {
    'item_id': itemId,
    'item_name': name,
    'standard_qty': standardQty,
    'actual_qty': actualQty,
    'condition': condition.wire,
    'remarks': remarks,
  };
}

/// One count of one lorry.
///
/// Completed audits are immutable server-side — `InventoryAuditSchema` throws
/// on any update once `status` is `completed`. A correction is a new audit,
/// and the screen says so rather than offering an edit that would 500.
class InventoryAudit {
  const InventoryAudit({
    required this.auditId,
    required this.truckId,
    required this.truckNo,
    required this.status,
    required this.compliance,
    required this.items,
    this.truckType,
    this.branch,
    this.templateId,
    this.templateName,
    this.auditDate,
    this.auditorName,
    this.totalMissing = 0,
    this.totalDamaged = 0,
    this.totalGood = 0,
    this.totalNeedsReplacement = 0,
    this.completedAt,
  });

  final String auditId;
  final String truckId;
  final String truckNo;

  /// `draft` or `completed`. A draft counts towards nothing: the dashboard,
  /// the vehicle register and the compliance roll-up all filter on
  /// `status: 'completed'`.
  final String status;

  final ComplianceRating compliance;
  final List<AuditItem> items;

  final String? truckType;
  final String? branch;
  final String? templateId;
  final String? templateName;
  final DateTime? auditDate;
  final String? auditorName;

  /// **Counts of items, not of units.** Two missing tyres on one line is
  /// `total_missing: 1`. Rendering this as "2 items missing" when the line
  /// says `shortage_qty: 2` is the mistake this comment exists to prevent.
  final int totalMissing;
  final int totalDamaged;
  final int totalGood;
  final int totalNeedsReplacement;

  final DateTime? completedAt;

  bool get isDraft => status == 'draft';
  bool get isCompleted => status == 'completed';

  int get exceptionCount => totalMissing + totalDamaged + totalNeedsReplacement;

  /// Units short across every line. The number an owner actually wants when
  /// they ask "how many tyres are we down", which no server field carries.
  int get unitsShort => items.fold(0, (sum, i) => sum + i.shortageQty);

  factory InventoryAudit.fromJson(Map<dynamic, dynamic> j) {
    final status = _str(j['status']);
    return InventoryAudit(
      auditId: _str(j['audit_id']),
      truckId: _str(j['truck_id']),
      truckNo: _str(j['truck_no']),
      status: status.isEmpty ? 'draft' : status,
      compliance: ComplianceRating.parse(j['compliance_status']),
      items: AuditItem.decodeList(j['items']),
      truckType: _strOrNull(j['truck_type']),
      branch: _strOrNull(j['branch']),
      templateId: _strOrNull(j['template_id']),
      templateName: _strOrNull(j['template_name']),
      auditDate: _date(j['audit_date']),
      auditorName: _strOrNull(j['auditor_name']),
      totalMissing: _int(j['total_missing']),
      totalDamaged: _int(j['total_damaged']),
      totalGood: _int(j['total_good']),
      totalNeedsReplacement: _int(j['total_needs_replacement']),
      completedAt: _date(j['completed_at']),
    );
  }

  static List<InventoryAudit> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(InventoryAudit.fromJson)
        .where((a) => a.auditId.isNotEmpty)
        .toList();
  }
}

/// What `GET /inventory/audits/prefill/:truck_id` answers.
///
/// A lorry with no template assigned returns `template: null` and an empty
/// `prefill_items`, which is the ordinary first-run state rather than an
/// error. [hasTemplate] is what the form branches on.
class AuditPrefill {
  const AuditPrefill({
    required this.truckId,
    required this.truckNo,
    required this.items,
    this.truckType,
    this.branch,
    this.template,
  });

  final String truckId;
  final String truckNo;
  final List<AuditItem> items;
  final String? truckType;
  final String? branch;
  final InventoryTemplate? template;

  bool get hasTemplate => template != null && items.isNotEmpty;

  factory AuditPrefill.fromJson(Map<dynamic, dynamic> j) {
    final truck = j['truck'] is Map ? j['truck'] as Map : const {};
    return AuditPrefill(
      truckId: _str(truck['truck_id']),
      truckNo: _str(truck['truck_no']),
      truckType: _strOrNull(truck['truck_type']),
      branch: _strOrNull(truck['branch']),
      template: j['template'] is Map
          ? InventoryTemplate.fromJson(j['template'] as Map)
          : null,
      items: AuditItem.decodeList(j['prefill_items']),
    );
  }
}

/// A row of the vehicle register.
///
/// **Self-owned lorries only.** `listVehicles` filters `ownership: 'Self'`, so
/// a hired or market lorry never appears here however many trips it has run.
/// The screen says this out loud; a register that silently drops half the
/// fleet reads as data loss.
class VehicleRegisterRow {
  const VehicleRegisterRow({
    required this.truckId,
    required this.truckNo,
    required this.compliance,
    this.truckType,
    this.branch,
    this.templateId,
    this.templateName,
    this.templateItems = 0,
    this.lastAuditDate,
  });

  final String truckId;
  final String truckNo;

  /// From the latest **completed** audit, or [ComplianceRating.unknown] when
  /// there has never been one.
  final ComplianceRating compliance;

  final String? truckType;
  final String? branch;
  final String? templateId;
  final String? templateName;
  final int templateItems;
  final DateTime? lastAuditDate;

  bool get hasTemplate => templateId != null && templateId!.isNotEmpty;
  bool get neverAudited => lastAuditDate == null;

  /// `Checked 4 days ago` · `Never checked`
  String get lastAuditLabel => lastAuditDate == null
      ? 'Never checked'
      : 'Checked ${relativePhrase(lastAuditDate!)}';

  factory VehicleRegisterRow.fromJson(Map<dynamic, dynamic> j) =>
      VehicleRegisterRow(
        truckId: _str(j['truck_id']),
        truckNo: _str(j['truck_no']),
        compliance: ComplianceRating.parse(j['compliance_status']),
        truckType: _strOrNull(j['truck_type']),
        branch: _strOrNull(j['branch']),
        templateId: _strOrNull(j['template_id']),
        templateName: _strOrNull(j['template_name']),
        templateItems: _int(j['template_items']),
        lastAuditDate: _date(j['last_audit_date']),
      );

  static List<VehicleRegisterRow> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(VehicleRegisterRow.fromJson)
        .where((v) => v.truckId.isNotEmpty)
        .toList();
  }

  /// Worst first, then the ones nobody has looked at, then by plate.
  static int compare(VehicleRegisterRow a, VehicleRegisterRow b) {
    final r = a.compliance.rank.compareTo(b.compliance.rank);
    if (r != 0) return r;
    return a.truckNo.compareTo(b.truckNo);
  }
}

/// What one driver handed to the next.
enum HandoverItemStatus {
  verified('verified', 'Verified'),
  missing('missing', 'Missing'),
  damaged('damaged', 'Damaged');

  const HandoverItemStatus(this.wire, this.label);

  final String wire;
  final String label;

  static HandoverItemStatus parse(Object? raw) {
    final s = raw?.toString();
    for (final v in HandoverItemStatus.values) {
      if (v.wire == s) return v;
    }
    return HandoverItemStatus.verified;
  }

  bool get isException => this != HandoverItemStatus.verified;
}

/// One line of a handover checklist.
///
/// A different shape from [AuditItem], and not an oversight:
/// `HandoverItemSchema` has no `item_id`, no `condition` and no `remarks`. The
/// two collections were written apart, and folding them into one Dart type
/// here would mean sending fields the handover schema drops on the floor.
class HandoverItem {
  const HandoverItem({
    required this.name,
    required this.expectedQty,
    required this.verifiedQty,
    required this.status,
  });

  final String name;
  final int expectedQty;
  final int verifiedQty;
  final HandoverItemStatus status;

  bool get isShort => verifiedQty < expectedQty;

  /// The same trap as [AuditItem.lies], in the handover's vocabulary:
  /// `missing_items_count` is built by filtering `status === 'missing'`, so a
  /// short line left on `verified` is signed off as complete.
  bool get lies => isShort && status == HandoverItemStatus.verified;

  /// Worth a second look on the detail screen: any status but verified, or a
  /// short count, even one the driver ticked as verified.
  bool get isException => status.isException || isShort;

  HandoverItem withVerifiedQty(int qty) {
    final next = qty < 0 ? 0 : qty;
    final wasAuto =
        status == HandoverItemStatus.verified ||
        status == HandoverItemStatus.missing;
    return HandoverItem(
      name: name,
      expectedQty: expectedQty,
      verifiedQty: next,
      status: !wasAuto
          ? status
          : next < expectedQty
          ? HandoverItemStatus.missing
          : HandoverItemStatus.verified,
    );
  }

  HandoverItem withStatus(HandoverItemStatus s) => HandoverItem(
    name: name,
    expectedQty: expectedQty,
    verifiedQty: verifiedQty,
    status: s,
  );

  factory HandoverItem.fromJson(Map<dynamic, dynamic> j) => HandoverItem(
    name: _str(j['item_name']),
    expectedQty: _int(j['expected_qty']),
    verifiedQty: _int(j['verified_qty']),
    status: HandoverItemStatus.parse(j['status']),
  );

  /// Seeded from whatever the lorry's template says should be aboard.
  factory HandoverItem.fromTemplateItem(TemplateItem t) => HandoverItem(
    name: t.name,
    expectedQty: t.standardQty,
    verifiedQty: t.standardQty,
    status: HandoverItemStatus.verified,
  );

  static List<HandoverItem> decodeList(Object? data) {
    if (data is! List) return const [];
    return data.whereType<Map>().map(HandoverItem.fromJson).toList();
  }

  Map<String, dynamic> toJson() => {
    'item_name': name,
    'expected_qty': expectedQty,
    'verified_qty': verifiedQty,
    'status': status.wire,
  };
}

/// A lorry changing hands, and the two signatures that close it.
class DriverHandover {
  const DriverHandover({
    required this.handoverId,
    required this.truckId,
    required this.truckNo,
    required this.status,
    required this.checklist,
    this.branch,
    this.outgoingDriverId,
    this.outgoingDriverName,
    this.incomingDriverId,
    this.incomingDriverName,
    this.handoverDate,
    this.location,
    this.missingItemsCount = 0,
    this.outgoingAckAt,
    this.incomingAckAt,
    this.notes,
  });

  final String handoverId;
  final String truckId;
  final String truckNo;

  /// `pending` → `outgoing_signed` → `acknowledged`.
  final String status;

  final List<HandoverItem> checklist;
  final String? branch;
  final String? outgoingDriverId;
  final String? outgoingDriverName;
  final String? incomingDriverId;
  final String? incomingDriverName;
  final DateTime? handoverDate;
  final String? location;
  final int missingItemsCount;
  final DateTime? outgoingAckAt;
  final DateTime? incomingAckAt;
  final String? notes;

  bool get outgoingSigned => outgoingAckAt != null;
  bool get incomingSigned => incomingAckAt != null;

  /// Fully signed handovers are immutable server-side, and a second
  /// `acknowledge` answers 409.
  bool get isClosed => status == 'acknowledged';

  String get outgoingLabel => outgoingDriverName?.trim().isNotEmpty == true
      ? outgoingDriverName!.trim()
      : 'Not recorded';

  String get incomingLabel => incomingDriverName?.trim().isNotEmpty == true
      ? incomingDriverName!.trim()
      : 'Not recorded';

  /// What the row says about where this handover has got to.
  String get statusLabel => switch (status) {
    'acknowledged' => 'Both signed',
    'outgoing_signed' => 'Waiting on the incoming driver',
    _ => 'Not signed',
  };

  factory DriverHandover.fromJson(Map<dynamic, dynamic> j) {
    final status = _str(j['status']);
    return DriverHandover(
      handoverId: _str(j['handover_id']),
      truckId: _str(j['truck_id']),
      truckNo: _str(j['truck_no']),
      status: status.isEmpty ? 'pending' : status,
      checklist: HandoverItem.decodeList(j['checklist']),
      branch: _strOrNull(j['branch']),
      outgoingDriverId: _strOrNull(j['outgoing_driver_id']),
      outgoingDriverName: _strOrNull(j['outgoing_driver_name']),
      incomingDriverId: _strOrNull(j['incoming_driver_id']),
      incomingDriverName: _strOrNull(j['incoming_driver_name']),
      handoverDate: _date(j['handover_date']),
      location: _strOrNull(j['location']),
      missingItemsCount: _int(j['missing_items_count']),
      outgoingAckAt: _date(j['outgoing_ack_at']),
      incomingAckAt: _date(j['incoming_ack_at']),
      notes: _strOrNull(j['notes']),
    );
  }

  static List<DriverHandover> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(DriverHandover.fromJson)
        .where((h) => h.handoverId.isNotEmpty)
        .toList();
  }
}

/// The figures behind `GET /inventory/dashboard`.
///
/// Two of them need reading carefully, and both are carried here as the server
/// sends them with the caveat alongside rather than silently corrected — the
/// web dashboard shows the same numbers, and an app that quietly disagreed
/// would be the harder bug to find.
class InventoryKpis {
  const InventoryKpis({
    this.totalVehicles = 0,
    this.auditedThisMonth = 0,
    this.compliancePct = 0,
    this.missingItemsCount = 0,
    this.damagedItemsCount = 0,
    this.pendingAudits = 0,
    this.openExceptions = 0,
  });

  /// Self-owned lorries. Hired lorries are not counted, here or anywhere else
  /// on this screen.
  final int totalVehicles;

  final int auditedThisMonth;

  /// **Compliant lorries over the whole fleet, not over the audited ones.**
  /// Ten lorries with two audited and both green reads 20%, not 100%. Shown
  /// beside [auditedThisMonth] for exactly that reason: the percentage alone
  /// looks like a fleet in trouble when it is a fleet nobody has walked round
  /// yet.
  final int compliancePct;

  /// Summed across the latest completed audit per lorry — counts of items, not
  /// of units. See [InventoryAudit.totalMissing].
  final int missingItemsCount;
  final int damagedItemsCount;

  /// `total_vehicles - audited_this_month`. The server's cadence assumption is
  /// monthly and it is not configurable.
  final int pendingAudits;

  final int openExceptions;

  /// Whether the percentage is worth showing at all. Under half the fleet
  /// audited, it describes coverage rather than condition.
  bool get pctIsMeaningful =>
      totalVehicles > 0 && auditedThisMonth * 2 >= totalVehicles;

  factory InventoryKpis.fromJson(Map<dynamic, dynamic> j) => InventoryKpis(
    totalVehicles: _int(j['total_vehicles']),
    auditedThisMonth: _int(j['audited_this_month']),
    compliancePct: _int(j['compliance_pct']),
    missingItemsCount: _int(j['missing_items_count']),
    damagedItemsCount: _int(j['damaged_items_count']),
    pendingAudits: _int(j['pending_audits']),
    openExceptions: _int(j['open_exceptions']),
  );
}

/// A lorry that keeps failing — flagged in two of its last three audits.
class RepeatDefaulter {
  const RepeatDefaulter({
    required this.truckId,
    required this.truckNo,
    required this.flaggedCount,
  });

  final String truckId;
  final String truckNo;
  final int flaggedCount;

  factory RepeatDefaulter.fromJson(Map<dynamic, dynamic> j) => RepeatDefaulter(
    truckId: _str(j['truck_id']),
    truckNo: _str(j['truck_no']),
    flaggedCount: _int(j['flagged_count']),
  );
}

/// An item name and how many lorries are short of it.
class MissingItemTally {
  const MissingItemTally({required this.name, required this.count});

  final String name;
  final int count;

  factory MissingItemTally.fromJson(Map<dynamic, dynamic> j) =>
      MissingItemTally(name: _str(j['name']), count: _int(j['count']));
}

class InventoryDashboard {
  const InventoryDashboard({
    required this.kpis,
    this.repeatDefaulters = const [],
    this.frequentlyMissing = const [],
  });

  final InventoryKpis kpis;
  final List<RepeatDefaulter> repeatDefaulters;
  final List<MissingItemTally> frequentlyMissing;

  factory InventoryDashboard.fromJson(Map<dynamic, dynamic> j) =>
      InventoryDashboard(
        kpis: j['kpis'] is Map
            ? InventoryKpis.fromJson(j['kpis'] as Map)
            : const InventoryKpis(),
        repeatDefaulters:
            (j['repeat_defaulters'] as List?)
                ?.whereType<Map>()
                .map(RepeatDefaulter.fromJson)
                .toList() ??
            const [],
        frequentlyMissing:
            (j['frequently_missing'] as List?)
                ?.whereType<Map>()
                .map(MissingItemTally.fromJson)
                .toList() ??
            const [],
      );
}
