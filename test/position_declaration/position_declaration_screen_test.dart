import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/services/anti_fraud_service.dart';
import 'package:vthm_dms/features/position_declaration/domain/entities/position_reason_entity.dart';
import 'package:vthm_dms/features/position_declaration/presentation/screens/position_declaration_screen.dart';
import 'package:vthm_dms/features/position_declaration/presentation/states/position_declaration_state.dart';
import 'package:vthm_dms/features/position_declaration/presentation/viewmodels/position_declaration_view_model.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/open_visit.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_entity.dart';

class FakePositionDeclarationViewModel
    extends StateNotifier<PositionDeclarationState>
    implements PositionDeclarationViewModel {
  FakePositionDeclarationViewModel(super.state);

  bool submitCalled = false;

  @override
  Future<void> init() async {}

  @override
  Future<void> loadReasons({bool forceRefresh = false}) async {}

  @override
  void clearMessage() {
    state = state.copyWith(errorMessage: null, successMessage: null);
  }

  @override
  void selectReason(PositionReasonEntity reason) {
    state = state.copyWith(selectedReason: reason);
  }

  @override
  Future<void> fetchCurrentLocation(BuildContext? context) async {}

  @override
  void setResolvedAddress(double lat, double lng, String? address) {}

  @override
  void setOutlet(int? outletId) {}

  @override
  String? reasonProblem() => null;

  @override
  Future<bool> ensureFreshLocation(BuildContext? context, {bool force = false}) async => true;

  @override
  void clearLocation() {
    state = state.copyWith(clearLocation: true);
  }

  @override
  Future<bool> takePhotoFromCamera() async => false;

  @override
  void removePhoto(int index) {}

  @override
  void updateAddress(String address) {}

  @override
  void setPhotoRequiredError() {
    state = state.copyWith(
      errorMessage:
          'Vui lòng chụp ít nhất 1 ảnh chứng minh trước khi gửi khai báo.',
    );
  }

  @override
  Future<(bool success, String? message)> submitDeclaration({
    String? note,
  }) async {
    if (state.photos.isEmpty) {
      const msg =
          'Vui lòng chụp ít nhất 1 ảnh chứng minh trước khi gửi khai báo.';
      state = state.copyWith(errorMessage: msg);
      return (false, msg);
    }
    submitCalled = true;
    return (true, 'Thành công');
  }

  @override
  Future<(bool success, String? message)> retryDeclarationWithNewReason(
    dynamic failedDeclaration,
    PositionReasonEntity newReason,
  ) async =>
      (true, null);

  @override
  Future<void> loadHistory() async {}
}

