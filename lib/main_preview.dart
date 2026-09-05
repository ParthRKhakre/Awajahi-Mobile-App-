import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/db/database.dart';
import 'core/net/api_client.dart';
import 'core/providers.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/tokens.dart';
import 'features/auth/screens/force_password_screen.dart';
import 'features/auth/screens/login_screen.dart';
import 'features/auth/screens/otp_verify_screen.dart';
import 'features/auth/screens/splash_screen.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/session.dart';
import 'features/challan/screens/challan_list_screen.dart';
import 'features/challan/screens/challan_sync_screen.dart';
import 'features/challan/screens/chassis_engine_screen.dart';
import 'features/compliance/screens/compliance_dashboard_screen.dart';
import 'features/compliance/screens/expiring_soon_screen.dart';
import 'features/compliance/screens/lorry_compliance_screen.dart';
import 'features/compliance/screens/reminders_screen.dart';
import 'features/documents/document_controller.dart';
import 'features/documents/screens/document_detail_screen.dart';
import 'features/documents/screens/document_list_screen.dart';
import 'features/documents/screens/document_upload_screen.dart';
import 'features/fleet/fleet_repository.dart';
import 'features/home/home_controller.dart';
import 'features/contacts/contacts_controller.dart';
import 'features/contacts/models/contact.dart';
import 'features/contacts/screens/contacts_screen.dart';
import 'features/money/money_controller.dart';
import 'features/money/screens/money_screen.dart';
import 'features/money/screens/reports_screen.dart';
import 'features/money/screens/transactions_screen.dart';
import 'core/money/money.dart';
import 'features/trips/models/trip_draft.dart';
import 'features/capture/screens/add_expense_screen.dart';
import 'features/capture/screens/record_payment_screen.dart';
import 'features/trips/screens/trip_create_screen.dart';
import 'features/trips/screens/trip_detail_screen.dart';
import 'features/trips/screens/trip_list_screen.dart';
import 'features/trips/trip_controller.dart';
import 'features/home/screens/home_screen.dart';

/// A preview harness — **not** part of the shipped app.
///
///     flutter run -t lib/main_preview.dart
///
/// Renders the real screens against a seeded cache, so they can be reviewed
/// without a login.
///
/// The API base URL points at a dead port **on purpose**: every fetch fails
/// with a genuine transport error, so the offline path is exercised rather
/// than simulated. That is what caught the unhandled DioException in
/// ApiClient._send — a mocked "offline" flag would have passed.
///
/// Fixture mirrors the design canvas: CG 04 EF 9012 blacklisted with an
/// expired RC, MH 09 CD 5678 two days from an insurance lapse, MH 12 AB 1234
/// clean but carrying the most challans, CG 07 PQ 4455 never checked and
/// missing the chassis number the challan lookup needs.

String _iso(int daysFromNow) =>
    DateTime.now().toUtc().add(Duration(days: daysFromNow)).toIso8601String();

/// Provider records are `Schema.Types.Mixed`, so these use the real key names
/// and the real day-first date format the provider sends.
List<Map<String, dynamic>> _challans(List<List<Object>> rows) => [
  for (final r in rows)
    {
      'challan_number': r[0],
      'date': r[1],
      'offense': r[2],
      'amount': r[3],
      'state': r[4],
      'status': r[5],
    },
];

