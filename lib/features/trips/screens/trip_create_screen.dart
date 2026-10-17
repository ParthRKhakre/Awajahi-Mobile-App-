import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../models/cities.dart';
import '../models/trip_draft.dart';
import '../models/ewb_reading.dart';
import '../models/saved_trip_draft.dart';
import '../models/trip_template.dart';
import '../trip_controller.dart';
import '../widgets/drafts_sheet.dart';
import '../widgets/ewb_pick.dart';
import '../widgets/template_sheet.dart';

/// F4-08, 09, 10 — three steps, not the web's six.
///
/// Each step collects exactly what the server requires and stops. The Next
/// button stays disabled until the step is satisfied, so nothing is ever
/// submitted only to come back as a 400 listing what was missing.
class TripCreateScreen extends ConsumerStatefulWidget {
  const TripCreateScreen({super.key, this.initial, this.initialStep = 0});

  /// Lets the preview harness open a later step with the earlier ones already
  /// satisfied. Always null in the app.
  final TripDraft? initial;
  final int initialStep;

  @override
  ConsumerState<TripCreateScreen> createState() => _TripCreateScreenState();
}

class _TripCreateScreenState extends ConsumerState<TripCreateScreen> {
  late int _step = widget.initialStep;
  late TripDraft _draft = widget.initial ?? const TripDraft();
  bool _submitting = false;
  String? _error;

  final _origin = TextEditingController();
  final _destination = TextEditingController();
  final _freight = TextEditingController();
  final _units = TextEditingController();
  final _rate = TextEditingController();
  final _hire = TextEditingController();
  final _ewb = TextEditingController();
  final _weight = TextEditingController();
  final _notes = TextEditingController();
  final _lr = TextEditingController();
  final _fm = TextEditingController();

  @override
  void initState() {
    super.initState();
    // The controllers are the source of truth for what is on screen and the
    // draft is the source of truth for what will be sent. They only start out
    // of step when a draft is handed in, so seed them from it.
    final d = widget.initial;
    if (d == null) return;
    _origin.text = d.origin;
    _destination.text = d.destination;
    _fm.text = d.fmNo;
    _lr.text = d.lr;
    if (d.freight.paise > 0) _freight.text = d.freight.toJson();
    if (!d.units.isZero) _units.text = d.units.label;
    if (d.rate.paise > 0) _rate.text = d.rate.toJson();
    if (d.hireCost.paise > 0) _hire.text = d.hireCost.toJson();
  }

  @override
  void dispose() {
    for (final ctrl in [
      _origin,
      _destination,
      _freight,
      _units,
      _rate,
      _hire,
      _lr,
      _fm,
      _ewb,
      _weight,
      _notes,
    ]) {
      ctrl.dispose();
    }
    super.dispose();
  }

  void _set(TripDraft next) => setState(() {
    _draft = next;
    _error = null;
  });

  /// True while a template's names are being looked up.
  bool _applying = false;

  // ── drafts (F-144) ─────────────────────────────────────────────────────

  /// The server draft this form is editing, once it has been saved or
  /// resumed. Later saves overwrite it; a created trip deletes it.
  String? _draftId;
  bool _savingDraft = false;

  /// What was last saved, so leaving after a save does not ask again.
  String? _savedForm;

  /// Set once the person chose to go, so PopScope lets the pop through.
  bool _leaving = false;

  bool get _unsaved =>
      !_submitting &&
      worthDrafting(_draft) &&
      _savedForm != draftFormData(_draft).toString();

