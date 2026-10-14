/// FleetEdge telematics for one lorry, as `GET /fleet-edge/trucks/:truckNo`
/// answers it: the latest reading (gauges merged from the last few packets,
/// so a periodic efficiency packet does not blank the fuel level), and the
/// lorry's active trip with how far along it is.
///
/// Every field is nullable. Devices report different subsets, and a lorry
/// with no device at all comes back with a null `latest`.
class Telemetry {
  const Telemetry({
    this.at,
    this.speedKmh,
    this.ignitionOn,
    this.fuelPercent,
    this.fuelLitres,
    this.defPercent,
    this.odometerKm,
    this.batteryVolts,
    this.lat,
    this.lng,
    this.trip,
  });

  /// When the reading was taken, or received if the device sent no time.
  final DateTime? at;
  final num? speedKmh;
  final bool? ignitionOn;
  final num? fuelPercent;
  final num? fuelLitres;

  /// AdBlue. A lorry that runs dry is derated to a crawl, so this sits next
  /// to fuel rather than in a details list.
  final num? defPercent;
  final num? odometerKm;
  final num? batteryVolts;
  final double? lat;
  final double? lng;
  final TelemetryTrip? trip;

  bool get hasReading => at != null;
  bool get hasPosition => lat != null && lng != null && !(lat == 0 && lng == 0);

  /// Moving if the device says so: ignition on and some speed.
  bool get moving => (ignitionOn ?? false) && (speedKmh ?? 0) > 2;

  static num? _n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

  static DateTime? _d(Object? v) {
    final s = v?.toString();
    return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
  }

  static Telemetry? fromJson(Object? data) {
    if (data is! Map) return null;
    final l = data['latest'];
    final trip = TelemetryTrip.fromJson(data['current_trip']);
    if (l is! Map) return trip == null ? null : Telemetry(trip: trip);

    // The web's rule: the device's own percentage if it sends one, else the
    // level over the tank's capacity.
    final level = _n(l['primaryFuelLevel']);
    final cap = _n(l['primaryFuelTankCapacity']);
    final pct =
        _n(l['fuelLevelPercent']) ??
        ((level != null && cap != null && cap > 0)
            ? (level / cap * 100).round()
            : null);
    final ign = l['ignitionOn'];

    return Telemetry(
      at: _d(l['eventDateTime']) ?? _d(l['receivedAt']),
      speedKmh: _n(l['speed']),
      ignitionOn: ign is bool ? ign : null,
      fuelPercent: pct,
      fuelLitres: level,
      defPercent: _n(l['defLevel']),
      odometerKm: _n(l['odometer']),
      batteryVolts: _n(l['vehicleBatteryVoltage']),
      lat: _n(l['gpsLatitude'])?.toDouble(),
      lng: _n(l['gpsLongitude'])?.toDouble(),
      trip: trip,
    );
  }
}

class TelemetryTrip {
  const TelemetryTrip({
    required this.tripId,
    required this.number,
    required this.origin,
    required this.destination,
    this.coveredKm,
    this.totalKm,
    this.percent,
  });

  final String tripId;
  final String number;
  final String origin;
  final String destination;
  final num? coveredKm;
  final num? totalKm;

  /// Null when the trip has no planned distance; the server sends 0 then,
  /// which would draw an empty bar on a lorry halfway there.
  final num? percent;

  static TelemetryTrip? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['trip_id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final total = Telemetry._n(j['total_distance_km']);
    return TelemetryTrip(
      tripId: id,
      number: j['trip_number']?.toString() ?? id,
      origin: j['origin']?.toString() ?? '',
      destination: j['destination']?.toString() ?? '',
      coveredKm: Telemetry._n(j['distance_covered_km']),
      totalKm: total,
      percent: (total ?? 0) > 0 ? Telemetry._n(j['progress_percent']) : null,
    );
  }
}

/// Today's driving for one lorry, from `/daily-stats`.
class DailyStats {
  const DailyStats({
    required this.km,
    required this.hours,
    required this.fuelLitres,
    required this.kmpl,
    required this.idleMins,
    required this.refillLitres,
    required this.theftLitres,
    required this.harshEvents,
  });

  final num km;
  final num hours;
  final num fuelLitres;

  /// Zero when the server had too little to go on, or a figure over 30 km/l
  /// that it threw out as sensor noise.
  final num kmpl;
  final num idleMins;
  final num refillLitres;

  /// Fuel that left the tank while the lorry stood with its engine off. The
  /// server's word, not a verdict, but the one number an owner looks for.
  final num theftLitres;

  /// Harsh acceleration, harsh braking and rash turns, together.
  final num harshEvents;

  bool get isEmpty => km == 0 && hours == 0 && fuelLitres == 0;

  static DailyStats? fromJson(Object? j) {
    if (j is! Map) return null;
    num n(String k) => Telemetry._n(j[k]) ?? 0;
    return DailyStats(
      km: n('running_kms'),
      hours: n('running_hrs'),
      fuelLitres: n('fuel_consumed'),
      kmpl: n('mileage'),
      idleMins: n('idling_mins'),
      refillLitres: n('diesel_refill'),
      theftLitres: n('diesel_theft'),
      harshEvents: n('harsh_acc') + n('harsh_break') + n('rash_turns'),
    );
  }
}

/// One fill-up logged by hand: `TruckMileageLog`.
class MileageLog {
  const MileageLog({
    required this.id,
    required this.date,
    required this.odometerKm,
    required this.litres,
    this.kmpl,
  });

  final String id;
  final DateTime date;
  final num odometerKm;
  final num litres;

  /// Null on the first log, or when the odometer went backwards.
  final num? kmpl;

  static List<MileageLog> decodeAll(Object? data) {
    if (data is! List) return const [];
    final out = <MileageLog>[];
    for (final r in data) {
      if (r is! Map) continue;
      final date = Telemetry._d(r['date']);
      final odo = Telemetry._n(r['odometer_reading']);
      final litres = Telemetry._n(r['litres']);
      if (date == null || odo == null || litres == null) continue;
      out.add(
        MileageLog(
          id: r['log_id']?.toString() ?? '',
          date: date,
          odometerKm: odo,
          litres: litres,
          kmpl: Telemetry._n(r['computed_kmpl']),
        ),
      );
    }
    out.sort((a, b) => b.date.compareTo(a.date));
    return out;
  }
}
