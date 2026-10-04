import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../models/inventory.dart';

/// The colour a rating is drawn in.
///
/// [ComplianceRating.unknown] is deliberately muted rather than green or red:
/// a lorry nobody has walked round is neither fine nor failing, and painting
/// it either way is a claim the data does not support.
Color ratingColour(BuildContext context, ComplianceRating r) {
  final c = context.colors;
  return switch (r) {
    ComplianceRating.green => c.success,
    ComplianceRating.orange => c.warning,
    ComplianceRating.red => c.danger,
    ComplianceRating.unknown => c.textDim,
  };
}

Color conditionColour(BuildContext context, ItemCondition cond) {
  final c = context.colors;
  return switch (cond) {
    ItemCondition.good => c.success,
    ItemCondition.damaged => c.warning,
    ItemCondition.needsReplacement => c.warning,
    ItemCondition.missing => c.danger,
  };
}

Color handoverStatusColour(BuildContext context, HandoverItemStatus s) {
  final c = context.colors;
  return switch (s) {
    HandoverItemStatus.verified => c.success,
    HandoverItemStatus.damaged => c.warning,
    HandoverItemStatus.missing => c.danger,
  };
}

/// A small filled pill. The one shape this feature uses for every status.
class InventoryPill extends StatelessWidget {
  const InventoryPill({
    super.key,
    required this.label,
    required this.colour,
    this.icon,
  });

  final String label;
  final Color colour;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: colour),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: context.text.caption.copyWith(
              fontSize: 11,
              color: colour,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// One figure with its name under it.
class InventoryStat extends StatelessWidget {
  const InventoryStat({
    super.key,
    required this.value,
    required this.label,
    this.colour,
    this.footnote,
  });

  final String value;
  final String label;
  final Color? colour;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: t.titleM.copyWith(color: colour ?? c.text).tnum,
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: t.caption.copyWith(color: c.textMuted),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        if (footnote != null) ...[
          const SizedBox(height: 2),
          Text(
            footnote!,
            style: t.caption.copyWith(color: c.textDim, fontSize: 11),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );
  }
}

/// A plain card with the feature's padding. Used everywhere so the screens
/// stay about their content rather than about decoration.
class InventoryCard extends StatelessWidget {
  const InventoryCard({
    super.key,
    required this.child,
    this.onTap,
    this.borderColour,
  });

  final Widget child;
  final VoidCallback? onTap;
  final Color? borderColour;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final body = Container(
      padding: const EdgeInsets.all(Space.s3 + 2),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: borderColour ?? c.border),
      ),
      child: child,
    );
    if (onTap == null) return body;
    return InkWell(
      onTap: onTap,
      borderRadius: Radii.cardBorder,
      child: body,
    );
  }
}

/// A stepper for a count, sized for a thumb in a yard.
///
/// Deliberately not a text field. The auditor is standing at a lorry holding a
/// phone in one hand, and a numeric keyboard over a list of twenty lines is
/// the wrong control — but typing is still allowed for a line with forty of
/// something, which is why the number itself opens a field on tap.
class QtyStepper extends StatelessWidget {
  const QtyStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.max,
    this.enabled = true,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int? max;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget button(IconData icon, VoidCallback? onPressed, String tooltip) {
      return SizedBox(
        width: 36,
        height: 36,
        child: IconButton(
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          iconSize: 18,
          onPressed: enabled ? onPressed : null,
          icon: Icon(icon),
          color: c.text,
          disabledColor: c.textDim,
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        button(
          Icons.remove_circle_outline,
          value <= 0 ? null : () => onChanged(value - 1),
          'One fewer',
        ),
        SizedBox(
          width: 32,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: t.bodyStrong.copyWith(color: c.text).tnum,
          ),
        ),
        button(
          Icons.add_circle_outline,
          max != null && value >= max! ? null : () => onChanged(value + 1),
          'One more',
        ),
      ],
    );
  }
}

/// The wrapped row of choice chips both forms use for a per-line state.
class ChoiceRow<T> extends StatelessWidget {
  const ChoiceRow({
    super.key,
    required this.options,
    required this.selected,
    required this.labelOf,
    required this.colourOf,
    required this.onSelected,
    this.enabled = true,
  });

  final List<T> options;
  final T selected;
  final String Function(T) labelOf;
  final Color Function(BuildContext, T) colourOf;
  final ValueChanged<T> onSelected;
  final bool enabled;

  Widget _chip(BuildContext context, T option) {
    final c = context.colors;
    final isOn = option == selected;
    final colour = colourOf(context, option);

    return InkWell(
      onTap: enabled ? () => onSelected(option) : null,
      borderRadius: Radii.pillBorder,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.s3,
          vertical: 7,
        ),
        decoration: BoxDecoration(
          color: isOn ? c.tint(colour) : c.surface2,
          borderRadius: Radii.pillBorder,
          border: Border.all(
            color: isOn ? colour : c.border,
            width: isOn ? 1.5 : 1,
          ),
        ),
        // A Container with `alignment:` inside a Wrap expands to the full row,
        // because Wrap hands its children a bounded maxWidth. A min-sized Row
        // keeps each chip its own width.
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              labelOf(option),
              style: context.text.caption.copyWith(
                color: isOn ? colour : c.textMuted,
                fontWeight: isOn ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Space.s2,
      runSpacing: Space.s2,
      children: [for (final option in options) _chip(context, option)],
    );
  }
}
