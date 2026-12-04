import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/services/erp_link_request_service.dart';
import 'package:vthm_dms/core/utils/phone_utils.dart';
import 'package:vthm_dms/features/customer/data/repositories/customer_repository_impl.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_entity.dart';
import 'package:vthm_dms/features/customer/domain/entities/customer_meta_entity.dart';
import 'package:vthm_dms/features/customer/presentation/screens/add_customer_screen.dart';
import 'package:vthm_dms/features/customer/presentation/screens/edit_customer_screen.dart';
import 'package:vthm_dms/features/route/domain/entities/route_entity.dart';
import 'package:vthm_dms/features/route/presentation/providers/user_routes_provider.dart';

import '../edit_customer_screen_test.dart' show MockCustomerRepository;
import '../helpers/fake_erp_link_request_service.dart';

/// Điểm bán MobiWork có SĐT cũ sai dạng (971/7.501 điểm app_test 04/12/2026): vào Sửa chỉ để cập nhật GPS, không đụng SĐT ⇒ KHÔNG
/// bị chặn «Số điện thoại không hợp lệ» (màn Sửa không gửi SĐT không đổi, server không kiểm).
void main() {
  test('dữ liệu đối chiếu có SĐT cột cố định', () {
    expect(editCustomerSavedData({'x': 1}, {'phone': '024 3456'}), {'x': 1, 'phone': '024 3456'});
    expect(editCustomerSavedData({'x': 1}, {}), {'x': 1});
  });

  testWidgets('SĐT cũ sai dạng, không sửa ⇒ không báo lỗi SĐT khi bấm cập nhật', (tester) async {
    const c = CustomerEntity(
      id: 303,
      code: 'MW-1',
      name: 'Điểm MobiWork cũ',
      type: 'Đại lý',
      route: '',
      address: 'Hà Nội',
      phone: '0912345678 - 0987654321',
      contactPerson: 'A',
      regionId: 1,
    );
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    expect(PhoneUtils.validate(c.phone), isNotNull, reason: 'mẫu phải là SĐT sai dạng');

    await tester.pumpWidget(ProviderScope(
      overrides: [
        customerRepositoryProvider.overrideWithValue(MockCustomerRepository(c)),
        erpLinkRequestServiceProvider.overrideWithValue(FakeErpLinkRequestService()),
        customerFormSchemaProvider.overrideWith((ref) => Stream.value({
              'status': 'success',
              'data': {
                'form': {'name': 'Hồ sơ điểm bán'},
                'version': '1.0',
                'fields': [
                  {'code': 'name', 'label': 'Tên điểm bán', 'type': 'text', 'is_required': true, 'section': 'Chung'},
                  {'code': 'phone', 'label': 'Số điện thoại', 'type': 'phone', 'is_required': false, 'section': 'Chung'},
                ],
              }
            })),
        customerMetaProvider.overrideWith((ref) async => const CustomerMetaData()),
        userAssignedRoutesProvider.overrideWith((ref) async => const <UserRouteEntity>[]),
      ],
      child: const MaterialApp(home: EditCustomerScreen(customer: c)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('0912345678 - 0987654321'), findsWidgets, reason: 'form phải có ô SĐT nạp sẵn');

    await tester.tap(find.text('CẬP NHẬT THÔNG TIN ĐIỂM BÁN'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Số điện thoại không hợp lệ'), findsNothing);
  });
}
