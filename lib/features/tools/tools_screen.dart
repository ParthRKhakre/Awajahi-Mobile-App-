import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/money/money.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../trips/widgets/city_field.dart';
import 'emi_screen.dart';
import 'tools_repository.dart';
import '../../core/flags.dart';

/// F-155 — tolls and diesel for a route, and today's fuel price, as the
/// web's Tools page. Reached from More.
class ToolsScreen extends ConsumerStatefulWidget {
  const ToolsScreen({super.key});

  @override
  ConsumerState<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends ConsumerState<ToolsScreen> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _mileage = TextEditingController(text: '${Axles.two.kmPerLitre}');
  final _price = TextEditingController();
  final _fuelAt = TextEditingController();
  Axles _axles = Axles.two;

  TollQuote? _quote;
  String? _quoteError;
  bool _quoting = false;

  FuelPrice? _fuel;
  String? _fuelError;
  bool _checking = false;

  @override
  void dispose() {
    for (final c in [_from, _to, _mileage, _price, _fuelAt]) {
      c.dispose();
    }
    super.dispose();
  }

  String _why(ApiError e) => e.isTransport
      ? 'No signal. Try again when there is.'
      // The server wraps its own reason as TOLL_CALCULATION_FAILED: …
      : e.message.contains('NO_ROUTE') || e.message.contains('geocode')
      ? "Couldn't find a road route between those places. Check the spelling."
      : "Couldn't work out the tolls just now.";

