import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'models/munshi.dart';

/// Phase 13 — asking Munshi, and doing something with the answer.
///
/// ## What the app gates, and why it has to
///
/// `munshiRoutes.js` mounts `router.use(authenticate)` and **no `authorise`**.
/// `askMunshi` then builds its prompt out of the whole tenant: every truck,
/// every driver, every party and supplier, this month's category totals, the
/// last twenty-five transactions, and — for each active trip — the freight it
/// was booked at, the hire cost, expenses so far and the net profit.
///
/// That is precisely the set of figures 0.9.9 spent a release keeping away from
/// outside parties. A supplier with a login could ask "what did you make on my
/// loads last month" and be answered from our own margin. So [canUseMunshi] is
/// [SessionAccess.canSeeMoney] — both halves of the ledger, and not entity
/// linked — and it is the only gate in existence. **BE-21** is the ticket to
/// put an `authorise` on the route; until it lands, a role that should not see
/// the P&L must not be shown the door to it.
class MunshiRepository {
  MunshiRepository(this._api, this._outbox, this._tenantId);

  final ApiClient _api;
  final Outbox _outbox;
  final String _tenantId;

  /// `GET /api/munshi/counts` → `{ pending: N }`.
  ///
  /// Draft expenses that came in from a bank statement import and are waiting
  /// to be reviewed. Flat, with no `success` wrapper, like the rest of this
  /// controller.
  Future<int> pendingCount() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/munshi/counts');
    return (res['pending'] as num?)?.toInt() ?? 0;
  }

  /// `POST /api/munshi/ask`.
  ///
  /// One request, one reply — there is no streaming and no conversation on the
  /// server. Every question is answered against freshly-read company data and
  /// nothing else: **Munshi has no memory of the previous turn**, so the thread
  /// on screen is this app's record of the exchange, not context the server
  /// will use. A follow-up like "and last month?" will not land, which is why
  /// the screen's suggestions are all whole questions.
  Future<MunshiReply> ask(String question) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/munshi/ask',
      body: {'question': question.trim()},
    );
    return MunshiReply.fromJson(res);
  }

  /// `POST /api/munshi/upload` — multipart, field name `file`.
  ///
  /// The server caps at 15 MB and accepts JPEG, PNG, WebP, GIF and PDF. The
  /// practical ceiling is lower: `LLMService` notes that base64 inflates by
  /// about a third and the vision model rejects anything over roughly 4 MB, so
  /// the caller compresses before getting here — a failure after a slow upload
  /// at a fuel stop is the worst possible way to find out.
  ///
  /// Sent directly rather than queued, and that is the point of it: the whole
  /// interaction is "read this and tell me what it says". There is nothing to
  /// record until the answer comes back, and a queued read would return its
  /// reply to nobody.
  Future<MunshiReply> uploadReceipt(
    File file, {
    String? note,
    String mime = 'image/jpeg',
  }) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '/munshi/upload',
      file: file,
      fileField: 'file',
      fields: {
        if (note != null && note.trim().isNotEmpty) 'question': note.trim(),
      },
      contentType: mime,
    );
    return MunshiReply.fromJson(res);
  }

  /// Record what Munshi proposed.
  ///
  /// Goes through the outbox on `/expenses`, exactly like an expense typed
  /// into the capture sheet — same route, same idempotency key, same pending
  /// row in the queue card. Munshi is a way of filling the form, not a
  /// separate way of writing to the books.
  ///
  /// No `attachmentPath`: when a receipt was uploaded the server already
  /// stored it and returned the key, and [ProposedExpense.toJson] carries it
  /// as `attachments`. Handing the outbox a local file as well would upload a
  /// second copy and orphan the first.
  Future<void> record(ProposedExpense expense) {
    return _outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/expenses',
      body: expense.toJson(),
      label: expense.outboxLabel,
    );
  }
}

