import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:drift/native.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/database/database_provider.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';
import 'package:vthm_dms/core/router/app_router.dart';
import 'package:geolocator/geolocator.dart';
import 'package:vthm_dms/core/services/location_service.dart';
import 'package:vthm_dms/core/widgets/offline_dialog.dart';
import 'package:vthm_dms/features/forms/data/models/market_form_submission_model.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/domain/usecases/submit_market_form_usecase.dart';
import 'package:vthm_dms/features/forms/presentation/screens/market_form_fill_screen.dart';
import 'package:vthm_dms/features/forms/presentation/viewmodels/forms_view_model.dart';
import '../helpers/fake_inter_fonts.dart';

const _config = MarketFormConfigEntity(
  configId: 11,
  formId: 912,
  code: 'KS',
  name: 'Khảo sát điểm bán',
  kind: 'survey',
  isRequired: true,
  sortOrder: 1,
  schema: MarketFormSchemaEntity(blocks: [
    MarketFormBlockEntity(
      ref: 'ghi_chu',
      type: 'field',
      required: false,
      colSpan: 12,
      resolved: MarketFormResolvedEntity(code: 'ghi_chu', label: 'Ghi chú', inputType: 'text'),
    ),
  ]),
);

/// App tưởng còn mạng ⇒ gửi thẳng, không mở được kết nối ⇒ `api_client` bật hộp thoại mất mạng, phiếu vào hàng đợi.
class _NopRoiMatMang implements SubmitMarketFormUseCase {
  _NopRoiMatMang(this.container);
  final ProviderContainer Function() container;
  int soLan = 0;

  @override
  Future<MarketFormSubmitResult> call(MarketFormSubmissionModel submission, {bool isOffline = false}) async {
    soLan++;
    container().read(connectivityProvider.notifier).handleNetworkDisconnection();
    // Mạng chờ một nhịp: hộp thoại đã dựng xong khi phiếu xếp hàng xong (như trên máy).
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return const MarketFormSubmitResult(success: true, message: 'Đã lưu phiếu!');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Không có GPS trong test — trả null như khi máy không lấy được vị trí.
class _GpsGia implements LocationService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #checkAndGetLocation ? Future<Position?>.value() : super.noSuchMethod(invocation);
}

/// #27556, lượt 62914 (28/12/2026): hộp thoại mất mạng nằm trên màn điền phiếu lúc nộp xong ⇒ lệnh đóng màn đóng nhầm hộp thoại,
/// phiếu không được đánh dấu «đã nộp», nhân viên nộp lại bốn lần đều bị 400.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('nộp phiếu đúng lúc hộp thoại mất mạng bật lên ⇒ màn điền vẫn đóng và trả true', (tester) async {
    fakeInterFonts();
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    late ProviderContainer container;
    final nop = _NopRoiMatMang(() => container);
    container = ProviderContainer(overrides: [
      appDatabaseProvider.overrideWithValue(db),
      locationServiceProvider.overrideWithValue(_GpsGia()),
      submitMarketFormUseCaseProvider.overrideWithValue(nop),
    ]);
    container.read(connectivityProvider.notifier).notifySplashFinished();

    bool? ketQua;
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () async {
                ketQua = await Navigator.of(ctx).push(MaterialPageRoute<bool>(
                  builder: (_) => const MarketFormFillScreen(
                    args: MarketFormFillArgs(config: _config, kind: 'survey', visitClientUuid: 'luot-1', visitId: 62914),
                  ),
                ));
              },
              child: const Text('mở'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'abc');
    await tester.pumpAndSettle();
    await tester.tap(find.text('NỘP BIỂU MẪU'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nộp phiếu')); // hộp xác nhận
    for (var i = 0; i < 40 && ketQua == null; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));

    expect(nop.soLan, 1);
    expect(find.byType(MarketFormFillScreen), findsNothing, reason: 'nộp xong phải rời màn điền phiếu');
    expect(ketQua, isTrue, reason: 'màn viếng thăm cần true để đánh dấu «đã nộp»');
    expect(find.byType(OfflineDisconnectDialog), findsNothing);
    // Dọn trong thân test: bộ đếm giờ của các provider phải tắt trước khi khung test kiểm.
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.pump(const Duration(seconds: 10));
  });
}