final _fixture = [
  {
    'truck_no': 'CG 04 EF 9012',
    'model': 'Tata 3118',
    'ownership': 'Self',
    'data': {
      'chassis': 'MAT448067P9C',
      'engine': '40M8C1234567',
      'rc_expiry_date': _iso(-15),
      'vehicle_insurance_upto': _iso(141),
      'vehicle_tax_upto': _iso(247),
      'pucc_upto': _iso(160),
      'permit_valid_upto': _iso(96),
      'sources': {
        'rc_expiry_date': 'API',
        'vehicle_insurance_upto': 'API',
        'vehicle_tax_upto': 'MANUAL',
        'pucc_upto': 'API',
        'permit_valid_upto': 'API',
      },
      'vehicle_insurance_company_name': 'Bajaj Allianz General',
      'vehicle_insurance_policy_number': 'OG-26-1201-1801-00234',
      'permit_number': 'CG/04/NP/2024/8871',
      'permit_type': 'National',
      'blacklist_status': true,
      'blacklist_details': [
        'No valid fitness certificate',
        'Pending challan over ₹10,000',
      ],
      'last_api_check': _iso(-6),
      'api_check_count': 2,
      'challan_last_checked': _iso(-6),
      'challan_pending_count': 2,
      'challan_total_pending_amount': 13500,
      'challans': _challans([
        [
          'CH2026CG0021907',
          '11/08/2026 14:22',
          'No valid fitness certificate',
          10000,
          'Chhattisgarh',
          'Unpaid',
        ],
        [
          'CH2026CG0019338',
          '27/07/2026 09:05',
          'Improper parking on highway',
          3500,
          'Chhattisgarh',
          'Unpaid',
        ],
      ]),
    },
  },
  {
    'truck_no': 'MH 09 CD 5678',
    'model': 'Ashok Leyland 2820',
    'ownership': 'Self',
    'data': {
      'chassis': 'MB1CTRX12PR', 'engine': 'H6ETC55901',
      'rc_expiry_date': _iso(205),
      'vehicle_insurance_upto': _iso(2),
      'vehicle_tax_upto': _iso(310),
      'pucc_upto': _iso(117),
      'permit_valid_upto': _iso(316),
      'sources': {
        'rc_expiry_date': 'API',
        'vehicle_insurance_upto': 'API',
        'vehicle_tax_upto': 'API',
        'pucc_upto': 'API',
        'permit_valid_upto': 'API',
      },
      'vehicle_insurance_company_name': 'ICICI Lombard',
      'vehicle_insurance_policy_number': '3005/K-1188221/00/000',
      'last_api_check': _iso(-3),
      'api_check_count': 1,
      'next_emi_date': _iso(10),
      'next_emi_repetition': 'Monthly',
      // 34 days: past the 30-day server cache, so this one reads "out of date".
      'challan_last_checked': _iso(-34),
      'challan_pending_count': 3,
      'challan_total_pending_amount': 11000,
      'challans': _challans([
        [
          'CH2026MH0083019',
          '16/08/2026 18:40',
          'Signal jump',
          5000,
          'Maharashtra',
          'Unpaid',
        ],
        [
          'CH2026TS0044120',
          '05/08/2026 11:12',
          'Over-speeding',
          2000,
          'Telangana',
          'Unpaid',
        ],
        [
          'CH2026MH0076554',
          '21/07/2026 07:55',
          'Driving without permit for route',
          4000,
          'Maharashtra',
          'Unpaid',
        ],
      ]),
    },
  },
  {
    'truck_no': 'MH 15 GH 3456',
    'model': 'Eicher Pro 3015',
    'ownership': 'Self',
    'data': {
      'chassis': 'MC2EA18C1PH',
      'engine': 'E483CD1122',
      'rc_expiry_date': _iso(244),
      'vehicle_insurance_upto': _iso(38),
      'vehicle_tax_upto': _iso(190),
      'pucc_upto': _iso(11),
      'permit_valid_upto': _iso(292),
      'sources': {'pucc_upto': 'MANUAL'},
      'last_api_check': _iso(-9),
      'api_check_count': 1,
      'challan_last_checked': _iso(-9),
      'challan_pending_count': 0,
      'challan_total_pending_amount': 0,
      'challans': _challans([
        [
          'CH2026GJ0018855',
          '03/06/2026 16:30',
          'Overloading',
          12000,
          'Gujarat',
          'Paid',
        ],
      ]),
    },
  },
  {
    'truck_no': 'MH 12 AB 1234',
    'model': 'Tata 3118',
    'ownership': 'Self',
    'data': {
      'chassis': 'MAT448067P9D',
      'engine': '40M8C7654321',
      'rc_expiry_date': _iso(1640),
      'vehicle_insurance_upto': _iso(308),
      'vehicle_tax_upto': _iso(473),
      'pucc_upto': _iso(75),
      'permit_valid_upto': _iso(566),
      'national_permit_upto': _iso(566),
      'sources': {
        'rc_expiry_date': 'API',
        'vehicle_insurance_upto': 'API',
        'vehicle_tax_upto': 'API',
        'pucc_upto': 'API',
        'permit_valid_upto': 'API',
        'national_permit_upto': 'API',
      },
      'vehicle_insurance_company_name': 'New India Assurance',
      'vehicle_insurance_policy_number': '31010231226100000521',
      'permit_number': 'MH/12/NP/2023/4412',
      'permit_type': 'National',
      'national_permit_number': 'NP/MH/2023/88213',
      'last_api_check': _iso(-2),
      'api_check_count': 3,
      'next_emi_date': _iso(10),
      'next_emi_repetition': 'Monthly',
      'next_service_date': _iso(53),
      'next_service_repetition': 'Custom',
      'next_service_custom_days': 90,
      'challan_last_checked': _iso(-2),
      'challan_pending_count': 3,
      'challan_total_pending_amount': 19000,
      'challans': _challans([
        [
          'CH2026MH0071882',
          '14/07/2026 14:58',
          'Overloading — 2.4T excess',
          16000,
          'Maharashtra',
          'Unpaid',
        ],
        [
          'CH2026MH0084271',
          '18/08/2026 10:15',
          'Over-speeding',
          2000,
          'Maharashtra',
          'Unpaid',
        ],
        [
          'CH2026MH0079143',
          '02/08/2026 08:44',
          'Without seat belt',
          1000,
          'Maharashtra',
          'Unpaid',
        ],
      ]),
    },
  },
  {
    'truck_no': 'CG 07 PQ 4455',
    'model': 'BharatBenz 2823',
    'ownership': 'Self',
    // Never synced, no chassis or engine. Compliance shows "Not checked" —
    // deliberately not "valid" — and Challan shows "can't check" rather than
    // claiming there are none.
    'data': {'challans': []},
  },
];

