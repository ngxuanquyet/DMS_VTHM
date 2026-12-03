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
}
