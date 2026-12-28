import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:vthm_dms/features/attendance/domain/entities/attendance_entity.dart';
import 'package:vthm_dms/features/attendance/presentation/states/attendance_state.dart';

/// Thời gian làm việc = giờ Vào → giờ Ra GẦN NHẤT (chủ hệ thống chốt 28/12/2026: một lượt Vào, nhiều lượt Ra). Trước đó đồng hồ
/// chỉ lấy giờ Vào nên chạy mãi sau khi đã chấm Ra.
void main() {
  final now = DateTime(2026, 12, 28, 21, 0, 0);
  AttendanceTodayEntity day({String? vao, String? ra}) => AttendanceTodayEntity(firstInAt: vao, lastOutAt: ra);

  test('chưa chấm Ra: đếm tới hiện tại', () {
    expect(AttendanceState.workDurationAt(day(vao: '2026-12-28 08:00:00'), now), '13:00:00');
    expect(AttendanceState.workDurationAt(day(vao: '2026-12-28 08:00:00'), now.add(const Duration(seconds: 5))), '13:00:05');
  });

  test('đã chấm Ra: đứng ở lượt Ra gần nhất, chấm Ra thêm thì tính tới lượt mới', () {
    expect(AttendanceState.workDurationAt(day(vao: '2026-12-28 08:00:00', ra: '2026-12-28 17:00:00'), now), '09:00:00');
    expect(AttendanceState.workDurationAt(day(vao: '2026-12-28 08:00:00', ra: '2026-12-28 18:30:15'), now), '10:30:15');
  });

  test('chưa có giờ Vào, hoặc đồng hồ máy chạy lùi: 00:00:00', () {
    expect(AttendanceState.workDurationAt(null, now), '00:00:00');
    expect(AttendanceState.workDurationAt(day(ra: '2026-12-28 17:00:00'), now), '00:00:00');
    expect(AttendanceState.workDurationAt(day(vao: '2026-12-28 22:00:00'), now), '00:00:00');
  });

  group('todaySummary', () {
    final d = DateFormat('yyyy-MM-dd').format(DateTime.now());
    AttendancePunchEntity punch(String at, [String? direction, int id = 1]) => AttendancePunchEntity(
        id: id, punchAt: at, clientUuid: at, lat: 21, lng: 105, direction: direction, requirements: const AttendanceRequirementsEntity());
    AttendanceConfigEntity config(AttendanceTodayEntity? t) => AttendanceConfigEntity(
          canPunch: true,
          group: const AttendanceGroupEntity(code: 'G', name: '', enforceGeofence: false),
          photo: const AttendancePhotoConfigEntity(),
          locations: const [],
          today: t,
        );

    test('hôm nay chưa chấm ⇒ null', () {
      expect(const AttendanceState().todaySummary, isNull);
      expect(AttendanceState(config: config(AttendanceTodayEntity(workDate: d))).todaySummary, isNull);
      expect(AttendanceState(history: [punch('2020-01-01 08:00:00')]).todaySummary, isNull);
    });

    test('chưa có khối máy chủ ⇒ theo lịch sử: sớm nhất = Vào, muộn nhất = Ra', () {
      final t = AttendanceState(history: [punch('$d 17:05:00'), punch('$d 07:58:00'), punch('$d 12:00:00')]).todaySummary!;
      expect((t.firstInTimeFormatted, t.lastOutTimeFormatted), ('07:58', '17:05'));
      expect(AttendanceState(history: [punch('$d 07:58:00')]).todaySummary!.lastOutAt, isNull);
    });

    (String?, String?) times(AttendanceTodayEntity server, List<AttendancePunchEntity> history) {
      final t = AttendanceState(config: config(server), history: history).todaySummary!;
      return (t.firstInTimeFormatted, t.lastOutTimeFormatted);
    }

    AttendanceTodayEntity block(int count, {String? vao, String? ra}) => AttendanceTodayEntity(
        workDate: d, punchCount: count, firstInAt: vao == null ? null : '$d $vao', lastOutAt: ra == null ? null : '$d $ra');

    test('vừa chấm Ra, khối máy chủ chưa kịp có ⇒ hiện lượt mới', () {
      expect(times(block(1, vao: '07:58:00'), [punch('$d 07:58:00', 'in')]), ('07:58', null));
      expect(times(block(1, vao: '07:58:00'), [punch('$d 07:58:00', 'in'), punch('$d 17:05:00')]), ('07:58', '17:05'));
    });

    test('Vào ở máy chấm công, sau đó chấm bằng app NHIỀU lượt hơn ⇒ giờ Vào vẫn theo máy chủ', () {
      expect(times(block(1, vao: '07:30:00'), [punch('$d 12:00:00'), punch('$d 17:00:00')]), ('07:30', '17:00'));
    });

    test('máy chủ có nhiều lượt hơn lịch sử app nhưng lượt app mới hơn ⇒ giờ Ra theo lượt app', () {
      expect(times(block(2, vao: '07:30:00', ra: '12:00:00'), [punch('$d 17:05:00')]), ('07:30', '17:05'));
      expect(times(block(3, vao: '07:30:00', ra: '18:00:00'), [punch('$d 17:05:00', 'out')]), ('07:30', '18:00'));
    });

    test('bảng công ghi thiếu Vào ⇒ giờ Vào để trống, lượt mới chỉ đẩy giờ Ra', () {
      expect(times(block(1, ra: '17:05:00'), [punch('$d 17:05:00', 'out')]), (null, '17:05'));
      expect(times(block(1, ra: '17:05:00'), [punch('$d 17:05:00', 'out'), punch('$d 17:30:00')]), (null, '17:30'));
    });

    test('lượt Vào chấm lúc mất mạng, máy nhanh 1 phút ⇒ không tự thành giờ Ra sau khi gửi', () {
      expect(times(block(1, vao: '08:00:00'), [punch('$d 08:01:00', null, -5)]), ('08:00', null));
    });

    test('bấm lại trong vài phút, bảng công ghi thiếu ra ⇒ không thành giờ Ra', () {
      expect(times(block(2, vao: '07:58:00'), [punch('$d 07:58:00', 'in'), punch('$d 08:01:00', 'in')]), ('07:58', null));
    });
  });
}
