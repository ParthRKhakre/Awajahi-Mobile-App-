import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../models/cities.dart';

/// From / To, with the bundled city list offered as you type.
///
/// Deliberately an autocomplete over a plain field rather than a picker sheet:
/// a picker would make the list authoritative, and plenty of freight moves to
/// a mandi or a plant gate that is on no list. Typing anything is still
/// allowed and still submits — this only saves the common case from being
/// spelled out, and spelled differently by two people on two days.
class CityField extends StatefulWidget {
  const CityField({
    super.key,
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  State<CityField> createState() => _CityFieldState();
}

class _CityFieldState extends State<CityField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  /// Ranking and matching both live in [searchCities], so this field and the
  /// web's RouteSelect stay one implementation apart rather than two.
  Iterable<IndianCity> _suggest(String raw) => searchCities(raw, limit: 8);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return LayoutBuilder(
      builder: (context, constraints) => RawAutocomplete<IndianCity>(
        textEditingController: widget.controller,
        focusNode: _focus,
        optionsBuilder: (value) => _suggest(value.text),
        // The label, with the state, because that is the string the web
        // writes into the same field. Two spellings of one route is two
        // routes to every report that groups by it.
        displayStringForOption: (c) => c.label,
        onSelected: (c) => widget.onChanged(c.label),
        fieldViewBuilder: (context, ctrl, node, onSubmitted) => TextField(
          controller: ctrl,
          focusNode: node,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: widget.label),
          onChanged: widget.onChanged,
          onSubmitted: (_) => onSubmitted(),
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Material(
              color: c.surface3,
              elevation: 4,
              borderRadius: Radii.controlBorder,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth,
                  maxHeight: 232,
                ),
                child: ListView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: options.length,
                  itemBuilder: (context, i) {
                    final city = options.elementAt(i);
                    return InkWell(
                      onTap: () => onSelected(city),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.s3 + 2,
                          vertical: Space.s3,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.place_outlined,
                              size: 16,
                              color: c.textDim,
                            ),
                            const SizedBox(width: Space.s2 + 2),
                            // City first and state after, in a quieter ink:
                            // two lorries a state apart can share a name, and
                            // the state is what tells them apart.
                            Expanded(
                              child: Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(text: city.city),
                                    TextSpan(
                                      text: '  ${city.state}',
                                      style: t.caption.copyWith(
                                        color: c.textDim,
                                      ),
                                    ),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t.body.copyWith(color: c.text),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
