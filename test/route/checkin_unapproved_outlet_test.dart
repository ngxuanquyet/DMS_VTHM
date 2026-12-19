import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';

/// Câu BÁO trước (app không tự chặn) khi check-in điểm bán chưa duyệt theo `visit.block_unapproved_outlet` của `/dms/mobile-rules` — prod bật mà app build 21
/// không đọc: nhân viên bấm check-in ở điểm vừa tạo (chờ duyệt) rồi nhận 422 DMS_OUTLET_NOT_APPROVED (45 lượt / 30 ngày, 12/2026).
void main() {
  CustomerEntity diem(String status) => CustomerEntity(
        id: 1,
        code: 'DMS0001',
        name: 'Điểm bán',
        type: 'Đại lý',
        route: 'Tuyến 1',
        address: 'Địa chỉ',
        contactPerson: 'A',
        phone: '0901',
        approvalStatus: status,
      );
  MobileRules luat({required bool chan}) => MobileRules.fromJson({
        'visit': {'block_unapproved_outlet': chan},
      });

  test('đọc block_unapproved_outlet; vắng khoá (máy chủ cũ / bản lưu cũ) ⇒ không chặn', () {
    expect(luat(chan: true).visit.blockUnapprovedOutlet, isTrue);
    expect(MobileRules.fromJson({'visit': <String, dynamic>{}}).visit.blockUnapprovedOutlet, isFalse);
    expect(VisitRules.fromJson(luat(chan: true).visit.toJson()).blockUnapprovedOutlet, isTrue, reason: 'khứ hồi bản lưu');
  });

  test('bật chặn: chờ duyệt / bị từ chối ⇒ có câu chặn; đã duyệt ⇒ được check-in', () {
    final r = luat(chan: true);
    expect(unapprovedCheckinMessage(diem('pending'), r), contains('chờ duyệt'));
    expect(unapprovedCheckinMessage(diem('rejected'), r), contains('từ chối'));
    expect(unapprovedCheckinMessage(diem('approved'), r), isNull);
    expect(unapprovedCheckinMessage(null, r), isNull, reason: 'không rõ điểm bán ⇒ để máy chủ quyết');
  });

  test('tắt chặn hoặc chưa có luật ⇒ không chặn kể cả điểm chờ duyệt', () {
    expect(unapprovedCheckinMessage(diem('pending'), luat(chan: false)), isNull);
    expect(unapprovedCheckinMessage(diem('pending'), null), isNull);
  });
}
