import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/database/app_database.dart';

/// #26372 (04/12/2026): gỡ đường tìm điểm bán theo từ khoá ở tầng dữ liệu ⇒ bỏ cột SQLite `address_unaccent` (schema 8, chưa từng
/// phát hành). Nâng lên schema 9: máy build 20 (schema 7) không có cột — giữ nguyên; máy thử đã lên schema 8 — dựng lại bảng bỏ cột.
/// Cả hai giữ nguyên dòng điểm bán + index.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  NativeDatabase oldSchema(int version, {required bool withAddressUnaccent}) => NativeDatabase.memory(setup: (raw) {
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
            ${withAddressUnaccent ? 'address_unaccent TEXT,' : ''}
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
          "owner_user_id) VALUES (10, 'u10', 'Khách 10', 'khach 10', '5 Đường Láng', '', '', 'synced', 1)",
        );
        raw.execute('PRAGMA user_version = $version');
      });

  Future<List<String>> columns(AppDatabase db) async =>
      (await db.customSelect("SELECT name FROM pragma_table_info('local_customers')").get())
          .map((r) => r.read<String>('name'))
          .toList();

  // (9, false): máy đã lên schema 9 từ bản dựng 53c3ba6 (chưa có contacts_version) — bước 10 vẫn thêm cột.
  for (final (version, coCot) in [(7, false), (8, true), (9, false)]) {
    test('nâng từ schema $version ${coCot ? '(có' : '(không có'} address_unaccent) ⇒ schema 10 không còn cột, có contacts_version, giữ dòng', () async {
      final db = AppDatabase(oldSchema(version, withAddressUnaccent: coCot), 1);
      addTearDown(db.close);
      final rows = await db.getAllLocalCustomers();
      expect(rows.map((c) => c.clientUuid), ['u10']);
      expect(rows.first.address, '5 Đường Láng');
      expect(await columns(db), isNot(contains('address_unaccent')));
      // #26311: cột phiên bản nhóm liên hệ có ở cả hai đường nâng, dòng cũ = NULL (chưa biết ⇒ app gửi -1).
      expect(await columns(db), contains('contacts_version'));
      expect(rows.first.contactsVersion, isNull);
      if (coCot) {
        // Dựng lại bảng xoá index cũ ⇒ phải tạo lại (máy build 20 không dựng lại bảng, index của các bước nâng trước giữ nguyên).
        final idx = (await db.customSelect("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'local_customers'").get())
            .map((r) => r.read<String>('name'));
        expect(idx, containsAll(['idx_local_customers_id', 'idx_local_customers_code', 'idx_local_customers_owner']));
      }
      expect(await db.customSelect('PRAGMA user_version').map((r) => r.read<int>('user_version')).getSingle(), 10);
    });
  }
}