  Future<bool> _saveDraft() async {
    setState(() => _savingDraft = true);
    final messenger = ScaffoldMessenger.of(context);
    final form = draftFormData(_draft);
    try {
      final id = await ref
          .read(tripRepositoryProvider)
          .saveDraft(form, draftId: _draftId);
      if (!mounted) return true;
      setState(() {
        _draftId = id ?? _draftId;
        _savedForm = form.toString();
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('Saved as a draft for 30 days.')),
      );
      return true;
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. The draft was not saved.' : e.message,
          ),
        ),
      );
      return false;
    } finally {
      if (mounted) setState(() => _savingDraft = false);
    }
  }

  /// Close, asking first if the form holds something unsaved — the web's
  /// "Save as draft before leaving?".
  Future<void> _leave() async {
    if (!_unsaved) {
      _go();
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save as a draft?'),
        content: const Text(
          'This trip is not finished. Save it to pick up later, here or on '
          'the web.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('Discard'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('stay'),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: const Text('Save draft'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'stay') return;
    if (choice == 'save' && !await _saveDraft()) return;
    _go();
  }

  /// PopScope reads `canPop` from the last build, so the pop waits a frame
  /// for the one that knows the person chose to go.
  void _go() {
    setState(() => _leaving = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.pop();
    });
  }

  Future<void> _openDrafts() async {
    final picked = await showModalBottomSheet<SavedTripDraft>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraftsSheet(currentId: _draftId),
    );
    if (picked == null || !mounted) return;
    setState(() => _applying = true);
    final names = await _names(
      hired: picked.formData['ownership_mode']?.toString() == 'supplier',
      supplierId: picked.formData['supplier_id']?.toString(),
    );
    if (!mounted) return;
    final next = restoreDraft(const TripDraft(), picked, names: names);
    _fill(next);
    setState(() {
      _draft = next;
      _draftId = picked.id;
      _savedForm = draftFormData(next).toString();
      _applying = false;
      _error = null;
      _step = 0;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Draft opened. Saving updates the same draft.'),
      ),
    );
  }

  /// Names for the ids a template or draft carries, from the pickers' own
  /// lists. Empty when there is no signal; the pickers then ask.
  Future<Map<String, String>> _names({
    required bool hired,
    String? supplierId,
  }) async {
    final repo = ref.read(tripRepositoryProvider);
    final names = <String, String>{};
    try {
      final lists = await Future.wait([
        repo.parties(),
        if (hired) repo.suppliers(),
      ]);
      for (final list in lists) {
        for (final o in list) {
          names[o.id] = o.label;
        }
      }
      final avail = await repo.availability(
        hired: hired,
        supplierId: supplierId,
        startDate: _draft.startDate,
      );
      for (final o in avail.drivers) {
        names[o.id] = o.label;
      }
    } catch (_) {}
    return names;
  }

  /// Every text box from [d], for a draft or template laid over the form.
  void _fill(TripDraft d) {
    _origin.text = d.origin;
    _destination.text = d.destination;
    _rate.text = d.rate.paise > 0 ? d.rate.toJson() : '';
    _hire.text = d.hireCost.paise > 0 ? d.hireCost.toJson() : '';
    _units.text = d.units.isZero ? '' : d.units.label;
    _freight.text = d.freight.paise > 0 ? d.freight.toJson() : '';
    _lr.text = d.lr;
    _fm.text = d.fmNo;
    _ewb.text = d.ewayBillNumber;
    _weight.text = d.guaranteedWeight;
    _notes.text = d.notes;
  }

  bool _readingEwb = false;

  /// F-142. The paper is kept on the draft (to file on the trip once it is
  /// made) and read by the server's AI; what it reads fills only the fields
  /// still empty, as the web does, so nothing typed is overwritten.
  Future<void> _readEwb() async {
    final picked = await pickEwbFile(context);
    if (picked == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    _set(
      _draft.copyWith(ewbFilePath: picked.file.path, ewbFileMime: picked.mime),
    );
    setState(() => _readingEwb = true);
    EwbReading reading;
    try {
      reading = await ref
          .read(tripRepositoryProvider)
          .readEwb(picked.file, mimeType: picked.mime);
    } catch (_) {
      reading = EwbReading.nothing;
    }
    if (!mounted) return;
    final (next, said) = fillFromEwb(_draft, reading);
    if (next.ewayBillNumber != _draft.ewayBillNumber) {
      _ewb.text = next.ewayBillNumber;
    }
    setState(() {
      _draft = next;
      _readingEwb = false;
    });
    messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  Future<void> _openTemplates() async {
    final tpl = await showModalBottomSheet<TripTemplate>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TemplateSheet(draft: _draft),
    );
    if (tpl != null && mounted) await _applyTemplate(tpl);
  }

  /// Fills the form from [tpl] (F-141). The template holds ids only, so the
  /// names are read from the same lists the pickers use; anything that no
  /// longer exists is left for the user to choose again.
  Future<void> _applyTemplate(TripTemplate tpl) async {
    setState(() => _applying = true);
    final repo = ref.read(tripRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    // Without signal the ids cannot be named; the route, rate and notes
    // still fill, and the pickers ask for the rest.
    final names = await _names(hired: tpl.hired, supplierId: tpl.supplierId);
    if (!mounted) return;
    final next = applyTemplate(_draft, tpl, names: names);
    _fill(next);
    setState(() {
      _draft = next;
      _applying = false;
      _error = null;
      _step = 0;
    });
    unawaited(repo.recordTemplateUse(tpl.id));
    final missing = [
      if (tpl.partyId != null && next.partyId == null) 'customer',
      if (tpl.driverId != null && next.driverId == null) 'driver',
      if (tpl.hired && tpl.supplierId != null && next.supplierId == null)
        'supplier',
    ];
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          missing.isEmpty
              ? '"${tpl.name}" filled in. Add the date and the FM number.'
              : '"${tpl.name}" filled in. Choose the ${missing.join(' and ')} '
                    'again, then the date and the FM number.',
        ),
      ),
    );
  }

  bool get _stepDone => switch (_step) {
    0 => _draft.step1Done,
    1 => _draft.step2Done,
    _ => _draft.step3Done,
  };

  Future<void> _submit() async {
    if (!_draft.canSubmit || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });

    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final trip = await ref
          .read(tripRepositoryProvider)
          .create(
            _draft,
            // One key for this trip, minted before the first attempt. A retry
            // must reuse it or a flaky connection books the trip twice.
            idempotencyKey: const Uuid().v4(),
          );
      var filed = true;
      final path = _draft.ewbFilePath;
      if (trip != null && path != null && File(path).existsSync()) {
        try {
          await ref
              .read(tripRepositoryProvider)
              .uploadEwb(
                trip.id,
                File(path),
                mimeType: _draft.ewbFileMime ?? ewbMimeOf(path),
                idempotencyKey: const Uuid().v4(),
              );
        } catch (_) {
          filed = false;
        }
      }
      final draftId = _draftId;
      if (draftId != null) {
        unawaited(
          ref
              .read(tripRepositoryProvider)
              .deleteDraft(draftId)
              .catchError((_) {}),
        );
      }
      await ref.read(tripListProvider.notifier).refresh();
      if (!mounted) return;
      _leaving = true;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            filed
                ? 'Trip ${trip?.reference ?? "created"}.'
                : 'Trip ${trip?.reference ?? "created"}. The e-way bill '
                      "paper wasn't filed — attach it from the trip.",
          ),
        ),
      );
      router.pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        // The server's own words where it gave any — it lists precisely which
        // field it refused, and that is more useful than anything generic.
        _error = _messageOf(e);
      });
    }
  }

  static String _messageOf(Object e) {
    final s = e.toString();
    if (s.contains('Couldn') || s.contains('reach')) {
      return "Couldn't reach the server. The trip was not created.";
    }
    final cleaned = s.replaceFirst('ApiError: ', '').trim();
    return cleaned.isEmpty ? "Couldn't create this trip." : cleaned;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return PopScope(
      canPop: _leaving || !_unsaved,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(_step == 0 ? Icons.close : Icons.arrow_back),
            onPressed: () => _step == 0 ? _leave() : setState(() => _step -= 1),
          ),
          title: const Text('New trip'),
          actions: [
            IconButton(
              tooltip: 'Drafts',
              icon: const Icon(Icons.edit_note),
              onPressed: _submitting || _applying ? null : _openDrafts,
            ),
            IconButton(
              tooltip: 'Save as draft',
              icon: const Icon(Icons.save_outlined),
              onPressed: _submitting || _savingDraft || !worthDrafting(_draft)
                  ? null
                  : () => _saveDraft(),
            ),
            IconButton(
              tooltip: 'Templates',
              icon: const Icon(Icons.bookmark_border),
              onPressed: _submitting || _applying ? null : _openTemplates,
            ),
          ],
        ),
        body: Column(
          children: [
            _Progress(step: _step),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  Space.s4,
                  Space.gutter,
                  Space.s8,
                ),
                children: [
                  switch (_step) {
                    0 => _StepRoute(
                      draft: _draft,
                      origin: _origin,
                      destination: _destination,
                      onChanged: _set,
                    ),
                    1 => _StepLorry(
                      draft: _draft,
                      hire: _hire,
                      onChanged: _set,
                    ),
                    _ => _StepMoney(
                      draft: _draft,
                      freight: _freight,
                      units: _units,
                      rate: _rate,
                      lr: _lr,
                      fm: _fm,
                      ewb: _ewb,
                      weight: _weight,
                      notes: _notes,
                      onChanged: _set,
                      onReadEwb: _readEwb,
                      readingEwb: _readingEwb,
                    ),
                  },
                  if (_error != null) ...[
                    const SizedBox(height: Space.s4),
                    Container(
                      padding: const EdgeInsets.all(Space.s3 + 1),
                      decoration: BoxDecoration(
                        color: c.tint(c.danger),
                        borderRadius: Radii.controlBorder,
                        border: Border.all(
                          color: c.danger.withValues(alpha: 0.30),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline, size: 17, color: c.danger),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              _error!,
                              style: context.text.label.copyWith(
                                color: c.danger,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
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
                // A disabled button that does not say why is indistinguishable
                // from a broken one — which is exactly how it gets reported.
                if (_step == 2 &&
                    !_stepDone &&
                    _draft.step3Blocker != null) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 14,
                        color: context.colors.textDim,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          _draft.step3Blocker!,
                          style: context.text.caption.copyWith(
                            color: context.colors.textDim,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Space.s2),
                ],
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: !_stepDone || _submitting
                        ? null
                        : () => _step < 2
                              ? setState(() => _step += 1)
                              : _submit(),
                    child: _submitting
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.onPrimary,
                            ),
                          )
                        : Text(
                            _step < 2 ? 'Next' : 'Create trip',
                            style: context.text.bodyStrong.copyWith(
                              color: c.onPrimary,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.step});

  final int step;

  static const _labels = ['Route', 'Lorry', 'Freight'];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        0,
        Space.gutter,
        Space.s2,
      ),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i != 0) const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: i <= step ? c.primary : c.border,
                      borderRadius: Radii.pillBorder,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _labels[i],
                    style: t.caption.copyWith(
                      color: i <= step ? c.primary : c.textDim,
                      fontWeight: i == step ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Step 1 ──────────────────────────────────────────────────────────────

class _StepRoute extends ConsumerWidget {
  const _StepRoute({
    required this.draft,
    required this.origin,
    required this.destination,
    required this.onChanged,
  });

  final TripDraft draft;
  final TextEditingController origin;
  final TextEditingController destination;
  final ValueChanged<TripDraft> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Label('Where is it going?'),
        _CityField(
          controller: origin,
          label: 'From',
          onChanged: (v) => onChanged(draft.copyWith(origin: v)),
        ),
        const SizedBox(height: Space.s3),
        _CityField(
          controller: destination,
          label: 'To',
          onChanged: (v) => onChanged(draft.copyWith(destination: v)),
        ),
        const SizedBox(height: Space.s5),
        _Label('Who is it for?'),
        _PickerField(
          hint: 'Choose a customer',
          value: draft.partyName,
          load: () => ref.read(tripRepositoryProvider).parties(),
          title: 'Customer',
          onPicked: (o) =>
              onChanged(draft.copyWith(partyId: o.id, partyName: o.label)),
        ),
        const SizedBox(height: Space.s5),
        _Label('When does it start?'),
        _DateField(
          value: draft.startDate,
          onPicked: (d) => onChanged(draft.copyWith(startDate: d)),
        ),
      ],
    );
  }
}

