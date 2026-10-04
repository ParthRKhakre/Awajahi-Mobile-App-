import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/driver_picker.dart';
import '../../../ui/widgets/states.dart';
import '../../contacts/models/contact.dart';
import '../compliance_controller.dart';
import '../compliance_share_controller.dart';
import '../models/compliance_share.dart';

/// Hand a lorry's papers to somebody with no login.
///
/// The case this exists for is a roadside check: an officer wants to see the
/// permit and the insurance, and the person holding the phone does not want to
/// hand over the phone. A link is the answer, and the app already holds
/// everything needed to mint one.
///
/// The screen is deliberately slow about it. There is one control that
/// publishes company data to anyone who gets the URL, so what travels is
/// spelled out before the button, not after — and what cannot be undone is
/// said in the same breath.
class ShareComplianceScreen extends ConsumerStatefulWidget {
  const ShareComplianceScreen({super.key, required this.truckNo});

  final String truckNo;

  @override
  ConsumerState<ShareComplianceScreen> createState() =>
      _ShareComplianceScreenState();
}

class _ShareComplianceScreenState
    extends ConsumerState<ShareComplianceScreen> {
  ShareVariant _variant = ShareVariant.basic;
  Contact? _driver;
  ComplianceShareLink? _link;
  bool _minting = false;

  Future<void> _mint(String vehicleId) async {
    if (_minting) return;
    setState(() => _minting = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final link = await ref
          .read(complianceShareRepositoryProvider)
          .mint(
            vehicleId: vehicleId,
            variant: _variant,
            driverId: _driver?.id,
          );
      if (!mounted) return;
      setState(() {
        _link = link;
        _minting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _minting = false);
      messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  Future<void> _share(ComplianceShareLink link) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await SharePlus.instance.share(
        ShareParams(
          // The plate travels with the link. A bare URL in a WhatsApp thread
          // tells the person receiving it nothing about what it opens, which
          // is the same reason document links carry their name.
          text: '${widget.truckNo} papers — ${link.url}',
          subject: '${widget.truckNo} papers',
        ),
      );
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't open the share sheet.")),
      );
    }
  }

  Future<void> _copy(ComplianceShareLink link) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: link.url));
    if (!mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text('Link copied. It works for 24 hours.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final truck = ref.watch(truckComplianceProvider(widget.truckNo));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Share papers'),
      ),
      body: truck == null
          ? const Center(child: CircularProgressIndicator())
          : truck.truckId == null || truck.truckId!.isEmpty
          ? _noId()
          : _body(truck.truckId!),
    );
  }

  /// The fleet payload is cached, and an old enough cache predates the app
  /// reading `truck_id` off it. Refreshing the fleet fixes it, so say that
  /// rather than showing a button that would post a null vehicle id.
  Widget _noId() => EmptyState(
    icon: Icons.sync_problem,
    title: "Can't identify this lorry yet",
    body:
        'Sharing needs the lorry id, which this device has not cached. Pull '
        'down on the compliance list to refresh the fleet and try again.',
    action: FilledButton(
      onPressed: () => context.pop(),
      child: const Text('Back'),
    ),
  );

  Widget _body(String vehicleId) {
    final c = context.colors;
    final t = context.text;
    final link = _link;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s8,
      ),
      children: [
        Text(
          'What goes on the page',
          style: t.eyebrow.copyWith(color: c.textDim),
        ),
        const SizedBox(height: Space.s2),
        for (final v in ShareVariant.values) ...[
          _VariantCard(
            variant: v,
            selected: _variant == v,
            // A link already minted cannot be changed into a different one,
            // so the choice locks rather than pretending to still matter.
            enabled: link == null,
            onTap: () => setState(() => _variant = v),
          ),
          const SizedBox(height: Space.s2),
        ],

        const SizedBox(height: Space.s2),
        Text(
          'Driver at the wheel',
          style: t.eyebrow.copyWith(color: c.textDim),
        ),
        const SizedBox(height: Space.s2),
        _DriverCard(
          driver: _driver,
          variant: _variant,
          enabled: link == null,
          onPick: () async {
            final picked = await pickDriver(context, 'Driver at the wheel');
            if (picked != null) setState(() => _driver = picked);
          },
          onClear: () => setState(() => _driver = null),
        ),

        const SizedBox(height: Space.s4),
        _Warning(variant: _variant),
        const SizedBox(height: Space.s4),

        if (link == null)
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _minting ? null : () => _mint(vehicleId),
              child: _minting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Create the link'),
            ),
          )
        else
          _LinkCard(
            link: link,
            onShare: () => _share(link),
            onCopy: () => _copy(link),
            onAnother: () => setState(() => _link = null),
          ),
      ],
    );
  }
}

