import 'package:awajahi/core/error/api_error.dart';
import 'package:awajahi/core/net/api_client.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/books_repository.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:awajahi/features/money/screens/ai_history_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-154 — AI decisions and undo, against aiQueueController.

Map<String, dynamic> decided(
  String id, {
  String status = 'approved',
  String? ref,
  String action = 'create_expense',
}) => {
  'queue_id': id,
  'original_name': 'bill_$id.jpg',
  'status': status,
  'decided_at': '2026-10-17T10:00:00.000Z',
  'result_ref': ref,
  'suggested_action': {'type': action},
  'extracted_fields': {'vendor_name': 'AI read this', 'amount': 900},
  'final_fields': {'vendor_name': 'Bharat Petroleum', 'amount': 1200},
  'reject_reason': status == 'rejected' ? 'Not ours' : null,
};

class FakeApi implements ApiClient {
  FakeApi({this.deleteStatus});

  /// When set, the delete fails with this status.
  final int? deleteStatus;
  final calls = <String>[];

  @override
  Future<T> delete<T>(
    String path, {
    Object? body,
    String? idempotencyKey,
  }) async {
    calls.add('DELETE $path');
    if (deleteStatus != null) {
      throw ApiError.fromResponse({'message': 'nope'}, status: deleteStatus);
    }
    return null as T;
  }

  @override
  Future<T> post<T>(
    String path, {
    Object? body,
    String? idempotencyKey,
    Map<String, dynamic>? query,
  }) async {
    calls.add('POST $path');
    return null as T;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SessionAccess access(Map<String, Object?> grants) => SessionAccess(
  permissions: Permissions.fromJson(grants),
  isEntityLinked: false,
);

void main() {
  test('a decided item reads what was filed, not what the AI guessed', () {
    final i = AiQueueItem.fromJson(decided('Q1', ref: 'EXP-9'))!;
    expect(i.approved, isTrue);
    expect(i.resultRef, 'EXP-9');
    expect(i.summary.first, ('From', 'Bharat Petroleum'));
    expect(
      AiQueueItem.fromJson(decided('Q2', status: 'rejected'))!.rejectReason,
      'Not ours',
    );
  });

  group('undo', () {
    test('an approved expense: deleted first, then reversed', () async {
      final api = FakeApi();
      await BooksRepository(
        api,
      ).undoAi(AiQueueItem.fromJson(decided('Q1', ref: 'EXP-9'))!);
      expect(api.calls, [
        'DELETE /expenses/EXP-9',
        'POST /ai-queue/Q1/reverse',
      ]);
    });

    test('a filed document is removed from documents', () async {
      final api = FakeApi();
      await BooksRepository(api).undoAi(
        AiQueueItem.fromJson(
          decided('Q3', ref: 'DOC-4', action: 'attach_to_trip'),
        )!,
      );
      expect(api.calls.first, 'DELETE /documents/DOC-4');
    });

    test('already gone (a retry) is fine', () async {
      final api = FakeApi(deleteStatus: 404);
      await BooksRepository(
        api,
      ).undoAi(AiQueueItem.fromJson(decided('Q1', ref: 'EXP-9'))!);
      expect(api.calls.last, 'POST /ai-queue/Q1/reverse');
    });

    test('any other failure stops before reversing', () async {
      final api = FakeApi(deleteStatus: 403);
      await expectLater(
        BooksRepository(
          api,
        ).undoAi(AiQueueItem.fromJson(decided('Q1', ref: 'EXP-9'))!),
        throwsA(isA<ApiError>()),
      );
      expect(api.calls, ['DELETE /expenses/EXP-9']);
    });

    test('a rejected one just goes back', () async {
      final api = FakeApi();
      await BooksRepository(
        api,
      ).undoAi(AiQueueItem.fromJson(decided('Q2', status: 'rejected'))!);
      expect(api.calls, ['POST /ai-queue/Q2/reverse']);
    });
  });

  test('who may undo what', () {
    final approved = AiQueueItem.fromJson(decided('Q1', ref: 'EXP-9'))!;
    final rejected = AiQueueItem.fromJson(decided('Q2', status: 'rejected'))!;
    final updater = access({
      'expenses': ['read', 'update'],
    });
    expect(canUndoAi(rejected, updater).ok, isTrue);
    expect(canUndoAi(approved, updater).ok, isFalse);
    expect(canUndoAi(approved, updater).why, contains('expense it booked'));
    expect(
      canUndoAi(
        approved,
        access({
          'expenses': ['update', 'delete'],
        }),
      ).ok,
      isTrue,
    );
  });

  testWidgets('undo asks, says what goes, then calls', (tester) async {
    final books = _FakeBooks([
      AiQueueItem.fromJson(decided('Q1', ref: 'EXP-9'))!,
    ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          booksRepositoryProvider.overrideWithValue(books),
          accessProvider.overrideWithValue(
            access({
              '*': ['*'],
            }),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const AiHistoryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Approved'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('expense it booked is deleted'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Undo'));
    await tester.pumpAndSettle();
    expect(books.undone, ['Q1']);
    expect(find.text('Back in the inbox.'), findsOneWidget);
  });
}

class _FakeBooks implements BooksRepository {
  _FakeBooks(this.items);

  List<AiQueueItem> items;
  final undone = <String>[];

  @override
  Future<List<AiQueueItem>> aiHistory() async => items;

  @override
  Future<void> undoAi(AiQueueItem item) async {
    undone.add(item.id);
    items = [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
