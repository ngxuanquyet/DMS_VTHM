import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

/// Thanh tiến trình ĐỒNG BỘ 0→100% theo BƯỚC — dùng chung cho mọi nút "Đồng bộ" (Trang chủ, Điểm bán, Tuyến, Biểu mẫu;
/// chủ hệ thống yêu cầu 10/11/2026). Hiện ở SnackBar nổi: tên bước đang chạy + % + thanh ngang; % tăng khi một bước XONG
/// (kể cả bước lỗi — lỗi vẫn do nơi gọi xử lý như trước). Không đoán % theo thời gian: thanh chỉ chạy khi việc thật chạy.
///
/// Cách dùng: `final p = SyncProgress.show(context, total: 3);` → mỗi bước `await p.step('Tải điểm bán', () => …)`
/// (bước bỏ qua theo điều kiện thì `p.skip()`) → `await p.finish()` trước khi hiện thông báo kết quả.
///
/// Một con mèo Lottie NGỒI TRÊN MÉP thanh xanh (ngoài khối, không nền) — chọn NGẪU NHIÊN mỗi lần mở thanh, không trùng con
/// của lần trước (chủ hệ thống yêu cầu + duyệt kiểu 09/12/2026); giữ nguyên tới khi đóng.
class SyncProgress {
  SyncProgress._(this._messenger, this.total);

  /// Các hình động hiện trên thanh (`assets/animation_when_sync/`).
  static const animations = [
    'assets/animation_when_sync/Cat_in_Box.json',
    'assets/animation_when_sync/Lurking_Cat.json',
    'assets/animation_when_sync/cat_dance.json',
    'assets/animation_when_sync/cat_walk.json',
  ];

  static final _random = math.Random();
  static String? _lastAnimation;

  /// Chọn ngẫu nhiên một hình động, khác hình của lần trước.
  @visibleForTesting
  static String pickAnimation([math.Random? random]) {
    final r = random ?? _random;
    final pool = animations.where((a) => a != _lastAnimation).toList();
    return _lastAnimation = pool[r.nextInt(pool.length)];
  }

  final ScaffoldMessengerState _messenger;

  /// Tổng số bước (≥ 1).
  final int total;

  final ValueNotifier<({int done, String label})> _state = ValueNotifier((done: 0, label: 'Đang đồng bộ'));

  /// Đã đóng ([finish] gọi lại — vd nhánh lỗi — không làm gì).
  bool _closed = false;

  /// Thanh CỦA MÌNH đã rời màn hình (bị snackbar khác — toast có mạng lại, lượt đồng bộ khác — đẩy đi). Khi đó [finish] KHÔNG
  /// được `hideCurrentSnackBar()`: snackbar đang hiện là của người khác.
  bool _gone = false;

  /// Mở thanh tiến trình (thay SnackBar đang hiện).
  static SyncProgress show(BuildContext context, {required int total}) {
    final messenger = ScaffoldMessenger.of(context);
    final p = SyncProgress._(messenger, math.max(1, total));
    messenger.hideCurrentSnackBar();
    final animation = pickAnimation();
    final controller = messenger.showSnackBar(
      SnackBar(
        content: ValueListenableBuilder<({int done, String label})>(
          valueListenable: p._state,
          builder: (_, s, __) => SyncProgressBar(done: s.done, total: p.total, label: s.label, animation: animation),
        ),
        // Nền SnackBar trong suốt: khối xanh do [SyncProgressBar] tự vẽ để mèo ngồi được NGOÀI khối, trên mép.
        backgroundColor: Colors.transparent,
        elevation: 0,
        padding: EdgeInsets.zero,
        behavior: SnackBarBehavior.floating,
        // Đóng bằng [finish]; trần dài để mạng yếu không làm thanh biến mất giữa chừng.
        duration: const Duration(minutes: 10),
      ),
    );
    controller.closed.then((_) => p._gone = true);
    return p;
  }

  /// Phần trăm hiện tại (0–100).
  int get percent => (_state.value.done * 100 / total).round();

  /// Chạy một bước: hiện [label], chờ [run] xong (thành công hay lỗi) rồi tăng %; lỗi ném tiếp cho nơi gọi.
  Future<T> step<T>(String label, Future<T> Function() run) async {
    if (!_closed) _state.value = (done: _state.value.done, label: label);
    try {
      return await run();
    } finally {
      _advance(label);
    }
  }

  /// Bước không cần làm lần này (vd ngoại tuyến) — vẫn tính vào % để thanh tới 100%.
  void skip() => _advance(_state.value.label);

  void _advance(String label) {
    if (_closed) return;
    _state.value = (done: math.min(total, _state.value.done + 1), label: label);
  }

  /// Về 100%, giữ một nhịp ngắn để người dùng thấy đã xong, rồi đóng. Gọi lại lần hai không làm gì.
  Future<void> finish() async {
    if (_closed) return;
    _closed = true;
    _state.value = (done: total, label: 'Hoàn tất');
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!_gone) _messenger.hideCurrentSnackBar();
    _state.dispose();
  }
}

/// Thanh tiến trình: khối xanh "tên bước … 40%" + thanh ngang, hình động (nếu có) ngồi trên mép trên của khối. Tách riêng để
/// test vẽ được.
class SyncProgressBar extends StatelessWidget {
  const SyncProgressBar({super.key, required this.done, required this.total, required this.label, this.animation});

  /// Kích thước hình động.
  static const animationSize = 120.0;

  /// Phần đáy hình động đè lên mép trên khối xanh (khung Lottie có lề trong suốt ở đáy — không đè thì mèo lơ lửng).
  static const animationOverlap = 20.0;

  /// Màu khối xanh.
  static const background = Color(0xFF0284C7);

  final int done;
  final int total;
  final String label;

  /// Đường dẫn asset Lottie ngồi trên mép khối; `null` = không có. Nạp lỗi ⇒ bỏ hình, thanh vẫn hiện như cũ.
  final String? animation;

  @override
  Widget build(BuildContext context) {
    final value = total <= 0 ? 1.0 : (done / total).clamp(0.0, 1.0);
    final pct = (value * 100).round();
    final box = Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(4),
        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 3))],
      ),
      child: _content(value, pct),
    );
    if (animation == null) return box;
    // Xếp từ DƯỚI lên: khối xanh trước, mèo sau ⇒ mèo vẽ ĐÈ lên mép khối (dịch xuống [animationOverlap]).
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      verticalDirection: VerticalDirection.up,
      children: [
        box,
        Center(
          child: Transform.translate(
            offset: const Offset(0, animationOverlap),
            child: Lottie.asset(
              animation!,
              width: animationSize,
              height: animationSize,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _content(double value, int pct) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.sync_rounded, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label == 'Hoàn tất' ? label : '$label…',
                style: const TextStyle(color: Colors.white, fontSize: 14),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text('$pct%', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: value),
            duration: const Duration(milliseconds: 250),
            builder: (_, v, __) => LinearProgressIndicator(
              value: v,
              minHeight: 6,
              backgroundColor: Colors.white24,
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
        ),
      ],
    );
  }
}
