import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/localization/app_language.dart';
import 'package:vthm_dms/core/localization/app_strings.dart';
import 'package:vthm_dms/core/widgets/location_dialog.dart';

/// #27337: có màn đẩy lên root navigator ĐÈ lên hộp thoại vị trí rồi hộp thoại tự đóng (GPS bật lại, đã cấp quyền…) —
/// `dismiss()` từng `pop()` route TRÊN CÙNG ⇒ đóng nhầm màn đó, hộp thoại vẫn còn dưới.
void main() {
  const strings = AppStrings(AppLanguage.vi);

  Future<BuildContext> pumpHost(WidgetTester tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }),
    ));
    return ctx;
  }

  testWidgets('màn đè lên hộp thoại ⇒ dismiss() chỉ gỡ hộp thoại, màn trên vẫn còn', (tester) async {
    final ctx = await pumpHost(tester);
    var dismissed = 0;
    var completed = false;
    LocationPermissionDialog.show(ctx,
        type: LocationDialogType.serviceDisabled,
        strings: strings,
        onPrimaryAction: () {},
        onDismiss: () => dismissed++).then((_) => completed = true);
    await tester.pumpAndSettle();

    Navigator.of(ctx).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('MAN_TREN'))));
    await tester.pumpAndSettle();

    LocationPermissionDialog.dismiss();
    await tester.pumpAndSettle();

    expect(find.text('MAN_TREN'), findsOneWidget);
    expect(find.text(strings.locationServiceDisabledTitle, skipOffstage: false), findsNothing);
    expect(LocationPermissionDialog.isShowing, isFalse);
    expect(dismissed, 1);
    expect(completed, isTrue, reason: 'Future của show() phải hoàn tất — nơi gọi await không treo');

    // Màn trên đóng ⇒ về thẳng màn gốc, không lộ lại hộp thoại.
    Navigator.of(ctx).pop();
    await tester.pumpAndSettle();
    expect(find.text('MAN_TREN'), findsNothing);
    expect(find.text(strings.locationServiceDisabledTitle), findsNothing);
  });

  testWidgets('hộp thoại trên cùng ⇒ dismiss() đóng nó, onDismiss gọi đúng một lần', (tester) async {
    final ctx = await pumpHost(tester);
    var dismissed = 0;
    LocationPermissionDialog.show(ctx,
        type: LocationDialogType.serviceDisabled,
        strings: strings,
        onPrimaryAction: () {},
        onDismiss: () => dismissed++);
    await tester.pumpAndSettle();

    LocationPermissionDialog.dismiss();
    await tester.pumpAndSettle();

    expect(find.text(strings.locationServiceDisabledTitle), findsNothing);
    expect(LocationPermissionDialog.isShowing, isFalse);
    expect(dismissed, 1);
  });
}