  Future<void> _quoteRoute() async {
    final from = _from.text.trim();
    final to = _to.text.trim();
    if (from.isEmpty || to.isEmpty) {
      setState(() => _quoteError = 'Enter where from and where to.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _quoting = true;
      _quoteError = null;
    });
    final repo = ref.read(toolsRepositoryProvider);
    try {
      final quote = await repo.toll(from: from, to: to, axles: _axles);
      // The price box starts with today's live price where the run starts,
      // when there is one. Never a made-up one (BE-35).
      if (Flags.fuelPrices && _price.text.trim().isEmpty) {
        try {
          final p = await repo.fuel(from);
          if (p.diesel case final d?) _price.text = _plain(d);
        } on ApiError {
          // A price is a nicety; the tolls stand without it.
        }
      }
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _quoting = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _quoting = false;
        _quoteError = _why(e);
      });
    }
  }

  Future<void> _checkFuel() async {
    final at = _fuelAt.text.trim();
    if (at.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _checking = true;
      _fuelError = null;
    });
    try {
      final p = await ref.read(toolsRepositoryProvider).fuel(at);
      if (!mounted) return;
      setState(() {
        _fuel = p;
        _checking = false;
      });
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _fuelError = e.isTransport ? 'No signal.' : e.message;
      });
    }
  }

  static String _plain(Money m) {
    final s = m.toJson();
    return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget card(List<Widget> children) => Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );

    Widget line(String k, String v, {bool strong = false, Color? colour}) =>
        Padding(
          padding: const EdgeInsets.only(top: Space.s2),
          child: Row(
            children: [
              Expanded(
                child: Text(k, style: t.body.copyWith(color: c.textMuted)),
              ),
              Text(
                v,
                style: (strong ? t.titleM : t.bodyStrong)
                    .copyWith(color: colour ?? c.text)
                    .tnum,
              ),
            ],
          ),
        );

    final q = _quote;
    final mileage = num.tryParse(_mileage.text.trim()) ?? 0;
    final price = Money.tryParse(_price.text) ?? Money.zero;
    final diesel = q?.diesel(kmPerLitre: mileage, pricePerLitre: price);
    final money = <TextInputFormatter>[
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
    ];

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Tools')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          // F-156.
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: Icon(Icons.calculate_outlined, color: c.primary),
              title: const Text('Loan EMI'),
              subtitle: const Text('Work out an EMI and compare lenders'),
              trailing: Icon(Icons.chevron_right, color: c.textDim),
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const EmiScreen()),
              ),
            ),
          ),
          const SizedBox(height: Space.s5),
          Text('A route', style: t.titleM.copyWith(color: c.text)),
          const SizedBox(height: Space.s3),
          CityField(controller: _from, label: 'From', onChanged: (_) {}),
          const SizedBox(height: Space.s3),
          CityField(controller: _to, label: 'To', onChanged: (_) {}),
          const SizedBox(height: Space.s3),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final a in Axles.values)
                ChoiceChip(
                  label: Text(a.label),
                  selected: a == _axles,
                  onSelected: (_) => setState(() {
                    // Move the mileage with the class only while it is still
                    // the default the last class put there.
                    if (_mileage.text.trim() == '${_axles.kmPerLitre}') {
                      _mileage.text = '${a.kmPerLitre}';
                    }
                    _axles = a;
                    _quote = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: Space.s3),
          FilledButton(
            onPressed: _quoting ? null : _quoteRoute,
            child: _quoting
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Work out tolls and diesel'),
          ),
          if (_quoteError case final e?) ...[
            const SizedBox(height: Space.s2),
            Text(e, style: t.body.copyWith(color: c.danger)),
          ],
          if (q != null) ...[
            const SizedBox(height: Space.s3),
            card([
              line('Distance', '${q.distanceKm} km'),
              if (q.duration case final d?) line('Driving time', d),
              line('Tolls', q.tolls.format(), strong: true),
              if (q.plazas.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s1),
                  child: Text(
                    // The server names five at most; five may be all.
                    '${q.plazas.length >= 5 ? 'Plazas include' : 'Plazas'}: '
                    '${q.plazas.join(', ')}',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
              const SizedBox(height: Space.s3),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('tool-mileage'),
                      controller: _mileage,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: money,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Mileage',
                        suffixText: 'km/L',
                      ),
                    ),
                  ),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: TextField(
                      key: const Key('tool-price'),
                      controller: _price,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: money,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Diesel',
                        prefixText: '₹ ',
                        suffixText: '/L',
                      ),
                    ),
                  ),
                ],
              ),
              if (diesel != null) ...[
                line('Diesel', diesel.format()),
                line(
                  'Tolls and diesel',
                  (q.tolls + diesel).format(),
                  strong: true,
                  colour: c.primary,
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.only(top: Space.s2),
                  child: Text(
                    'Enter the lorry\'s mileage and the diesel price to add '
                    'the fuel.',
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ),
              const SizedBox(height: Space.s2),
              Text(
                'Tolls are from public plaza rates along the shortest road '
                'route, so treat them as a guide.',
                style: t.caption.copyWith(color: c.textDim),
              ),
            ]),
          ],
          // F-164: off until BE-35 is deployed.
          if (Flags.fuelPrices) ...[
            const SizedBox(height: Space.s6),
            Text("Today's fuel price", style: t.titleM.copyWith(color: c.text)),
            const SizedBox(height: Space.s3),
            CityField(controller: _fuelAt, label: 'City', onChanged: (_) {}),
            const SizedBox(height: Space.s3),
            OutlinedButton(
              onPressed: _checking ? null : _checkFuel,
              child: _checking
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Check the price'),
            ),
            if (_fuelError case final e?) ...[
              const SizedBox(height: Space.s2),
              Text(e, style: t.body.copyWith(color: c.danger)),
            ],
            if (_fuel case final f?) ...[
              const SizedBox(height: Space.s3),
              card([
                if (f.live) ...[
                  Text(
                    'Today in ${f.place}',
                    style: t.bodyStrong.copyWith(color: c.text),
                  ),
                  if (f.diesel case final d?) line('Diesel', '${d.format()}/L'),
                  if (f.petrol case final p?) line('Petrol', '${p.format()}/L'),
                ] else
                  Text(
                    "Today's price for ${f.place} isn't available right now. "
                    'Try the state, or a nearby big city.',
                    style: t.body.copyWith(color: c.textMuted),
                  ),
              ]),
            ],
          ],
        ],
      ),
    );
  }
}
