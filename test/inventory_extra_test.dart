import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/inventory/inventory_controller.dart';
import 'package:awajahi/features/inventory/models/inventory.dart';
import 'package:awajahi/features/inventory/models/inventory_event.dart';
import 'package:awajahi/features/inventory/screens/inventory_extra_screens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-161 — inventory history and checklists, against inventoryController.

class FakeInventory implements InventoryRepository {
  final asked = <InventoryEventType?>[];
  final saved = <(Map<String, Object?>, String?)>[];

  @override
  Future<List<InventoryEvent>> history({
    String? truckId,
    InventoryEventType? type,
    int limit = 100,
  }) async {
    asked.add(type);
    return InventoryEvent.decodeAll([
      {
        'event_type': 'audit_completed',
        'truck_no': 'MH40AB1234',
        'actor_name': 'Ramesh',
        'occurred_at': '2026-10-17T08:00:00.000Z',
        'severity': 'red',
        'changes': {'missing': 2, 'damaged': 1, 'good': 14},
      },
      {
        'event_type': 'handover_created',
        'truck_no': 'MH40CD5678',
        'severity': 'orange',
        'changes': {
          'outgoing': 'Ramesh',
          'incoming': 'Suresh',
          'missing_count': 1,
        },
      },
      {'event_type': 'something_new', 'truck_no': 'X'},
    ]);
  }

  @override
  Future<void> saveTemplate(Map<String, Object?> body, {String? id}) async =>
      saved.add((body, id));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget app(FakeInventory inv, Widget home) => ProviderScope(
  overrides: [
    inventoryRepositoryProvider.overrideWithValue(inv),
    accessProvider.overrideWithValue(
      SessionAccess(
        permissions: Permissions.fromJson({
          '*': ['*'],
        }),
        isEntityLinked: false,
      ),
    ),
  ],
  child: MaterialApp(theme: buildAppTheme(Brightness.dark), home: home),
);

void main() {
  test(
    'events read what each kind records; unknown kinds are skipped',
    () async {
      final events = await FakeInventory().history();
      expect(events, hasLength(2));
      expect(events.first.detail, '2 missing · 1 damaged · 14 good');
      expect(events.first.severity, EventSeverity.bad);
      expect(events.last.detail, 'Ramesh → Suresh · 1 missing');
    },
  );

  test('a checklist body keeps item ids and orders the items', () {
    final b = templateBody(
      name: ' Standard kit ',
      items: const [
        TemplateItem(itemId: 'itm_1', name: 'Jack', standardQty: 1),
        TemplateItem(itemId: '', name: 'Tarpaulin', standardQty: 0),
      ],
    );
    expect(b['name'], 'Standard kit');
    expect(b['items'], [
      {
        'item_id': 'itm_1',
        'item_name': 'Jack',
        'standard_qty': 1,
        'sort_order': 0,
      },
      {'item_name': 'Tarpaulin', 'standard_qty': 1, 'sort_order': 1},
    ]);
  });

  testWidgets('history filters by kind', (tester) async {
    final inv = FakeInventory();
    await tester.pumpWidget(app(inv, const InventoryHistoryScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Check done · MH40AB1234'), findsOneWidget);
    await tester.tap(find.text('Handovers'));
    await tester.pumpAndSettle();
    expect(inv.asked, [null, InventoryEventType.handoverCreated]);
  });

  testWidgets('a new checklist saves its items', (tester) async {
    final inv = FakeInventory();
    await tester.pumpWidget(app(inv, const ChecklistEditor()));
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Standard kit',
    );
    await tester.tap(find.text('Add an item'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Item 1'), 'Jack');
    await tester.tap(find.text('Save checklist'));
    await tester.pumpAndSettle();
    final (body, id) = inv.saved.single;
    expect(id, isNull);
    expect((body['items'] as List).single, {
      'item_name': 'Jack',
      'standard_qty': 1,
      'sort_order': 0,
    });
  });
}
