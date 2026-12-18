import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/services/local_history_retention.dart';
import 'package:vthm_dms/core/utils/offline_photo_store.dart';

/// Giả lập lượt chép ảnh chạy SONG SONG với lượt quét (#24407): đúng lúc lượt quét tính tham chiếu, tệp (mốc cũ) vừa được
/// chép đè bằng [OfflinePhotoStore.copyStamped] — bản ghi trỏ tới nó chưa kịp lưu.
class _ChepGiuaLuotQuet extends AppDatabase {
  _ChepGiuaLuotQuet(this.banChep) : super(NativeDatabase.memory(), 1);
  final File banChep;
  @override
  Future<List<String>> referencedFilePaths({bool unfinishedOnly = false, int? exceptId}) async {
    final nguon = File('${banChep.parent.path}/nguon.bin')..writeAsBytesSync([9]);
    await OfflinePhotoStore.copyStamped(nguon, banChep.path);
    nguon.deleteSync();
    return const [];
  }
}

/// Dọn lịch sử lưu trong máy quá 60 ngày (chủ hệ thống chốt 28/10/2026) — không bao giờ bỏ bản ghi chưa đồng bộ.
void main() {
  final now = DateTime(2026, 10, 28, 9);
  final old = now.subtract(const Duration(days: 61));
  final recent = now.subtract(const Duration(days: 5));
  String iso(DateTime d) => d.toIso8601String();

  test('dọn lượt viếng thăm, khai báo, khoá chặn thông báo, cache công tác quá hạn', () async {
    SharedPreferences.setMockInitialValues({
      'dms_visits_local_cache_v2': jsonEncode([
        {'id': 1, 'customer_id': 10, 'checkin_at': iso(old), 'checkout_at': iso(old)}, // cũ, đã đóng ⇒ bỏ
        {'id': 2, 'customer_id': 10, 'checkin_at': iso(recent), 'checkout_at': iso(recent)}, // mới ⇒ giữ
        {'id': -3, 'customer_id': 10, 'checkin_at': iso(old), 'checkout_at': iso(old)}, // chưa đồng bộ ⇒ giữ
        {'id': 4, 'customer_id': 10, 'checkin_at': iso(old)}, // còn mở ⇒ giữ
      ]),
      'pos_declarations_local_list_7': jsonEncode([
        {'client_uuid': 'd-old', 'sync_status': 'synced', 'created_at_ms': old.millisecondsSinceEpoch},
        {'client_uuid': 'd-new', 'sync_status': 'synced', 'created_at_ms': recent.millisecondsSinceEpoch},
        {'client_uuid': 'd-pending', 'sync_status': 'pending', 'created_at_ms': old.millisecondsSinceEpoch},
        {'client_uuid': 'd-error-old', 'sync_status': 'error', 'created_at_ms': old.millisecondsSinceEpoch},
      ]),
      'notify_throttle_route_brief_2026-08-01': old.millisecondsSinceEpoch,
      'notify_throttle_queue_pending': recent.millisecondsSinceEpoch,
      'dms_travel_legs_cache_v1_7_2026-08-01': '[]',
      'dms_travel_legs_cache_v1_7_2026-10-20': '[]',
      'local_notifications_store_v1': jsonEncode({
        'today': [
          {'id': 'n1', 'title': 't', 'message': 'm', 'time': '09:00', 'type': 'x'},
        ],
        'earlier': [],
      }),
      'local_notifications_read_ids_v1': ['n1', 'server-noti'],
    });

    await LocalHistoryRetention.prune(now: now);
    final prefs = await SharedPreferences.getInstance();

    final visits = (jsonDecode(prefs.getString('dms_visits_local_cache_v2')!) as List).map((e) => e['id']);
    expect(visits, unorderedEquals([2, -3, 4]));
    final decls =
        (jsonDecode(prefs.getString('pos_declarations_local_list_7')!) as List).map((e) => e['client_uuid']);
    expect(decls, unorderedEquals(['d-new', 'd-pending']));
    expect(prefs.containsKey('notify_throttle_route_brief_2026-08-01'), isFalse);
    expect(prefs.containsKey('notify_throttle_queue_pending'), isTrue);
    expect(prefs.containsKey('dms_travel_legs_cache_v1_7_2026-08-01'), isFalse);
    expect(prefs.containsKey('dms_travel_legs_cache_v1_7_2026-10-20'), isTrue);
    expect(prefs.getStringList('local_notifications_read_ids_v1'), ['n1', 'server-noti'],
        reason: 'id đã đọc gồm cả thông báo máy chủ — không cắt');
  });

  test('cache biểu mẫu: bỏ khoá quá 60 ngày, khoá cũ chưa có mốc thì bắt đầu tính từ lần dọn đầu', () async {
    SharedPreferences.setMockInitialValues({
      'dms_market_forms_u1_visit_10': '[]',
      'dms_market_forms_u1_visit_11': '[]',
      'dms_market_forms_u1_visit_12': '[]', // khoá có từ trước, chưa có mốc
      'dms_market_forms_saved_at_v1': jsonEncode({
        'dms_market_forms_u1_visit_10': old.millisecondsSinceEpoch,
        'dms_market_forms_u1_visit_11': recent.millisecondsSinceEpoch,
        'dms_market_forms_u1_visit_99': old.millisecondsSinceEpoch, // khoá đã mất
      }),
    });

    await LocalHistoryRetention.prune(now: now);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('dms_market_forms_u1_visit_10'), isFalse);
    expect(prefs.containsKey('dms_market_forms_u1_visit_11'), isTrue);
    expect(prefs.containsKey('dms_market_forms_u1_visit_12'), isTrue);
    final savedAt = jsonDecode(prefs.getString('dms_market_forms_saved_at_v1')!) as Map<String, dynamic>;
    expect(savedAt.keys, unorderedEquals(['dms_market_forms_u1_visit_11', 'dms_market_forms_u1_visit_12']));
    expect(savedAt['dms_market_forms_u1_visit_12'], now.millisecondsSinceEpoch);
  });

  test('bản lưu biểu mẫu còn loại ô đã gỡ (ref_erp_partner, #27304) được đổi TẠI CHỖ sang ref_sales_customer; nháp, gợi ý giữ nguyên', () async {
    const cu = '[{"blocks":[{"code":"npp","input_type":"ref_erp_partner","config":{"multiple":true},"label":"ref_erp_partner"}]}]';
    const moi = '[{"blocks":[{"code":"npp","input_type":"ref_sales_customer"}]}]';
    SharedPreferences.setMockInitialValues({
      'dms_market_forms_u1_survey_10': cu,
      'dms_market_forms_u1_survey_11': moi,
      'cached_customer_form_schema_u1': '{"fields":[{"code":"npp","input_type":"ref_erp_partner","erp_partner":{"multiple":true},"sales_customer":null}]}',
      // Nháp / gợi ý không có loại ô — kể cả khi chuỗi trùng hợp mang chữ này thì cũng không được đụng.
      'dms_market_forms_draft_customer_v1_u1': cu,
      'dms_market_forms_suggest_u1_5': cu,
    });

    await LocalHistoryRetention.prune(now: now);
    final prefs = await SharedPreferences.getInstance();
    final block = ((jsonDecode(prefs.getString('dms_market_forms_u1_survey_10')!) as List).single['blocks'] as List).single as Map;
    expect(block['input_type'], 'ref_sales_customer');
    expect(block['config'], {'multiple': true});
    expect(block['label'], 'ref_erp_partner', reason: 'chỉ đổi giá trị khoá input_type');
    expect(prefs.getString('dms_market_forms_u1_survey_11'), moi);
    final field = ((jsonDecode(prefs.getString('cached_customer_form_schema_u1')!) as Map)['fields'] as List).single as Map;
    expect(field['input_type'], 'ref_sales_customer');
    expect(field['sales_customer'], {'multiple': true});
    expect(field.containsKey('erp_partner'), isFalse);
    expect(prefs.getString('dms_market_forms_draft_customer_v1_u1'), cu);
    expect(prefs.getString('dms_market_forms_suggest_u1_5'), cu);
  });

  test('quét ảnh tạm: xoá ảnh cũ không ai trỏ tới; giữ ảnh mới, ảnh hàng đợi/lịch sử còn trỏ (kể cả khác dạng đường dẫn)',
      () async {
    final root = await Directory.systemTemp.createTemp('dms_sweep');
    addTearDown(() => root.delete(recursive: true));
    final sub = Directory('${root.path}/offline_visit_photos')..createSync();
    File mk(String path, DateTime at) => File(path)
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(at);
    final oldOrphan = mk('${root.path}/image_picker_1.jpg', old);
    final oldWm = mk('${sub.path}/wm_1.jpg', old);
    final oldReferenced = mk('${sub.path}/photo_ref.jpg', old);
    final oldRefOtherForm = mk('${root.path}/att_front_x.jpg', old);
    final fresh = mk('${root.path}/image_picker_2.jpg', now.subtract(const Duration(days: 1)));
    final oldNotImage = mk('${root.path}/cache.bin', old);
    final oldInHistory = mk('${root.path}/image_picker_decl.jpg', old);
    final nested = Directory('${root.path}/lib_cache')..createSync();
    final oldNested = mk('${nested.path}/tile.png', old);
    final picked = Directory('${root.path}/0f8fad5b-d9cb-469f-a165-70867728950e')..createSync();
    final oldPicked = mk('${picked.path}/IMG_1.jpg', old);
    final oldFileUri = mk('${root.path}/image_picker_uri.jpg', old);
    final oldInList = mk('${root.path}/image_picker_list.jpg', old);
    SharedPreferences.setMockInitialValues({
      'pos_declarations_local_list_7': jsonEncode([
        {'client_uuid': 'd1', 'local_photo_paths': [oldInHistory.path]},
      ]),
      'dms_active_visit_session_v1': jsonEncode({'photos': ['file://${oldFileUri.path}']}),
      'some_list': [oldInList.path],
    });

    final db = AppDatabase(NativeDatabase.memory(), 1);
    addTearDown(db.close);
    await db.enqueue(SyncQueueEntriesCompanion.insert(
      entity: 'visit_photo',
      op: 'upload',
      clientUuid: 'p1',
      payload: jsonEncode({'local_path': '/private/var/some/other/att_front_x.jpg'}),
      localPath: Value(oldReferenced.path),
      createdAt: 0,
      createdElapsed: 0,
      bootId: 'b',
    ));

    final n = await LocalHistoryRetention.sweepPhotoFiles(db, now: now, roots: [root, sub]);
    // Kiểm TỪNG tệp trước (kèm lý do) — đỏ thì biết ngay tệp nào bị xoá/giữ nhầm; tổng số kiểm sau cùng.
    expect(oldOrphan.existsSync(), isFalse, reason: 'ảnh cũ không ai trỏ tới');
    expect(oldWm.existsSync(), isFalse, reason: 'bản wm_ cũ không ai trỏ tới');
    expect(oldPicked.existsSync(), isFalse, reason: 'ảnh chọn từ thư viện (cache/<uuid>/) cũng được dọn');
    expect(picked.existsSync(), isFalse, reason: 'thư mục <uuid> rỗng bị xoá');
    expect(oldReferenced.existsSync(), isTrue, reason: 'localPath của hàng đợi');
    expect(oldRefOtherForm.existsSync(), isTrue, reason: 'payload hàng đợi trỏ bằng đường dẫn khác dạng (so tên tệp)');
    expect(oldInHistory.existsSync(), isTrue, reason: 'lịch sử khai báo (JSON prefs) còn trỏ tới');
    expect(oldInList.existsSync(), isTrue, reason: 'tham chiếu trong StringList');
    expect(oldFileUri.existsSync(), isTrue, reason: 'tham chiếu dạng file://');
    expect(fresh.existsSync(), isTrue, reason: 'ảnh mới (chưa quá hạn giữ)');
    expect(oldNotImage.existsSync(), isTrue, reason: 'không phải ảnh');
    expect(oldNested.existsSync(), isTrue, reason: 'không quét sâu thư mục con (cache thư viện khác)');
    expect(n, 3);
  });

  test('nhận dạng đường dẫn tệp: Android/iOS, file://, Windows (máy chạy test); bỏ URL và chuỗi thường', () {
    expect(looksLikeFilePath('/data/user/0/app/cache/a.jpg'), isTrue);
    expect(looksLikeFilePath('file:///var/mobile/tmp/a.jpg'), isTrue);
    expect(looksLikeFilePath(r'C:\Users\dev\AppData\Local\Temp\a.jpg'), isTrue);
    expect(looksLikeFilePath('D:/tmp/a.jpg'), isTrue);
    expect(looksLikeFilePath('https://x.vn/a.jpg'), isFalse);
    expect(looksLikeFilePath('Điểm bán: a.jpg'), isFalse);
  });

  test('quét ảnh tạm: bản vừa chép được đặt lại mốc trong lúc quét thì KHÔNG bị xoá (đọc lại mốc trước khi xoá, #24407)',
      () async {
    SharedPreferences.setMockInitialValues({});
    final root = Directory.systemTemp.createTempSync('sweep_race_');
    addTearDown(() => root.deleteSync(recursive: true));
    final banChep = File('${root.path}/visit_photo_1.jpg')..writeAsBytesSync([1, 2, 3]);
    banChep.setLastModifiedSync(old); // File.copy trên iOS: bản chép mang mốc cũ của ảnh gốc ⇒ lọt danh sách ứng viên
    final moCoi = File('${root.path}/wm_orphan.jpg')..writeAsBytesSync([1]);
    moCoi.setLastModifiedSync(old);

    final db = _ChepGiuaLuotQuet(banChep);
    addTearDown(db.close);
    final n = await LocalHistoryRetention.sweepPhotoFiles(db, now: now, roots: [root]);
    expect(banChep.existsSync(), isTrue, reason: 'mốc đã được đặt lại trong lúc quét — bản ghi trỏ tới sắp được lưu');
    expect(moCoi.existsSync(), isFalse, reason: 'ảnh mồ côi cũ vẫn bị dọn');
    expect(n, 1);
  });
}