/// `GET /api/documents` rows. Deliberately awkward: a truck/lorry alias pair
/// that must fold into one group, a document whose bytes contradict its
/// extension, a name that only exists as `original_name`, one that has no name
/// at all, and an owner_type the app has never heard of.
final _documents = <Map<String, dynamic>>[
  {
    'document_id': 'doc-rc-1',
    'owner_type': 'truck',
    'owner_id': 'MH 12 AB 1234',
    'display_name': 'RC — Tata 3118',
    'doc_type': 'RC',
    'mime_type': 'application/pdf',
    'magic_byte_type': 'application/pdf',
    'size_bytes': 412000,
    'validity_date': _iso(1640),
    'uploaded_date': _iso(-40),
  },
  {
    // Same lorry, stored under the other alias. Must not split the group.
    'document_id': 'doc-ins-1',
    'owner_type': 'lorry',
    'owner_id': 'MH 12 AB 1234',
    'display_name': 'Insurance policy 2026',
    'doc_type': 'Insurance',
    'mime_type': 'image/jpeg',
    // The bytes are a PDF. The detail screen should say so, and a download
    // must land as .pdf or nothing on the phone will open it.
    'magic_byte_type': 'application/pdf',
    'size_bytes': 1_240_000,
    'validity_date': _iso(308),
    'uploaded_date': _iso(-12),
  },
  {
    'document_id': 'doc-puc-1',
    'owner_type': 'truck',
    'owner_id': 'MH 14 CD 8899',
    'original_name': 'pucc_scan_0042.jpg',
    'doc_type': 'PUC',
    'mime_type': 'image/jpeg',
    'magic_byte_type': 'image/jpeg',
    'size_bytes': 880_000,
    'validity_date': _iso(-6), // expired
    'uploaded_date': _iso(-200),
  },
  {
    'document_id': 'doc-dl-1',
    'owner_type': 'driver',
    'owner_id': 'Ramesh Yadav',
    'display_name': 'Driving licence',
    'doc_type': 'Driving licence',
    'mime_type': 'image/png',
    'size_bytes': 640_000,
    'validity_date': _iso(21), // expiring
    'uploaded_date': _iso(-3),
  },
  {
    'document_id': 'doc-pod-t0184',
    'owner_type': 'trip',
    'owner_id': 't-0184',
    'display_name': 'POD — Raipur delivery',
    'doc_type': 'POD',
    'mime_type': 'application/pdf',
    'size_bytes': 88_000,
    'uploaded_date': null,
  },
  {
    'document_id': 'doc-eway-t0184',
    'owner_type': 'trip',
    'owner_id': 't-0184',
    'display_name': 'E-way bill 4412887',
    'doc_type': 'E-way bill',
    'mime_type': 'application/pdf',
    'size_bytes': 41_000,
    'uploaded_date': null,
  },
  {
    'document_id': 'doc-pod-1',
    'owner_type': 'trip',
    'owner_id': 'TRIP-2026-0881',
    'display_name': 'POD — Nagpur delivery',
    'doc_type': 'POD',
    'mime_type': 'application/pdf',
    'size_bytes': 96_000,
    // No validity: genuinely common, and must read "No expiry", not blank.
    'uploaded_date': _iso(-1),
  },
  {
    // No name of any kind, unknown owner_type, no size. Every fallback at once.
    'document_id': 'doc-mystery',
    'owner_type': 'spaceship',
    'owner_id': '',
    'uploaded_date': null,
  },
  {
    // No id — must be dropped rather than rendered as a blank row.
    'owner_type': 'truck',
    'display_name': 'Should never appear',
  },
];

