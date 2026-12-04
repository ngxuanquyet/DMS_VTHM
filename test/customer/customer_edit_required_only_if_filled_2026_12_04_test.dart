import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/customer/presentation/screens/edit_customer_screen.dart';

/// Màn Sửa điểm bán (chốt 04/12/2026): ô bắt buộc đang TRỐNG không ép điền (vào chỉ để cập nhật GPS); ô đang CÓ giá trị
/// giữ bắt buộc ⇒ không xoá trắng được.
void main() {
  const initial = <String, dynamic>{
    'name': 'Tạp hoá A',
    'region_id': 12,
    'mw_ma_erp': '   ',
    'photo_file_id': <dynamic>[],
    'coords': {'address': '', 'lat': null, 'lng': null},
    'nhan_hang': ['Vitto'],
  };

  test('ô đang trống ⇒ bỏ bắt buộc', () {
    for (final code in ['mw_ma_erp', 'photo_file_id', 'coords', 'khong_co_khoa']) {
      expect(editCustomerKeepsRequired(code, initial), isFalse, reason: code);
    }
  });

  test('ô đang có giá trị ⇒ giữ bắt buộc (không cho xoá trắng)', () {
    for (final code in ['name', 'region_id', 'nhan_hang']) {
      expect(editCustomerKeepsRequired(code, initial), isTrue, reason: code);
    }
  });
}
