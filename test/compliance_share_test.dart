import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/compliance/compliance_share_controller.dart';
import 'package:awajahi/features/compliance/models/compliance.dart';
import 'package:awajahi/features/compliance/models/compliance_share.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 11, share half. `POST /api/compliance/share` mints a JWT that anyone
/// can open with no login, and the route carries `authenticate` and no
/// `authorise` at all — so the gate tested here is the only one there is.

SessionAccess access({
  Map<String, List<String>> grants = const {},
  bool entityLinked = false,
}) => SessionAccess(
  permissions: Permissions.fromJson(grants),
  isEntityLinked: entityLinked,
);

void main() {
  group('who may publish a lorry papers', () {
    test('an owner may', () {
      expect(
        canShareCompliance(
          access(
            grants: const {
              '*': ['*'],
            },
          ),
        ),
        isTrue,
      );
    });

    test('a role that may read compliance may', () {
      expect(
        canShareCompliance(
          access(
            grants: const {
              'compliance': ['read'],
            },
          ),
        ),
        isTrue,
      );
    });

    test('a role that cannot read compliance may not', () {
      // A link publishes what the compliance screen shows, so a role that
      // cannot open that screen has no business publishing it.
      expect(
        canShareCompliance(
          access(
            grants: const {
              'trips': ['read'],
            },
          ),
        ),
        isFalse,
      );
    });

    test('an outside party may not, whatever it was granted', () {
      // The rule that matters. A supplier or driver membership is entity
      // linked, and the server puts no authorisation on this route — without
      // this check the app would offer a supplier a one-tap way to publish a
      // customer's lorry papers on a URL that needs no login.
      expect(
        canShareCompliance(
          access(
            grants: const {
              'compliance': ['read'],
            },
            entityLinked: true,
          ),
        ),
        isFalse,
      );

      // Superuser grants do not buy their way past it either.
      expect(
        canShareCompliance(
          access(
            grants: const {
              '*': ['*'],
            },
            entityLinked: true,
          ),
        ),
        isFalse,
      );
    });
  });

  group('variants', () {
    test('basic is the default for an unknown wire value', () {
      // The narrower of the two. A server that grows a third variant must not
      // silently fall through to the one that publishes a driver balance.
      expect(ShareVariant.parse('exhaustive'), ShareVariant.basic);
      expect(ShareVariant.parse(null), ShareVariant.basic);
    });

    test('the wire values are what the schema enum accepts', () {
      expect(ShareVariant.basic.wire, 'basic');
      expect(ShareVariant.full.wire, 'full');
    });

    test('only the full variant is marked sensitive', () {
      expect(ShareVariant.basic.isSensitive, isFalse);
      expect(ShareVariant.full.isSensitive, isTrue);
    });

    test('each variant states what it exposes', () {
      // The warning text lives on the enum so it cannot drift away from the
      // value that produces it.
      for (final v in ShareVariant.values) {
        expect(v.exposes.trim(), isNotEmpty);
      }
      expect(ShareVariant.full.exposes, contains('balance'));
    });
  });

  group('the minted link', () {
    test('decodes the url and token the server sends', () {
      final link = ComplianceShareLink.fromJson({
        'success': true,
        'share_url': 'https://app.awajahi.com/share/compliance/eyJhbGciOi',
        'token': 'eyJhbGciOi',
      }, variant: ShareVariant.basic);

      expect(link.url, endsWith('/share/compliance/eyJhbGciOi'));
      expect(link.token, 'eyJhbGciOi');
      expect(link.isUsable, isTrue);
    });

    test('expiry is computed, because the response carries none', () {
      // The server signs with expiresIn: 24h and stores a matching
      // expires_at, and returns neither.
      final link = ComplianceShareLink.fromJson({
        'share_url': 'https://x/y',
        'token': 't',
      }, variant: ShareVariant.full);

      expect(
        link.expiresAt.difference(link.mintedAt),
        const Duration(hours: 24),
      );
    });

    test('a 200 with no url is not usable', () {
      final link = ComplianceShareLink.fromJson({
        'success': true,
      }, variant: ShareVariant.basic);

      expect(link.isUsable, isFalse);
    });
  });

  group('truck id', () {
    test('compliance carries truck_id for the share endpoint', () {
      // Every other compliance call addresses a lorry by plate; this is the
      // one that wants vehicle_id.
      final truck = TruckCompliance.fromTruckJson({
        'truck_id': 'trk_abc123',
        'truck_no': 'MH12AB1234',
        'data': const {},
      });

      expect(truck.truckId, 'trk_abc123');
      expect(truck.truckNo, 'MH12AB1234');
    });

    test('an older cached payload without it decodes to null', () {
      // The share screen checks before offering the button, rather than
      // posting a null vehicle_id.
      final truck = TruckCompliance.fromTruckJson({
        'truck_no': 'MH12AB1234',
        'data': const {},
      });

      expect(truck.truckId, isNull);
    });
  });
}
