import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_assets.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/utils/string_utils.dart';
import '../../../../core/widgets/festive_blossom_loading.dart';
import '../../../customer/data/repositories/customer_repository_impl.dart';

/// Tỉnh/thành (sau sáp nhập 2025, bỏ dấu) từ Huế trở vào — chơi hoa mai; còn lại hoa đào (chủ hệ thống chốt 28/12/2026).
const _maiProvinces = [
  'hue', 'da nang', 'quang ngai', 'gia lai', 'khanh hoa', 'dak lak', 'lam dong', 'dong nai', //
  'ho chi minh', 'tay ninh', 'dong thap', 'vinh long', 'an giang', 'can tho', 'ca mau',
];

/// Cành hoa theo miền của nhân viên: so TỔNG số điểm bán hai miền trong máy ([outletsByProvince] tỉnh → số điểm bán). Người có tuyến
/// vắt qua Quảng Trị – Huế không bị quyết bởi một tỉnh đông nhất. Chưa có điểm bán, hoặc hai miền bằng nhau ⇒ hoa đào.
String festiveBranchFor(Map<String, int> outletsByProvince) {
  var mai = 0, dao = 0;
  outletsByProvince.forEach((province, count) {
    // Khớp TRỌN TỪ sau tiền tố hành chính («TP. Hồ Chí Minh», «Thừa Thiên Huế»), không khớp giữa từ.
    final name = ' ${StringUtils.toUnaccentedLower(province).replaceAll(RegExp('[^a-z]+'), ' ').trim()}';
    if (_maiProvinces.any((p) => name.endsWith(' $p'))) {
      mai += count;
    } else {
      dao += count;
    }
  });
  return mai > dao ? AppAssets.lunarBranchMai : AppAssets.lunarBranch;
}

/// Thời gian chờ danh sách điểm bán tải về khi máy chưa có gì.
@visibleForTesting
Duration festiveBranchEmptyWait = const Duration(seconds: 15);

/// Theo điểm bán CỦA MÌNH đã lưu trong máy: mất mạng vẫn đúng, đi công tác không đổi hoa. Tính lại khi danh sách vừa tải mới.
final festiveBranchProvider = FutureProvider.autoDispose<String>((ref) async {
  ref.watch(customerCacheVersionProvider);
  Map<String, int> counts;
  try {
    counts = await ref.watch(appDatabaseProvider).countLocalCustomersByProvince();
  } catch (e) {
    debugPrint('[FestiveBranch] Không đếm được điểm bán theo tỉnh, dùng hoa đào: $e');
    FestiveBlossomLoading.peach.value = true;
    return AppAssets.lunarBranch;
  }
  if (counts.isEmpty) {
    // Máy chưa có điểm bán (đăng nhập lần đầu, vừa đổi tài khoản): chờ danh sách tải về — tải xong thì tính lại từ đầu, bỏ lượt chờ này.
    // Quyết ngay là người miền Nam thấy hoa đào rồi nháy sang mai. Hết giờ chờ (không có điểm bán, tải hỏng) ⇒ hoa đào.
    // Hoa của người đăng nhập trước không được giữ lại.
    FestiveBlossomLoading.peach.value = false;
    final done = Completer<void>();
    final timer = Timer(festiveBranchEmptyWait, done.complete);
    ref.onDispose(timer.cancel);
    await done.future;
  }
  final branch = festiveBranchFor(counts);
  FestiveBlossomLoading.peach.value = branch == AppAssets.lunarBranch;
  return branch;
});
