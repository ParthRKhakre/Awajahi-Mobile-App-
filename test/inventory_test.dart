import 'package:awajahi/features/inventory/models/inventory.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 11. These pin the wire contract of `/api/inventory/*` and the two
/// rules the app adds on top of it, both of which exist because the server's
/// compliance roll-up reads `condition` and never a quantity.

Map<String, Object?> templateItem({
  String id = 'itm_1',
  String name = 'Spare tyre',
  int qty = 2,
  int sort = 0,
}) => {
  'item_id': id,
  'item_name': name,
  'standard_qty': qty,
  'sort_order': sort,
};

Map<String, Object?> auditItem({
  String id = 'itm_1',
  String name = 'Spare tyre',
  int standard = 2,
  int actual = 2,
  String condition = 'good',
  int shortage = 0,
  String remarks = '',
}) => {
  'item_id': id,
  'item_name': name,
  'standard_qty': standard,
  'actual_qty': actual,
  'condition': condition,
  'shortage_qty': shortage,
  'remarks': remarks,
};

Map<String, Object?> vehicleRow({
  String id = 'trk_1',
  String no = 'MH12AB1234',
  String? templateId = 'tpl_1',
  String? templateName = 'Standard kit',
  int items = 6,
  String? lastAudit = '2026-09-20T06:30:00.000Z',
  String? compliance = 'green',
}) => {
  'truck_id': id,
  'truck_no': no,
  'truck_type': 'Trailer',
  'branch': '',
  'template_id': templateId,
  'template_name': templateName,
  'template_items': items,
  'last_audit_date': lastAudit,
  'compliance_status': compliance,
};

