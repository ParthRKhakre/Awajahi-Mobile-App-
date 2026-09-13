/// One person's membership of this company, from `GET /api/users`.
///
/// **The role key is not the one `/auth/me` uses.** `userService` builds this
/// list with `role: m?.role_name`, so the wire says `role` here and
/// `role_name` everywhere else for the same concept. Both are read, in that
/// order, because a server that tidies this up should not empty the screen.
class TeamMember {
  const TeamMember({
    required this.userId,
    required this.name,
    required this.roleName,
    this.phone,
    this.email,
    this.status,
    this.linkedEntityId,
    this.grantedAt,
  });

  final String userId;
  final String name;
  final String roleName;
  final String? phone;
  final String? email;
  final String? status;

  /// The driver or supplier record this membership is tied to.
  ///
  /// The backend's own definition of an outside party: `models/User.js`
  /// refuses to save a `driver` or `supplier` membership without one.
  final String? linkedEntityId;

  final DateTime? grantedAt;

  bool get isOutsider => linkedEntityId?.isNotEmpty ?? false;

  /// A null status is an older server, which listed active members only.
  bool get isActive => status == null || status == 'active';

  /// Invited and not yet accepted. Worth saying on the row: an owner who has
  /// just invited somebody and sees them listed will otherwise assume they
  /// can log in.
  bool get isPending => status == 'invited' || status == 'pending';

  /// An invited person has no name on their user record until they accept, so
  /// the row falls back to whatever they can be reached on rather than
  /// rendering an empty line.
  String get displayName {
    final n = name.trim();
    if (n.isNotEmpty) return n;
    final p = phone?.trim();
    if (p != null && p.isNotEmpty) return p;
    final e = email?.trim();
    if (e != null && e.isNotEmpty) return e;
    return 'Invited member';
  }

  /// Role ids are seeded `lower_snake`. Shown as written, only spaced and
  /// capitalised — never mapped to a friendlier name, because the name here
  /// has to match what whoever assigned it saw on the web.
  String get roleLabel {
    final r = roleName.trim();
    if (r.isEmpty) return 'No role';
    final words = r.split('_').where((w) => w.isNotEmpty);
    return words
        .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  factory TeamMember.fromJson(Map<dynamic, dynamic> j) => TeamMember(
    userId: j['user_id']?.toString() ?? '',
    name: j['name']?.toString() ?? '',
    roleName: (j['role'] ?? j['role_name'])?.toString() ?? '',
    phone: j['phone']?.toString(),
    email: j['email']?.toString(),
    status: j['status']?.toString(),
    linkedEntityId: j['linked_entity_id']?.toString(),
    grantedAt: DateTime.tryParse(j['granted_at']?.toString() ?? '')?.toUtc(),
  );

  static List<TeamMember> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(TeamMember.fromJson)
        .where((m) => m.userId.isNotEmpty)
        .toList();
  }
}
