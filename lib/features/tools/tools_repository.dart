import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import 'emi.dart';

/// F-155 — the web's Tools: tolls for a route and today's fuel prices.

/// The web's four lorry sizes, and what the server maps each to.
enum Axles {
  two('2-axle', '2 axles', 7),
  three('3-axle', '3 axles', 5),
  four('4-axle', '4–6 axles', 4),
  multi('multi-axle', '7+ axles (MAV)', 3);

  const Axles(this.wire, this.label, this.kmPerLitre);

  final String wire;
  final String label;

  /// The server's own default mileage for the class — only a starting
  /// value for the box, which the owner should change to the lorry's real
  /// figure.
  final num kmPerLitre;
}

/// `GET /tools/calculate-toll`.
class TollQuote {
  const TollQuote({
    required this.tolls,
    required this.distanceKm,
    this.minutes,
    this.plazas = const [],
  });

  final Money tolls;
  final int distanceKm;
  final int? minutes;

  /// The first five plazas by name; the server sends no more.
  final List<String> plazas;

  /// "13 h 20 min".
  String? get duration {
    final m = minutes;
    if (m == null) return null;
    final h = m ~/ 60;
    return h == 0 ? '$m min' : '$h h ${m % 60} min';
  }

  /// The diesel for the run at the lorry's own mileage and price. The
  /// server's `fuel_cost` assumes ₹94 a litre and a mileage per axle class,
  /// whatever the lorry or the day, so it is not shown.
  Money? diesel({required num kmPerLitre, required Money pricePerLitre}) {
    if (kmPerLitre <= 0 || pricePerLitre.paise <= 0) return null;
    return Money.fromPaise(
      (distanceKm / kmPerLitre * pricePerLitre.paise).round(),
    );
  }

  static TollQuote fromJson(Object? data) {
    final d = data is Map ? data : const {};
    final dur = RegExp(r'(\d+)').firstMatch(d['duration']?.toString() ?? '');
    return TollQuote(
      tolls: Money.from(d['total_cost'] ?? 0),
      distanceKm: (d['distance_km'] as num?)?.round() ?? 0,
      minutes: dur == null ? null : int.parse(dur.group(1)!),
      plazas: [
        if (d['plazas'] case final List list)
          for (final p in list)
            if (p.toString().trim().isNotEmpty) p.toString().trim(),
      ],
    );
  }
}

/// `GET /tools/fuel-prices`.
///
/// The endpoint never fails: when the price service is down or does not
/// know the place, it answers with numbers made up from the place's name
/// (`source: 'fallback'`), and CNG is made up every time (BE-35). So a
/// price here is only a price when [live] — the app shows no number
/// otherwise, and never shows CNG.
class FuelPrice {
  const FuelPrice({
    required this.place,
    required this.live,
    this.diesel,
    this.petrol,
  });

  final String place;
  final bool live;
  final Money? diesel;
  final Money? petrol;

  static FuelPrice fromJson(Object? data, String place) {
    final d = data is Map ? data : const {};
    final live = d['source'] == 'indian_api';
    Money? m(Object? v) => live && v is num && v > 0 ? Money.from(v) : null;
    return FuelPrice(
      place: place,
      live: live,
      diesel: m(d['diesel']),
      petrol: m(d['petrol']),
    );
  }
}

class ToolsRepository {
  ToolsRepository(this._api);

  final ApiClient _api;

  Future<TollQuote> toll({
    required String from,
    required String to,
    required Axles axles,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/tools/calculate-toll',
      query: {'origin': from, 'destination': to, 'vehicleType': axles.wire},
    );
    return TollQuote.fromJson(res['data']);
  }

  /// Today's price for a "City, State" label: the city first, then its
  /// state when the city is not one the price service lists.
  Future<FuelPrice> fuel(String label) async {
    final parts = label.split(',').map((s) => s.trim()).toList();
    final city = parts.first;
    final state = parts.length > 1 ? parts.last : null;

    Future<FuelPrice> ask(String type, String place) async {
      final res = await _api.get<Map<dynamic, dynamic>>(
        '/tools/fuel-prices',
        query: {'type': type, type: place},
      );
      return FuelPrice.fromJson(res['data'], place);
    }

    final byCity = await ask('city', city);
    if (byCity.live || state == null) return byCity;
    final byState = await ask('state', state);
    return byState.live ? byState : byCity;
  }

  // ── F-156: saved EMI calculations ───────────────────────────────────

  Future<List<SavedLoan>> savedLoans() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/calculations');
    return SavedLoan.decodeAll(res['data']);
  }

  Future<void> saveLoan(
    Map<String, Object?> body, {
    required String idempotencyKey,
  }) => _api.post<dynamic>(
    '/calculations',
    body: body,
    idempotencyKey: idempotencyKey,
  );

  /// Several quotes saved together, in one transaction on the server.
  Future<void> saveComparison(
    List<Map<String, Object?>> quotes, {
    required String idempotencyKey,
  }) => _api.post<dynamic>(
    '/calculations/comparisons',
    body: {'quotes': quotes},
    idempotencyKey: idempotencyKey,
  );

  /// [cascade] removes every quote of the comparison [id] belongs to.
  Future<void> deleteLoan(String id, {bool cascade = false}) =>
      _api.delete<dynamic>(
        '/calculations/${Uri.encodeComponent(id)}?cascade=$cascade',
      );
}

final toolsRepositoryProvider = Provider<ToolsRepository>(
  (ref) => ToolsRepository(ref.watch(apiClientProvider)),
);