void main() {
  group('the short-but-good trap', () {
    // computeCompliance counts conditions and never looks at a quantity, so
    // this combination files the lorry green while recording a shortage.
    test('a short line left on good is flagged as a lie', () {
      final item = AuditItem.fromJson(
        auditItem(standard: 4, actual: 1, condition: 'good', shortage: 3),
      );

      expect(item.isShort, isTrue);
      expect(item.lies, isTrue);
      // And the server would agree it is fine, which is the whole problem.
      expect(item.isException, isFalse);
    });

    test('lowering the count moves a good line to missing on its own', () {
      final item = AuditItem.fromJson(auditItem(standard: 4, actual: 4));
      final short = item.withActualQty(1);

      expect(short.actualQty, 1);
      expect(short.condition, ItemCondition.missing);
      expect(short.lies, isFalse);
    });

    test('putting the count back returns an auto-flagged line to good', () {
      final restored = AuditItem.fromJson(auditItem(standard: 4, actual: 4))
          .withActualQty(1)
          .withActualQty(4);

      expect(restored.condition, ItemCondition.good);
      expect(restored.lies, isFalse);
    });

    test('a judgement the auditor made by hand survives a count change', () {
      // Damaged is about the state of the thing, not how many there are, so
      // counting two of two must not quietly overwrite it with good.
      final damaged = AuditItem.fromJson(
        auditItem(standard: 2, actual: 2, condition: 'damaged'),
      );

      expect(damaged.withActualQty(1).condition, ItemCondition.damaged);
      expect(damaged.withActualQty(2).condition, ItemCondition.damaged);
    });

    test('a negative count is floored at zero, never sent below it', () {
      // `actual_qty` has `min: 0` on the schema; a -1 is a 500, not a
      // validation message.
      expect(
        AuditItem.fromJson(auditItem()).withActualQty(-3).actualQty,
        0,
      );
    });

    test('the same rule holds for a handover line', () {
      final line = HandoverItem.fromJson({
        'item_name': 'Jack',
        'expected_qty': 1,
        'verified_qty': 0,
        'status': 'verified',
      });
      expect(line.lies, isTrue);

      final counted = HandoverItem.fromTemplateItem(
        TemplateItem.fromJson(templateItem(name: 'Jack', qty: 1)),
      ).withVerifiedQty(0);
      expect(counted.status, HandoverItemStatus.missing);
      expect(counted.lies, isFalse);
    });
  });

  group('what the app sends', () {
    test('shortage_qty is never sent — the server computes it', () {
      // A client value could only ever be the one that disagreed.
      final json = AuditItem.fromJson(
        auditItem(standard: 4, actual: 1, condition: 'missing', shortage: 3),
      ).toJson();

      expect(json.containsKey('shortage_qty'), isFalse);
      expect(json['condition'], 'missing');
      expect(json['actual_qty'], 1);
    });

    test('condition goes out as the wire value, not the label', () {
      expect(
        AuditItem.fromJson(
          auditItem(condition: 'needs_replacement'),
        ).toJson()['condition'],
        'needs_replacement',
      );
    });
  });

  group('decode', () {
    test('an unknown condition reads as good rather than throwing', () {
      expect(
        AuditItem.fromJson(auditItem(condition: 'chewed')).condition,
        ItemCondition.good,
      );
    });

    test('a null compliance status is unknown, never green', () {
      // A lorry nobody has walked round is not a compliant lorry, and the
      // register must not paint it as one.
      final never = VehicleRegisterRow.fromJson(
        vehicleRow(compliance: null, lastAudit: null),
      );

      expect(never.compliance, ComplianceRating.unknown);
      expect(never.neverAudited, isTrue);
      expect(never.lastAuditLabel, 'Never checked');
    });

    test('template items come back in their sort order', () {
      final items = TemplateItem.decodeList([
        templateItem(id: 'c', name: 'Chain', sort: 2),
        templateItem(id: 'a', name: 'Axe', sort: 0),
        templateItem(id: 'b', name: 'Bucket', sort: 1),
      ]);

      expect(items.map((i) => i.name), ['Axe', 'Bucket', 'Chain']);
    });

    test('a row with no truck_id is dropped', () {
      final rows = VehicleRegisterRow.decode([
        vehicleRow(),
        {'truck_no': 'MH12XX0000'},
      ]);
      expect(rows, hasLength(1));
    });

    test('prefill with no template is the ordinary empty state', () {
      // A lorry nobody has assigned a checklist to answers 200 with nulls,
      // not 404. The form branches on this rather than on an error.
      final p = AuditPrefill.fromJson({
        'success': true,
        'truck': {'truck_id': 'trk_9', 'truck_no': 'MH14CD5678'},
        'template': null,
        'prefill_items': [],
      });

      expect(p.truckNo, 'MH14CD5678');
      expect(p.hasTemplate, isFalse);
      expect(p.items, isEmpty);
    });

    test('prefill seeds every line as fully present', () {
      final p = AuditPrefill.fromJson({
        'truck': {'truck_id': 'trk_1', 'truck_no': 'MH12AB1234'},
        'template': {
          'template_id': 'tpl_1',
          'name': 'Standard kit',
          'items': [templateItem(qty: 2)],
        },
        'prefill_items': [auditItem(standard: 2, actual: 2)],
      });

      expect(p.hasTemplate, isTrue);
      expect(p.items.single.actualQty, 2);
      expect(p.items.single.condition, ItemCondition.good);
    });
  });

  group('totals', () {
    final audit = InventoryAudit.fromJson({
      'audit_id': 'aud_1',
      'truck_id': 'trk_1',
      'truck_no': 'MH12AB1234',
      'status': 'completed',
      'compliance_status': 'red',
      'audit_date': '2026-09-24T04:00:00.000Z',
      'total_missing': 1,
      'total_damaged': 1,
      'total_good': 1,
      'total_needs_replacement': 0,
      'items': [
        auditItem(id: 'a', standard: 4, actual: 1, condition: 'missing',
            shortage: 3),
        auditItem(id: 'b', standard: 1, actual: 1, condition: 'damaged'),
        auditItem(id: 'c', standard: 2, actual: 2),
      ],
    });

    test('the server totals count lines, not units', () {
      // Three tyres off one line is one missing *item*. Reporting the totals
      // as units is the misreading this pins.
      expect(audit.totalMissing, 1);
      expect(audit.exceptionCount, 2);
    });

    test('unitsShort is the figure the totals cannot give', () {
      // What an owner ordering replacements actually needs, and no server
      // field carries it.
      expect(audit.unitsShort, 3);
    });
  });

  group('sorting', () {
    test('worst first, never-audited last, then by plate', () {
      final rows =
          [
            VehicleRegisterRow.fromJson(
              vehicleRow(id: '1', no: 'AA', compliance: 'green'),
            ),
            VehicleRegisterRow.fromJson(
              vehicleRow(
                id: '2',
                no: 'BB',
                compliance: null,
                lastAudit: null,
              ),
            ),
            VehicleRegisterRow.fromJson(
              vehicleRow(id: '3', no: 'CC', compliance: 'red'),
            ),
            VehicleRegisterRow.fromJson(
              vehicleRow(id: '4', no: 'DD', compliance: 'orange'),
            ),
          ]..sort(VehicleRegisterRow.compare);

      expect(rows.map((r) => r.truckNo), ['CC', 'DD', 'AA', 'BB']);
    });
  });

  group('handover', () {
    Map<String, Object?> handover({
      String status = 'pending',
      String? outgoingAck,
      String? incomingAck,
      int missing = 0,
    }) => {
      'handover_id': 'hov_1',
      'truck_id': 'trk_1',
      'truck_no': 'MH12AB1234',
      'status': status,
      'outgoing_driver_name': 'Ravi',
      'incoming_driver_name': 'Imran',
      'handover_date': '2026-09-25T09:00:00.000Z',
      'missing_items_count': missing,
      'outgoing_ack_at': outgoingAck,
      'incoming_ack_at': incomingAck,
      'checklist': [
        {
          'item_name': 'Jack',
          'expected_qty': 1,
          'verified_qty': 1,
          'status': 'verified',
        },
      ],
    };

    test('the three statuses read as the stage they are', () {
      expect(
        DriverHandover.fromJson(handover()).statusLabel,
        'Not signed',
      );
      expect(
        DriverHandover.fromJson(
          handover(status: 'outgoing_signed', outgoingAck: '2026-09-25T09:05:00Z'),
        ).statusLabel,
        'Waiting on the incoming driver',
      );

      final closed = DriverHandover.fromJson(
        handover(
          status: 'acknowledged',
          outgoingAck: '2026-09-25T09:05:00Z',
          incomingAck: '2026-09-25T09:06:00Z',
        ),
      );
      expect(closed.statusLabel, 'Both signed');
      expect(closed.isClosed, isTrue);
      expect(closed.outgoingSigned, isTrue);
      expect(closed.incomingSigned, isTrue);
    });

    test('a driver with no name falls back rather than rendering blank', () {
      final h = DriverHandover.fromJson({
        'handover_id': 'hov_2',
        'truck_id': 'trk_1',
        'truck_no': 'MH12AB1234',
        'status': 'pending',
        'checklist': [],
      });

      expect(h.outgoingLabel, 'Not recorded');
      expect(h.incomingLabel, 'Not recorded');
    });
  });

  group('dashboard', () {
    InventoryKpis kpis({int total = 10, int audited = 2, int pct = 20}) =>
        InventoryKpis.fromJson({
          'total_vehicles': total,
          'audited_this_month': audited,
          'compliance_pct': pct,
          'missing_items_count': 3,
          'damaged_items_count': 1,
          'pending_audits': total - audited,
          'open_exceptions': 2,
        });

    test('compliance_pct is coverage until most of the fleet is audited', () {
      // The server divides compliant lorries by the WHOLE fleet, so two green
      // lorries out of ten audited reads 20% — which looks like a fleet in
      // trouble and is really a fleet nobody has walked round.
      expect(kpis().pctIsMeaningful, isFalse);
      expect(kpis(total: 10, audited: 6, pct: 60).pctIsMeaningful, isTrue);
    });

    test('an empty fleet never claims a meaningful percentage', () {
      expect(kpis(total: 0, audited: 0, pct: 0).pctIsMeaningful, isFalse);
    });

    test('the dashboard decodes its lists, not just its counts', () {
      final d = InventoryDashboard.fromJson({
        'kpis': {'total_vehicles': 4, 'audited_this_month': 4},
        'repeat_defaulters': [
          {'truck_id': 't1', 'truck_no': 'MH12AB1234', 'flagged_count': 3},
        ],
        'frequently_missing': [
          {'name': 'Spare tyre', 'count': 5},
        ],
      });

      expect(d.kpis.totalVehicles, 4);
      expect(d.repeatDefaulters.single.truckNo, 'MH12AB1234');
      expect(d.frequentlyMissing.single.count, 5);
    });

    test('a dashboard with no kpis object decodes to zeroes', () {
      final d = InventoryDashboard.fromJson({'success': true});
      expect(d.kpis.totalVehicles, 0);
      expect(d.repeatDefaulters, isEmpty);
    });
  });
}
