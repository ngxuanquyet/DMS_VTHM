import 'package:flutter/widgets.dart';

/// Đóng ĐÚNG màn chứa [context] và trả [result] cho nơi mở, kể cả khi có hộp thoại nằm trên (gỡ các route nằm trên trước).
///
/// `Navigator.pop()` gỡ route TRÊN CÙNG: hộp thoại mất mạng tự bật giữa lúc nộp phiếu thì chỉ hộp thoại đóng, màn điền còn nguyên,
/// nơi mở không nhận được kết quả ⇒ nhân viên nộp lại và bị 400 (#27556, lượt 62914 ngày 28/12/2026).
void popOwnRoute<T extends Object?>(BuildContext context, [T? result]) {
  final navigator = Navigator.of(context);
  final route = ModalRoute.of(context);
  // Người dùng đã tự đóng màn trong lúc chờ ⇒ không còn gì để đóng, đừng gỡ nhầm màn dưới.
  if (route != null && !route.isActive) return;
  if (route != null && !route.isCurrent) {
    navigator.popUntil((r) => identical(r, route));
  }
  navigator.pop<T>(result);
}