/// The four payloads behind Home, as `dashboardService` and `MoneyController`
/// actually shape them.
///
/// Money is in **rupees** throughout — that is what the server sends. The
/// receivable figures are Strings because they are Decimal128 sums; the rest
/// are Numbers. Both shapes appear here on purpose.
Map<String, Object?> _homeBundle({
  bool newAccount = false,
  bool moneyDown = false,
}) => {
  'summary': {
    'fleet': newAccount
        ? {'total': 0, 'on_trip': 0, 'available': 0}
        // 7 + 5 is 12, but one is in the workshop, so total is 13. The
        // footnote must not imply the two add up.
        : {'total': 13, 'on_trip': 7, 'available': 5},
    'trips': newAccount
        ? {'active': 0, 'in_transit': 0, 'completed_this_month': 0}
        : {'active': 8, 'in_transit': 3, 'completed_this_month': 14},
    'parties': {'total': newAccount ? 0 : 22},
    'revenue': {
      'current_month_inr': newAccount ? 0 : 1842000,
      // null on a new account: last month was zero, so there is no
      // comparison and the card must show nothing rather than "0%".
      'mom_growth_pct': newAccount ? null : 16.6,
    },
  },
  'receivables': newAccount
      ? {'pending_receivable': 0, 'ageing': {}}
      : {
          'pending_receivable': '984000.00',
          'pending_payable': 771000, // never rendered — see Receivables
          'ageing': {
            'b0_30': '708000.00',
            'b31_60': '164000.00',
            'b61_90': '78000.00',
            'b91_plus': '34000.00',
          },
        },
  // A section the server failed to return. The other three must still draw.
  'money': moneyDown
      ? null
      : {
          'money_in': 2400000, // the old double-counted figure
          'cash_in': newAccount ? 0 : 1842000,
          'money_out': newAccount ? 0 : 1196500,
          'freight_revenue': 558000,
        },
  'activity': newAccount
      ? []
      : [
          {
            'id': 'a1',
            'action': 'PAID',
            'entity': 'INVOICE',
            'summary': '₹40,000 received from Sharma Transport Co.',
            'actor_name': 'Ravi Kumar',
            'created_at': _iso(0),
          },
          {
            'id': 'a2',
            'action': 'CREATED',
            'entity': 'INVOICE',
            'summary': 'Invoice #INV-2026-0184 created for Mahalaxmi Steels',
            'actor_name': 'Unknown',
            'created_at': _iso(-1),
          },
          {
            'id': 'a3',
            'action': 'VOIDED',
            'entity': 'INVOICE',
            'summary': 'Invoice #INV-2026-0179 voided: duplicate',
            'actor_name': 'Priya S',
            'created_at': _iso(-3),
          },
          {
            // An action no build has seen. Must still render.
            'id': 'a4',
            'action': 'REPOSSESSED',
            'entity': 'LORRY',
            'summary': 'CG 04 EF 9012 flagged by the financier',
            'actor_name': 'System',
            'created_at': _iso(-5),
          },
          {
            // No summary at all — the row has to build its own line.
            'id': 'a5',
            'action': 'APPROVED',
            'entity': 'INVOICE',
            'actor_name': 'Ravi Kumar',
            'created_at': _iso(-9),
          },
        ],
};

