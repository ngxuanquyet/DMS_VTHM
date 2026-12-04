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
import 'package:vthm_dms/features/customer/data/datasources/customer_local_data_source.dart';
import 'package:vthm_dms/features/customer/data/repositories/customer_repository_impl.dart';
import 'package:vthm_dms/features/customer/data/services/customer_api_service.dart';
import 'package:vthm_dms/features/customer/domain/entities/contacts_stale_notice.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';

/// Máy chủ giả cho PATCH điểm bán: ghi lại body, trả `contacts_version` / `contacts_rows` / `contacts_stale` theo cấu hình.
class _Adapter implements HttpClientAdapter {
  Map? patched;
  Map<String, dynamic> reply = {};

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    ResponseBody ok(Object body) =>
        ResponseBody.fromString(jsonEncode(body), 200, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]});
    if (o.path.startsWith('/dms/outlets/') && o.method == 'PATCH') {
      patched = o.data is Map ? o.data as Map : null;
      return ok({'success': true, 'data': {'id': 9001, 'changed': ['data'], ...reply}});
    }
    return ok({'success': true, 'data': []});
  }

  @override
  void close({bool force = false}) {}
}

/// #26311 (One runbook #26262 §8.3 Đ4.0): app gửi phiên bản + bản gốc nhóm người liên hệ khi sửa, giữ bản gốc lệnh CŨ NHẤT khi gộp
/// hàng đợi, ghi nhóm + phiên bản theo máy chủ (rào lệnh sửa còn chờ), báo khi máy chủ giữ bản khác (`contacts_stale`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late _Adapter adapter;
  late ProviderContainer container;
  late CustomerLocalDataSource local;
  var online = true;

  CustomerRepositoryImpl repo() => CustomerRepositoryImpl(
        CustomerApiService(ApiClient(Dio(BaseOptions(baseUrl: 'https://api-app.vthmgroup.vn'))..httpClientAdapter = adapter)),
        local,
        container.read(syncServiceProvider),
        null,
        () => online,
      );

  Map<String, dynamic> r(String line, String ten) => {'line_id': line, 'ten': ten};

  /// Repository đã nạp bộ đệm từ MÁY (ngoại tuyến — không chạy lượt tải ngầm, máy chủ giả trả danh sách rỗng sẽ xoá điểm bán
  /// thử), rồi trả lại trạng thái mạng [mang].
  Future<CustomerRepositoryImpl> napSan({bool mang = true}) async {
    online = false;
    final rp = repo();
    await rp.getCustomers();
    online = mang;
    return rp;
  }

  Future<void> seed({int? version}) => local.cacheRemoteCustomers([
        CustomerEntity(
          id: 9001,
          code: 'DMS9001',
          name: 'Điểm bán thử',
          type: '',
          route: '',
          address: '',
          contactPerson: '',
          phone: '',
          clientUuid: 'server_9001',
          contactsVersion: version,
          dynamicFields: {kContactsGroupCode: [r('L1', 'An')]},
        ),
      ]);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    online = true;
    db = AppDatabase(NativeDatabase.memory(), 1);
    adapter = _Adapter();
    final dio = Dio(BaseOptions(baseUrl: 'https://api-app.vthmgroup.vn'))..httpClientAdapter = adapter;
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      apiClientProvider.overrideWithValue(ApiClient(dio)),
      connectivityProvider.overrideWith((ref) => ConnectivityNotifier()),
    ]);
    local = CustomerLocalDataSource(db);
  });

  tearDown(() async {
    await db.close();
    container.dispose();
  });

  test('sửa trực tuyến: gửi bản gốc (phiên bản + nhóm TRƯỚC khi sửa), ghi nhóm + phiên bản máy chủ trả', () async {
    await seed(version: 3);
    adapter.reply = {'contacts_version': 4, 'contacts_rows': [r('L1', 'An sửa')], 'contacts_stale': false};
    final rp = await napSan();
    final kq = await rp.updateCustomer(id: 9001, changes: {'data': {kContactsGroupCode: [r('L1', 'An sửa')]}});

    expect(adapter.patched?['contacts_base_version'], 3);
    expect(adapter.patched?['contacts_base_rows'], [r('L1', 'An')]);
    expect((adapter.patched?['data'] as Map).containsKey('contacts_base_rows'), isFalse, reason: 'không lọt vào ô động');
    expect(kq.contactsVersion, 4);
    final trongMay = await local.getLocalCustomerById(9001);
    expect(trongMay?.contactsVersion, 4);
    expect(trongMay?.dynamicFields[kContactsGroupCode], [r('L1', 'An sửa')]);
  });

  test('chưa biết phiên bản (bản lưu từ app cũ) ⇒ gửi -1; sửa ô khác không gửi bản gốc', () async {
    await seed();
    final rp = await napSan();
    await rp.updateCustomer(id: 9001, changes: {'data': {kContactsGroupCode: [r('L1', 'Bình')]}});
    expect(adapter.patched?['contacts_base_version'], -1);

    adapter.patched = null;
    await rp.updateCustomer(id: 9001, changes: {'name': 'Tên mới'});
    expect(adapter.patched?.containsKey('contacts_base_version'), isFalse);
  });

  test('máy chủ giữ bản khác (contacts_stale) ⇒ ném ContactsStaleNotice, máy lưu nhóm máy chủ', () async {
    await seed(version: 3);
    adapter.reply = {'contacts_version': 5, 'contacts_rows': [r('L1', 'Máy khác')], 'contacts_stale': true};
    final rp = await napSan();
    await expectLater(
      rp.updateCustomer(id: 9001, changes: {'data': {kContactsGroupCode: [r('L1', 'An sửa')]}}),
      throwsA(isA<ContactsStaleNotice>().having((e) => e.updated.contactsVersion, 'phiên bản', 5)),
    );
    expect((await local.getLocalCustomerById(9001))?.dynamicFields[kContactsGroupCode], [r('L1', 'Máy khác')]);
  });

  test('ngoại tuyến: hai lần sửa gộp một lệnh — giữ bản gốc của lần CŨ NHẤT', () async {
    await seed(version: 3);
    final rp = await napSan(mang: false);
    await rp.updateCustomer(id: 9001, changes: {'data': {kContactsGroupCode: [r('L1', 'Lần 1')]}});
    await rp.updateCustomer(id: 9001, changes: {'data': {kContactsGroupCode: [r('L1', 'Lần 1'), r('L2', 'Lần 2')]}});

    final lenh = await (db.select(db.syncQueueEntries)..where((t) => t.op.equals('update'))).get();
    expect(lenh, hasLength(1));
    final p = jsonDecode(lenh.single.payload) as Map<String, dynamic>;
    expect(p['contacts_base_version'], 3);
    expect(p['contacts_base_rows'], [r('L1', 'An')], reason: 'bản gốc lúc tải, không phải bản sau lần sửa 1');
    expect((p['data'] as Map)[kContactsGroupCode], [r('L1', 'Lần 1'), r('L2', 'Lần 2')]);
  });

  test('ghi nhóm máy chủ sau lệnh xong: còn lệnh sửa chờ ⇒ KHÔNG ghi (rào hàng đợi); hết lệnh chờ ⇒ ghi', () async {
    await seed(version: 3);
    final rp = await napSan(mang: false);
    await rp.updateCustomer(id: 9001, changes: {'data': {kContactsGroupCode: [r('L1', 'Đang chờ')]}});

    expect(
      await db.applyServerContacts(
          serverId: 9001, clientUuid: 'server_9001', version: 9, rows: [r('L1', 'Máy chủ')], groupCode: kContactsGroupCode),
      isFalse,
    );
    expect((await local.getLocalCustomerById(9001))?.dynamicFields[kContactsGroupCode], [r('L1', 'Đang chờ')]);

    await db.delete(db.syncQueueEntries).go();
    expect(
      await db.applyServerContacts(
          serverId: 9001, clientUuid: 'server_9001', version: 9, rows: [r('L1', 'Máy chủ')], groupCode: kContactsGroupCode),
      isTrue,
    );
    final sau = await local.getLocalCustomerById(9001);
    expect(sau?.contactsVersion, 9);
    expect(sau?.dynamicFields[kContactsGroupCode], [r('L1', 'Máy chủ')]);
  });

  test('bản gốc: chỉ dòng có line_id hợp lệ; bản gốc nơi gọi (màn sửa — bản đã MỞ) giữ nguyên, không lấy bộ đệm', () async {
    final g = withContactsBase({'data': {kContactsGroupCode: []}}, 2, [r('L1', 'An'), {'ten': 'Không mã'}, {'line_id': 7}]);
    expect(g['contacts_base_rows'], [r('L1', 'An')]);
    expect(g['contacts_base_version'], 2);

    await seed(version: 8);   // bộ đệm đã được làm mới lên phiên bản 8
    final rp = await napSan();
    await rp.updateCustomer(id: 9001, changes: {
      'data': {kContactsGroupCode: [r('L1', 'Sửa')]},
      'contacts_base_version': 3,
      'contacts_base_rows': [r('L1', 'Lúc mở')],
    });
    expect(adapter.patched?['contacts_base_version'], 3, reason: 'theo bản form đã mở, không theo bộ đệm');
    expect(adapter.patched?['contacts_base_rows'], [r('L1', 'Lúc mở')]);
  });

  test('ghi bản sửa của máy (localEdit) không đè phiên bản trong SQLite', () async {
    await seed(version: 9);
    await local.cacheRemoteCustomers([
      CustomerEntity(
        id: 9001, code: 'DMS9001', name: 'Sửa trong máy', type: '', route: '', address: '', contactPerson: '', phone: '',
        clientUuid: 'server_9001', contactsVersion: 2, dynamicFields: {kContactsGroupCode: [r('L1', 'An')]},
      ),
    ], localEdit: true);
    final sau = await local.getLocalCustomerById(9001);
    expect(sau?.name, 'Sửa trong máy');
    expect(sau?.contactsVersion, 9);
  });

  test('điểm bán tạo ngoại tuyến, lệnh tạo ĐÃ gửi: lần sửa nhóm liên hệ xếp lệnh sửa riêng CÓ bản gốc', () async {
    online = false;
    final tao = await local.createCustomerOffline({
      'name': 'Tạo ngoại tuyến', 'region_id': 1, 'route_ids': [1],
      'data': {kContactsGroupCode: [r('L1', 'An')]},
    });
    await (db.update(db.syncQueueEntries)..where((t) => t.op.equals('create')))
        .write(const SyncQueueEntriesCompanion(state: Value('done'), serverId: Value(777)));
    await local.updateCustomerOffline(tao.clientUuid!, {'data': {kContactsGroupCode: [r('L2', 'Bình')]}});

    final lenh = await (db.select(db.syncQueueEntries)..where((t) => t.op.equals('update'))).get();
    expect(lenh, hasLength(1));
    final p = jsonDecode(lenh.single.payload) as Map<String, dynamic>;
    expect(p['contacts_base_version'], 0);
    expect(p['contacts_base_rows'], [r('L1', 'An')]);
  });

  test('lệnh xếp từ bản app cũ (sửa nhóm, KHÔNG bản gốc) gộp với lần sửa mới ⇒ lệnh gộp KHÔNG mượn bản gốc lần sau', () async {
    await seed(version: 3);
    await local.enqueueCustomerUpdate(
      serverId: 9001, clientUuid: 'server_9001', nowMs: 1,
      changes: {'data': {kContactsGroupCode: [r('L1', 'Sửa trên build 20')]}},
    );
    await local.enqueueCustomerUpdate(
      serverId: 9001, clientUuid: 'server_9001', nowMs: 2,
      changes: {
        'data': {kContactsGroupCode: [r('L1', 'Sửa trên build 20'), r('L2', 'Mới')]},
        'contacts_base_version': 3,
        'contacts_base_rows': [r('L1', 'Sửa trên build 20')],
      },
    );
    final lenh = await (db.select(db.syncQueueEntries)..where((t) => t.op.equals('update'))).get();
    expect(lenh, hasLength(1));
    final p = jsonDecode(lenh.single.payload) as Map<String, dynamic>;
    expect(p.containsKey('contacts_base_version'), isFalse);
    expect(p.containsKey('contacts_base_rows'), isFalse);
  });

  test('sửa ngoại tuyến áp lên bản trong MÁY (nhóm + phiên bản đồng bộ vừa ghi), không lên bộ nhớ cũ', () async {
    await seed(version: 4);
    final rp = await napSan(mang: false);   // bộ nhớ: v4 [An]
    await db.applyServerContacts(
        serverId: 9001, clientUuid: 'server_9001', version: 5, rows: [r('L1', 'An'), r('L9', 'Người khác')], groupCode: kContactsGroupCode);
    await rp.updateCustomer(id: 9001, changes: {'phone': '0912345678'});
    final sau = await local.getLocalCustomerById(9001);
    expect(sau?.contactsVersion, 5);
    expect(sau?.dynamicFields[kContactsGroupCode], [r('L1', 'An'), r('L9', 'Người khác')]);
  });

  test('điểm bán tạo ngoại tuyến, lệnh tạo CÒN chờ: lần sửa (mang bản gốc của màn sửa) gộp vào lệnh tạo, bản gốc không lọt vào POST', () async {
    online = false;
    final tao = await local.createCustomerOffline({
      'name': 'Tạo ngoại tuyến', 'region_id': 1, 'route_ids': [1],
      'data': {kContactsGroupCode: [r('L1', 'An')]},
    });
    await local.updateCustomerOffline(tao.clientUuid!, {
      'data': {kContactsGroupCode: [r('L1', 'An'), r('L2', 'Bình')]},
      'contacts_base_version': 0,
      'contacts_base_rows': [r('L1', 'An')],
    });
    final tatCa = await db.select(db.syncQueueEntries).get();
    expect(tatCa.map((e) => e.op), ['create'], reason: 'không xếp lệnh sửa riêng');
    final p = jsonDecode(tatCa.single.payload) as Map<String, dynamic>;
    expect(p.keys.where((k) => k.startsWith('contacts_base')), isEmpty);
    expect(jsonEncode(p), contains('Bình'));
  });

  test('phản hồi thiếu contacts_rows ⇒ không nâng phiên bản', () {
    const e = CustomerEntity(
        id: 1, code: 'X', name: 'X', type: '', route: '', address: '', contactPerson: '', phone: '', contactsVersion: 2);
    expect(CustomerRepositoryImpl.withServerContacts(e, {'contacts_version': 7}).contactsVersion, 2);
    expect(CustomerRepositoryImpl.withServerContacts(e, {'contacts_version': 7, 'contacts_rows': []}).contactsVersion, 7);
  });
}
