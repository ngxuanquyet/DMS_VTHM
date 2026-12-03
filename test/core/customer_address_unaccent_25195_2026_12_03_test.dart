import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/features/customer/data/datasources/customer_local_data_source.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';

/// #25195 (03/12/2026): tìm điểm bán ngoại tuyến gõ KHÔNG DẤU phải khớp cả địa chỉ (cột `address_unaccent`), không chỉ tên.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<List<String>> names(CustomerLocalDataSource ds, String q) async =>
      (await ds.getLocalCustomers(query: q)).map((c) => c.name).toList();

  test('điểm bán tạo ngoại tuyến: gõ không dấu / có dấu theo địa chỉ đều ra', () async {
    final db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    final ds = CustomerLocalDataSource(db);
    await ds.createCustomerOffline({'name': 'Tạp hoá A', 'phone': '0912345678', 'address': 'Số 12 Hoàng Quốc Việt'});
    expect(await names(ds, 'hoang quoc viet'), ['Tạp hoá A']);
    expect(await names(ds, 'Hoàng Quốc'), ['Tạp hoá A']);
  });

  test('điểm bán tải từ server và sửa ngoại tuyến: địa chỉ mới tìm được, địa chỉ cũ thôi khớp', () async {
    final db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    final ds = CustomerLocalDataSource(db);
    await ds.cacheRemoteCustomers([
      const CustomerEntity(
        id: 10,
        code: 'C10',
        name: 'Khách 10',
        type: 'Đại lý',
        route: 'T2',
        address: '5 Đường Láng, Đống Đa',
        contactPerson: 'Anh B',
        phone: '0901234567',
      ),
    ]);
    expect(await names(ds, 'dong da'), ['Khách 10']);

    final row = (await db.getAllLocalCustomers()).single;
    await ds.updateCustomerOffline(row.clientUuid, {'address': '7 Nguyễn Trãi, Thanh Xuân'});
    expect(await names(ds, 'thanh xuan'), ['Khách 10']);
    expect(await names(ds, 'dong da'), isEmpty);
  });

  test('nâng cấp từ schema 7 ⇒ điền address_unaccent cho dòng cũ', () async {
    final executor = NativeDatabase.memory(setup: (raw) {
      raw.execute('''
        CREATE TABLE sync_queue_entries (
          id INTEGER PRIMARY KEY AUTOINCREMENT, entity TEXT NOT NULL, op TEXT NOT NULL, client_uuid TEXT NOT NULL,
          parent_uuid TEXT, payload TEXT NOT NULL, local_path TEXT, state TEXT NOT NULL DEFAULT 'pending',
          attempts INTEGER NOT NULL DEFAULT 0, next_attempt_at INTEGER, last_error TEXT, created_at INTEGER NOT NULL,
          created_elapsed INTEGER NOT NULL, boot_id TEXT NOT NULL, server_id INTEGER, owner_user_id INTEGER)
      ''');
      raw.execute('''
        CREATE TABLE local_customers (
          id INTEGER, client_uuid TEXT NOT NULL PRIMARY KEY, code TEXT NOT NULL DEFAULT '', name TEXT NOT NULL,
          name_unaccent TEXT NOT NULL, customer_type_id INTEGER, type TEXT NOT NULL DEFAULT '', channel_id INTEGER,
          channel_name TEXT, region_id INTEGER, route TEXT NOT NULL DEFAULT 'Tuyến mặc định', address TEXT NOT NULL,
          province_name TEXT, ward_name TEXT, contact_person TEXT NOT NULL, contact_title TEXT, phone TEXT NOT NULL,
          email TEXT, lat REAL, lng REAL, geofence_radius_m INTEGER, status TEXT NOT NULL DEFAULT 'active',
          approval_status TEXT NOT NULL DEFAULT 'pending', dynamic_fields_json TEXT NOT NULL DEFAULT '{}',
          sync_status TEXT NOT NULL DEFAULT 'pending', created_at TEXT, updated_at TEXT, owner_user_id INTEGER)
      ''');
      raw.execute('''
        CREATE TABLE sync_sent_logs (
          id INTEGER PRIMARY KEY AUTOINCREMENT, queue_id INTEGER NOT NULL, entity TEXT NOT NULL, op TEXT NOT NULL,
          client_uuid TEXT NOT NULL, parent_uuid TEXT, payload TEXT NOT NULL, created_at INTEGER NOT NULL,
          sent_at INTEGER NOT NULL, server_id INTEGER, owner_user_id INTEGER)
      ''');
      raw.execute(
        "INSERT INTO local_customers (id, client_uuid, name, name_unaccent, address, contact_person, phone, sync_status, "
        "owner_user_id) VALUES (10, 'u10', 'Khách 10', 'khach 10', '5 Đường Láng, Đống Đa', '', '', 'synced', 1)",
      );
      raw.execute('PRAGMA user_version = 7');
    });
    final db = AppDatabase(executor, 1);
    addTearDown(db.close);
    expect((await db.searchLocalCustomers('dong da')).map((c) => c.clientUuid), ['u10']);
  });

  test('dòng chưa có address_unaccent (đường ghi lạ / sau khi rút bản) vẫn tìm được theo địa chỉ gõ đúng', () async {
    final db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    await db.insertOrUpdateCustomer(const LocalCustomersCompanion(
      clientUuid: Value('u1'),
      name: Value('Khách 1'),
      nameUnaccent: Value('khach 1'),
      address: Value('12 Tran Phu'),
      contactPerson: Value(''),
      phone: Value(''),
    ));
    expect((await db.searchLocalCustomers('tran phu')).map((c) => c.clientUuid), ['u1']);
  });
}
