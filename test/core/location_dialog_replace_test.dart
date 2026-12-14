import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/localization/app_language.dart';
import 'package:vthm_dms/core/localization/app_strings.dart';
import 'package:vthm_dms/core/widgets/location_dialog.dart';

/// Hộp thoại vị trí bị THAY bằng loại khác: `.then` của hộp thoại cũ chạy muộn từng xoá trạng thái của hộp thoại mới
/// đang hiện ⇒ `isShowing` sai, `dismiss()` không đóng được, bấm lần nữa chồng hộp thoại trùng (14/12/2026).
void main() {
  testWidgets('thay hộp thoại khác loại ⇒ trạng thái vẫn thuộc hộp thoại MỚI', (tester) async {
    const strings = AppStrings(AppLanguage.vi);
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }),
    ));

    LocationPermissionDialog.show(ctx,
        type: LocationDialogType.permissionDenied, strings: strings, onPrimaryAction: () {});
    await tester.pumpAndSettle();

    LocationPermissionDialog.show(ctx,
        type: LocationDialogType.reducedAccuracy, strings: strings, onPrimaryAction: () {});
    await tester.pumpAndSettle();

    expect(find.text(strings.locationReducedAccuracyTitle), findsOneWidget);
    expect(LocationPermissionDialog.isShowing, isTrue);
    expect(LocationPermissionDialog.currentDialogType, LocationDialogType.reducedAccuracy);

    // Gọi lại cùng loại ⇒ không chồng hộp thoại thứ hai.
    LocationPermissionDialog.show(ctx,
        type: LocationDialogType.reducedAccuracy, strings: strings, onPrimaryAction: () {});
    await tester.pumpAndSettle();
    expect(find.text(strings.locationReducedAccuracyTitle), findsOneWidget);

    LocationPermissionDialog.dismiss();
    await tester.pumpAndSettle();
    expect(find.text(strings.locationReducedAccuracyTitle), findsNothing);
    expect(LocationPermissionDialog.isShowing, isFalse);
  });
}
