import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/utils/system_clock.dart';

/// #26462 — lỗi ném ra SAU markDone (ghi điểm bán trong máy / dọn ảnh hỏng) đi nhánh lỗi chung ⇒ reschedule đưa dòng đã
/// xong về pending (gửi lại) hoặc markDead (đánh lỗi oan bản ghi đã lên máy chủ).
void main() {
  late AppDatabase db;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory(), 1);
    await db.setOwner(1);
  });
  tearDown(() => db.close());

  Future<int> doneRow() async {
    final id = await db.enqueue(SyncQueueEntriesCompanion.insert(
      entity: 'customer',
      op: 'create',
      clientUuid: 'c-1',
      payload: '{}',
      state: const Value('sending'),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      createdElapsed: SystemClock.nowMonotonicMs,
      bootId: SystemClock.bootId,
    ));
    await db.markDone(id, serverId: 55);
    return id;
  }

  test('reschedule KHÔNG hồi sinh dòng đã done', () async {
    final id = await doneRow();
    expect(await db.reschedule(id, nextAttemptAt: 0, attempts: 1, error: 'SqliteException'), isFalse);
    expect((await db.getEntryById(id))!.state, 'done', reason: 'lỗi cũ: về pending ⇒ gửi lại');
  });

  test('markDead KHÔNG đánh lỗi dòng đã done', () async {
    final id = await doneRow();
    expect(await db.markDead(id, '410'), isFalse);
    expect((await db.getEntryById(id))!.state, 'done');
  });

  test('dòng đang gửi vẫn lùi lịch / đánh dead bình thường', () async {
    final id = await db.enqueue(SyncQueueEntriesCompanion.insert(
      entity: 'customer',
      op: 'create',
      clientUuid: 'c-2',
      payload: '{}',
      state: const Value('sending'),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      createdElapsed: SystemClock.nowMonotonicMs,
      bootId: SystemClock.bootId,
    ));
    expect(await db.reschedule(id, nextAttemptAt: 0, attempts: 1), isTrue);
    expect((await db.getEntryById(id))!.state, 'pending');
    expect(await db.markDead(id, 'x'), isTrue);
  });
}
