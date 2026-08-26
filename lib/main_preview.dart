import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/db/database.dart';
import 'core/net/api_client.dart';
import 'core/providers.dart';
import 'core/theme/app_theme.dart';
import 'features/compliance/screens/compliance_dashboard_screen.dart';
import 'features/compliance/screens/expiring_soon_screen.dart';
import 'features/compliance/screens/lorry_compliance_screen.dart';
import 'features/compliance/screens/reminders_screen.dart';
import 'features/fleet/fleet_repository.dart';

/// A preview harness — **not** part of the shipped app.
///
///     flutter run -t lib/main_preview.dart
///
/// Renders the real screens against a seeded cache, so they can be reviewed
/// without a login. The API base URL points at a dead port on purpose: every
/// fetch fails with a transport error, which exercises the genuine offline
/// path rather than faking it. The staleness chip you see is real.
///
/// Fixture mirrors the design canvas: CG 04 EF 9012 blacklisted with an
/// expired RC, MH 09 CD 5678 four days from an insurance lapse, MH 12 AB 1234
/// clean, CG 07 PQ 4455 never checked.

DateTime _d(int daysFromNow) =>
    DateTime.now().toUtc().add(Duration(days: daysFromNow));

String _iso(int daysFromNow) => _d(daysFromNow).toIso8601String();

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
      'challans': [],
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
      'challans': [],
    },
  },
  {
    'truck_no': 'MH 15 GH 3456',
    'model': 'Eicher Pro 3015',
    'ownership': 'Self',
    'data': {
      'chassis': 'MC2EA18C1PH', 'engine': 'E483CD1122',
      'rc_expiry_date': _iso(244),
      'vehicle_insurance_upto': _iso(38),
      'vehicle_tax_upto': _iso(190),
      'pucc_upto': _iso(11),
      'permit_valid_upto': _iso(292),
      'sources': {'pucc_upto': 'MANUAL'},
      'last_api_check': _iso(-9),
      'api_check_count': 1,
      'challans': [],
    },
  },
  {
    'truck_no': 'MH 12 AB 1234',
    'model': 'Tata 3118',
    'ownership': 'Self',
    'data': {
      'chassis': 'MAT448067P9D', 'engine': '40M8C7654321',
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
      'challans': [],
    },
  },
  {
    'truck_no': 'CG 07 PQ 4455',
    'model': 'BharatBenz 2823',
    'ownership': 'Self',
    // Never synced, no chassis. Renders as "Not checked" — deliberately not
    // as "valid".
    'data': {'challans': []},
  },
];

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = AppDatabase();
  // Signed out, so tenantIdProvider resolves to '_anon'.
  await db.writeCache(FleetRepository.cacheKey, '_anon', _fixture);

  // A dead port: every request fails as a transport error, so the screens
  // take the real offline path instead of a simulated one.
  final api = await ApiClient.create(baseUrl: 'http://127.0.0.1:1/api');

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        apiClientProvider.overrideWithValue(api),
      ],
      child: const PreviewApp(),
    ),
  );
}

final _previewRouter = GoRouter(
  initialLocation: '/compliance',
  routes: [
    GoRoute(
      path: '/compliance',
      builder: (_, _) => const ComplianceDashboardScreen(),
      routes: [
        GoRoute(path: 'expiring', builder: (_, _) => const ExpiringSoonScreen()),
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
