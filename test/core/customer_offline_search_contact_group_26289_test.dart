import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/constants/search_target.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';

/// #26289 (03/12/2026): SĐT người liên hệ đã chuyển vào nhóm lặp «Thông tin người liên hệ» (`thong_tin_nguoi_lien_he`);
/// cột `phone` cố định sẽ bị DROP (#26265). Màn Khách hàng / Tuyến luôn nạp đủ rồi lọc trong bộ nhớ ([SearchTarget]) —
/// điểm bán chỉ có SĐT trong nhóm (cột phone rỗng) phải tìm theo số được, kể cả khi gõ số có dấu cách.
void main() {
  const chiTrongNhom = CustomerEntity(
    id: 20,
    code: 'C20',
    name: 'Tạp hoá Nhóm',
    type: 'Đại lý',
    route: 'T2',
    address: '1 Kim Mã',
    contactPerson: '',
    phone: '',
    dynamicFields: {
      OutletContact.groupCode: [
        {'ten': 'Chị Lan', 'chuc_vu': 'Chủ', 'so_dien_thoai': '0977 123 456'},
      ],
    },
  );

  test('điểm bán chỉ có SĐT trong nhóm (cột phone rỗng) — tìm theo số vẫn ra', () {
    for (final t in [SearchTarget.phone, SearchTarget.all]) {
      expect(t.matchesCustomer(chiTrongNhom, '0977123456'), isTrue, reason: '$t: số liền');
      expect(t.matchesCustomer(chiTrongNhom, '0977'), isTrue, reason: '$t: đầu số');
      expect(t.matchesCustomer(chiTrongNhom, '0977 123'), isTrue, reason: '$t: gõ có dấu cách');
    }
    expect(SearchTarget.phone.matchesCustomer(chiTrongNhom, '0911'), isFalse);
    expect(SearchTarget.phone.matchesCustomer(chiTrongNhom, ' '), isFalse, reason: 'từ khoá chỉ có dấu cách không khớp bừa');
  });
}
