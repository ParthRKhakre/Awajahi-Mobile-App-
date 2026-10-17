import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/capture/expense_heads.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // As GET /expenses/categories and GET /expenses/subcategories answer.
  final heads = ExpenseHeads.fromJson(
    categories: ['Workshop', 'trip', ' ', 'Workshop'],
    heads: [
      {'name': 'Adblue', 'parent_category': 'trip'},
      {'name': 'Toll', 'parent_category': 'trip'},
      {'name': 'Welding', 'parent_category': 'Workshop'},
      {'name': '', 'parent_category': 'truck'},
    ],
  );

  group('ExpenseHeads', () {
    test('company categories, without blanks, repeats or built-in ones', () {
      expect(heads.categories, ['Workshop']);
    });

    test('built-in heads first, then the company own, no repeats', () {
      final trip = heads.headsFor('trip');
      expect(trip.first, 'Diesel / Fuel');
      expect(trip.last, 'Adblue');
      expect(trip.where((h) => h == 'Toll').length, 1);
      expect(heads.isCompanyHead('trip', 'Adblue'), isTrue);
      expect(heads.isCompanyHead('trip', 'Diesel / Fuel'), isFalse);
    });

    test('a company category offers its heads and General', () {
      expect(heads.headsFor('Workshop'), ['Welding', 'General']);
      expect(ExpenseHeads.empty.headsFor('Somewhere'), ['General']);
    });

    test('round-trips through the cache', () {
      final again = ExpenseHeads.fromCache(heads.toJson());
      expect(again.categories, heads.categories);
      expect(again.heads, heads.heads);
    });

    test('nothing cached reads as empty', () {
      expect(ExpenseHeads.fromCache(null).categories, isEmpty);
    });
  });

  group('an expense under a company category', () {
    final draft = const ExpenseDraft(category: ExpenseCategory.trip).copyWith(
      customCategory: 'Workshop',
      subCategory: 'Welding',
      amount: Money.fromRupees(1200),
    );

    test('goes up with the category name and no trip, lorry or driver', () {
      final body = draft.toJson();
      expect(body['category'], 'Workshop');
      expect(body['sub_category'], 'Welding');
      expect(body.containsKey('trip_id'), isFalse);
      expect(draft.needsLink, isFalse);
      expect(draft.canSubmit, isTrue);
      expect(draft.outboxLabel, 'Welding ₹1,200');
    });

    test('picking a built-in category again clears it', () {
      final back = draft.copyWith(
        category: ExpenseCategory.truck,
        clearCustomCategory: true,
      );
      expect(back.categoryWire, 'truck');
      expect(back.needsLink, isTrue);
      expect(back.toJson().containsKey('truck_id'), isTrue);
    });
  });
}
