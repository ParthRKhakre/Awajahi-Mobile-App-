import 'package:awajahi/features/fleet/fleet_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'a data patch goes up as dotted paths, never as a whole data object',
    () {
      final body = FleetRepository.dottedPaths({
        'rc_expiry_date': '2027-03-31',
        'sources': {'rc_expiry_date': 'MANUAL'},
        'next_emi_custom_days': null,
        'blacklist_details': <Object>[],
      }, prefix: 'data');
      expect(body, {
        'data.rc_expiry_date': '2027-03-31',
        'data.sources.rc_expiry_date': 'MANUAL',
        'data.next_emi_custom_days': null,
        'data.blacklist_details': <Object>[],
      });
      expect(body.containsKey('data'), isFalse);
    },
  );
}