/// `GET /trips` page 1, shaped exactly as `listTripsEnriched` returns it: the
/// four contact lookups are objects or null, and pnl is computed in the
/// pipeline. Deliberately awkward — a trip at every rung, a nameless party, a
/// settled trip, an overpaid one, an unknown status and a row with no id.
Map<String, Object?> _tripPage() => {
  'total': 9,
  'page': 1,
  'limit': 20,
  'trips': [
    {
      'trip_id': 't-0184',
      'trip_number': 'AWJ-2026-0184',
      'status': 2,
      'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
      'amount': 68000,
      'truck_no': 'MH 12 AB 1234',
      'lr': 'LR-88213',
      'start_date': _iso(-4),
      'party': {'party_id': 'p1', 'name': 'Sharma Transport Co.'},
      'driver': {'driver_id': 'd1', 'name': 'Ravi Kumar'},
      'ownership_mode': 'self',
      'pnl': {
        'charges_to_bill': 4500,
        'charges_not_to_bill': 0,
        'total_payments': 40000,
        'balance': 32500,
      },
    },
    {
      'trip_id': 't-0183', 'trip_number': 'AWJ-2026-0183', 'status': 1,
      'route': {'origin': 'Kolhapur', 'destination': 'Hyderabad'},
      'amount': 112000, 'truck_no': 'MH 09 CD 5678',
      'start_date': _iso(-2),
      'party': {'party_id': 'p2', 'name': 'Mahalaxmi Steels'},
      'driver': {'driver_id': 'd2', 'name': 'Imran Shaikh'},
      // Decimal128 sums arrive as Strings.
      'pnl': {
        'charges_to_bill': '0',
        'charges_not_to_bill': '0',
        'total_payments': '0',
        'balance': '112000.00',
      },
    },
    {
      'trip_id': 't-0182',
      'trip_number': 'AWJ-2026-0182',
      'status': 3,
      'route': {'origin': 'Bhilai', 'destination': 'Guwahati'},
      'amount': 168000,
      'truck_no': 'CG 04 EF 9012',
      'start_date': _iso(-9),
      'party': {'party_id': 'p3', 'name': 'Guwahati Traders'},
      'supplier': {'supplier_id': 's1', 'name': 'Verma Carriers'},
      'ownership_mode': 'supplier',
      'pnl': {
        'charges_to_bill': 12000,
        'charges_not_to_bill': 8000,
        'total_payments': 104000,
        'balance': 68000,
      },
    },
    {
      'trip_id': 't-0181', 'trip_number': 'AWJ-2026-0181', 'status': 0,
      'route': {'origin': 'Pune', 'destination': 'Surat'},
      'amount': 54000, 'truck_no': 'MH 15 GH 3456',
      'start_date': _iso(0),
      // An id with no name — must read as missing, not as a blank line.
      'party': {'party_id': 'p4', 'name': '   '},
      'pnl': {
        'charges_to_bill': 0,
        'charges_not_to_bill': 0,
        'total_payments': 0,
        'balance': 54000,
      },
    },
    {
      'trip_id': 't-0179', 'trip_number': 'AWJ-2026-0179', 'status': 5,
      'route': {'origin': 'Indore', 'destination': 'Nagpur'},
      'amount': 47000, 'truck_no': 'MH 12 AB 1234',
      'start_date': _iso(-21), 'end_date': _iso(-16),
      'party': {'party_id': 'p1', 'name': 'Sharma Transport Co.'},
      'invoice': true,
      // Settled: a zero balance reads success, never amber.
      'pnl': {
        'charges_to_bill': 0,
        'charges_not_to_bill': 0,
        'total_payments': 47000,
        'balance': 0,
      },
    },
    {
      'trip_id': 't-0178', 'trip_number': 'AWJ-2026-0178', 'status': 4,
      'route': {'origin': 'Raipur', 'destination': 'Kolkata'},
      'amount': 88000, 'truck_no': 'CG 07 PQ 4455',
      'start_date': _iso(-13),
      'party': {'party_id': 'p5', 'name': 'Eastern Freight Movers'},
      // Overpaid — goes negative rather than clamping.
      'pnl': {
        'charges_to_bill': 0,
        'charges_not_to_bill': 0,
        'total_payments': 90000,
        'balance': -2000,
      },
    },
    {
      // A status this build has never seen.
      'trip_id': 't-0177', 'trip_number': 'AWJ-2026-0177', 'status': 47,
      'route': {'origin': 'Jaipur', 'destination': 'Delhi'},
      'amount': 39000, 'truck_no': 'RJ 14 XY 7788',
      'start_date': _iso(-30),
      'pnl': {
        'charges_to_bill': 0,
        'charges_not_to_bill': 0,
        'total_payments': 0,
        'balance': 39000,
      },
    },
    {
      // No trip_number — falls back to the id rather than rendering blank.
      'trip_id': 't-0176', 'status': 5,
      'route': {'origin': 'Ludhiana', 'destination': 'Mumbai'},
      'amount': 126000, 'start_date': _iso(-45),
      'pnl': {
        'charges_to_bill': 0,
        'charges_not_to_bill': 0,
        'total_payments': 126000,
        'balance': 0,
      },
    },
    {
      // No id at all — dropped.
      'trip_number': 'GHOST', 'status': 0,
      'route': {'origin': 'Nowhere', 'destination': 'Nowhere'},
    },
  ],
};

