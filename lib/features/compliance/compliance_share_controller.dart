import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'models/compliance_share.dart';

/// Minting a public link to a lorry's papers.
///
/// ## The app is the only gate there is
///
/// `compliance.share.routes.js` mounts `POST /` behind `authenticate` and
/// **nothing else** — no `authorise`, and no check that the `vehicle_id` in
/// the body belongs to the caller's tenant. The token is signed with whatever
/// `vehicle_id` it is handed, and `GET /:token` then reads
/// `Truck.findOne({ truck_id })` with no tenant filter either.
///
/// So on the server any signed-in user of any role can mint a public,
/// login-free link to any lorry in the database, including another company's.
/// That is **BE-17**, and it is a server fix — this class cannot close it.
/// What the app can do, and does, is refuse to be the thing that walks into
/// it: [canShare] withholds the control from a session that should not be
/// minting links at all, and the screen only ever offers lorries out of this
/// tenant's own fleet payload.
class ComplianceShareRepository {
  ComplianceShareRepository(this._api);

  final ApiClient _api;

  /// `POST /api/compliance/share`.
  ///
  /// Not queued. A share link is a thing that exists when the server says so —
  /// queuing it would hand somebody a URL that 404s until the phone finds
  /// signal, which at a roadside check is the moment it is least useful. The
  /// same reasoning as the team invitation.
  Future<ComplianceShareLink> mint({
    required String vehicleId,
    required ShareVariant variant,
    String? driverId,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/compliance/share',
      body: {
        'vehicle_id': vehicleId,
        'variant': variant.wire,
        // Sent as null rather than omitted: the schema defaults `driver_id` to
        // null and the basic variant renders 'N/A' for a missing driver, so an
        // absent key and an explicit null mean the same thing to the server.
        'driver_id': driverId,
      },
    );
    final link = ComplianceShareLink.fromJson(res, variant: variant);
    if (!link.isUsable) {
      // A 200 with no URL is the one failure the generic error path cannot
      // see, and handing the share sheet an empty string is worse than saying
      // nothing came back.
      throw ApiError(
        code: ApiErrorCode.unknown,
        message: 'The server did not return a link.',
        path: '/compliance/share',
      );
    }
    return link;
  }
}

final complianceShareRepositoryProvider = Provider<ComplianceShareRepository>(
  (ref) => ComplianceShareRepository(ref.watch(apiClientProvider)),
);

/// Whether this session may hand a lorry's papers to the public.
///
/// Two conditions, and the second is the one that matters.
///
/// `compliance:read` is the honest floor: a link exposes what the compliance
/// screen shows, so a role that cannot open that screen has no business
/// publishing it.
///
/// **Not an outside party.** A `driver` or `supplier` membership is entity
/// linked, and both hold grants that reach the fleet for their own reasons.
/// The server puts no `authorise` on this route at all, so without this the
/// app would be offering a supplier a one-tap way to publish a customer's
/// lorry papers — licence number, balances and all — on a URL that needs no
/// login. Nothing about the roadside use case needs that, and the whole
/// 0.9.9 release was about not handing outside parties what is not theirs.
bool canShareCompliance(SessionAccess access) =>
    access.canRead(Res.compliance) && !access.isEntityLinked;

final canShareComplianceProvider = Provider<bool>(
  (ref) => canShareCompliance(ref.watch(accessProvider)),
);
