import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../munshi_controller.dart';
import '../models/munshi.dart';
import '../widgets/action_card.dart';

/// Phase 13 — ask Munshi.
///
/// A thread, because that is the shape of the interaction, with one thing said
/// plainly at the top: Munshi answers and proposes, and records nothing on its
/// own. Every proposal below arrives as a card with a button.
///
/// The thread is local. `askMunshi` reads fresh company data for every
/// question and carries no history, so what is on screen is this app's record
/// of the exchange and not context the server will use — which is why the
/// starter questions are all whole questions rather than openers.
class MunshiScreen extends ConsumerStatefulWidget {
  const MunshiScreen({super.key});

  @override
  ConsumerState<MunshiScreen> createState() => _MunshiScreenState();
}

class _MunshiScreenState extends ConsumerState<MunshiScreen> {
  final _input = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _input.text).trim();
    if (text.isEmpty) return;
    _input.clear();
    _scrollToEnd();
    await ref.read(munshiChatProvider.notifier).ask(text);
    _scrollToEnd();
  }

  Future<void> _sendReceipt(ImageSource source) async {
    final shot = await ImagePicker().pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 2000,
    );
    if (shot == null) return;

    // The server takes 15 MB, but the vision model behind it rejects a base64
    // payload over roughly 4 MB — and base64 inflates by a third. Compressing
    // here is the difference between an answer and a 500 after a slow upload
    // at a fuel stop.
    var file = File(shot.path);
    try {
      final dir = await getTemporaryDirectory();
      final out =
          '${dir.path}/munshi_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final result = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        out,
        quality: 75,
        minWidth: 1600,
        minHeight: 1600,
      );
      if (result != null) file = File(result.path);
    } catch (_) {
      // Compression is an optimisation, not a requirement.
    }

    if (!mounted) return;
    _scrollToEnd();
    await ref
        .read(munshiChatProvider.notifier)
        .sendReceipt(file, note: _input.text);
    _input.clear();
    _scrollToEnd();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = ref.watch(munshiChatProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Munshi'),
        actions: [
          if (!state.isEmpty)
            IconButton(
              tooltip: 'Clear this thread',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: () => ref.read(munshiChatProvider.notifier).clear(),
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: state.isEmpty
                ? _Opening(onAsk: _send)
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(
                      Space.gutter,
                      Space.s3,
                      Space.gutter,
                      Space.s4,
                    ),
                    itemCount: state.turns.length + (state.busy ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i >= state.turns.length) return const _Thinking();
                      return _Bubble(turn: state.turns[i], index: i);
                    },
                  ),
          ),
          _Composer(
            controller: _input,
            busy: state.busy,
            onSend: _send,
            onCamera: () => _sendReceipt(ImageSource.camera),
            onGallery: () => _sendReceipt(ImageSource.gallery),
          ),
        ],
      ),
    );
  }
}

/// The empty state, which is also where the feature explains itself.
class _Opening extends ConsumerWidget {
  const _Opening({required this.onAsk});

  final void Function(String) onAsk;

