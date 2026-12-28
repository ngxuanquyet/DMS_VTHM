import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../data/repositories/travel_repository_impl.dart';
import '../../domain/entities/travel_day_entity.dart';

/// Quãng đường các ngày trong THÁNG NÀY cho ô «Di chuyển» của Trang chủ (nơi dùng tự lấy dòng hôm nay).
///
/// 🔴 Hỏi đúng khoảng mặc định của màn Quãng đường, không hỏi riêng hôm nay: kho chỉ nhớ MỘT khoảng cho mỗi tài khoản, hỏi
/// riêng hôm nay là đè mất bản lưu «Tháng này» ⇒ mất mạng mở màn Quãng đường báo lỗi.
final monthTravelProvider = FutureProvider.autoDispose<List<TravelDayEntity>>((ref) {
  final now = DateTime.now();
  final fmt = DateFormat('yyyy-MM-dd');
  return ref.watch(travelRepositoryProvider).getMyTravel(
        from: fmt.format(DateTime(now.year, now.month, 1)),
        to: fmt.format(DateTime(now.year, now.month + 1, 0)),
      );
});
