import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/constants/search_target.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';

/// Người liên hệ đọc từ nhóm lặp «Thông tin người liên hệ» (`data.thong_tin_nguoi_lien_he`) — card màn Tuyến, card danh
/// sách và màn chi tiết điểm bán dùng chung [CustomerEntity.contacts] / [primaryContact].
CustomerEntity _kh({Map<String, dynamic> dyn = const {}, String ten = 'Chưa cập nhật', String? cv, String sdt = 'Chưa có SĐT'}) =>
    CustomerEntity(
      id: 1,
      code: 'KH1',
      name: 'Điểm bán',
      type: '',
      route: '',
      address: '',
      contactPerson: ten,
      contactTitle: cv,
      phone: sdt,
      dynamicFields: dyn,
    );

void main() {
  test('đọc mọi dòng nhóm, bỏ dòng chỉ có line_id', () {
    final kh = _kh(dyn: {
      'thong_tin_nguoi_lien_he': [
        {'line_id': 'a', 'so_dien_thoai': '0945175445'},
        {'line_id': 'b'},
        {'line_id': 'c', 'ten': 'Chị Lan', 'chuc_vu': 'Chủ', 'so_dien_thoai': '0914449596'},
      ],
    });
    expect(kh.contacts.length, 2);
    expect(kh.contacts.first.phone, '0945175445');
  });

  test('liên hệ chính: ưu tiên dòng đủ tên + SĐT, tên và số cùng một dòng', () {
    final kh = _kh(dyn: {
      'thong_tin_nguoi_lien_he': [
        {'line_id': 'a', 'so_dien_thoai': '0945175445'},
        {'line_id': 'c', 'ten': 'Chị Lan', 'chuc_vu': 'Chủ', 'so_dien_thoai': '0914449596'},
      ],
    });
    expect(kh.primaryContactLabel, 'Chị Lan (Chủ)');
    expect(kh.primaryPhone, '0914449596');
  });

  test('không dòng nào đủ ⇒ dòng đầu có SĐT', () {
    final kh = _kh(dyn: {
      'thong_tin_nguoi_lien_he': [
        {'line_id': 'a', 'ten': 'Anh Nam'},
        {'line_id': 'b', 'so_dien_thoai': '0945175445'},
      ],
    });
    expect(kh.primaryContactLabel, 'Chưa cập nhật');
    expect(kh.primaryPhone, '0945175445');
  });

  test('nhóm ưu tiên hơn cột cố định cũ', () {
    final kh = _kh(
      ten: 'Tên cũ',
      sdt: '0900000000',
      dyn: {
        'thong_tin_nguoi_lien_he': [
          {'line_id': 'a', 'ten': 'Tên mới', 'so_dien_thoai': '0911111111'},
        ],
      },
    );
    expect(kh.primaryContactLabel, 'Tên mới');
    expect(kh.primaryPhone, '0911111111');
  });

  test('chưa có khoá nhóm (bản lưu máy cũ) ⇒ dự phòng cột cố định', () {
    final kh = _kh(ten: 'Tên cũ', cv: 'Quản lý', sdt: '0900000000');
    expect(kh.primaryContactLabel, 'Tên cũ (Quản lý)');
    expect(kh.primaryPhone, '0900000000');
  });

  test('khoá nhóm có mà rỗng / null (đã xoá hết dòng) ⇒ KHÔNG dựng lại từ cột cũ', () {
    for (final v in [<dynamic>[], null]) {
      final kh = _kh(ten: 'Tên cũ', sdt: '0900000000', dyn: {'thong_tin_nguoi_lien_he': v});
      expect(kh.contacts, isEmpty);
      expect(kh.primaryContactLabel, 'Chưa cập nhật');
      expect(kh.primaryPhone, '');
    }
  });

  test('không nhóm, cột cũ chỉ có chữ thay thế ⇒ rỗng', () {
    expect(_kh().contacts, isEmpty);
  });

  test('ô tìm kiếm khớp tên / SĐT người liên hệ trong nhóm, không khớp chữ thay thế', () {
    final kh = _kh(dyn: {
      'thong_tin_nguoi_lien_he': [
        {'line_id': 'a', 'ten': 'Chị Lan', 'so_dien_thoai': '0914449596'},
      ],
    });
    expect(SearchTarget.name.matchesCustomer(kh, 'chi lan'), isTrue);
    expect(SearchTarget.phone.matchesCustomer(kh, '0914449'), isTrue);
    expect(SearchTarget.all.matchesCustomer(kh, '449596'), isTrue);
    expect(SearchTarget.all.matchesCustomer(_kh(), 'chua co'), isFalse);
  });
}
