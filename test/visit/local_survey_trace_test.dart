import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/features/route/presentation/screens/check_in_screen.dart';

/// #26665: trước khi cho nộp lại phiếu «đã nộp» mà máy chủ không thấy, phải chắc trên máy KHÔNG còn dấu vết phiếu đó đã /
/// đang lên máy chủ — kể cả khi lượt mở lại mang uuid phiên mới, phiếu nộp lúc lượt còn ngoại tuyến, phiếu gửi trực tuyến.
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory(), 1));
  tearDown(() => db.close());

  Future<int> enqueue(String entity, String uuid,
          {String? parent, Map<String, dynamic> payload = const {}, String state = 'pending', int? serverId}) =>
      db.enqueue(SyncQueueEntriesCompanion.insert(
        entity: entity,
        op: 'create',
        clientUuid: uuid,
        parentUuid: Value(parent),
        payload: jsonEncode(payload),
        createdAt: 0,
        createdElapsed: 0,
        bootId: 'b',
        state: Value(state),
        serverId: Value(serverId),
      ));

  test('phiếu chờ gửi của phiên hiện tại ⇒ trả dòng chờ (ưu tiên hơn dòng hỏng)', () async {
    await enqueue('form_submission', 'f0', parent: 'U1', payload: {'config_id': 909}, state: 'dead');
    final id = await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 909});
    final t = await localSurveyTrace(db, 'U1', 61916, 909);
    expect(t.row?.id, id);
    expect(t.sent, isFalse);
  });

  test('lượt mở lại mang uuid MỚI: tìm theo mã lượt trong phiếu', () async {
    final id = await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 909, 'visit_id': 61916});
    expect((await localSurveyTrace(db, 'U2', 61916, 909)).row?.id, id);
  });

  test('phiếu nộp lúc lượt còn ngoại tuyến (mã âm), lượt đã đồng bộ thành mã server, uuid phiên mới ⇒ vẫn tìm thấy', () async {
    await enqueue('visit', 'U1', state: 'done', serverId: 61916);
    final id = await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 909, 'visit_id': -123});
    expect((await localSurveyTrace(db, 'U2', 61916, 909)).row?.id, id);
  });

  test('phiếu gửi TRỰC TUYẾN (không có dòng hàng đợi) ⇒ nhận ra qua nhật ký đã gửi', () async {
    await db.into(db.syncSentLogs).insert(SyncSentLogsCompanion.insert(
          queueId: 0,
          entity: 'form_submission',
          op: 'create',
          clientUuid: 'f1',
          parentUuid: const Value('U1'),
          payload: jsonEncode({'visit_id': 61916, 'form_code': 909}),
          createdAt: 0,
          sentAt: 0,
          ownerUserId: const Value(1),
        ));
    final t = await localSurveyTrace(db, 'U9', 61916, 909);
    expect(t.row, isNull);
    expect(t.sent, isTrue);
  });

  test('phiếu của cấu hình / lượt khác ⇒ không tính', () async {
    await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 912});
    await enqueue('form_submission', 'f2', parent: 'X', payload: {'config_id': 909, 'visit_id': 5});
    final t = await localSurveyTrace(db, 'U1', 61916, 909);
    expect(t.row, isNull);
    expect(t.sent, isFalse);
  });

  test('dòng hỏng MỚI hơn dòng «đã gửi» cũ hơn của cùng phiếu ⇒ vẫn tính đã gửi, dòng trả về là bản mới nhất', () async {
    await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 909}, state: 'done');
    await enqueue('form_submission', 'f2', parent: 'U1', payload: {'config_id': 909}, state: 'dead');
    final t = await localSurveyTrace(db, 'U1', -5, 909);
    expect(t.sent, isTrue);
    expect(t.row?.state, 'dead', reason: 'dòng mới nhất là bản hỏng — xem được câu trả lời mới nhất khi mất mạng');
  });

  test('deadIds = MỌI dòng hỏng của đúng phiếu (xoá sau khi nộp lại), không dính phiếu / lượt khác', () async {
    final a = await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 909}, state: 'dead');
    final b = await enqueue('form_submission', 'f2', parent: 'U1', payload: {'config_id': 909}, state: 'dead');
    await enqueue('form_submission', 'f3', parent: 'U1', payload: {'config_id': 912}, state: 'dead');
    await enqueue('form_submission', 'f4', parent: 'X', payload: {'config_id': 909, 'visit_id': 5}, state: 'dead');
    final t = await localSurveyTrace(db, 'U1', 61916, 909);
    expect(t.deadIds.toSet(), {a, b});
  });

  test('nhiều dòng chờ của cùng phiếu ⇒ trả dòng MỚI nhất', () async {
    await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': 909});
    final newer = await enqueue('form_submission', 'f2', parent: 'U1', payload: {'config_id': 909});
    expect((await localSurveyTrace(db, 'U1', 61916, 909)).row?.id, newer);
  });

  test('mã lượt / mã cấu hình dạng chuỗi trong phiếu vẫn đọc được (không ném lỗi)', () async {
    final id = await enqueue('form_submission', 'f1', parent: 'U1', payload: {'config_id': '909', 'visit_id': '61916'});
    expect((await localSurveyTrace(db, 'U2', 61916, 909)).row?.id, id);
  });
}
