import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/money/money.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../contacts/contacts_controller.dart';
import '../../contacts/models/contact.dart';
import '../../trips/models/trip.dart';
import '../../trips/trip_controller.dart';
import '../capture_controller.dart';
import '../models/expense_draft.dart';

/// F5-05 — money received from a customer.
///
/// Usually against a trip (`POST /trips/:id/payments`), where the amount is
/// offered against what is actually outstanding on it. Customers also pay
/// lump sums that cover no one trip — an advance, a round figure against
/// several — and those are recorded on account against the customer
/// (`POST /payments` with no trip) to be applied later. And sometimes the
/// customer hands the money to the driver at unloading, which is income from
/// them and an advance to him in one go (`POST /expenses/party-to-driver`).
class RecordPaymentScreen extends ConsumerStatefulWidget {
  const RecordPaymentScreen({super.key});

  @override
  ConsumerState<RecordPaymentScreen> createState() =>
      _RecordPaymentScreenState();
}

/// Who the money is booked against.
enum _Target { trip, onAccount, driver }

class _RecordPaymentScreenState extends ConsumerState<RecordPaymentScreen> {
  _Target _target = _Target.trip;
  Trip? _trip;
  Contact? _party;
  Contact? _driver;
  Money _amount = Money.zero;
  PaymentMode _mode = PaymentMode.cash;
  bool _saving = false;

  final _amountCtrl = TextEditingController();
  final _ref = TextEditingController();

  @override
  void dispose() {
    _amountCtrl.dispose();
    _ref.dispose();
    super.dispose();
  }

  bool get _hasTarget => switch (_target) {
    _Target.trip => _trip != null,
    _Target.onAccount => _party != null,
    _Target.driver => _party != null && _driver != null,
  };

  String get _missing => switch (_target) {
    _Target.trip => 'Choose a trip',
    _Target.onAccount => 'Choose a customer',
    _Target.driver =>
      _party == null ? 'Choose a customer' : 'Choose the driver',
  };
  bool get _canSave => _hasTarget && _amount.paise > 0;

