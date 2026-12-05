import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:vthm_dms/features/attendance/domain/entities/attendance_entity.dart';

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
}
