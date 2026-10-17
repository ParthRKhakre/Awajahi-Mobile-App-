import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../company_controller.dart';
import '../models/company_profile.dart';

/// F-135 — what the company's invoices and bilties print.
///
/// The web splits this into Business info, Branding and Bank details tabs.
/// On a phone it is one scrolling form: the text fields save together with
/// one button, and each image saves the moment it is chosen, as on the web.
class CompanySettingsScreen extends ConsumerStatefulWidget {
  const CompanySettingsScreen({super.key});

  @override
  ConsumerState<CompanySettingsScreen> createState() =>
      _CompanySettingsScreenState();
}

class _CompanySettingsScreenState extends ConsumerState<CompanySettingsScreen> {
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _c = {
    for (final k in CompanyFields.all) k: TextEditingController(),
  };

  /// The profile the controllers were last filled from. A refresh that
  /// brings a different record refills them only while nothing is typed.
  CompanyProfile? _filledFrom;
  bool _filled = false;
  bool _dirty = false;
  bool _saving = false;
  BrandingAsset? _uploading;

  @override
  void initState() {
    super.initState();
    for (final c in _c.values) {
      c.addListener(_onTyped);
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// True while [_fill] writes the controllers, so their listeners do not
  /// mistake a refill for typing (and call setState in the middle of build).
  bool _filling = false;

  void _onTyped() {
    if (_filling || !_filled || _dirty) return;
    final changed = companyPatch(_filledFrom, _typed())..remove('slug');
    if (changed.isNotEmpty) setState(() => _dirty = true);
  }

  Map<String, String> _typed() => {
    for (final e in _c.entries) e.key: e.value.text,
  };

  void _fill(CompanyProfile? p) {
    _filling = true;
    for (final k in CompanyFields.all) {
      _c[k]!.text = p?[k] ?? '';
    }
    _filling = false;
    _filledFrom = p;
    _filled = true;
    _dirty = false;
  }

  Future<void> _save(CompanyAccess access) async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final messenger = ScaffoldMessenger.of(context);
    final before = ref.read(companyProvider).profile;
    final patch = companyPatch(before, _typed());
    if (patch.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Nothing changed.')));
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await ref
          .read(companyRepositoryProvider)
          .save(before == null ? companyCreateBody(patch) : patch);
      ref.read(companyProvider.notifier).saved(saved);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _fill(saved);
      });
      messenger.showSnackBar(const SnackBar(content: Text('Saved.')));
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was saved.' : e.message,
          ),
        ),
      );
    }
  }

  Future<void> _pick(BrandingAsset asset) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null || !mounted) return;
    await _run(
      asset,
      () => ref
          .read(companyRepositoryProvider)
          .uploadBranding(asset, File(picked.path)),
      done: '${asset.label} saved.',
    );
  }

  Future<void> _remove(BrandingAsset asset) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove the ${asset.label.toLowerCase()}?'),
        content: const Text(
          'Invoices cannot be made until all three images are on file.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(
      asset,
      () => ref.read(companyRepositoryProvider).removeBranding(asset),
      done: '${asset.label} removed.',
    );
  }

  Future<void> _run(
    BrandingAsset asset,
    Future<CompanyProfile> Function() write, {
    required String done,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _uploading = asset);
    try {
      final saved = await write();
      ref.read(companyProvider.notifier).saved(saved);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was changed.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _uploading = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = ref.watch(companyProvider);
    final access = ref.watch(companyAccessProvider);

    // See [CompanyAccess]: inside somebody else's company the server would
    // answer with the user's own record, so the screen says so and stops.
    if (!access.canView) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(title: const Text('Company')),
        body: const EmptyState(
          icon: Icons.business_outlined,
          title: "Only the owner's login",
          body:
              'Company details are changed from the owner\'s own account. '
              'Ask them, or use the web.',
        ),
      );
    }

    if (state.loaded &&
        (!_filled || (!_dirty && state.profile != _filledFrom))) {
      _fill(state.profile);
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Company'),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(companyProvider.notifier).refresh(),
        child: _body(context, state, access),
      ),
      bottomNavigationBar: access.canEdit && state.loaded
          ? _SaveBar(
              saving: _saving,
              dirty: _dirty,
              creating: state.profile == null,
              onSave: () => _save(access),
            )
          : null,
    );
  }

  Widget _body(BuildContext context, CompanyState state, CompanyAccess access) {
    const pad = EdgeInsets.fromLTRB(
      Space.gutter,
      Space.s3,
      Space.gutter,
      Space.s8,
    );

    if (!state.loaded && state.failed) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ErrorState(
              message: "Couldn't load the company",
              onRetry: () => ref.read(companyProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (!state.loaded) {
      return ListView(
        padding: pad,
        children: const [
          SkeletonBox(width: double.infinity, height: 72, radius: 12),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 220, radius: 12),
        ],
      );
    }

    final profile = state.profile;
    final edit = access.canEdit;

    Widget field(
      String key,
      String label, {
      bool required = false,
      String? hint,
      TextInputType? keyboard,
      TextCapitalization caps = TextCapitalization.none,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: TextFormField(
        controller: _c[key],
        enabled: edit && !_saving,
        keyboardType: keyboard,
        textCapitalization: caps,
        decoration: InputDecoration(
          labelText: required ? label : '$label (optional)',
          hintText: hint,
        ),
        validator: (v) {
          if (required && (v?.trim().isEmpty ?? true)) return 'Required';
          return CompanyRules.check(key, v ?? '');
        },
      ),
    );

    return Form(
      key: _form,
      child: ListView(
        padding: pad,
        children: [
          if (state.offline && state.fetchedAt != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: StaleChip(fetchedAt: state.fetchedAt!),
            ),
            const SizedBox(height: Space.s3),
          ],
          if (profile == null)
            _Notice(
              icon: Icons.info_outline,
              tone: context.colors.primary,
              title: 'No company details yet',
              body:
                  'Fill these in once. They are printed on every invoice and '
                  'bilty.',
            )
          else
            _Readiness(profile: profile),
          const SizedBox(height: Space.s4),
          const _Heading('Business'),
          field(
            CompanyFields.name,
            'Company name',
            required: true,
            caps: TextCapitalization.words,
          ),
          field(
            CompanyFields.legalName,
            'Legal name',
            hint: 'As registered for GST',
            caps: TextCapitalization.words,
          ),
          field(
            CompanyFields.gst,
            'GSTIN',
            caps: TextCapitalization.characters,
          ),
          field(CompanyFields.pan, 'PAN', caps: TextCapitalization.characters),
          field(
            CompanyFields.phone,
            'Phone',
            hint: '10-digit mobile',
            keyboard: TextInputType.phone,
          ),
          field(
            CompanyFields.email,
            'Email',
            keyboard: TextInputType.emailAddress,
          ),
          const SizedBox(height: Space.s2),
          const _Heading('Address'),
          field(
            CompanyFields.line1,
            'Address line 1',
            caps: TextCapitalization.words,
          ),
          field(
            CompanyFields.line2,
            'Address line 2',
            caps: TextCapitalization.words,
          ),
          field(CompanyFields.city, 'City', caps: TextCapitalization.words),
          field(CompanyFields.state, 'State', caps: TextCapitalization.words),
          field(
            CompanyFields.pincode,
            'PIN code',
            keyboard: TextInputType.number,
          ),
          const SizedBox(height: Space.s2),
          const _Heading('Bank details on invoices'),
          field(
            CompanyFields.holder,
            'Account holder',
            caps: TextCapitalization.words,
          ),
          field(CompanyFields.bank, 'Bank', caps: TextCapitalization.words),
          field(
            CompanyFields.account,
            'Account number',
            keyboard: TextInputType.number,
          ),
          field(
            CompanyFields.ifsc,
            'IFSC',
            caps: TextCapitalization.characters,
          ),
          const SizedBox(height: Space.s2),
          const _Heading('Logo, signature and stamp'),
          if (profile == null)
            Text(
              'Save the details above first, then add the images.',
              style: context.text.caption.copyWith(
                color: context.colors.textMuted,
              ),
            )
          else
            for (final a in BrandingAsset.values) ...[
              _BrandingRow(
                asset: a,
                objectPath: profile.branding[a],
                busy: _uploading == a,
                enabled: edit && _uploading == null,
                onPick: () => _pick(a),
                onRemove: () => _remove(a),
              ),
              const SizedBox(height: Space.s2),
            ],
          const SizedBox(height: Space.s2),
          Text(
            'A signature or stamp prints best as a PNG with a clear '
            'background. A photo of it on plain white paper also works.',
            style: context.text.caption.copyWith(color: context.colors.textDim),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s3),
    child: Text(
      text,
      style: context.text.eyebrow.copyWith(color: context.colors.textDim),
    ),
  );
}

/// The web's invoice-readiness strip: green when all three images are on
/// file, amber naming what is missing otherwise.
class _Readiness extends StatelessWidget {
  const _Readiness({required this.profile});

  final CompanyProfile profile;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final missing = profile.missingForInvoices;
    if (missing.isEmpty) {
      return _Notice(
        icon: Icons.check_circle_outline,
        tone: c.success,
        title: 'Ready for invoices',
        body: 'Logo, signature and stamp are all on file.',
      );
    }
    final names = missing.map((a) => a.label.toLowerCase()).toList();
    final list = names.length == 1
        ? names.first
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    return _Notice(
      icon: Icons.warning_amber_rounded,
      tone: c.warning,
      title: 'Add the $list',
      body: 'Invoices cannot be made until all three images are on file.',
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.icon,
    required this.tone,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      padding: const EdgeInsets.all(Space.s3 + 2),
      decoration: BoxDecoration(
        color: c.tint(tone),
        borderRadius: Radii.cardBorder,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: tone),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.bodyStrong.copyWith(color: c.text)),
                const SizedBox(height: 2),
                Text(body, style: t.caption.copyWith(color: c.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BrandingRow extends ConsumerWidget {
  const _BrandingRow({
    required this.asset,
    required this.objectPath,
    required this.busy,
    required this.enabled,
    required this.onPick,
    required this.onRemove,
  });

  final BrandingAsset asset;
  final String? objectPath;
  final bool busy;
  final bool enabled;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final path = objectPath;
    final limit = asset.pngOnly
        ? 'PNG, up to ${asset.maxBytes ~/ 1024} KB'
        : 'PNG, JPEG or WebP, up to ${asset.maxBytes ~/ (1024 * 1024)} MB';

    return Container(
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: path == null
                ? Icon(Icons.image_outlined, color: c.textDim)
                : ref
                      .watch(brandingImageUrlProvider(path))
                      .when(
                        data: (url) => url == null
                            ? Icon(Icons.image_outlined, color: c.textDim)
                            : Image.network(
                                url,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.broken_image_outlined,
                                  color: c.textDim,
                                ),
                              ),
                        loading: () =>
                            const SkeletonBox(width: 56, height: 56, radius: 8),
                        error: (_, _) =>
                            Icon(Icons.cloud_off_outlined, color: c.textDim),
                      ),
          ),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(asset.label, style: t.bodyStrong.copyWith(color: c.text)),
                const SizedBox(height: 2),
                Text(
                  path == null ? 'Not added · $limit' : limit,
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              ],
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.all(Space.s2),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else ...[
            TextButton(
              onPressed: enabled ? onPick : null,
              child: Text(path == null ? 'Add' : 'Change'),
            ),
            if (path != null)
              IconButton(
                tooltip: 'Remove ${asset.label.toLowerCase()}',
                onPressed: enabled ? onRemove : null,
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
          ],
        ],
      ),
    );
  }
}

class _SaveBar extends StatelessWidget {
  const _SaveBar({
    required this.saving,
    required this.dirty,
    required this.creating,
    required this.onSave,
  });

  final bool saving;
  final bool dirty;
  final bool creating;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return SafeArea(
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
        child: FilledButton(
          onPressed: saving || !(dirty || creating) ? null : onSave,
          child: saving
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.onPrimary,
                  ),
                )
              : Text(
                  creating ? 'Save company details' : 'Save changes',
                  style: t.bodyStrong.copyWith(color: c.onPrimary),
                ),
        ),
      ),
    );
  }
}
