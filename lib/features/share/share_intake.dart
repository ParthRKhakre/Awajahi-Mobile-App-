import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import '../capture/models/expense_draft.dart';
import '../documents/quick_upload_controller.dart';

/// Mobile sheet #27 / #28 — photos and PDFs shared into the app from the
/// gallery, WhatsApp, Files or any other app.
///
/// MainActivity copies each shared item into the cache and holds the list;
/// this side takes it once someone is signed in and asks what it is.

/// One shared file, already copied into app storage.
class SharedFile {
  const SharedFile({
    required this.path,
    required this.name,
    required this.mime,
  });

  final String path;
  final String name;
  final String mime;

  bool get isImage => mime.startsWith('image/');
  bool get isPdf => mime == 'application/pdf';

  static SharedFile? fromMap(Object? m) {
    if (m is! Map) return null;
    final path = m['path']?.toString();
    if (path == null || path.isEmpty) return null;
    return SharedFile(
      path: path,
      name: m['name']?.toString() ?? path.split('/').last,
      mime: m['mime']?.toString() ?? 'application/octet-stream',
    );
  }
}

/// The platform side. A seam so tests can stand in for Android.
class ShareChannel {
  const ShareChannel();

  static const _channel = MethodChannel('in.awajahi/share');

  /// Takes, and clears, whatever has been shared so far.
  Future<List<SharedFile>> take() async {
    try {
      final raw = await _channel.invokeListMethod<Object?>('take');
      return [for (final m in raw ?? const <Object?>[]) ?SharedFile.fromMap(m)];
    } on MissingPluginException {
      return const []; // Not Android, or a test without the channel.
    } on PlatformException {
      return const [];
    }
  }

  /// Called when something is shared while the app is already open.
  void onAvailable(VoidCallback callback) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedAvailable') callback();
    });
  }
}

final shareChannelProvider = Provider<ShareChannel>(
  (_) => const ShareChannel(),
);

/// What a set of shared files may become, for the signed-in role.
class ShareChoices {
  const ShareChoices({
    required this.asExpense,
    required this.readWithAi,
    required this.saveDocument,
  });

  /// One bill → an expense with it attached.
  final bool asExpense;

  /// Up to twenty papers → Quick upload, which reads and files them.
  final bool readWithAi;

  /// One paper → the document library, owner chosen by hand.
  final bool saveDocument;

  bool get any => asExpense || readWithAi || saveDocument;

  static ShareChoices of(List<SharedFile> files, Permissions perms) {
    final one = files.length == 1;
    final docs = perms.can(Res.documents, Act.create);
    return ShareChoices(
      asExpense: one && perms.can(Res.expenses, Act.create),
      readWithAi: docs,
      saveDocument: one && docs,
    );
  }
}

/// Sits above the router. Takes shared files whenever someone is signed in —
/// on launch, on sign-in, and when a share arrives while the app is open —
/// and opens the chooser.
class ShareIntakeHost extends ConsumerStatefulWidget {
  const ShareIntakeHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ShareIntakeHost> createState() => _ShareIntakeHostState();
}

class _ShareIntakeHostState extends ConsumerState<ShareIntakeHost> {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    ref.read(shareChannelProvider).onAvailable(_check);
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  /// Signed out, the files stay with Android until the person logs in, so a
  /// share is not lost on the login screen.
  Future<void> _check() async {
    if (_checking || !mounted) return;
    if (ref.read(authControllerProvider) is! AuthSignedIn) return;
    _checking = true;
    try {
      final files = await ref.read(shareChannelProvider).take();
      if (files.isEmpty || !mounted) return;
      unawaited(ref.read(routerProvider).push('/share', extra: files));
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (was, now) {
      if (now is AuthSignedIn && was is! AuthSignedIn) {
        // After the router has moved off the login screen.
        WidgetsBinding.instance.addPostFrameCallback((_) => _check());
      }
    });
    return widget.child;
  }
}

/// "Shared to Awajahi": what is this?
class ShareTargetScreen extends ConsumerWidget {
  const ShareTargetScreen({super.key, required this.files});

  final List<SharedFile> files;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final choices = ShareChoices.of(files, ref.watch(permissionsProvider));
    final one = files.length == 1;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Shared to Awajahi'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(Space.gutter),
        children: [
          _FilesSummary(files: files),
          const SizedBox(height: Space.s5),
          Text(
            one ? 'What is this?' : 'What are these?',
            style: t.titleM.copyWith(color: c.text),
          ),
          const SizedBox(height: Space.s3),
          if (choices.asExpense)
            _Choice(
              icon: Icons.receipt_long_outlined,
              title: 'A bill to record as an expense',
              body: 'Diesel, toll, repair… the bill is attached.',
              onTap: () => context.pushReplacement(
                '/capture/expense',
                extra: ExpenseDraft(
                  receiptPath: files.first.path,
                  receiptMime: files.first.mime,
                ),
              ),
            ),
          if (choices.readWithAi)
            _Choice(
              icon: Icons.auto_awesome_outlined,
              title: one ? 'Read it and file it' : 'Read them and file them',
              body:
                  'The server works out what each paper is (LR, e-way bill, '
                  'bill, POD) and you confirm. Needs signal.',
              onTap: () =>
                  context.pushReplacement('/documents/quick', extra: files),
            ),
          if (choices.saveDocument)
            _Choice(
              icon: Icons.folder_outlined,
              title: 'Save to documents',
              body: 'Choose the lorry, driver or party it belongs to.',
              onTap: () =>
                  context.pushReplacement('/documents/new', extra: files.first),
            ),
          if (!choices.any)
            Text(
              "Your role can't add expenses or documents, so there is "
              'nothing to do with this here. Ask the owner if you need to.',
              style: t.body.copyWith(color: c.textMuted),
            ),
          if (!one && choices.any && !choices.readWithAi)
            Text(
              'Share one file at a time to record it as an expense.',
              style: t.caption.copyWith(color: c.textDim),
            ),
        ],
      ),
    );
  }
}

class _FilesSummary extends StatelessWidget {
  const _FilesSummary({required this.files});

  final List<SharedFile> files;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final shown = files.take(3).toList();
    return Container(
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final f in shown)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Icon(
                    f.isPdf
                        ? Icons.picture_as_pdf_outlined
                        : Icons.image_outlined,
                    size: 18,
                    color: c.textMuted,
                  ),
                  const SizedBox(width: Space.s2),
                  Expanded(
                    child: Text(
                      f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.body.copyWith(color: c.text),
                    ),
                  ),
                ],
              ),
            ),
          if (files.length > shown.length)
            Text(
              'and ${files.length - shown.length} more',
              style: t.caption.copyWith(color: c.textDim),
            ),
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.cardBorder,
        child: Container(
          padding: const EdgeInsets.all(Space.s4),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: Row(
            children: [
              Icon(icon, color: c.primary),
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
              Icon(Icons.chevron_right, color: c.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

/// Puts shared files into the Quick upload batch as the screen opens.
class QuickUploadSeed extends ConsumerStatefulWidget {
  const QuickUploadSeed({super.key, required this.files, required this.child});

  final List<SharedFile> files;
  final Widget child;

  @override
  ConsumerState<QuickUploadSeed> createState() => _QuickUploadSeedState();
}

class _QuickUploadSeedState extends ConsumerState<QuickUploadSeed> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final left = await ref.read(quickUploadProvider.notifier).add([
        for (final f in widget.files) (path: f.path, name: f.name),
      ]);
      if (left > 0) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              '$left left out. A batch holds $quickUploadMaxFiles files.',
            ),
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
