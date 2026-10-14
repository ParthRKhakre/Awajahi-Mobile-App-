import '../../../core/money/money.dart';
import '../../auth/session.dart';

/// Phase 7 — Contacts & Fleet. Board 21.

/// Which side a positive balance falls on.
///
/// This is the whole reason these four lists are not one generic list.
/// `Party.balance` is computed as what the customer still owes, so positive
/// means **they owe us**. `Driver.current_balance` carries the opposite
/// convention — its own model comments it as "Positive = we owe, Negative =
/// driver owes". Rendering both as "Balance ₹5,000" in the same colour would
/// be actively misleading, so the direction travels with the number.
enum BalanceMeaning {
  /// Positive means money is owed to us.
  owedToUs,

  /// Positive means we owe them.
  owedByUs,

  /// The record carries no balance at all.
  none,
}

enum ContactKind {
  customers(
    'customers',
    'Customers',
    '/parties',
    Res.parties,
    BalanceMeaning.owedToUs,
  ),
  suppliers(
    'suppliers',
    'Suppliers',
    '/suppliers',
    Res.suppliers,
    BalanceMeaning.owedByUs,
  ),
  drivers(
    'drivers',
    'Drivers',
    '/drivers',
    Res.drivers,
    BalanceMeaning.owedByUs,
  ),
  lorries('lorries', 'Lorries', '/trucks', Res.trucks, BalanceMeaning.none);

  const ContactKind(
    this.key,
    this.label,
    this.path,
    this.resource,
    this.balanceMeaning,
  );

  final String key;
  final String label;
  final String path;

  /// The RBAC resource this list is. One screen, four resources — a role that
  /// may read customers has said nothing about whether it may read drivers,
  /// and the four endpoints are gated separately on the server.
  final String resource;
  final BalanceMeaning balanceMeaning;

  /// Resolves the `?kind=` deep link Home uses to open straight onto one
  /// list. An unknown value falls back to Customers rather than throwing —
  /// a stale link is not worth a crash.
  static ContactKind fromKey(String? key) {
    for (final k in ContactKind.values) {
      if (k.key == key) return k;
    }
    return ContactKind.customers;
  }

  /// The singular, for empty states and headings.
  String get one => switch (this) {
    ContactKind.customers => 'customer',
    ContactKind.suppliers => 'supplier',
    ContactKind.drivers => 'driver',
    ContactKind.lorries => 'lorry',
  };
}

/// Where a driver is right now, as the fleet sees it: `Driver
/// .availability_status`, new on the web. Separate from `status` (active,
/// inactive, blacklisted), which is about whether they work here at all.
enum DriverAvailability {
  onboard('onboard', 'On a lorry'),
  bench('bench', 'On the bench'),
  offboard('offboard', 'Off duty');

  const DriverAvailability(this.wire, this.label);

  final String wire;
  final String label;

  /// Null for a driver saved before the field existed. The server defaults it
  /// to onboard, but a missing value is not a claim the app should make.
  static DriverAvailability? from(Object? raw) {
    for (final a in values) {
      if (a.wire == raw) return a;
    }
    return null;
  }
}

class Contact {
  const Contact({
    required this.id,
    required this.name,
    required this.kind,
    this.subtitle,
    this.phone,
    this.balance,
    this.tripCount,
    this.inactive = false,
    this.availability,
    this.raw = const {},
  });

  final String id;
  final String name;
  final ContactKind kind;

  /// The second line — a plate's model, a driver's supplier, a customer's
  /// trip count.
  final String? subtitle;

  final String? phone;

  /// Null when this kind carries no balance. Zero is a real answer and is
  /// shown as settled.
  final Money? balance;

  final int? tripCount;
  final bool inactive;

  /// Drivers only.
  final DriverAvailability? availability;

  /// The row exactly as the list sent it. The detail screen opens on this,
  /// offline included, and the edit form fills from it.
  final Map<dynamic, dynamic> raw;

  /// What the server's single-record routes take. A lorry is addressed by its
  /// plate, everything else by its business id.
  String get routeId => id;