/// Step one already satisfied, so the later steps can be looked at.
TripDraft _seedDraft() => TripDraft(
  origin: 'Nagpur',
  destination: 'Raipur',
  partyId: 'p1',
  partyName: 'Sharma Transport Co.',
  startDate: DateTime.now(),
  truckNo: 'MH 12 AB 1234',
  driverName: 'Ravi Kumar',
  freight: Money.fromRupees(68000),
  fmNo: 'FM-2026-118',
  lr: 'LR-88213',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = AppDatabase();
  // Signed out, so tenantIdProvider resolves to '_anon'.
  await db.writeCache(FleetRepository.cacheKey, '_anon', _fixture);
  await db.writeCache(DocumentRepository.cacheKey, '_anon', _documents);
  await db.writeCache(HomeRepository.cacheKey, '_anon', _homeBundle());
  await db.writeCache(TripRepository.cacheKey, '_anon', _tripPage());
  await db.writeCache(
    ContactsRepository.cacheKeyFor(ContactKind.customers),
    '_anon',
    [
      {
        'party_id': 'p1',
        'name': 'Sharma Transport Co.',
        'phone': '9822041567',
        'balance': 32500,
        'trip_count': 12,
      },
      {
        'party_id': 'p2',
        'name': 'Mahalaxmi Steels',
        'phone': '9890112233',
        'balance': 112000,
        'trip_count': 4,
      },
      // An overpayment: we owe them, which must flip the label.
      {
        'party_id': 'p3',
        'name': 'Guwahati Traders',
        'balance': -1500,
        'trip_count': 1,
      },
      {
        'party_id': 'p4',
        'name': 'Eastern Freight Movers',
        'balance': 0,
        'trip_count': 7,
      },
    ],
  );
  await db.writeCache(
    ContactsRepository.cacheKeyFor(ContactKind.drivers),
    '_anon',
    [
      // Decimal128 on the wire, and positive means WE owe.
      {
        'driver_id': 'd1',
        'name': 'Ravi Kumar',
        'contact_number': '9822000111',
        'current_balance': '5000.00',
        'status': 'active',
      },
      // Negative: the driver is carrying an advance.
      {
        'driver_id': 'd2',
        'name': 'Imran Shaikh',
        'contact_number': '9890222333',
        'current_balance': '-2000.00',
        'status': 'active',
      },
      {
        'driver_id': 'd3',
        'name': 'Sunil Yadav',
        'current_balance': '0',
        'status': 'blacklisted',
        'supplier_id': 's1',
      },
    ],
  );
  await db.writeCache(
    ContactsRepository.cacheKeyFor(ContactKind.suppliers),
    '_anon',
    [
      {'supplier_id': 's1', 'name': 'Verma Carriers', 'balance': 50000},
      {'supplier_id': 's2', 'name': 'Highway Logistics', 'balance': 0},
    ],
  );
  await db.writeCache(MoneyRepository.overviewCacheKey, '_anon', {
    // The old double-counting figure and the corrected one, side by side, so
    // the screen can be seen taking the right one.
    'money_in': 2400000,
    'cash_in': 1842000,
    'money_out': 1196500,
    'breakdown_by_category': {
      'truck': 486000,
      'trip': 552500,
      'driver_advance': 108000,
      'office': 50000,
    },
  });

  final api = await ApiClient.create(baseUrl: 'http://127.0.0.1:1/api');

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        apiClientProvider.overrideWithValue(api),
        // Signed out, so the real provider hands back an empty permission
        // set and every gated control hides itself -- correct in the app,
        // useless in a harness whose whole job is to show those controls.
        permissionsProvider.overrideWithValue(
          Permissions.fromJson(const {
            '*': ['*'],
          }),
        ),
      ],
      child: const PreviewApp(),
    ),
  );
}

