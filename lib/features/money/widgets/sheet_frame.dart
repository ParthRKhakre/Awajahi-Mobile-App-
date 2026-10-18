import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';

/// The bottom-sheet chrome the books screens share: rounded top, grab
/// handle, keyboard-aware padding, scrolls when it has to.
class SheetFrame extends StatelessWidget {
  const SheetFrame({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // A Material rather than a decorated box, so list tiles and switches in
    // the sheet have somewhere to paint their ink.
    return Material(
      color: c.surface3,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              Space.s5,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.textMuted.withValues(alpha: 0.4),
                      borderRadius: Radii.pillBorder,
                    ),
                  ),
                ),
                const SizedBox(height: Space.s5),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A label on the left, a value on the right; the receipt line every books
/// screen uses.
class KeyValueLine extends StatelessWidget {
  const KeyValueLine(
    this.label,
    this.value, {
    super.key,
    this.colour,
    this.strong = false,
  });

  final String label;
  final String value;
  final Color? colour;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(width: Space.s4),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: (strong ? t.bodyStrong : t.label)
                  .copyWith(color: colour ?? c.text)
                  .tnum,
            ),
          ),
        ],
      ),
    );
  }
}

/// A one-line status pill.
class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, required this.colour});

  final String text;
  final Color colour;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
    decoration: BoxDecoration(
      color: colour.withValues(alpha: 0.12),
      borderRadius: Radii.pillBorder,
      border: Border.all(color: colour.withValues(alpha: 0.35)),
    ),
    child: Text(
      text,
      style: context.text.caption.copyWith(
        color: colour,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