/// From / To, with the bundled city list offered as you type.
///
/// Deliberately an autocomplete over a plain field rather than a picker sheet:
/// a picker would make the list authoritative, and plenty of freight moves to
/// a mandi or a plant gate that is on no list. Typing anything is still
/// allowed and still submits — this only saves the common case from being
/// spelled out, and spelled differently by two people on two days.
class _CityField extends StatefulWidget {
  const _CityField({
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  State<_CityField> createState() => _CityFieldState();
}

class _CityFieldState extends State<_CityField> {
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

// ── Step 2 ──────────────────────────────────────────────────────────────

class _StepLorry extends ConsumerStatefulWidget {
  const _StepLorry({
    required this.draft,
    required this.hire,
    required this.onChanged,
  });

  final TripDraft draft;
  final TextEditingController hire;
  final ValueChanged<TripDraft> onChanged;

  @override
  ConsumerState<_StepLorry> createState() => _StepLorryState();
}

class _StepLorryState extends ConsumerState<_StepLorry> {
  /// The last availability answer, kept so picking a lorry can look up its
  /// usual driver without a second round trip. `/trips/availability` returns
  /// trucks and drivers together, so both are already in hand.
  ({List<PickOption> trucks, List<PickOption> drivers})? _avail;

  Future<({List<PickOption> trucks, List<PickOption> drivers})> _load() async {
    final d = widget.draft;
    final result = await ref
        .read(tripRepositoryProvider)
        .availability(
          hired: d.hired,
          supplierId: d.supplierId,
          startDate: d.startDate,
        );
    _avail = result;
    return result;
  }

  /// Fills the driver in from the lorry, when the lorry has a usual one and
  /// that driver is available to this trip.
  ///
  /// A guess, and flagged as one. `Truck.current_driver_id` is who normally
  /// drives it, not who is driving it today, so the field stays editable and
  /// the form says where the value came from.
  void _pickTruck(PickOption truck) {
    final d = widget.draft;
    final linked = truck.linkedId;

    if (linked == null || linked.isEmpty) {
      // A lorry with no usual driver must clear a driver inferred from the
      // previous one, or the old guess silently survives the change.
      widget.onChanged(
        d.driverFromLorry
            ? d.copyWith(truckNo: truck.id, clearDriver: true)
            : d.copyWith(truckNo: truck.id),
      );
      return;
    }

    // Only a driver the availability call actually returned. One who has left
    // the fleet is still on the truck record, and offering them would be a
    // 400 on submit.
    PickOption? driver;
    for (final o in _avail?.drivers ?? const <PickOption>[]) {
      if (o.id == linked) {
        driver = o;
        break;
      }
    }
    if (driver == null) {
      widget.onChanged(d.copyWith(truckNo: truck.id));
      return;
    }

    widget.onChanged(
      d.copyWith(
        truckNo: truck.id,
        driverId: driver.id,
        driverName: driver.label,
        driverFromLorry: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.draft;
    final repo = ref.read(tripRepositoryProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Label('Whose lorry?'),
        Row(
          children: [
            Expanded(
              child: _Choice(
                label: 'Mine',
                selected: !d.hired,
                // Switching ownership invalidates the lorry, driver and
                // supplier: the availability call is scoped by it.
                onTap: () => widget.onChanged(
                  d.copyWith(
                    hired: false,
                    clearTruck: true,
                    clearDriver: true,
                    clearSupplier: true,
                  ),
                ),
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: _Choice(
                label: 'Hired',
                selected: d.hired,
                onTap: () => widget.onChanged(
                  d.copyWith(hired: true, clearTruck: true, clearDriver: true),
                ),
              ),
            ),
          ],
        ),

        if (d.hired) ...[
          const SizedBox(height: Space.s5),
          _Label('From which supplier?'),
          _PickerField(
            hint: 'Choose a supplier',
            value: d.supplierName,
            title: 'Supplier',
            load: () => repo.suppliers(),
            onPicked: (o) => widget.onChanged(
              d.copyWith(
                supplierId: o.id,
                supplierName: o.label,
                clearTruck: true,
              ),
            ),
          ),
        ],

        const SizedBox(height: Space.s5),
        _Label('Which lorry?'),
        _PickerField(
          hint: d.hired && d.supplierId == null
              ? 'Pick a supplier first'
              : 'Choose a lorry',
          value: d.truckNo,
          title: 'Lorry',
          enabled: !d.hired || d.supplierId != null,
          load: () async => (await _load()).trucks,
          onPicked: _pickTruck,
        ),

        const SizedBox(height: Space.s5),
        _Label('Driver', optional: true),
        _PickerField(
          hint: 'Choose a driver',
          value: d.driverName,
          title: 'Driver',
          load: () async => (await _load()).drivers,
          // Choosing by hand is no longer a guess.
          onPicked: (o) => widget.onChanged(
            d.copyWith(
              driverId: o.id,
              driverName: o.label,
              driverFromLorry: false,
            ),
          ),
        ),
        if (d.driverFromLorry) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                size: 13,
                color: context.colors.textDim,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Usually drives ${d.truckNo}. Change it if someone else is.',
                  style: context.text.caption.copyWith(
                    color: context.colors.textDim,
                  ),
                ),
              ),
            ],
          ),
        ],

        if (d.hired) ...[
          const SizedBox(height: Space.s5),
          _Label('What are you paying for it?'),
          _MoneyField(
            controller: widget.hire,
            hint: 'Hire cost',
            onChanged: (m) => widget.onChanged(d.copyWith(hireCost: m)),
          ),
          const SizedBox(height: 6),
          Text(
            'Required for a hired lorry.',
            style: context.text.caption.copyWith(color: context.colors.textDim),
          ),
        ],
      ],
    );
  }
}

