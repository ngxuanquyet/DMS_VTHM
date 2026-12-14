import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../network/connectivity_provider.dart';
import '../network/refresh_outcome.dart';
import '../theme/app_colors.dart';
import 'app_snackbar.dart';

/// Kéo xuống để làm mới — dùng cho MỌI màn thay `RefreshIndicator`, để báo kết quả làm mới thống nhất và ĐÚNG theo
/// server (app offline-first: repository nuốt lỗi server rồi trả dữ liệu trong máy, nên màn hình tự đoán sẽ sai):
/// - có lời gọi API không lấy được dữ liệu (mất mạng, quá giờ, mọi phản hồi lỗi) ⇒ "Không tải được dữ liệu mới…";
/// - không lời gọi nào hỏng ⇒ "Làm mới thành công" (kể cả màn chỉ đọc dữ liệu trong máy, vd Trang chủ) — trừ khi đang
///   ngoại tuyến mà không gọi được gì ⇒ "Đang ngoại tuyến…".
/// Đẩy hàng đợi đồng bộ trong lúc làm mới không tính ([RefreshOutcome.untracked]).
/// [onRefresh] ném lỗi thì không báo (lỗi đi tiếp như `RefreshIndicator`). Đếm lời gọi: [RefreshOutcome].
class AppRefreshIndicator extends StatefulWidget {
  final Future<void> Function() onRefresh;
  final Widget child;
  final Color? color;
  final Color? backgroundColor;
  final double elevation;

  /// Thay vòng xoay bằng THANH CHẠY mảnh (3px) đè lên đầu vùng danh sách trong lúc làm mới — không xô danh sách xuống. Giữ
  /// nguyên thao tác kéo (vòng xoay để trong suốt; [color]/[backgroundColor]/[elevation] bỏ qua). Cần cha cho kích thước
  /// xác định (Expanded / Positioned.fill). Dùng ở màn Tuyến và màn Điểm bán.
  final bool progressBar;

  /// Lọc thông báo cuộn dùng để kéo (mặc định như `RefreshIndicator`: cuộn con trực tiếp, depth 0). Danh sách nằm sâu hơn
  /// (vd tab trong NestedScrollView + TabBarView ⇒ depth 2) thì truyền điều kiện riêng.
  final ScrollNotificationPredicate notificationPredicate;

  const AppRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
    this.color,
    this.backgroundColor,
    this.elevation = 2.0,
    this.progressBar = false,
    this.notificationPredicate = defaultScrollNotificationPredicate,
  });

  @override
  State<AppRefreshIndicator> createState() => _AppRefreshIndicatorState();
}

class _AppRefreshIndicatorState extends State<AppRefreshIndicator> {
  /// Đang làm mới do kéo xuống — chỉ dùng khi [AppRefreshIndicator.progressBar].
  bool _running = false;

  @override
  Widget build(BuildContext context) {
    final bar = widget.progressBar;
    final indicator = RefreshIndicator(
      color: bar ? Colors.transparent : widget.color,
      backgroundColor: bar ? Colors.transparent : widget.backgroundColor,
      elevation: bar ? 0 : widget.elevation,
      notificationPredicate: widget.notificationPredicate,
      onRefresh: () async {
        // Lấy trước khi chờ: nhiều màn đổi sang vòng tải khi làm mới ⇒ widget này bị gỡ khỏi cây lúc lượt chờ xong.
        final messenger = ScaffoldMessenger.maybeOf(context);
        final container = ProviderScope.containerOf(context, listen: false);
        if (bar) setState(() => _running = true);
        final RefreshOutcome outcome;
        try {
          outcome = await RefreshOutcome.track(widget.onRefresh);
        } finally {
          if (bar && mounted) setState(() => _running = false);
        }
        if (messenger == null || !messenger.mounted) return;
        if (outcome.failed > 0) {
          AppSnackBar.showWarningOn(messenger, 'Không tải được dữ liệu mới. Vui lòng thử lại.');
        } else if (outcome.reached == 0 && !container.read(connectivityProvider).isOnline) {
          AppSnackBar.showWarningOn(messenger, 'Đang ngoại tuyến — chưa làm mới được dữ liệu');
        } else {
          AppSnackBar.showSuccessOn(messenger, 'Làm mới thành công');
        }
      },
      child: widget.child,
    );
    if (!bar) return indicator;
    return Stack(
      fit: StackFit.expand,
      children: [
        indicator,
        if (_running)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              minHeight: 3,
              color: AppColors.primaryContainer,
              backgroundColor: Colors.transparent,
            ),
          ),
      ],
    );
  }
}
