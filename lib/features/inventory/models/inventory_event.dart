import 'inventory.dart';

/// F-161 — one entry of `GET /inventory/history`: the append-only
/// InventoryEventLog of every check, handover and checklist change.
enum InventoryEventType {
  auditCompleted('audit_completed', 'Check done'),
  auditDrafted('audit_drafted', 'Check started'),
  auditDeleted('audit_deleted', 'Check deleted'),
  handoverCreated('handover_created', 'Handed over'),
  handoverAcknowledged('handover_acknowledged', 'Handover accepted'),
  templateAssigned('template_assigned', 'Checklist set');

  const InventoryEventType(this.wire, this.label);

  final String wire;
  final String label;

  static InventoryEventType? from(Object? v) {
    for (final t in values) {
      if (t.wire == v?.toString()) return t;
    }
    return null;
  }
}

enum EventSeverity { good, warning, bad, info }

class InventoryEvent {
  const InventoryEvent({
    required this.type,
    required this.truckNo,
    required this.severity,
    this.actor = '',
    this.at,
    this.changes = const {},
  });

  final InventoryEventType type;
  final String truckNo;
  final EventSeverity severity;
  final String actor;
  final DateTime? at;
  final Map<String, Object?> changes;

  int _n(String k) => (changes[k] as num?)?.toInt() ?? 0;

  /// One line saying what happened, from what each event records.
  String get detail {
    switch (type) {
      case InventoryEventType.auditCompleted:
      case InventoryEventType.auditDrafted:
        final parts = [
          if (_n('missing') > 0) '${_n('missing')} missing',
          if (_n('damaged') > 0) '${_n('damaged')} damaged',
          if (_n('needs_replacement') > 0)
            '${_n('needs_replacement')} to replace',
          if (_n('good') > 0) '${_n('good')} good',
        ];
        return parts.isEmpty ? '' : parts.join(' · ');
      case InventoryEventType.handoverCreated:
        final from = changes['outgoing']?.toString() ?? '';
        final to = changes['incoming']?.toString() ?? '';
        return [
          if (from.isNotEmpty || to.isNotEmpty)
            '${from.isEmpty ? '?' : from} → ${to.isEmpty ? '?' : to}',
          if (_n('missing_count') > 0) '${_n('missing_count')} missing',
        ].join(' · ');
      case InventoryEventType.auditDeleted:
      case InventoryEventType.handoverAcknowledged:
      case InventoryEventType.templateAssigned:
        return '';
    }
  }

  static InventoryEvent? fromJson(Object? j) {
    if (j is! Map) return null;
    final type = InventoryEventType.from(j['event_type']);
    if (type == null) return null;
    final c = j['changes'];
    return InventoryEvent(
      type: type,
      truckNo: j['truck_no']?.toString() ?? '',
      actor: j['actor_name']?.toString() ?? '',
      at: DateTime.tryParse(j['occurred_at']?.toString() ?? ''),
      severity: switch (j['severity']?.toString()) {
        'green' => EventSeverity.good,
        'orange' => EventSeverity.warning,
        'red' => EventSeverity.bad,
        _ => EventSeverity.info,
      },
      changes: c is Map
          ? {for (final e in c.entries) e.key.toString(): e.value}
          : const {},
    );
  }

  static List<InventoryEvent> decodeAll(Object? data) => [
    if (data is List)
      for (final e in data) ?fromJson(e),
  ];
}

/// The body `POST`/`PUT /inventory/templates` take. Item ids are kept so an
/// edit does not orphan the checks already made against them.
Map<String, Object?> templateBody({
  required String name,
  String? vehicleType,
  String? description,
  required List<TemplateItem> items,
}) => {
  'name': name.trim(),
  'vehicle_type': ?vehicleType,
  'description': ?description,
  'items': [
    for (var i = 0; i < items.length; i++)
      {
        if (items[i].itemId.isNotEmpty) 'item_id': items[i].itemId,
        'item_name': items[i].name.trim(),
        'standard_qty': items[i].standardQty < 1 ? 1 : items[i].standardQty,
        'sort_order': i,
      },
  ],
};