void main() {
  testWidgets(
      'PositionDeclarationScreen displays "Ảnh chụp chứng minh" and requires photo on submit',
      (tester) async {
    final fakeVm = FakePositionDeclarationViewModel(
      const PositionDeclarationState(
        selectedReason: PositionReasonEntity(
          id: 1,
          code: '001',
          name: 'Công tác ngoại tỉnh',
        ),
        lat: 10.7725,
        lng: 106.6980,
        address: 'Quận 1, TP.HCM',
        photos: [], // Không có ảnh nào
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          positionDeclarationViewModelProvider.overrideWith((ref) => fakeVm),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: PositionDeclarationScreen(),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // 1. Kiểm tra tiêu đề: Phải là "Ảnh chụp chứng minh", KHÔNG CÒN "Ảnh chụp hiện trường"
    expect(find.text('Ảnh chụp chứng minh'), findsOneWidget);
    expect(find.textContaining('Ảnh chụp hiện trường'), findsNothing);

    // 2. Kiểm tra gợi ý bắt buộc ảnh
    expect(
      find.text('Bắt buộc chụp ít nhất 1 ảnh\nchứng minh tại địa điểm'),
      findsOneWidget,
    );

    // 3. Cuộn xuống nút "GỬI KHAI BÁO VỊ TRÍ" và nhấn gửi khi chưa có ảnh
    final submitButtonFinder = find.text('GỬI KHAI BÁO VỊ TRÍ');
    await tester.ensureVisible(submitButtonFinder);
    await tester.pumpAndSettle();
    await tester.tap(submitButtonFinder);
    await tester.pumpAndSettle();

    // 4. Phải báo lỗi yêu cầu chụp ảnh, KHÔNG ĐƯỢC submit
    expect(fakeVm.submitCalled, isFalse);
    expect(
      find.text('Vui lòng chụp ít nhất 1 ảnh chứng minh trước khi gửi khai báo.'),
      findsWidgets,
    );
  });

  testWidgets('hộp thoại khác đang đè lên lúc có kết quả gửi ⇒ vẫn báo; «ĐÓNG» không đóng nhầm hộp thoại đó', (tester) async {
    final photo = File('${Directory.systemTemp.path}/khong_co.jpg');
    final fakeVm = _SlowSubmitViewModel(PositionDeclarationState(
      selectedReason: const PositionReasonEntity(id: 1, code: '001', name: 'Họp'),
      lat: 10,
      lng: 106,
      photos: [photo],
    ));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        positionDeclarationViewModelProvider.overrideWith((ref) => fakeVm),
        antiFraudServiceProvider.overrideWith((ref) => _AllowAll()),
        openVisitFinderProvider.overrideWith((ref) => () async => null),
      ],
      child: const MaterialApp(home: PositionDeclarationScreen()),
    ));
    await tester.pump();
    tester.takeException(); // ảnh giả không đọc được

    final submit = find.text('GỬI KHAI BÁO VỊ TRÍ');
    await tester.ensureVisible(submit);
    await tester.pump();
    await tester.tap(submit);
    await tester.pump();
    expect(fakeVm.submitCalled, isTrue);

    showDialog<void>(
      context: tester.element(find.byType(PositionDeclarationScreen)),
      builder: (_) => const AlertDialog(content: Text('MẤT MẠNG')),
    );
    await tester.pump(const Duration(seconds: 1));
    fakeVm.finish();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Đã lưu trên máy'), findsOneWidget);

    await tester.tap(find.text('ĐÓNG'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Đã lưu trên máy'), findsNothing);
    expect(find.text('MẤT MẠNG'), findsOneWidget);
  });

  testWidgets('phần bổ sung chỉ còn một ô Ghi chú', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        positionDeclarationViewModelProvider.overrideWith((ref) => FakePositionDeclarationViewModel(const PositionDeclarationState())),
      ],
      child: const MaterialApp(home: PositionDeclarationScreen()),
    ));
    await tester.pump();
    expect(find.text('Ghi chú'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Thông tin bổ sung'), findsNothing);
  });

  testWidgets('ô lý do và bảng chọn chỉ hiện TÊN, không hiện mã', (tester) async {
    const a = PositionReasonEntity(id: 1, code: '001', name: 'Xử lý việc A');
    const b = PositionReasonEntity(id: 2, code: '002', name: 'Xử lý việc B');
    await tester.pumpWidget(ProviderScope(
      overrides: [
        positionDeclarationViewModelProvider
            .overrideWith((ref) => FakePositionDeclarationViewModel(const PositionDeclarationState(reasons: [a, b], selectedReason: a))),
      ],
      child: const MaterialApp(home: PositionDeclarationScreen()),
    ));
    await tester.pump();
    await tester.tap(find.text('Xử lý việc A'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Xử lý việc B'), findsOneWidget);
    expect(find.textContaining('001'), findsNothing);
    expect(find.textContaining('002'), findsNothing);
  });

  testWidgets('còn lượt viếng thăm đang mở ⇒ hiện hộp chặn, không gửi (chốt 28/12/2026)', (tester) async {
    final fakeVm = FakePositionDeclarationViewModel(PositionDeclarationState(
      selectedReason: const PositionReasonEntity(id: 1, code: '001', name: 'Họp'),
      lat: 10,
      lng: 106,
      photos: [File('${Directory.systemTemp.path}/khong_co.jpg')],
    ));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        positionDeclarationViewModelProvider.overrideWith((ref) => fakeVm),
        antiFraudServiceProvider.overrideWith((ref) => _AllowAll()),
        openVisitFinderProvider.overrideWith((ref) => () async => _OpenVisit()),
      ],
      child: const MaterialApp(home: PositionDeclarationScreen()),
    ));
    await tester.pump();
    tester.takeException(); // ảnh giả không đọc được
    await tester.tap(find.text('GỬI KHAI BÁO VỊ TRÍ'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Lượt viếng thăm chưa đóng'), findsOneWidget);
    expect(find.text('Đại lý A'), findsOneWidget);
    expect(fakeVm.submitCalled, isFalse);
  });
}

class _OpenVisit implements VisitEntity {
  @override
  String get customerName => 'Đại lý A';

  @override
  DateTime? get checkinAt => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SlowSubmitViewModel extends FakePositionDeclarationViewModel {
  _SlowSubmitViewModel(super.state);

  final _done = Completer<void>();

  void finish() => _done.complete();

  @override
  Future<(bool success, String? message)> submitDeclaration({String? note}) async {
    submitCalled = true;
    await _done.future;
    state = state.copyWith(successMessage: 'Đã lưu trên máy', photos: []);
    return (true, 'Đã lưu trên máy');
  }
}

class _AllowAll implements AntiFraudService {
  @override
  dynamic noSuchMethod(Invocation invocation) => invocation.memberName == #validateAction
      ? Future.value(const FraudCheckResult(isAllowed: true))
      : super.noSuchMethod(invocation);
}
