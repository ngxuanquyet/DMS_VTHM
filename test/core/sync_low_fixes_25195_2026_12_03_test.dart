import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/database/database_provider.dart';
import 'package:vthm_dms/core/network/api_client.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';
import 'package:vthm_dms/core/sync/sync_service.dart';
import 'package:vthm_dms/core/utils/system_clock.dart';
import 'package:vthm_dms/features/visit/data/datasources/visit_local_store.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_entity.dart';

/// Các lỗi mức Thấp của lõi đồng bộ (#25195, 03/12/2026).
class _Adapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions o) handle;
  final List<RequestOptions> calls = [];
  _Adapter(this.handle);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<List<int>>? requestStream, Future<void>? cancelFuture) {
    calls.add(options);
    return handle(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body, [int status = 200]) => ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;

  Future<_Adapter> setUpSync(Future<ResponseBody> Function(RequestOptions o) handle) async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    final adapter = _Adapter(handle);
    final dio = Dio(BaseOptions(baseUrl: 'https://api-app.vthmgroup.vn'))..httpClientAdapter = adapter;
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      apiClientProvider.overrideWithValue(ApiClient(dio)),
      connectivityProvider.overrideWith((ref) => ConnectivityNotifier()),
    ]);
    addTearDown(container.dispose);
    return adapter;
  }

  Future<int> enqueue(String entity, String op, String uuid, Object payload,
          {String? parent, String state = 'pending', int? serverId, int agoMs = 0, String? bootId}) =>
      db.enqueue(SyncQueueEntriesCompanion.insert(
        entity: entity,
        op: op,
        clientUuid: uuid,
        parentUuid: Value(parent),
        payload: payload is String ? payload : jsonEncode(payload),
        state: Value(state),
        serverId: Value(serverId),
        createdAt: DateTime.now().millisecondsSinceEpoch - agoMs,
        createdElapsed: SystemClock.nowMonotonicMs - agoMs,
        bootId: bootId ?? SystemClock.bootId,
      ));

  Future<SyncResult> sync({bool force = true}) => container.read(syncServiceProvider).syncQueue(force: force);

  test('1. phiếu nộp trước khi máy khởi động lại ⇒ queued_seconds tính theo giờ máy, không bỏ trống', () async {
    final bodies = <Map<String, dynamic>>[];
    await setUpSync((o) async {
      bodies.add(Map<String, dynamic>.from(o.data as Map));
      return _json({'success': true, 'data': {'id': 1}});
    });
    await enqueue('form_submission', 'create', 'f1', {'config_id': 1, 'visit_id': 901, 'answers': {}},
        agoMs: 600000, bootId: 'boot:truoc-khi-khoi-dong-lai');
    await sync();
    expect(bodies.single['queued_seconds'], inInclusiveRange(600, 610));
  });

  test('2. mục con chờ lượt cha KHÔNG tăng attempts, không lùi lịch kiểu lỗi', () async {
    await setUpSync((o) async => _json({'success': false, 'message': 'bảo trì'}, 503));
    await enqueue('visit', 'create', 'v1', {'customer_id': 101});
    final formId = await enqueue('form_submission', 'create', 'f1', {'config_id': 1, 'visit_id': -1, 'answers': {}}, parent: 'v1');
    await sync();
    final form = (await db.getEntryById(formId))!;
    expect(form.state, 'pending');
    expect(form.attempts, 0, reason: 'chờ cha không phải một lần gửi hỏng');
    final now = DateTime.now().millisecondsSinceEpoch;
    expect(form.nextAttemptAt ?? 0, inInclusiveRange(now + 20000, now + parentPendingRetryDelay.inMilliseconds),
        reason: 'lùi ngắn cố định — không lùi kiểu lỗi tới 300 giây, cũng không đến hạn mọi nhịp (vòng nóng)');
    // Lượt cha vẫn lùi lịch theo lỗi thật của nó.
    expect((await db.getEntryByClientUuid('v1'))!.attempts, 1);
  });

  test('3. «Gửi dữ liệu ngay» lúc đang có lượt chạy: chờ lượt đó xong rồi chạy lượt force, không chạy song song', () async {
    final gate = Completer<void>();
    var inFlight = 0;
    var maxInFlight = 0;
    final adapter = await setUpSync((o) async {
      inFlight++;
      maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
      try {
        if (!gate.isCompleted) await gate.future;
        return _json({'success': true, 'data': {'id': 1}});
      } finally {
        inFlight--;
      }
    });
    final first = await enqueue('form_submission', 'create', 'f1', {'config_id': 1, 'visit_id': 901, 'answers': {}});
    final running = sync();
    while (adapter.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    // Mục mới xếp SAU khi lượt đang chạy đã nạp lô ⇒ chỉ lượt force mới gửi nó.
    final second = await enqueue('form_submission', 'create', 'f2', {'config_id': 1, 'visit_id': 901, 'answers': {}});
    final forced = sync();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    await running;
    final result = await forced;
    expect((await db.getEntryById(first))!.state, 'done');
    expect((await db.getEntryById(second))!.state, 'done', reason: 'lời bấm force không được bị nuốt');
    expect(result.successCount, 1);
    expect(maxInFlight, 1, reason: 'không hai lượt gửi song song');
  });

  group('5. lệnh huỷ ngoại tuyến tới lượt server ĐÃ check-out', () {
    const serverCheckout = '2026-12-03T10:15:00+07:00';
    Future<VisitEntity> run(int status, String message, {bool listFails = false}) async {
      await setUpSync((o) async {
        if (o.method == 'GET' && o.path.startsWith('/dms/visits/mine')) {
          if (listFails) return _json({'success': false, 'message': 'lỗi'}, 500);
          return _json({
            'success': true,
            'data': [
              {'id': 901, 'customer_id': 101, 'customer_name': 'Đại lý A', 'visit_date': '2026-12-03',
                'checkin_at': '2026-12-03T09:55:00+07:00', 'checkout_at': serverCheckout},
            ],
          });
        }
        return _json({'success': false, 'message': message}, status);
      });
      final now = DateTime.now();
      // Lúc bấm huỷ ngoại tuyến máy đã ghi "đã huỷ" (RouteViewModel.cancelVisit).
      await const VisitLocalStore(1).saveVisit(VisitEntity(
        id: 901,
        customerId: 101,
        customerName: 'Đại lý A',
        visitDate: '2026-12-03',
        checkinAt: now.subtract(const Duration(minutes: 20)),
        cancelledAt: now,
        cancelledAtRaw: now.toIso8601String(),
        clientUuid: 'v-uuid',
      ));
      final id = await enqueue('visit', 'cancel', 'c1', {'visit_id': 901}, parent: 'v-uuid');
      await sync();
      expect((await db.getEntryById(id))!.state, 'done');
      return (await const VisitLocalStore(1).getAll()).singleWhere((v) => v.id == 901);
    }

    test('422 "đã check-out rồi, không huỷ được nữa" ⇒ ghi bản ĐÃ CHECK-OUT của server, không huỷ, không "đang mở"', () async {
      final v = await run(422, 'Lượt viếng thăm này đã check-out rồi, không huỷ được nữa.');
      expect(v.isCancelled, isFalse);
      expect(v.isOpen, isFalse);
      expect(v.checkoutAtRaw, serverCheckout);
    });

    test('không tải được lượt từ server ⇒ vẫn đánh dấu đã đóng trong máy, không thành "đang mở"', () async {
      final v = await run(422, 'This visit was already checked out, it cannot be cancelled.', listFails: true);
      expect(v.isCancelled, isFalse);
      expect(v.isOpen, isFalse);
      expect(v.checkoutAt, isNotNull);
    });

    test('422 "đã đóng" (luật chung) cũng đi cùng bộ phân loại — không để dấu huỷ trong máy', () async {
      final v = await run(422, 'Lượt viếng thăm đã đóng.');
      expect(v.isCancelled, isFalse);
      expect(v.isOpen, isFalse);
    });

    test('404 (lượt không còn) ⇒ vẫn coi là đã huỷ như cũ', () async {
      final v = await run(404, 'Không tìm thấy lượt viếng thăm.');
      expect(v.isCancelled, isTrue);
    });
  });

  test('2b. mục con chờ cha KHÔNG ăn suất 50 mục mỗi lượt — mục độc lập phía sau vẫn được gửi', () async {
    await setUpSync((o) async => o.path == '/dms/visits'
        ? _json({'success': false, 'message': 'bảo trì'}, 503)
        : _json({'success': true, 'data': {'id': 1}}));
    await enqueue('visit', 'create', 'v1', {'customer_id': 101});
    for (var i = 0; i < 60; i++) {
      await enqueue('form_submission', 'create', 'con$i', {'config_id': 1, 'visit_id': -1, 'answers': {}}, parent: 'v1');
    }
    final doc = await enqueue('form_submission', 'create', 'doc-lap', {'config_id': 1, 'visit_id': 901, 'answers': {}});
    await sync();
    expect((await db.getEntryById(doc))!.state, 'done');
  });

  test('3b. bấm «Gửi dữ liệu ngay» nhiều lần lúc đang chạy ⇒ GỘP thành MỘT lượt force sau lượt hiện tại', () async {
    final gate = Completer<void>();
    final adapter = await setUpSync((o) async {
      if (!gate.isCompleted) await gate.future;
      final body = Map<String, dynamic>.from(o.data as Map);
      // f2 luôn lỗi tạm ⇒ mỗi lượt force (bỏ qua lịch thử lại) gửi lại nó một lần — đếm được số lượt force.
      return body['client_uuid'] == 'f2'
          ? _json({'success': false, 'message': 'bảo trì'}, 503)
          : _json({'success': true, 'data': {'id': 1}});
    });
    await enqueue('form_submission', 'create', 'f1', {'config_id': 1, 'visit_id': 901, 'answers': {}});
    final running = sync();
    while (adapter.calls.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await enqueue('form_submission', 'create', 'f2', {'config_id': 1, 'visit_id': 901, 'answers': {}});
    final presses = [sync(), sync(), sync()];
    await Future<void>.delayed(const Duration(milliseconds: 50));
    gate.complete();
    await running;
    await Future.wait(presses);
    final f2Sends = adapter.calls.where((o) => (o.data as Map)['client_uuid'] == 'f2').length;
    expect(f2Sends, 1, reason: 'ba lần bấm chỉ sinh MỘT lượt force');
  });
}