final munshiRepositoryProvider = Provider<MunshiRepository>((ref) {
  return MunshiRepository(
    ref.watch(apiClientProvider),
    ref.watch(outboxProvider),
    ref.watch(tenantIdProvider),
  );
});

/// Whether this session may talk to Munshi at all.
///
/// See the note on [MunshiRepository]: the prompt carries per-trip freight,
/// hire cost and net profit for the whole company, and the route has no
/// authorisation of its own.
bool canUseMunshi(SessionAccess access) => access.canSeeMoney;

final canUseMunshiProvider = Provider<bool>(
  (ref) => canUseMunshi(ref.watch(accessProvider)),
);

/// Statement drafts waiting to be reviewed.
///
/// Read when the screen opens. Nothing on the phone can action them — the
/// importers are desktop flows — so this is reported as a fact, not offered as
/// a task.
final munshiPendingProvider = FutureProvider.autoDispose<int>((ref) {
  return ref.watch(munshiRepositoryProvider).pendingCount();
});

class MunshiChatState {
  const MunshiChatState({this.turns = const [], this.busy = false});

  final List<MunshiTurn> turns;

  /// A question or an upload is in flight. Both take real seconds — a vision
  /// model reading a photo is not a fast request — so the screen shows it
  /// rather than looking dead.
  final bool busy;

  bool get isEmpty => turns.isEmpty;
}

final munshiChatProvider =
    NotifierProvider<MunshiChatController, MunshiChatState>(
      MunshiChatController.new,
    );

class MunshiChatController extends Notifier<MunshiChatState> {
  @override
  MunshiChatState build() => const MunshiChatState();

  Future<void> ask(String question) async {
    final q = question.trim();
    if (q.isEmpty || state.busy) return;

    state = MunshiChatState(
      turns: [
        ...state.turns,
        MunshiTurn(author: TurnAuthor.you, text: q),
      ],
      busy: true,
    );

    try {
      final reply = await ref.read(munshiRepositoryProvider).ask(q);
      _finish(
        MunshiTurn(author: TurnAuthor.munshi, text: reply.text, reply: reply),
      );
    } catch (e) {
      _finish(
        MunshiTurn(
          author: TurnAuthor.munshi,
          text: ApiError.from(e).message,
          failed: true,
        ),
      );
    }
  }

  Future<void> sendReceipt(
    File file, {
    String? note,
    String mime = 'image/jpeg',
  }) async {
    if (state.busy) return;

    state = MunshiChatState(
      turns: [
        ...state.turns,
        MunshiTurn(
          author: TurnAuthor.you,
          text: note?.trim().isNotEmpty == true ? note!.trim() : 'Receipt',
          imagePath: file.path,
        ),
      ],
      busy: true,
    );

    try {
      final reply = await ref
          .read(munshiRepositoryProvider)
          .uploadReceipt(file, note: note, mime: mime);
      _finish(
        MunshiTurn(author: TurnAuthor.munshi, text: reply.text, reply: reply),
      );
    } catch (e) {
      _finish(
        MunshiTurn(
          author: TurnAuthor.munshi,
          text: ApiError.from(e).message,
          failed: true,
        ),
      );
    }
  }

  void _finish(MunshiTurn turn) {
    state = MunshiChatState(turns: [...state.turns, turn], busy: false);
  }

  /// Queue the proposal on [index] and mark that turn done, so its card stops
  /// offering a button that would write the expense a second time.
  Future<ApiError?> record(int index) async {
    final turns = state.turns;
    if (index < 0 || index >= turns.length) return null;
    final expense = turns[index].reply?.action?.expense;
    if (expense == null) return null;

    try {
      await ref.read(munshiRepositoryProvider).record(expense);
      state = MunshiChatState(
        turns: [
          for (var i = 0; i < turns.length; i++)
            i == index ? turns[i].asRecorded() : turns[i],
        ],
        busy: state.busy,
      );
      return null;
    } catch (e) {
      return ApiError.from(e);
    }
  }

  void clear() => state = const MunshiChatState();
}
