import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import 'models/expense_draft.dart';

/// F-140 — the company's own expense heads, on top of the built-in ones.
///
/// Two lists on the server, both added from the web's expense form:
/// - `GET /expenses/categories` — extra top-level categories, plain strings
///   kept on the owner's account (`user.custom_categories`);
/// - `GET /expenses/subcategories` — extra heads under any category,
///   `{name, parent_category}` rows (`UserExpenseType`).
class ExpenseHeads {
  const ExpenseHeads({this.categories = const [], this.heads = const {}});

  static const empty = ExpenseHeads();

  /// Company categories, minus any that repeat a built-in one.
  final List<String> categories;

  /// Company heads by the category wire they sit under.
  final Map<String, List<String>> heads;

  static ExpenseHeads fromJson({Object? categories, Object? heads}) {
    final builtIn = {for (final c in ExpenseCategory.values) c.wire};
    final cats = <String>[];
    if (categories is List) {
      for (final c in categories) {
        final s = c?.toString().trim() ?? '';
        if (s.isNotEmpty && !builtIn.contains(s) && !cats.contains(s)) {
          cats.add(s);
        }
      }
    }
    final byParent = <String, List<String>>{};
    if (heads is List) {
      for (final h in heads.whereType<Map>()) {
        final parent = h['parent_category']?.toString().trim() ?? '';
        final name = h['name']?.toString().trim() ?? '';
        if (parent.isEmpty || name.isEmpty) continue;
        final list = byParent[parent] ??= [];
        if (!list.contains(name)) list.add(name);
      }
    }
    return ExpenseHeads(categories: cats, heads: byParent);
  }

  Map<String, dynamic> toJson() => {
    'categories': categories,
    'heads': [
      for (final e in heads.entries)
        for (final n in e.value) {'parent_category': e.key, 'name': n},
    ],
  };

  static ExpenseHeads fromCache(Object? j) => j is Map
      ? fromJson(categories: j['categories'], heads: j['heads'])
      : empty;

  /// Every head offered for [categoryWire]: the built-in ones first, in the
  /// order the web lists them, then the company's, without repeats.
  ///
  /// A company category has no built-in heads; the web offers "General" for
  /// it, so the list is never empty.
  List<String> headsFor(String categoryWire) {
    ExpenseCategory? base;
    for (final c in ExpenseCategory.values) {
      if (c.wire == categoryWire) base = c;
    }
    final out = <String>[...?base?.subCategories];
    for (final h in heads[categoryWire] ?? const <String>[]) {
      if (!out.contains(h)) out.add(h);
    }
    if (base == null && !out.contains('General')) out.add('General');
    return out;
  }

  /// Whether [name] is one of the company's own heads under [categoryWire]
  /// (rather than built in), for the "yours" mark in the picker.
  bool isCompanyHead(String categoryWire, String name) =>
      heads[categoryWire]?.contains(name) ?? false;
}

class ExpenseHeadsRepository {
  ExpenseHeadsRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'expense:heads';

  Future<ExpenseHeads?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    return row == null ? null : ExpenseHeads.fromCache(row.data);
  }

  /// Both lists, gated on `expenses:read`; cached so the expense form, which
  /// is used where there is no signal, still offers them.
  Future<ExpenseHeads> fetch() async {
    final results = await Future.wait([
      _api.get<Map<dynamic, dynamic>>('/expenses/categories'),
      _api.get<Map<dynamic, dynamic>>('/expenses/subcategories'),
    ]);
    final heads = ExpenseHeads.fromJson(
      categories: results[0]['data'],
      heads: results[1]['data'],
    );
    await _db.writeCache(cacheKey, _tenantId, heads.toJson());
    return heads;
  }

  /// `POST /expenses/subcategories`, gated on `expenses:create`. An upsert on
  /// the server, so saving one that exists is harmless.
  Future<void> addHead(String categoryWire, String name) async {
    await _api.post<dynamic>(
      '/expenses/subcategories',
      body: {'category': categoryWire, 'sub_category': name.trim()},
    );
    await _db.evictCache(cacheKey, _tenantId);
  }
}

final expenseHeadsRepositoryProvider = Provider<ExpenseHeadsRepository>((ref) {
  return ExpenseHeadsRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

/// The server's lists when it answers, the cached ones when it does not, and
/// the built-in heads alone when neither is there. Never an error: the
/// expense form must open at a fuel stop with no signal.
final expenseHeadsProvider = FutureProvider.autoDispose<ExpenseHeads>((
  ref,
) async {
  final repo = ref.watch(expenseHeadsRepositoryProvider);
  try {
    return await repo.fetch();
  } catch (_) {
    return await repo.readCache() ?? ExpenseHeads.empty;
  }
});
