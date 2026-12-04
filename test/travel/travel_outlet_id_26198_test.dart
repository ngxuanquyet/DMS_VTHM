import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/travel/data/models/travel_leg_model.dart';

/// #26198 (04/12/2026): màn Quãng đường đọc điểm bán của đầu chặng bằng `outlet_id` (bước 6 tách khách hàng / điểm bán đổi tên ở
/// `/dms/travel`), lùi về `customer_id` (máy chủ hiện tại + bộ đệm máy ghi từ bản trước); đệm ghi tên mới.
void main() {
  test('đọc outlet_id (máy chủ sau bước 6)', () {
    final e = TravelEndpointModel.fromJson({'type': 'visit', 'visit_id': 5, 'outlet_id': 8744});
    expect(e.customerId, 8744);
  });

  test('đọc customer_id (máy chủ hiện tại / đệm cũ)', () {
    final e = TravelEndpointModel.fromJson({'type': 'visit', 'visit_id': 5, 'customer_id': 8741});
    expect(e.customerId, 8741);
  });

  test('có cả hai tên ⇒ lấy tên mới', () {
    final e = TravelEndpointModel.fromJson({'type': 'visit', 'outlet_id': 1, 'customer_id': 2});
    expect(e.customerId, 1);
  });

  test('đệm trong máy ghi outlet_id, đọc lại đúng', () {
    final e = TravelEndpointModel.fromJson({'type': 'visit', 'customer_id': 77});
    final json = e.toJson();
    expect(json.containsKey('customer_id'), isFalse);
    expect(json['outlet_id'], 77);
    expect(TravelEndpointModel.fromJson(json).customerId, 77);
  });
}
