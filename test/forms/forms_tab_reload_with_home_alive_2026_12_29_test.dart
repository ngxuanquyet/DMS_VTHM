import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/database/database_provider.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/domain/repositories/forms_repository.dart';
import 'package:vthm_dms/features/forms/domain/usecases/get_available_forms_usecase.dart';
import 'package:vthm_dms/features/forms/presentation/screens/forms_screen.dart';
import 'package:vthm_dms/features/forms/presentation/states/forms_state.dart';
import 'package:vthm_dms/features/forms/presentation/viewmodels/forms_view_model.dart';

class _Repo implements FormsRepository {
  int calls = 0;

  @override
  Future<List<MarketFormConfigEntity>> getAvailableForms({required String kind, int? customerId}) async {
    if (++calls == 1) throw Exception('mất mạng');
    return const [
      MarketFormConfigEntity(
        configId: 1,
        formId: 1,
        code: 'gop_y',
        name: 'Góp ý tưởng sản phẩm',
        kind: 'collect',
        isRequired: false,
        sortOrder: 1,
        schema: MarketFormSchemaEntity(blocks: []),
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Trang chủ giữ sống danh sách biểu mẫu để vẽ lối tắt (#27819): lượt tải lúc vào app hỏng vì mất mạng thì mở tab Biểu mẫu lần
/// đầu vẫn phải tự tải lại, không kẹt ở màn lỗi cũ.
void main() {
  testWidgets('mở tab Biểu mẫu sau lượt tải hỏng ở Trang chủ ⇒ tự tải lại', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repo = _Repo();
    final container = ProviderContainer(overrides: [
      getAvailableFormsUseCaseProvider.overrideWithValue(GetAvailableFormsUseCase(repo)),
      pendingSyncCountProvider.overrideWith((ref) => Stream.value(0)),
    ]);
    addTearDown(container.dispose);
    container.listen(formsViewModelProvider, (_, __) {}); // Trang chủ đang watch
    await tester.pump();
    expect(container.read(formsViewModelProvider).status, FormsStatus.error);

    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MaterialApp(home: FormsScreen())));
    await tester.pump();
    await tester.pump();
    expect(repo.calls, 2);
    expect(find.text('Góp ý tưởng sản phẩm'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
