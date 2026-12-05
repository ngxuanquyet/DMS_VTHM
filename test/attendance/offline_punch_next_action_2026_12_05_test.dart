import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/network/api_client.dart';
import 'package:vthm_dms/core/utils/account_key.dart';
import 'package:vthm_dms/features/attendance/data/repositories/attendance_repository_impl.dart';
import 'package:vthm_dms/features/attendance/data/services/attendance_api_service.dart';
import 'package:vthm_dms/features/attendance/domain/entities/attendance_entity.dart';

/// Máy chủ không với tới — mọi lời gọi ném lỗi mạng.
class _OfflineApiClient implements ApiClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<dynamic>.error(Exception('offline'));
}

/// Máy chủ không với tới, đếm số lời gọi.
class _CountingApiClient implements ApiClient {
  int calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls++;
    return Future<dynamic>.error(Exception('offline'));
  }
}

/// Máy chủ có mạng: GET trả cấu hình [config].
class _ConfigApiClient implements ApiClient {
  final Map<String, dynamic> config;
  _ConfigApiClient(this.config);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #get) {
      return Future<dynamic>.value(jsonDecode(jsonEncode({'success': true, 'data': config})));
    }
    return Future<dynamic>.error(Exception('offline'));
  }
}

/// Rà soát 05/12/2026 — chấm công NGOẠI TUYẾN xong nút vẫn «Chấm Vào» (máy chủ chưa biết lượt, khối today giữ nguyên) ⇒
/// nhân viên tưởng chưa ghi được, bấm thêm thành hai lượt. Lượt chờ gửi đẩy khối today trong máy theo luật máy chủ.
void main() {
  final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
  final yesterday = DateFormat('yyyy-MM-dd').format(DateTime.now().subtract(const Duration(days: 1)));

  AttendanceConfigEntity config(AttendanceTodayEntity? t) => AttendanceConfigEntity(
        canPunch: true,
        group: const AttendanceGroupEntity(code: 'M', name: 'M', enforceGeofence: false),
        photo: const AttendancePhotoConfigEntity(),
        locations: const [],
        today: t,
      );

  test('chưa chấm hôm nay (bộ đệm của hôm qua) ⇒ lượt chờ gửi là Vào, nút sang «Ra»', () {
    final c = config(AttendanceTodayEntity(workDate: yesterday, punchCount: 2, firstInAt: '$yesterday 07:55:00'))
        .withPendingPunch('$today 08:01:00');
    final t = c.currentToday!;
    expect(t.nextActionLabel, 'Ra', reason: 'lỗi cũ: giữ «Vào»');
    expect(t.nextAction, 'out');
    expect(t.punchCount, 1);
    expect(t.firstInAt, '$today 08:01:00');
    expect(t.lastOutAt, isNull);
  });

  test('đã có giờ Vào ⇒ lượt chờ gửi là giờ Ra, giữ giờ Vào', () {
    final c = config(AttendanceTodayEntity(workDate: today, punchCount: 1, firstInAt: '$today 07:55:00'))
        .withPendingPunch('$today 17:30:00');
    final t = c.currentToday!;
    expect(t.punchCount, 2);
    expect(t.firstInAt, '$today 07:55:00');
    expect(t.lastOutAt, '$today 17:30:00');
    expect(t.nextActionLabel, 'Ra');
  });

  test('không có khối today ⇒ vẫn dựng được khối hôm nay', () {
    final t = config(null).withPendingPunch('$today 08:00:00').currentToday!;
    expect(t.punchCount, 1);
    expect(t.nextActionLabel, 'Ra');
  });

  test('bộ đệm hôm qua không mang ca sang hôm nay', () {
    const shift = AttendanceShiftScheduleEntity(workDate: '2000-01-01', status: 'shift');
    final c = config(AttendanceTodayEntity(workDate: yesterday, punchCount: 1, firstInAt: '$yesterday 07:55:00', shift: shift))
        .withPendingPunch('$today 08:00:00');
    expect(c.currentToday!.shift, isNull);
  });

  test('mở lại màn / kéo làm mới (đọc cấu hình từ bộ đệm) vẫn cộng lượt chờ gửi ⇒ nút «Ra» (review vòng 1)', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 7})});
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(attendanceConfigCacheKey(prefs)!, jsonEncode({
      'can_punch': true,
      'group': {'code': 'M', 'name': 'M', 'enforce_geofence': false},
      'photo': {},
      'locations': [],
      'today': {'work_date': yesterday, 'punch_count': 0, 'next_action': 'in', 'next_action_label': 'Vào'},
    }));
    final db = AppDatabase(NativeDatabase.memory(), 7);
    addTearDown(db.close);
    final repo = AttendanceRepositoryImpl(AttendanceApiService(_OfflineApiClient()), database: db);

    expect((await repo.getConfig()).currentToday, isNull, reason: 'chưa chấm: bộ đệm của hôm qua');
    final punch = await repo.punch(lat: 21.0, lng: 105.8);
    expect(punch.id, lessThan(0), reason: 'máy chủ không với tới ⇒ chờ gửi');

    final t = (await repo.getConfig()).currentToday;
    expect(t?.nextActionLabel, 'Ra', reason: 'lỗi cũ: bộ đệm cũ ⇒ nút quay về «Chấm Vào»');
    expect(t?.punchCount, 1);
  });

  test('cacheOnly: không gọi mạng (máy báo có mạng mà đường tới máy chủ hỏng), đọc bản lưu + lượt chờ gửi; chưa có bản lưu ⇒ ném',
      () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 7})});
    final db = AppDatabase(NativeDatabase.memory(), 7);
    addTearDown(db.close);
    final api = _CountingApiClient();
    final repo = AttendanceRepositoryImpl(AttendanceApiService(api), database: db); // ref null ⇒ coi là có mạng
    await expectLater(repo.getConfig(cacheOnly: true), throwsA(isA<StateError>()),
        reason: 'không có bản lưu ⇒ nơi gọi giữ cấu hình đang hiện, không nhận cấu hình mặc định thiếu địa điểm');

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(attendanceConfigCacheKey(prefs)!, jsonEncode({
      'can_punch': true,
      'group': {'code': 'M', 'name': 'M', 'enforce_geofence': false},
      'photo': {},
      'locations': [],
    }));
    await repo.punch(lat: 21.0, lng: 105.8); // API hỏng ⇒ chờ gửi
    final calls = api.calls;
    final t = (await repo.getConfig(cacheOnly: true)).currentToday;
    expect(api.calls, calls, reason: 'lỗi cũ: gọi mạng, chờ tới 15 s');
    expect(t?.nextActionLabel, 'Ra');
  });

  test('có mạng: dòng đang `sending` (có thể đã lên máy chủ) không cộng thêm vào khối của máy chủ (review vòng 2)', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyUserData: jsonEncode({'id': 7})});
    final db = AppDatabase(NativeDatabase.memory(), 7);
    addTearDown(db.close);
    final punch = await AttendanceRepositoryImpl(AttendanceApiService(_OfflineApiClient()), database: db)
        .punch(lat: 21.0, lng: 105.8);
    final row = (await db.getEntryByClientUuid(punch.clientUuid))!;
    expect(await db.markSending(row.id), isTrue);

    final online = AttendanceRepositoryImpl(
      AttendanceApiService(_ConfigApiClient({
        'can_punch': true,
        'group': {'code': 'M', 'name': 'M', 'enforce_geofence': false},
        'photo': {},
        'locations': [],
        'today': {
          'work_date': today,
          'punch_count': 1,
          'first_in_at': '$today 07:59:58',
          'next_action': 'out',
          'next_action_label': 'Ra',
        },
      })),
      database: db,
    );
    final t = (await online.getConfig()).currentToday!;
    expect(t.punchCount, 1);
    expect(t.lastOutAt, isNull, reason: 'lỗi cũ: cộng lượt đang gửi ⇒ hiện giờ Ra ngay sau giờ Vào');
  });
}
