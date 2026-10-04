import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../khata_controller.dart';

/// Open an account with a shop.
///
/// Only the name is required. GSTIN and PAN are validated server-side against
/// real patterns, so an almost-right one is a rejection rather than a stored
/// typo — which is why both are optional here and clearly labelled as such
/// rather than presented as fields to fill in.
class AddShopScreen extends ConsumerStatefulWidget {
  const AddShopScreen({super.key});

  @override
  ConsumerState<AddShopScreen> createState() => _AddShopScreenState();
}

class _AddShopScreenState extends ConsumerState<AddShopScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _gst = TextEditingController();
  final _pan = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _gst.dispose();
    _pan.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.of(context);
    final name = _name.text.trim();
    if (name.isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Give the shop a name.')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final shop = await ref
          .read(khataRepositoryProvider)
          .createShop(
            name: name,
            contactNumber: _phone.text,
            address: _address.text,
            gstNumber: _gst.text,
            panNumber: _pan.text,
          );
      if (!mounted) return;
      await ref.read(shopsProvider.notifier).refresh(background: true);
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('${shop.name} added.')));
      // Straight into the new shop's ledger: adding a shop is almost always
      // the first half of recording something taken from it.
      context.pushReplacement(
        '/khata/${Uri.encodeComponent(shop.shopId)}',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    InputDecoration field(String hint) => InputDecoration(
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: c.surface2,
      border: const OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide.none,
      ),
    );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Add a shop'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s4,
          Space.gutter,
          Space.s6,
        ),
        children: [
          Text('Name', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: field('Sharma Tyre House'),
          ),
          const SizedBox(height: Space.s4),

          Text('Phone', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: field('Optional'),
          ),
          const SizedBox(height: Space.s4),

          Text('Address', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _address,
            textCapitalization: TextCapitalization.words,
            maxLines: 2,
            minLines: 1,
            decoration: field('Optional'),
          ),
          const SizedBox(height: Space.s4),

          Text(
            'GSTIN and PAN',
            style: t.eyebrow.copyWith(color: c.textDim),
          ),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _gst,
            textCapitalization: TextCapitalization.characters,
            decoration: field('GSTIN (optional)'),
          ),
          const SizedBox(height: Space.s2),
          TextField(
            controller: _pan,
            textCapitalization: TextCapitalization.characters,
            decoration: field('PAN (optional)'),
          ),
          const SizedBox(height: Space.s2),
          Text(
            'Both are checked against the real formats, so leave them empty '
            'rather than approximate.',
            style: t.caption.copyWith(color: c.textDim),
          ),

          const SizedBox(height: Space.s6),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Add the shop'),
            ),
          ),
          const SizedBox(height: Space.s3),
          Text(
            // Unlike a ledger line, this one needs the server: the entry you
            // are about to record has to attach to a shop that exists.
            'Needs a connection — the shop has to exist before you can record '
            'anything against it.',
            style: t.caption.copyWith(color: c.textDim),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