  Future<void> _save() async {
    if (!_canSave || _saving) return;
    setState(() => _saving = true);

    final online = ref.read(isOnlineProvider);
    final messenger = ScaffoldMessenger.of(context);
    final capture = ref.read(captureControllerProvider);
    final onAccount = _target == _Target.onAccount;
    // Every endpoint here takes a plain number in rupees.
    final rupees = _amount.paise / 100;
    final err = _target == _Target.driver
        ? await capture.recordPartyToDriver(
            partyId: _party!.id,
            driverId: _driver!.id,
            amountRupees: rupees,
            mode: _mode,
          )
        : await capture.recordPayment(
            tripId: onAccount ? null : _trip!.id,
            partyId: onAccount ? _party!.id : null,
            amountRupees: rupees,
            mode: _mode,
            refNo: _ref.text,
            label: onAccount
                ? 'Payment ${_amount.format()} · ${_party!.name} (on account)'
                : 'Payment ${_amount.format()} · ${_trip!.number}',
          );

    if (!mounted) return;
    if (err != null) {
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(err.message)));
      return;
    }

    HapticFeedback.mediumImpact();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          _target == _Target.driver
              // Sent directly, never queued — so it is on the server now.
              ? 'Recorded ${_amount.format()} as an advance to '
                    '${_driver!.name}.'
              : online
              ? 'Recorded ${_amount.format()}.'
              : "Saved. It'll send when you have signal.",
        ),
      ),
    );
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final outstanding = _target == _Target.trip ? _trip?.pnl.balance : null;
    final owes = _target == _Target.trip ? null : _party?.balance;
    // The pair books a driver advance, which is an expense.
    final canToDriver = ref
        .watch(accessProvider)
        .can(Res.expenses, Act.create);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Record payment'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          TextField(
            controller: _amountCtrl,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: t.display.copyWith(fontSize: 40, color: c.success).tnum,
            decoration: InputDecoration(
              prefixText: '₹ ',
              prefixStyle: t.display.copyWith(fontSize: 40, color: c.textDim),
              hintText: '0',
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              filled: false,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: (v) =>
                setState(() => _amount = Money.tryParse(v) ?? Money.zero),
          ),
          Divider(height: Space.s5, color: c.border),

          _TargetSwitch(
            target: _target,
            showDriver: canToDriver,
            onChanged: (v) => setState(() => _target = v),
          ),
          const SizedBox(height: Space.s4),

          if (_target != _Target.trip) ...[
            Text(
              'From which customer?',
              style: t.label.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: 9),
            _ContactField(
              contact: _party,
              hint: 'Choose a customer',
              kind: ContactKind.customers,
              sheetTitle: 'Which customer?',
              onPicked: (p) => setState(() => _party = p),
            ),
            if (_target == _Target.driver) ...[
              const SizedBox(height: Space.s4),
              Text(
                'Which driver took it?',
                style: t.label.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 9),
              _ContactField(
                contact: _driver,
                hint: 'Choose the driver',
                kind: ContactKind.drivers,
                sheetTitle: 'Which driver?',
                onPicked: (d) => setState(() => _driver = d),
              ),
            ],
            const SizedBox(height: 7),
            Row(
              children: [
                Icon(Icons.info_outline, size: 13, color: c.textDim),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _target == _Target.driver
                        ? 'Booked as income from the customer and an '
                              'advance to the driver. Needs signal.'
                        : owes != null && owes.paise > 0
                        ? '${owes.format()} outstanding · applied to their '
                              'trips later'
                        : 'Held against the customer, applied to their '
                              'trips later',
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ),
              ],
            ),
          ] else ...[
            Text(
              'Against which trip?',
              style: t.label.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: 9),
            _TripField(
              trip: _trip,
              onPicked: (trip) => setState(() {
                _trip = trip;
                // Offer what is actually outstanding. It is the amount being
                // paid the overwhelming majority of the time, and it is right
                // there on the row they just tapped.
                if (_amount.paise == 0 && trip.pnl.balance.paise > 0) {
                  _amount = trip.pnl.balance;
                  _amountCtrl.text = trip.pnl.balance.toJson();
                }
              }),
            ),

            if (outstanding != null && outstanding.paise > 0) ...[
              const SizedBox(height: 7),
              Row(
                children: [
                  Icon(Icons.info_outline, size: 13, color: c.textDim),
                  const SizedBox(width: 6),
                  Text(
                    '${outstanding.format()} outstanding on this trip',
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ],
              ),
            ],
          ],

          const SizedBox(height: Space.s5),
          Text('Paid by', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 9),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final m in PaymentMode.values)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _mode = m),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: m == _mode
                          ? c.tint(c.primary)
                          : Colors.transparent,
                      borderRadius: Radii.pillBorder,
                      border: Border.all(
                        color: m == _mode
                            ? c.primary.withValues(alpha: 0.45)
                            : c.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          m.label,
                          style: t.label.copyWith(
                            color: m == _mode ? c.primary : c.textMuted,
                            fontWeight: m == _mode
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),

          if (_target != _Target.driver) ...[
            const SizedBox(height: Space.s5),
            Row(
              children: [
                Text('Reference', style: t.label.copyWith(color: c.textMuted)),
                const SizedBox(width: 6),
                Text('optional', style: t.caption.copyWith(color: c.textDim)),
              ],
            ),
            const SizedBox(height: 9),
            TextField(
              controller: _ref,
              decoration: const InputDecoration(
                hintText: 'UTR, cheque number, anything',
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: c.bg,
            border: Border(top: BorderSide(color: c.border)),
          ),
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s3,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!_canSave) ...[
                Text(
                  !_hasTarget ? _missing : 'Enter an amount',
                  style: t.caption.copyWith(color: c.textDim),
                ),
                const SizedBox(height: 8),
              ],
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _canSave && !_saving ? _save : null,
                  child: _saving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.onPrimary,
                          ),
                        )
                      : Text(
                          'Record payment',
                          style: t.bodyStrong.copyWith(color: c.onPrimary),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TripField extends ConsumerWidget {
  const _TripField({required this.trip, required this.onPicked});

  final Trip? trip;
  final ValueChanged<Trip> onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        // The sheet reads the list itself. Snapshotting it here would capture
        // whatever had loaded at the moment of the tap, and this screen opens
        // straight from the FAB without Trips ever having been visited.
        final picked = await showModalBottomSheet<Trip>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => const _TripSheet(),
        );
        if (picked != null) onPicked(picked);
      },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                trip == null
                    ? 'Choose a trip'
                    : '${trip!.route}  ·  ${trip!.number}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(
                  color: trip == null ? c.textDim : c.text,
                ),
              ),
            ),
            Icon(Icons.expand_more, size: 20, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

class _TripSheet extends ConsumerWidget {
  const _TripSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(tripListProvider);
    // Trips with something outstanding first: a payment is almost always
    // against one of those.
    final trips = [...state.trips]
      ..sort((a, b) => b.pnl.balance.paise.compareTo(a.pnl.balance.paise));

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.65,
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s4,
        Space.gutter,
        0,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text('Which trip?', style: t.titleM),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close, size: 20, color: c.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Expanded(
            child: trips.isEmpty
                ? Center(
                    child: state.loading
                        ? const CircularProgressIndicator()
                        : Text(
                            'No trips yet.',
                            style: t.body.copyWith(color: c.textMuted),
                          ),
                  )
                : ListView.separated(
                    itemCount: trips.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: c.border),
                    itemBuilder: (context, i) {
                      final trip = trips[i];
                      return InkWell(
                        onTap: () => Navigator.of(context).pop(trip),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: Space.s3 + 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      trip.route,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.body.copyWith(color: c.text),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      [
                                        trip.number,
                                        if (trip.party != null)
                                          trip.party!.name,
                                      ].join('  ·  '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.caption.copyWith(
                                        color: c.textDim,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: Space.s3),
                              Text(
                                trip.pnl.balance.format(),
                                style: t.label
                                    .copyWith(
                                      color: trip.hasBalance
                                          ? c.warning
                                          : c.textDim,
                                      fontWeight: FontWeight.w600,
                                    )
                                    .tnum,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Trip, on account, or to a driver. All visible at once — a dropdown would
/// hide that the other two exist at all.
class _TargetSwitch extends StatelessWidget {
  const _TargetSwitch({
    required this.target,
    required this.showDriver,
    required this.onChanged,
  });

  final _Target target;
  final bool showDriver;
  final ValueChanged<_Target> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget option(String label, _Target value) {
      final on = target == value;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(value),
          child: Container(
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? c.tint(c.primary) : Colors.transparent,
              borderRadius: Radii.pillBorder,
              border: Border.all(
                color: on ? c.primary.withValues(alpha: 0.45) : c.border,
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.label.copyWith(
                color: on ? c.primary : c.textMuted,
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        option('For a trip', _Target.trip),
        const SizedBox(width: Space.s2),
        option('On account', _Target.onAccount),
        if (showDriver) ...[
          const SizedBox(width: Space.s2),
          option('To a driver', _Target.driver),
        ],
      ],
    );
  }
}

class _ContactField extends StatelessWidget {
  const _ContactField({
    required this.contact,
    required this.hint,
    required this.kind,
    required this.sheetTitle,
    required this.onPicked,
  });

  final Contact? contact;
  final String hint;
  final ContactKind kind;
  final String sheetTitle;
  final ValueChanged<Contact> onPicked;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final picked = await showModalBottomSheet<Contact>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => _ContactSheet(kind: kind, title: sheetTitle),
        );
        if (picked != null) onPicked(picked);
      },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                contact?.name ?? hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(
                  color: contact == null ? c.textDim : c.text,
                ),
              ),
            ),
            Icon(Icons.expand_more, size: 20, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

/// Reads the same cached lists the Contacts tab keeps, so it works with no
/// signal — the same reason the trip sheet reads the trip list.
class _ContactSheet extends ConsumerWidget {
  const _ContactSheet({required this.kind, required this.title});

  final ContactKind kind;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(contactsProvider(kind));
    // Already biggest balance first. A driver no longer active is left out:
    // nobody hands an ex-driver the freight.
    final parties = [
      for (final r in state.rows)
        if (!r.inactive) r,
    ];

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.65,
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s4,
        Space.gutter,
        0,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text(title, style: t.titleM),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close, size: 20, color: c.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Expanded(
            child: parties.isEmpty
                ? Center(
                    child: state.loading
                        ? const CircularProgressIndicator()
                        : Text(
                            state.failed
                                ? "Couldn't load ${kind.label.toLowerCase()}."
                                : 'No ${kind.label.toLowerCase()} yet.',
                            style: t.body.copyWith(color: c.textMuted),
                          ),
                  )
                : ListView.separated(
                    itemCount: parties.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: c.border),
                    itemBuilder: (context, i) {
                      final party = parties[i];
                      final owesUs = party.balanceReading?.weOwe == false &&
                          party.balanceMagnitude.paise > 0;
                      return InkWell(
                        onTap: () => Navigator.of(context).pop(party),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: Space.s3 + 2,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      party.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t.body.copyWith(color: c.text),
                                    ),
                                    if (party.subtitle != null) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        party.subtitle!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: t.caption.copyWith(
                                          color: c.textDim,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (party.balanceReading != null) ...[
                                const SizedBox(width: Space.s3),
                                Text(
                                  party.balanceMagnitude.format(),
                                  style: t.label
                                      .copyWith(
                                        color: owesUs ? c.warning : c.textDim,
                                        fontWeight: FontWeight.w600,
                                      )
                                      .tnum,
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
