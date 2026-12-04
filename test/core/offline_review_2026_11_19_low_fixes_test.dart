import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/features/customer/data/datasources/customer_local_data_source.dart';

/// Hàng đợi hỏng lúc ghi (đầy bộ nhớ, app bị giết…) — điểm bán trong máy phải lùi theo.
class _EnqueueHong extends AppDatabase {
  _EnqueueHong() : super(NativeDatabase.memory(), 1);
  @override
  Future<int> enqueue(SyncQueueEntriesCompanion entry) async => throw StateError('hỏng');
}

/// Rà soát online/offline 19/11/2026 — các điểm mức thấp (#25632).
void main() {
  test('tạo điểm bán ngoại tuyến: xếp hàng hỏng ⇒ không để lại điểm bán «chờ gửi» không có dòng hàng đợi', () async {
    final db = _EnqueueHong();
    addTearDown(db.close);
    await expectLater(
      CustomerLocalDataSource(db).createCustomerOffline({'name': 'Tạp hoá A', 'address': 'HN', 'route_ids': [1]}),
      throwsStateError,
    );
    expect(await db.select(db.localCustomers).get(), isEmpty);
  });

  test('đặt lại lùi lịch chỉ dòng chờ của người đang đăng nhập', () async {
    final db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    final now = DateTime.now().millisecondsSinceEpoch;
    Future<int> them(String uuid) => db.enqueue(SyncQueueEntriesCompanion.insert(
          entity: 'visit',
          op: 'create',
          clientUuid: uuid,
          payload: '{}',
          attempts: const Value(3),
          nextAttemptAt: Value(now + 600000),
          createdAt: now,
          createdElapsed: now,
          bootId: 'b',
        ));
    final cuaNguoiKhac = await them('a');
    await db.setOwner(2);
    final cuaToi = await them('b');

    await db.recoverOrphanedSendingEntries(resetPendingBackoff: true);

    expect((await db.getEntryById(cuaToi))!.nextAttemptAt, isNull);
    final khac = (await db.getEntryById(cuaNguoiKhac))!;
    expect(khac.nextAttemptAt, now + 600000);
    expect(khac.attempts, 3);
  });

  test('markDone không có mã (409 / 422 «đã check-out») giữ mã server đã ghi, không đè NULL', () async {
    final db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await db.enqueue(SyncQueueEntriesCompanion.insert(
          entity: 'visit_photo',
          op: 'create',
          clientUuid: 'p',
          payload: '{}',
          createdAt: now,
          createdElapsed: now,
          bootId: 'b',
        ));
    await db.markDone(id, serverId: 77);
    await db.markDone(id);
    expect((await db.getEntryById(id))!.serverId, 77);
  });
}