final _previewRouter = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(path: '/', builder: (_, _) => const _Index()),
    GoRoute(
      path: '/compliance',
      builder: (_, _) => const ComplianceDashboardScreen(),
      routes: [
        GoRoute(
          path: 'expiring',
          builder: (_, _) => const ExpiringSoonScreen(),
        ),
        GoRoute(
          path: ':truckNo',
          builder: (_, s) =>
              LorryComplianceScreen(truckNo: s.pathParameters['truckNo']!),
          routes: [
            GoRoute(
              path: 'reminders',
              builder: (_, s) =>
                  RemindersScreen(truckNo: s.pathParameters['truckNo']!),
            ),
          ],
        ),
      ],
    ),
    // Auth. With the base URL pointed at a dead port, every submit fails as a
    // real transport error — which is the only way to find out whether these
    // screens surface an offline message or throw.
    GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
    GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
    GoRoute(
      path: '/otp',
      builder: (_, s) => OtpVerifyScreen(
        args:
            (s.extra as OtpArgs?) ??
            (phone: '+919822041567', sessionId: 'preview-session'),
      ),
    ),
    GoRoute(
      path: '/set-password',
      builder: (_, _) => const ForcePasswordScreen(),
    ),

    GoRoute(
      path: '/trips',
      builder: (_, _) => const TripListScreen(),
      routes: [
        GoRoute(path: 'new', builder: (_, _) => const TripCreateScreen()),
        GoRoute(
          path: 'new-lorry',
          builder: (_, _) =>
              TripCreateScreen(initialStep: 1, initial: _seedDraft()),
        ),
        GoRoute(
          path: 'new-freight',
          builder: (_, _) =>
              TripCreateScreen(initialStep: 2, initial: _seedDraft()),
        ),
        GoRoute(
          path: ':id',
          builder: (_, s) => TripDetailScreen(id: s.pathParameters['id']!),
        ),
      ],
    ),

    GoRoute(
      path: '/capture/expense',
      builder: (_, _) => const AddExpenseScreen(),
    ),
    GoRoute(
      path: '/capture/expense-form',
      builder: (_, _) => const AddExpenseScreen(skipCamera: true),
    ),
    GoRoute(
      path: '/capture/payment',
      builder: (_, _) => const RecordPaymentScreen(),
    ),

    GoRoute(
      path: '/money',
      builder: (_, _) => const MoneyScreen(),
      routes: [
        GoRoute(
          path: 'transactions',
          builder: (_, _) => const TransactionsScreen(),
        ),
        GoRoute(
          path: 'reports',
          builder: (_, _) => const ReportsListScreen(),
          routes: [
            GoRoute(
              path: ':key',
              builder: (_, s) =>
                  ReportScreen(reportKey: s.pathParameters['key']!),
            ),
          ],
        ),
      ],
    ),

    GoRoute(path: '/contacts', builder: (_, _) => const ContactsScreen()),
    GoRoute(
      path: '/contacts-drivers',
      builder: (_, _) => const ContactsScreen(initial: ContactKind.drivers),
    ),

    GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
    GoRoute(
      path: '/home-new',
      builder: (_, _) => const _SeededHome(newAccount: true),
    ),
    GoRoute(
      path: '/home-partial',
      builder: (_, _) => const _SeededHome(moneyDown: true),
    ),

    GoRoute(
      path: '/documents',
      builder: (_, _) => const DocumentListScreen(),
      routes: [
        GoRoute(path: 'new', builder: (_, _) => const DocumentUploadScreen()),
        GoRoute(
          path: ':id',
          builder: (_, s) => DocumentDetailScreen(id: s.pathParameters['id']!),
        ),
      ],
    ),

    GoRoute(
      path: '/challans',
      builder: (_, _) => const ChallanListScreen(),
      routes: [
        GoRoute(path: 'sync', builder: (_, _) => const ChallanSyncScreen()),
        GoRoute(
          path: 'identity/:truckNo',
          builder: (_, s) =>
              ChassisEngineScreen(truckNo: s.pathParameters['truckNo']!),
        ),
      ],
    ),
  ],
);

class PreviewApp extends StatelessWidget {
  const PreviewApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Awajahi preview',
      debugShowCheckedModeBanner: false,
      routerConfig: _previewRouter,
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ThemeMode.dark,
    );
  }
}

class _Index extends StatelessWidget {
  const _Index();