  bool get hasBalance => balance != null && balance!.paise != 0;

  /// What the figure actually means, once the sign and the kind are both
  /// taken into account.
  ///
  /// A negative driver balance means the driver owes *us*, which flips the
  /// label rather than just the colour.
  ({String label, bool weOwe})? get balanceReading {
    final b = balance;
    if (b == null || kind.balanceMeaning == BalanceMeaning.none) return null;
    if (b.paise == 0) return (label: 'Settled', weOwe: false);

    final positiveMeansWeOwe = kind.balanceMeaning == BalanceMeaning.owedByUs;
    final weOwe = b.paise > 0 ? positiveMeansWeOwe : !positiveMeansWeOwe;
    return (label: weOwe ? 'You owe' : 'Owes you', weOwe: weOwe);
  }

  /// Always shown without a sign — the label carries the direction, so a
  /// minus sign on top of it would read as a double negative.
  Money get balanceMagnitude => Money.fromPaise((balance?.paise ?? 0).abs());

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  static List<Contact> decode(Object? data, ContactKind kind) {
    if (data is! List) return const [];
    final out = <Contact>[];
    for (final row in data) {
      if (row is! Map) continue;
      final c = Contact.fromJson(row, kind);
      if (c.id.isNotEmpty && c.name.isNotEmpty) out.add(c);
    }
    // Worst first for the two kinds where a balance means something owed,
    // alphabetical for the rest — a lorry list has no natural urgency.
    if (kind.balanceMeaning == BalanceMeaning.none) {
      out.sort((a, b) => a.name.compareTo(b.name));
    } else {
      out.sort((a, b) {
        final byBalance = (b.balance?.paise.abs() ?? 0).compareTo(
          a.balance?.paise.abs() ?? 0,
        );
        return byBalance != 0 ? byBalance : a.name.compareTo(b.name);
      });
    }
    return out;
  }

  factory Contact.fromJson(Map<dynamic, dynamic> j, ContactKind kind) {
    switch (kind) {
      case ContactKind.customers:
        final trips = (j['trip_count'] as num?)?.toInt();
        return Contact(
          id: _str(j['party_id']) ?? _str(j['_id']) ?? '',
          name: _str(j['name']) ?? '',
          kind: kind,
          // Party stores `contact_number`; nothing on the list route renames
          // it to `phone`, so reading only `phone` showed no number for any
          // customer.
          phone: _str(j['phone']) ?? _str(j['contact_number']),
          balance: Money.from(j['balance']),
          tripCount: trips,
          raw: j,
          subtitle: trips == null
              ? null
              : '$trips ${trips == 1 ? 'trip' : 'trips'}',
        );

      case ContactKind.suppliers:
        return Contact(
          id: _str(j['supplier_id']) ?? _str(j['_id']) ?? '',
          name: _str(j['name']) ?? '',
          kind: kind,
          phone: _str(j['phone']) ?? _str(j['contact_number']),
          balance: Money.from(j['balance']),
          raw: j,
        );

      case ContactKind.drivers:
        final status = _str(j['status'])?.toLowerCase();
        return Contact(
          id: _str(j['driver_id']) ?? _str(j['_id']) ?? '',
          name: _str(j['name']) ?? '',
          kind: kind,
          phone: _str(j['contact_number']),
          // Decimal128 — a String on the wire, unlike the other three.
          balance: Money.from(j['current_balance']),
          subtitle: _str(j['supplier_id']) == null ? null : 'Market driver',
          inactive: status != null && status != 'active',
          availability: DriverAvailability.from(j['availability_status']),
          raw: j,
        );

      case ContactKind.lorries:
        final plate = _str(j['truck_no']) ?? '';
        final data = j['data'];
        return Contact(
          id: plate,
          name: plate,
          kind: kind,
          subtitle: [
            if (_str(j['model']) != null) _str(j['model'])!,
            if (_str(j['ownership']) != null) _str(j['ownership'])!,
          ].join('  ·  '),
          inactive: (data is Map ? data['blacklist_status'] : null) == true,
          raw: j,
        );
    }
  }
}