  static const _suggestions = [
    'What did I spend on diesel this month?',
    'Which trips are running right now?',
    'How much has MH12AB1234 cost me this month?',
    'Add ₹4,200 diesel for MH12AB1234',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final pending = ref.watch(munshiPendingProvider);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s6,
        Space.gutter,
        Space.s4,
      ),
      children: [
        Icon(Icons.auto_awesome_outlined, size: 40, color: c.primary),
        const SizedBox(height: Space.s3),
        Text('Ask about your books', style: t.titleM.copyWith(color: c.text)),
        const SizedBox(height: Space.s2),
        Text(
          'Munshi can read your trips, lorries, drivers and this month’s '
          'spending, and can work out an expense from a photo of a bill. '
          'It never records anything by itself — anything it proposes comes '
          'with a button.',
          style: t.body.copyWith(color: c.textMuted, height: 1.5),
        ),
        const SizedBox(height: Space.s5),
        Text('Try', style: t.eyebrow.copyWith(color: c.textDim)),
        const SizedBox(height: Space.s2),
        for (final s in _suggestions) ...[
          _Suggestion(text: s, onTap: () => onAsk(s)),
          const SizedBox(height: Space.s2),
        ],
        const SizedBox(height: Space.s3),
        Text(
          // No memory between questions, said before somebody discovers it by
          // asking a follow-up and getting a non-sequitur.
          'Each question is answered on its own — Munshi does not remember the '
          'last one, so ask whole questions.',
          style: t.caption.copyWith(color: c.textDim),
        ),
        pending.maybeWhen(
          data: (n) => n == 0
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Space.s4),
                  child: Text(
                    '$n imported transaction${n == 1 ? '' : 's'} '
                    '${n == 1 ? 'is' : 'are'} waiting to be reviewed on the '
                    'web — the bank-statement importer is not on the phone.',
                    style: t.caption.copyWith(color: c.warning),
                  ),
                ),
          orElse: () => const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _Suggestion extends StatelessWidget {
  const _Suggestion({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: Radii.controlBorder,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Space.s3),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Text(text, style: context.text.body.copyWith(color: c.text)),
      ),
    );
  }
}

class _Bubble extends ConsumerWidget {
  const _Bubble({required this.turn, required this.index});

  final MunshiTurn turn;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final mine = turn.author == TurnAuthor.you;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.82,
            ),
            padding: const EdgeInsets.all(Space.s3),
            decoration: BoxDecoration(
              color: mine ? c.tint(c.primary) : c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(
                color: turn.failed ? c.danger : (mine ? c.primary : c.border),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (turn.imagePath != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(turn.imagePath!),
                      height: 140,
                      fit: BoxFit.cover,
                      // A temp file can be swept while the thread is still on
                      // screen; a missing receipt should not take the bubble
                      // with it.
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                  const SizedBox(height: Space.s2),
                ],
                Text(
                  turn.text,
                  style: t.body.copyWith(
                    color: turn.failed ? c.danger : c.text,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
          if (turn.reply?.action != null) ...[
            const SizedBox(height: Space.s2),
            MunshiActionCard(
              action: turn.reply!.action!,
              recorded: turn.recorded,
              onRecord: () async {
                final messenger = ScaffoldMessenger.of(context);
                final err = await ref
                    .read(munshiChatProvider.notifier)
                    .record(index);
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      err?.message ??
                          'Queued. It will send when you have signal.',
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(bottom: Space.s3),
      child: Align(
        alignment: Alignment.centerLeft,
        child: SkeletonBox(width: 180, height: 44, radius: 12),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.busy,
    required this.onSend,
    required this.onCamera,
    required this.onGallery,
  });

  final TextEditingController controller;
  final bool busy;
  final void Function([String?]) onSend;
  final VoidCallback onCamera;
  final VoidCallback onGallery;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s2,
          Space.gutter,
          Space.s2,
        ),
        decoration: BoxDecoration(
          color: c.surface2,
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Photograph a bill',
              icon: const Icon(Icons.photo_camera_outlined),
              onPressed: busy ? null : onCamera,
            ),
            IconButton(
              tooltip: 'Choose a photo',
              icon: const Icon(Icons.image_outlined),
              onPressed: busy ? null : onGallery,
            ),
            Expanded(
              child: TextField(
                controller: controller,
                enabled: !busy,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => onSend(),
                decoration: InputDecoration(
                  hintText: 'Ask about your books',
                  isDense: true,
                  filled: true,
                  fillColor: c.surface1,
                  border: const OutlineInputBorder(
                    borderRadius: Radii.pillBorder,
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: Space.s4,
                    vertical: Space.s3,
                  ),
                ),
              ),
            ),
            const SizedBox(width: Space.s2),
            IconButton.filled(
              tooltip: 'Send',
              onPressed: busy ? null : () => onSend(),
              icon: const Icon(Icons.arrow_upward, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}