  static const _routes = [
    ('Contacts & fleet', 'Four lists, two balance directions', '/contacts'),
    ('Drivers', 'Positive means YOU owe them', '/contacts-drivers'),
    ('Money', 'Period chips, in/out/net, donut', '/money'),
    ('Transactions', 'Direction, category, paging', '/money/transactions'),
    ('Reports', 'Catalogue and generic renderer', '/money/reports'),
    ('Add expense', 'Camera first, then the form', '/capture/expense'),
    ('Expense form', 'Amount, category, attach-to', '/capture/expense-form'),
    ('Record payment', 'Trip picker, outstanding prefill', '/capture/payment'),
    ('Trips', 'List, filter, infinite scroll', '/trips'),
    ('Trip detail', 'Timeline, money receipt, advance', '/trips/t-0184'),
    ('Trip settled', 'Zero balance reads green, not amber', '/trips/t-0179'),
    ('New trip', 'Three steps, pickers, validation', '/trips/new'),
    ('New trip step 2', 'Lorry, hired toggle, hire cost', '/trips/new-lorry'),
    ('New trip step 3', 'Freight, LR rule, summary', '/trips/new-freight'),
    ('Home', 'KPIs, money, receivables, activity', '/home'),
    ('Home — day one', 'New account: the checklist', '/home-new'),
    (
      'Home — a section down',
      'Money failed, the rest must draw',
      '/home-partial',
    ),
    ('Documents', 'Library, upload, viewer', '/documents'),
    (
      'Document — mismatch',
      'Bytes disagree with the extension',
      '/documents/doc-ins-1',
    ),
    (
      'Document — missing',
      'Deep link to an id that is gone',
      '/documents/doc-nope',
    ),
    ('Upload a document', 'Picker, 5 MB cap, owner chips', '/documents/new'),
    ('Compliance', 'Dashboard, per-lorry, expiring', '/compliance'),
    ('Challans', 'Fleet list, detail, pay sheet', '/challans'),
    ('Check challans', 'Sync, freshness, cooldown', '/challans/sync'),
    (
      'Chassis & engine',
      'The Phase 1 prerequisite',
      '/challans/identity/CG 07 PQ 4455',
    ),
    ('Login — password', 'Submit fails offline. Does it say so?', '/login'),
    ('OTP — verify', 'Six boxes, resend countdown', '/otp'),
    (
      'Forced password change',
      'Blocking. No back button — relaunch to leave.',
      '/set-password',
    ),
    ('Splash', 'auth/me fails, should fall through', '/splash'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Preview')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8,
        ),
        children: [
          Container(
            padding: const EdgeInsets.all(Space.s4),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.warning.withValues(alpha: 0.30)),
            ),
            child: Text(
              'Seeded fixture, no login. The API points at a dead port on '
              'purpose, so every screen is genuinely offline — the staleness '
              'chips are real.',
              style: t.caption.copyWith(color: c.warning, height: 1.55),
            ),
          ),
          const SizedBox(height: Space.s4),
          for (final (title, sub, path) in _routes)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2 + 2),
              child: Material(
                color: c.card,
                borderRadius: Radii.cardBorder,
                child: InkWell(
                  onTap: () => context.push(path),
                  borderRadius: Radii.cardBorder,
                  child: Container(
                    padding: const EdgeInsets.all(Space.s4),
                    decoration: BoxDecoration(
                      borderRadius: Radii.cardBorder,
                      border: Border.all(color: c.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: t.bodyStrong.copyWith(color: c.text),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                sub,
                                style: t.caption.copyWith(color: c.textMuted),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right, size: 18, color: c.textDim),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Re-seeds the Home cache with a different fixture, then shows the real
/// screen. The preview points at a dead port, so nothing overwrites it.
class _SeededHome extends ConsumerStatefulWidget {
  const _SeededHome({this.newAccount = false, this.moneyDown = false});

  final bool newAccount;
  final bool moneyDown;

  @override
  ConsumerState<_SeededHome> createState() => _SeededHomeState();
}

class _SeededHomeState extends ConsumerState<_SeededHome> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _seed();
  }

  Future<void> _seed() async {
    await ref
        .read(databaseProvider)
        .writeCache(
          HomeRepository.cacheKey,
          '_anon',
          _homeBundle(
            newAccount: widget.newAccount,
            moneyDown: widget.moneyDown,
          ),
        );
    ref.invalidate(homeControllerProvider);
    if (mounted) setState(() => _ready = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return const HomeScreen();
  }
}