// ── Step 3 ──────────────────────────────────────────────────────────────

class _StepMoney extends StatelessWidget {
  const _StepMoney({
    required this.draft,
    required this.freight,
    required this.units,
    required this.rate,
    required this.lr,
    required this.fm,
    required this.ewb,
    required this.weight,
    required this.notes,
    required this.onChanged,
    this.onReadEwb,
    this.readingEwb = false,
  });

  final TripDraft draft;
  final VoidCallback? onReadEwb;
  final bool readingEwb;
  final TextEditingController freight;
  final TextEditingController units;
  final TextEditingController rate;
  final TextEditingController lr;
  final TextEditingController fm;
  final TextEditingController ewb;
  final TextEditingController weight;
  final TextEditingController notes;
  final ValueChanged<TripDraft> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final lrOk = TripDraft.lrLooksValid(lr.text);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Label('How is it priced?'),
        Wrap(
          spacing: Space.s2,
          runSpacing: Space.s2,
          children: [
            for (final b in BillingType.values)
              _BillingChip(
                type: b,
                selected: draft.billing == b,
                onTap: () => onChanged(draft.copyWith(billing: b)),
              ),
          ],
        ),
        const SizedBox(height: Space.s5),

        if (draft.billing.isFixed) ...[
          _Label('What is the freight?'),
          _MoneyField(
            controller: freight,
            hint: 'Freight amount',
            onChanged: (m) => onChanged(draft.copyWith(freight: m)),
          ),
        ] else ...[
          _Label('How many ${draft.billing.unitLabel}?'),
          TextField(
            controller: units,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(hintText: draft.billing.unitLabel),
            onChanged: (v) => onChanged(
              draft.copyWith(units: Units.tryParse(v) ?? Units.zero),
            ),
          ),
          const SizedBox(height: Space.s5),
          _Label('Rate per ${draft.billing.unitSingular}'),
          _MoneyField(
            controller: rate,
            hint: 'Rate',
            onChanged: (m) => onChanged(draft.copyWith(rate: m)),
          ),
          const SizedBox(height: Space.s4),
          // Shown, not typed. The whole point of a rate is that the total
          // follows from it, and a freight amount the owner could edit away
          // from units × rate would make the invoice unexplainable later.
          _ComputedFreight(draft: draft),
        ],
        const SizedBox(height: Space.s5),
        _Label('FM number'),
        TextField(
          controller: fm,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'FM number'),
          onChanged: (v) => onChanged(draft.copyWith(fmNo: v)),
        ),
        const SizedBox(height: Space.s5),
        _Label('LR number', optional: true),
        TextField(
          controller: lr,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: 'LR number',
            errorText: lrOk
                ? null
                : 'Letters, numbers, - and / only, 3 to 30 characters.',
          ),
          onChanged: (v) => onChanged(draft.copyWith(lr: v)),
        ),
        const SizedBox(height: Space.s5),
        _MoreDetails(
          draft: draft,
          ewb: ewb,
          weight: weight,
          notes: notes,
          onChanged: onChanged,
          onReadEwb: onReadEwb,
          readingEwb: readingEwb,
        ),
        const SizedBox(height: Space.s5),
        Container(
          padding: const EdgeInsets.all(Space.s4),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: [
              _Summary(
                label: 'Route',
                value: '${draft.origin} → ${draft.destination}',
              ),
              _Summary(label: 'Customer', value: draft.partyName ?? '—'),
              _Summary(label: 'Lorry', value: draft.truckNo ?? '—'),
              if (draft.hired)
                _Summary(label: 'Hire cost', value: draft.hireCost.format()),
              if (!draft.billing.isFixed)
                _Summary(
                  label: draft.billing.label,
                  value:
                      '${draft.units.label} × ${draft.rate.format()}'
                      '  =  ${draft.computedFreight.format()}',
                ),
              _Summary(
                label: 'Starts',
                value: draft.startDate == null
                    ? '—'
                    : longDate(draft.startDate!),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// One pricing basis. Eight of them, so a Wrap rather than a row — at 1.35
/// text scale "Per litre" and "Per hour" will not sit on one line together.
class _BillingChip extends StatelessWidget {
  const _BillingChip({
    required this.type,
    required this.selected,
    required this.onTap,
  });

  final BillingType type;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? c.tint(c.primary) : Colors.transparent,
          borderRadius: Radii.pillBorder,
          border: Border.all(
            color: selected ? c.primary.withValues(alpha: 0.45) : c.border,
          ),
        ),
        child: Text(
          type.label,
          style: t.label.copyWith(
            color: selected ? c.primary : c.textMuted,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// units × rate, shown as the arithmetic rather than only the answer.
///
/// A freight figure an owner cannot reconstruct is one they cannot defend to
/// the customer, so the sum is on screen next to the total.
class _ComputedFreight extends StatelessWidget {
  const _ComputedFreight({required this.draft});

  final TripDraft draft;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final ready = !draft.units.isZero && draft.rate.paise > 0;

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Freight', style: t.label.copyWith(color: c.textMuted)),
                const SizedBox(height: 3),
                Text(
                  ready
                      ? '${draft.units.label} ${draft.billing.unitLabel} '
                            '× ${draft.rate.format()}'
                      : 'Enter both to see the total',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.caption.copyWith(color: c.textDim).tnum,
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s3),
          Text(
            ready ? draft.computedFreight.format() : '—',
            style: t.display
                .copyWith(fontSize: 22, color: ready ? c.text : c.textDim)
                .tnum,
          ),
        ],
      ),
    );
  }
}

/// Everything the web form collects that a booking does not require.
///
/// Folded away by default. The three-step form exists because the web's one
/// long page is the wrong shape for a phone at a loading point, and putting
/// an E-Way Bill number between an owner and a booked trip would undo that.
/// Open it and the fields are all there; ignore it and nothing is missing.
class _MoreDetails extends StatefulWidget {
  const _MoreDetails({
    required this.draft,
    required this.ewb,
    required this.weight,
    required this.notes,
    required this.onChanged,
    this.onReadEwb,
    this.readingEwb = false,
  });

  /// F-142: photograph or pick the e-way bill and fill the two fields below.
  final VoidCallback? onReadEwb;
  final bool readingEwb;

  final TripDraft draft;
  final TextEditingController ewb;
  final TextEditingController weight;
  final TextEditingController notes;
  final ValueChanged<TripDraft> onChanged;

  @override
  State<_MoreDetails> createState() => _MoreDetailsState();
}

class _MoreDetailsState extends State<_MoreDetails> {
  bool _open = false;

  /// How many optional fields carry something, so a folded section can say
  /// whether anything is inside it.
  int get _filled {
    final d = widget.draft;
    return [
      d.ewayBillNumber.isNotEmpty,
      d.ewbValidityDate != null,
      d.guaranteedWeight.trim().isNotEmpty,
      d.notes.trim().isNotEmpty,
    ].where((x) => x).length;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final d = widget.draft;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          borderRadius: Radii.controlBorder,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s2),
            child: Row(
              children: [
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: c.textMuted,
                ),
                const SizedBox(width: Space.s2),
                Text(
                  'More details',
                  style: t.label.copyWith(color: c.textMuted),
                ),
                const SizedBox(width: Space.s2),
                Text(
                  _filled == 0 ? 'optional' : '$_filled filled in',
                  style: t.caption.copyWith(
                    color: _filled == 0 ? c.textDim : c.primary,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_open) ...[
          const SizedBox(height: Space.s3),
          if (widget.onReadEwb != null) ...[
            OutlinedButton.icon(
              onPressed: widget.readingEwb ? null : widget.onReadEwb,
              icon: widget.readingEwb
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.document_scanner_outlined, size: 18),
              label: Text(
                widget.readingEwb
                    ? 'Reading the e-way bill…'
                    : d.ewbFilePath == null
                    ? 'Read it from a photo or PDF'
                    : 'Paper attached — read another',
              ),
            ),
            if (d.ewbFilePath != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () =>
                      widget.onChanged(d.copyWith(clearEwbFile: true)),
                  child: const Text("Don't file the paper on the trip"),
                ),
              ),
            const SizedBox(height: Space.s3),
          ],
          _Label('E-Way Bill number', optional: true),
          TextField(
            controller: widget.ewb,
            keyboardType: TextInputType.number,
            // Digits only, twelve of them, trimmed as it is typed — the same
            // rule the web applies. The server validates none of this.
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(TripDraft.ewbDigits),
            ],
            decoration: InputDecoration(
              hintText: '12-digit number',
              counterText: d.ewayBillNumber.isEmpty
                  ? null
                  : '${d.ewayBillNumber.length}/${TripDraft.ewbDigits}',
              errorText: d.ewbLooksValid ? null : 'Needs all 12 digits',
            ),
            onChanged: (v) => widget.onChanged(d.copyWith(ewayBillNumber: v)),
          ),
          const SizedBox(height: Space.s5),
          _Label('E-Way Bill valid until', optional: true),
          _DateField(
            value: d.ewbValidityDate,
            onPicked: (date) =>
                widget.onChanged(d.copyWith(ewbValidityDate: date)),
          ),
          const SizedBox(height: Space.s5),
          _Label('Guaranteed weight', optional: true),
          TextField(
            controller: widget.weight,
            // Free text, because the field is a String on the model: a fleet
            // writes "25 MT" as readily as "25", and refusing the first would
            // be a rule the server does not have.
            decoration: const InputDecoration(hintText: 'e.g. 25 MT'),
            onChanged: (v) => widget.onChanged(d.copyWith(guaranteedWeight: v)),
          ),
          const SizedBox(height: Space.s5),
          _Label('Notes', optional: true),
          TextField(
            controller: widget.notes,
            maxLines: 3,
            maxLength: TripDraft.notesLimit,
            decoration: const InputDecoration(
              hintText: 'Anything the driver or the office should know',
            ),
            onChanged: (v) => widget.onChanged(d.copyWith(notes: v)),
          ),
        ],
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2 + 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(width: Space.s4),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: t.label.copyWith(color: c.text).tnum,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared bits ─────────────────────────────────────────────────────────

class _Label extends StatelessWidget {
  const _Label(this.text, {this.optional = false});

  final String text;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          Text(text, style: t.label.copyWith(color: c.textMuted)),
          if (optional) ...[
            const SizedBox(width: 6),
            Text('optional', style: t.caption.copyWith(color: c.textDim)),
          ],
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: selected ? c.tint(c.primary) : Colors.transparent,
          borderRadius: Radii.controlBorder,
          border: Border.all(
            color: selected ? c.primary.withValues(alpha: 0.5) : c.border,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: context.text.body.copyWith(
            color: selected ? c.primary : c.textMuted,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _MoneyField extends StatelessWidget {
  const _MoneyField({
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<Money> onChanged;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(labelText: hint, prefixText: '₹ '),
      // tryParse, never parse: a half-typed "1." must not throw on every
      // keystroke, it just is not a number yet.
      onChanged: (v) => onChanged(Money.tryParse(v) ?? Money.zero),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.value, required this.onPicked});

  final DateTime? value;
  final ValueChanged<DateTime> onPicked;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final now = nowIst();
        final picked = await showDatePicker(
          context: context,
          initialDate: value ?? now,
          // A trip can be back-dated but not booked years out.
          firstDate: DateTime(now.year - 2),
          lastDate: DateTime(now.year + 1),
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
            Icon(Icons.calendar_today_outlined, size: 17, color: c.textDim),
            const SizedBox(width: Space.s3),
            Text(
              value == null ? 'Choose a date' : longDate(value!),
              style: t.body
                  .copyWith(color: value == null ? c.textDim : c.text)
                  .tnum,
            ),
          ],
        ),
      ),
    );
  }
}

