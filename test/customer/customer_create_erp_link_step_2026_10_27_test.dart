import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/services/erp_catalog_service.dart';
import 'package:vthm_dms/core/services/erp_link_request_service.dart';
import 'package:vthm_dms/features/customer/data/utils/customer_payload_helper.dart';
import 'package:vthm_dms/features/customer/presentation/screens/add_customer_screen.dart';

/// Bước nối khách ERP khi tạo điểm bán (#23709, làm lại #24327): lựa chọn đi KÈM payload tạo (không còn vai — bỏ
/// 05/11/2026); danh mục lưu máy lọc khách theo kênh được nối.
void main() {
  test('payload tạo mang erp_links (không role) + erp_link_unknown ở gốc (không lọt vào data); không có bước nối thì không gửi khoá', () {
    final p = CustomerPayloadHelper.buildCustomerApiPayload(sourceData: {
      'name': 'Cửa hàng A',
      'region_id': 3,
      'erp_links': [
        {'code': ' 01200001 ', 'match_reason': 'manual'},
        {'code': ''},
        // Bản nháp đời cũ trong máy còn `role` — không gửi lên nữa.
        {'code': '01200009', 'role': 'owner', 'match_reason': 'phone'},
      ],
      'erp_link_unknown': false,
    }, clientUuid: '11111111-1111-4111-8111-111111111111');
    expect(p['erp_links'], [
      {'sales_customer_code': '01200001', 'match_reason': 'manual'},
      {'sales_customer_code': '01200009', 'match_reason': 'phone'},
    ]);
    expect(p['erp_link_unknown'], false);
    expect((p['data'] as Map?)?.containsKey('erp_links') ?? false, isFalse);

    final tick = CustomerPayloadHelper.buildCustomerApiPayload(sourceData: {'name': 'B', 'erp_links': [], 'erp_link_unknown': true});
    expect(tick['erp_links'], isEmpty);
    expect(tick['erp_link_unknown'], true);

    final cu = CustomerPayloadHelper.buildCustomerApiPayload(sourceData: {'name': 'C'});
    expect(cu.containsKey('erp_links'), isFalse, reason: 'app đời cũ / luồng khác không gửi ⇒ server không bắt buộc');
    expect(cu.containsKey('erp_link_unknown'), isFalse);
  });

  test('#26264: khách One (mã KH…) chọn ở khung chọn đi qua payload tạo dưới khoá sales_customer_code — không bị lọc rơi', () {
    // Lỗi build 21 (ERR-CUST-422-9BFA, 07/12/2026): chọn NPP mà server vẫn nhận `erp_links: []` ⇒ 422 «Chọn ít nhất một khách hàng».
    final p = CustomerPayloadHelper.buildCustomerApiPayload(sourceData: {
      'name': 'Cửa hàng KH',
      'erp_links': [
        {'sales_customer_code': ' KH000123 ', 'match_reason': 'manual'},
        {'code': '01200001'},
        {'sales_customer_code': ''},
      ],
      'erp_link_unknown': false,
    });
    expect(p['erp_links'], [
      {'sales_customer_code': 'KH000123', 'match_reason': 'manual'},
      {'sales_customer_code': '01200001'},
    ]);
  });

  test('danh mục: kênh rỗng = mọi kênh, tìm không dấu theo tên/mã/địa chỉ, khớp mã đứng đầu', () {
    final c = ErpCatalog.fromJson({
      'channels': [],
      'items': [
        {'code': '02700019', 'sales_customer_code': 'KH2700019', 'name': 'CỬA HÀNG MINH PHÁT', 'address': 'Tây Ninh', 'channel_id': 2},
        {'code': '01380001', 'sales_customer_code': 'KH1380001', 'name': 'NPP Hoàng Long', 'address': 'Hà Nội', 'channel_id': 1},
        {'code': '01380002', 'sales_customer_code': 'KH1380002', 'name': 'Minh Phát Phân Phối', 'address': 'Hải Phòng', 'channel_id': 1},
      ],
    });
    expect(c.allowsChannel(2), isTrue);
    expect(c.allowsChannel(null), isTrue);
    expect(c.search('minh phat').map((i) => i.code), ['KH1380002', 'KH2700019'], reason: 'khớp đầu tên trước');
    expect(c.search('01380001').first.code, 'KH1380001', reason: 'tìm theo mã ERP, nối theo mã khách One');
    expect(c.search('ha noi').map((i) => i.code), ['KH1380001']);
    expect(c.search('m'), isEmpty, reason: 'dưới 2 ký tự');
  });

  test('danh mục mới {channels, items}: chỉ khách thuộc kênh được nối mới tìm/gợi ý được; khứ hồi tệp lưu máy', () {
    final c = ErpCatalog.fromJson({
      'channels': [1, 3],
      'items': [
        {'code': '02700019', 'sales_customer_code': 'KH2700019', 'name': 'CỬA HÀNG MINH PHÁT', 'channel_id': 2},
        {'code': '01380002', 'sales_customer_code': 'KH1380002', 'name': 'Minh Phát Phân Phối', 'channel_id': 1},
        {'code': '01380003', 'sales_customer_code': 'KH1380003', 'name': 'Minh Phát Không Kênh'},
      ],
    });
    expect(c.channels, [1, 3]);
    expect(c.allowsChannel(1), isTrue);
    expect(c.allowsChannel(2), isFalse);
    expect(c.allowsChannel(null), isFalse, reason: 'có danh sách kênh mà khách không rõ kênh ⇒ không nối');
    expect(c.search('minh phat').map((i) => i.code), ['KH1380002']);
    expect(c.suggestByName('Cửa hàng Minh Phát').map((i) => i.code), ['KH1380002']);
    expect(c.byCode('KH2700019'), isNotNull, reason: 'byCode vẫn tra được để hiện tên');
  });

  test('bộ đệm danh mục đời cũ (khoá roles, không có channels) đọc không lỗi ⇒ coi như mọi kênh', () {
    final c = ErpCatalog.fromJson({
      'roles': {'owner': [], 'showroom': [1], 'c2': [1]},
      'items': [
        {'code': 'A', 'sales_customer_code': 'KH0000001', 'name': 'NPP A', 'channel_id': 2},
      ],
    });
    expect(c.channels, isEmpty);
    expect(c.items.map((i) => i.code), ['KH0000001']);
    expect(c.search('npp a').map((i) => i.code), ['KH0000001']);
    // Khoá lạ / sai kiểu cũng không làm vỡ.
    expect(ErpCatalog.fromJson(const {'channels': 'x', 'items': 'y'}).items, isEmpty);
  });

  test('gợi ý dự phòng trên máy theo tên điểm bán: bỏ từ chung, cần khớp ≥ nửa số từ riêng, nhiều từ khớp xếp trước', () {
    final c = ErpCatalog.fromJson({
      'channels': [],
      'items': [
        {'code': 'A', 'sales_customer_code': 'KH0000001', 'name': 'CỬA HÀNG MINH PHÁT', 'channel_id': 2},
        {'code': 'B', 'sales_customer_code': 'KH0000002', 'name': 'VLXD HUY MINH PHÁT', 'channel_id': 2},
        {'code': 'C', 'sales_customer_code': 'KH0000003', 'name': 'Công ty TNHH Thành Công', 'channel_id': 1},
        {'code': 'D', 'sales_customer_code': 'KH0000004', 'name': 'Cửa hàng Minh Tâm', 'channel_id': 2},
      ],
    });
    expect(c.suggestByName('Cửa hàng VLXD Huy Minh Phát').map((i) => i.code), ['KH0000002', 'KH0000001'],
        reason: 'B khớp 3 từ riêng, A khớp 2; D chỉ khớp "minh" (< nửa)');
    expect(c.suggestByName('Cửa hàng VLXD'), isEmpty, reason: 'toàn từ chung ⇒ không đoán');
    expect(c.suggestByName(null), isEmpty);
  });

  test('#26369 bản 22: dòng KHÔNG có mã khách One (chỉ mã ERP — server / bản lưu máy đời cũ) bị bỏ; bản lưu máy mã khách One giữ', () {
    final c = ErpCatalog.fromJson({
      'channels': [],
      'items': [
        {'code': '01380009', 'name': 'Chỉ có mã ERP', 'channel_id': 1},
        {'code': 'KH0000009', 'erp_code': '01380008', 'name': 'Bản lưu máy mới', 'channel_id': 1},
      ],
      'prospects': [
        {'sales_customer_code': 'KH0000010', 'name': 'Khách tiềm năng'},
      ],
    });
    expect(c.items.map((i) => i.code), ['KH0000009', 'KH0000010']);
    expect(c.byCode('KH0000009')?.erpCode, '01380008');
  });

  test('thông báo sau khi tạo nói số khách đã nối (áp ngay, không chờ duyệt)', () {
    expect(addCustomerSuccessMessage(hasPending: false), 'Đã tạo điểm bán và ghi nhận lượt viếng thăm.');
    expect(addCustomerSuccessMessage(hasPending: false, linkProposals: 2), contains('Đã nối 2 khách hàng'));
    expect(addCustomerSuccessMessage(hasPending: false, linkProposals: 2), isNot(contains('duyệt')));
    expect(addCustomerSuccessMessage(hasPending: true, linkProposals: 2), contains('sẽ được nối khi đồng bộ'),
        reason: 'ngoại tuyến chưa gửi gì');
  });

  test('gợi ý đọc đúng khoá server (kể cả kênh), nối theo mã khách One', () {
    final s = ErpLinkSuggestion.fromJson({
      'code': '01200001',
      'sales_customer_code': 'KH1200001',
      'name': 'NPP Minh Phát',
      'address': 'Hà Nội',
      'channel_id': 1,
      'channel_name': 'Kênh phân phối',
      'match_reason': 'phone',
    });
    expect(s.code, 'KH1200001', reason: 'nối theo mã khách One');
    expect(ErpLinkSuggestion.fromJson(const {'code': '01200001', 'name': 'Chỉ mã ERP'}).code, isEmpty,
        reason: '#26369 bản 22: không mã khách One ⇒ không gợi ý (danh sách gợi ý bỏ dòng mã rỗng)');
    expect(s.channelId, 1);
    expect(s.matchReasonLabel, 'Trùng SĐT');
  });
}