class _VariantCard extends StatelessWidget {
  const _VariantCard({
    required this.variant,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final ShareVariant variant;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final accent = variant.isSensitive ? c.warning : c.primary;

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: Radii.cardBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s3 + 2),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(
            color: selected ? accent : c.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 20,
              color: selected ? accent : c.textDim,
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    variant.label,
                    style: t.bodyStrong.copyWith(
                      color: enabled ? c.text : c.textMuted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    variant.exposes,
                    style: t.caption.copyWith(color: c.textMuted, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DriverCard extends StatelessWidget {
  const _DriverCard({
    required this.driver,
    required this.variant,
    required this.enabled,
    required this.onPick,
    required this.onClear,
  });

  final Contact? driver;
  final ShareVariant variant;
  final bool enabled;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // The same choice means two very different things depending on the
    // variant, so the subtitle changes with it rather than staying generic.
    final subtitle = driver == null
        ? (variant == ShareVariant.basic
              ? 'Optional. Without one the page shows "N/A" where the driver '
                    'would be.'
              : 'Optional. Leave it empty and no driver record is published '
                    'at all.')
        : (variant == ShareVariant.basic
              ? 'Their name and phone number go on the page.'
              : 'Their whole record goes on the page, balance included.');

    return InkWell(
      onTap: enabled ? onPick : null,
      borderRadius: Radii.cardBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s3 + 2),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(
            color: driver != null && variant.isSensitive ? c.warning : c.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    driver?.name ?? 'No driver named',
                    style: t.bodyStrong.copyWith(
                      color: driver == null ? c.textDim : c.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: t.caption.copyWith(color: c.textMuted, height: 1.4),
                  ),
                ],
              ),
            ),
            if (driver != null && enabled)
              IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close, size: 18),
                onPressed: onClear,
              )
            else if (enabled)
              Icon(Icons.chevron_right, size: 20, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

/// The three things about this link that are not obvious and cannot be undone.
class _Warning extends StatelessWidget {
  const _Warning({required this.variant});

  final ShareVariant variant;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = variant.isSensitive ? c.warning : c.textMuted;

    return Container(
      padding: const EdgeInsets.all(Space.s3 + 2),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.cardBorder,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: colour),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Text(
              'Anyone with the link can open it — there is no login and no '
              'password. It stops working 24 hours after you create it, and '
              'it cannot be cancelled before then.',
              style: t.caption.copyWith(color: c.text, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkCard extends StatelessWidget {
  const _LinkCard({
    required this.link,
    required this.onShare,
    required this.onCopy,
    required this.onAnother,
  });

  final ComplianceShareLink link;
  final VoidCallback onShare;
  final VoidCallback onCopy;
  final VoidCallback onAnother;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      padding: const EdgeInsets.all(Space.s3 + 2),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.success),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link, size: 18, color: c.success),
              const SizedBox(width: Space.s2),
              Text(
                'Link ready',
                style: t.bodyStrong.copyWith(color: c.text),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Text(
            link.url,
            style: t.caption.copyWith(color: c.textMuted),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: Space.s2),
          Text(
            'Stops working ${longDate(link.expiresAt)}, '
            '${timeOfDay(link.expiresAt)}.',
            style: t.caption.copyWith(color: c.textDim),
          ),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy, size: 16),
                  label: const Text('Copy'),
                ),
              ),
              const SizedBox(width: Space.s2),
              Expanded(
                child: FilledButton.icon(
                  onPressed: onShare,
                  icon: const Icon(Icons.share, size: 16),
                  label: const Text('Send'),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: onAnother,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 36),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              // Not "cancel this link" — nothing can. A second link is a
              // second link, and the first keeps working for its full day.
              child: const Text('Create a different link'),
            ),
          ),
        ],
      ),
    );
  }
}