/// A field that opens a searchable sheet. The options are fetched when the
/// sheet opens rather than up front, so a step the user never reaches costs
/// no requests.
class _PickerField extends StatelessWidget {
  const _PickerField({
    required this.hint,
    required this.value,
    required this.title,
    required this.load,
    required this.onPicked,
    this.enabled = true,
  });

  final String hint;
  final String? value;
  final String title;
  final Future<List<PickOption>> Function() load;
  final ValueChanged<PickOption> onPicked;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: !enabled
          ? null
          : () async {
              final picked = await showModalBottomSheet<PickOption>(
                context: context,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => _PickerSheet(title: title, load: load),
              );
              if (picked != null) onPicked(picked);
            },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        decoration: BoxDecoration(
          color: enabled ? c.surface1 : c.surface1.withValues(alpha: 0.5),
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                value ?? hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(
                  color: value == null ? c.textDim : c.text,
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

class _PickerSheet extends StatefulWidget {
  const _PickerSheet({required this.title, required this.load});

  final String title;
  final Future<List<PickOption>> Function() load;

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  late Future<List<PickOption>> _future;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _future = widget.load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      height: MediaQuery.sizeOf(context).height * 0.72,
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        0,
      ),
      child: Column(
        children: [
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: c.textMuted.withValues(alpha: 0.4),
              borderRadius: Radii.pillBorder,
            ),
          ),
          const SizedBox(height: Space.s4),
          Row(
            children: [
              Text(widget.title, style: t.titleM),
              const Spacer(),
              IconButton(
                tooltip: 'Close',
                icon: Icon(Icons.close, size: 20, color: c.textMuted),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: Space.s2),
          TextField(
            autofocus: false,
            decoration: const InputDecoration(hintText: 'Search'),
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
          ),
          const SizedBox(height: Space.s3),
          Expanded(
            child: FutureBuilder<List<PickOption>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(
                    child: Text(
                      "Couldn't load these.",
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                  );
                }
                final all = snap.data ?? const <PickOption>[];
                final rows = _query.isEmpty
                    ? all
                    : all
                          .where((o) => o.label.toLowerCase().contains(_query))
                          .toList();

                if (rows.isEmpty) {
                  return Center(
                    child: Text(
                      all.isEmpty ? 'Nothing to choose from yet.' : 'No match.',
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                  );
                }

                return ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: c.border),
                  itemBuilder: (context, i) {
                    final o = rows[i];
                    return InkWell(
                      onTap: () => Navigator.of(context).pop(o),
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
                                    o.label,
                                    style: t.body.copyWith(color: c.text),
                                  ),
                                  if (o.sublabel != null) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      o.sublabel!,
                                      style: t.caption.copyWith(
                                        color: c.textDim,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            // Labelled, not hidden: a lorry that is out today may
                            // still be the one being booked, and the server
                            // allows it.
                            if (o.busy)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: c.tint(c.warning),
                                  borderRadius: Radii.pillBorder,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'On a trip',
                                      style: t.caption.copyWith(
                                        color: c.warning,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
