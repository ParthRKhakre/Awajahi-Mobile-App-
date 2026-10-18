import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import 'models/dashboard.dart';

/// F-153 — `GET /dashboard/activity-logs`: everything recorded for the
/// company, newest first, by page.
///
/// The server filters by `entity` and by a `search` it turns straight into
/// a regular expression, unescaped (BE-33) — "(" in the box would be a 500
/// and ".*" would match everything. So the app escapes what is typed and the
/// search means what it says.
class ActivityPage {
  const ActivityPage({required this.items, required this.total});

  final List<ActivityItem> items;
  final int total;

  static ActivityPage fromJson(Map<dynamic, dynamic> res) {
    final data = res['data'];
    final total = res['total'];
    return ActivityPage(
      items: [
        if (data is List)
          for (final r in data)
            if (r is Map) ActivityItem.fromJson(r),
      ],
      total: total is num ? total.toInt() : int.tryParse('$total') ?? 0,
    );
  }
}

String escapeRegex(String s) =>
    s.replaceAllMapped(RegExp(r'[.*+?^${}()|[\]\\]'), (m) => '\\${m[0]}');

/// The web's filter list. Entities are matched whole and case-blind.
const activityEntities = <(String, String)>[
  ('', 'All'),
  ('invoice', 'Invoices'),
  ('trip', 'Trips'),
  ('expense', 'Expenses'),
  ('driver', 'Drivers'),
  ('truck', 'Lorries'),
  ('party', 'Parties'),
];

const activityPageSize = 20;

class ActivityLogRepository {
  ActivityLogRepository(this._api);

  final ApiClient _api;

  Future<ActivityPage> page({
    int page = 1,
    String search = '',
    String entity = '',
  }) async {
    final s = search.trim();
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/dashboard/activity-logs',
      query: {
        'page': page,
        'limit': activityPageSize,
        if (s.isNotEmpty) 'search': escapeRegex(s),
        if (entity.isNotEmpty) 'entity': entity,
      },
    );
    return ActivityPage.fromJson(res);
  }
}

final activityLogRepositoryProvider = Provider<ActivityLogRepository>(
  (ref) => ActivityLogRepository(ref.watch(apiClientProvider)),
);
