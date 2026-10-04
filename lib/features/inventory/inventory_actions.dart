import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/error/api_error.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../ui/widgets/driver_picker.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'inventory_controller.dart';
import 'models/inventory.dart';

/// What can be done to one lorry, from its row on the register.
///
/// Gated per action because the grants are separate: `inventory:create` starts
/// a check or a handover, `inventory:update` assigns a checklist. A role that
/// can do none of them still gets the sheet and is told why, because a row
/// that does nothing when tapped reads as a broken row.
Future<void> showVehicleActions(
  BuildContext context,
  WidgetRef ref,
  VehicleRegisterRow vehicle,
) {
  final access = ref.read(accessProvider);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.colors.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (_) => _VehicleSheet(
      vehicle: vehicle,
      canCheck: access.can(Res.inventory, Act.create),
      canAssign: access.can(Res.inventory, Act.update),
    ),
  );
}

class _VehicleSheet extends ConsumerWidget {
  const _VehicleSheet({
    required this.vehicle,
    required this.canCheck,
    required this.canAssign,
  });

  final VehicleRegisterRow vehicle;
  final bool canCheck;
  final bool canAssign;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s5,
          Space.gutter,
          Space.s4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(vehicle.truckNo, style: t.titleM.copyWith(color: c.text)),
            const SizedBox(height: 2),
            Text(
              vehicle.hasTemplate
                  ? '${vehicle.templateName} · ${vehicle.lastAuditLabel}'
                  : 'No checklist · ${vehicle.lastAuditLabel}',
              style: t.caption.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: Space.s4),

            // A check needs something to check against. Offering "Start a
            // check" on a lorry with no template opens a form with nothing in
            // it, so the sheet leads with the thing that has to happen first.
            if (!vehicle.hasTemplate)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s2),
                child: Text(
                  canAssign
                      ? 'Assign a checklist before checking this lorry. '
                            'Checklists themselves are written on the web.'
                      : 'This lorry has no checklist. Somebody with inventory '
                            'rights can assign one.',
                  style: t.caption.copyWith(color: c.warning),
                ),
              ),

            if (canCheck && vehicle.hasTemplate)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.checklist_rtl, color: c.primary),
                title: const Text('Start a check'),
                subtitle: Text('${vehicle.templateItems} items to count'),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final root = navigator.context;
                  navigator.pop();
                  root.push('/inventory/check/${vehicle.truckId}');
                },
              ),

            if (canCheck)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.swap_horiz, color: c.secondary),
                title: const Text('Record a handover'),
                subtitle: const Text('One driver hands the lorry to another'),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final root = navigator.context;
                  navigator.pop();
                  root.push('/inventory/handover/new/${vehicle.truckId}');
                },
              ),

            if (canAssign)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.playlist_add_check, color: c.info),
                title: Text(
                  vehicle.hasTemplate ? 'Change checklist' : 'Assign checklist',
                ),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final root = navigator.context;
                  navigator.pop();
                  assignTemplate(root, ref, vehicle);
                },
              ),

            if (!canCheck && !canAssign)
              Text(
                'Your role can see the register but not change it.',
                style: t.body.copyWith(color: c.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}

/// Pick a checklist for one lorry.
///
/// The picker offers "None" as well, because unassigning is the honest way to
/// take a lorry out of the audit cadence — `assignTemplate` accepts a null
/// `template_id` and clears the field.
Future<void> assignTemplate(
  BuildContext context,
  WidgetRef ref,
  VehicleRegisterRow vehicle,
) async {
  final picked = await showModalBottomSheet<_TemplateChoice>(
    context: context,
    backgroundColor: context.colors.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (_) => _TemplatePicker(current: vehicle.templateId),
  );
  if (picked == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref
        .read(inventoryRepositoryProvider)
        .assignTemplate(vehicle.truckId, picked.templateId);
    await ref.read(inventoryProvider.notifier).refresh();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          picked.templateId == null
              ? '${vehicle.truckNo} has no checklist now.'
              : '${vehicle.truckNo} now uses ${picked.name}.',
        ),
      ),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
  }
}

class _TemplateChoice {
  const _TemplateChoice(this.templateId, this.name);

  final String? templateId;
  final String name;
}

class _TemplatePicker extends ConsumerWidget {
  const _TemplatePicker({required this.current});

  final String? current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final templates = ref.watch(inventoryTemplatesProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s5,
          Space.gutter,
          Space.s4,
        ),
        child: templates.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(Space.s6),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(Space.s4),
            child: Text(
              ApiError.from(e).message,
              style: t.body.copyWith(color: c.danger),
            ),
          ),
          data: (all) {
            final options = all.where((tpl) => tpl.isActive).toList();
            if (options.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s5),
                child: Text(
                  'No checklists exist yet. They are written on the web, '
                  'under Inventory.',
                  style: t.body.copyWith(color: c.textMuted),
                ),
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Checklist', style: t.titleM.copyWith(color: c.text)),
                const SizedBox(height: Space.s3),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final tpl in options)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tpl.name),
                          subtitle: Text(
                            '${tpl.items.length} items'
                            '${tpl.vehicleType == null ? '' : ' · ${tpl.vehicleType}'}',
                          ),
                          trailing: tpl.templateId == current
                              ? Icon(Icons.check, color: c.primary, size: 18)
                              : null,
                          onTap: () => Navigator.of(context).pop(
                            _TemplateChoice(tpl.templateId, tpl.name),
                          ),
                        ),
                      if (current != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            'No checklist',
                            style: TextStyle(color: c.danger),
                          ),
                          subtitle: const Text(
                            'Takes this lorry out of the check list',
                          ),
                          onTap: () => Navigator.of(
                            context,
                          ).pop(const _TemplateChoice(null, 'none')),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
