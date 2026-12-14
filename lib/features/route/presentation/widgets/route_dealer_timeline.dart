import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/utils/geo.dart';
import '../../../../core/location/location_provider.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/services/location_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/incremental_list_view.dart';
import '../../../customer/domain/entities/customer_entity.dart';
import '../../../customer/presentation/widgets/customer_card.dart';
import '../../../customer/presentation/widgets/pending_sync_dismissible.dart';
import '../../../visit/domain/entities/visit_entity.dart';
import '../../../visit/data/repositories/visit_repository_impl.dart';
import '../../domain/entities/route_entity.dart';
import '../viewmodels/route_view_model.dart';
import 'active_visit_blocking_dialog.dart';
import 'checkin_distance_warning_dialog.dart';

/// Đang chờ GPS mới cho cảnh báo cách xa ⇒ chặn bấm check-in lần hai (mở màn check-in hai lần).
bool _dangLayViTriMoi = false;

class RouteDealerTimeline extends ConsumerWidget {
  final List<DealerEntity> dealers;

  /// Danh sách tự cuộn và dựng LƯỜI (chỉ thẻ đang trong khung nhìn) — tuyến có thể 1–2.000 điểm bán; bọc trong
  /// `SingleChildScrollView` + `shrinkWrap` thì dựng cả 2.000 thẻ mỗi lần GPS đổi/gõ tìm kiếm.
  final ScrollController? controller;
  final EdgeInsetsGeometry? padding;

  /// Đổi khi bộ lọc/từ khoá/kiểu sắp đổi ⇒ danh sách quay về những điểm đầu ([IncrementalListView]).
  final Object? resetKey;

  /// Điểm gốc tính khoảng cách — vị trí lấy MỘT lần khi mở màn (và khi người dùng bấm làm mới GPS / sắp theo khoảng
  /// cách), KHÔNG theo GPS liên tục: tuyến 1.000+ điểm mà mỗi lần vị trí đổi lại tính + dựng lại cả danh sách là giật.
  /// `null` (chưa có vị trí) ⇒ không hiện khoảng cách.
  final double? originLat;
  final double? originLng;

  const RouteDealerTimeline({
    super.key,
    required this.dealers,
    this.controller,
    this.padding,
    this.resetKey,
    this.originLat,
    this.originLng,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final defaultRadius = ref.watch(mobileRulesProvider).visit.defaultRadiusM;

    if (dealers.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.person_search_outlined,
                size: 48,
                color: isDark ? AppColors.darkOnSurfaceVariant : AppColors.outline,
              ),
              const SizedBox(height: 12),
              Text(
                'Không có điểm bán nào trên tuyến này',
                style: AppTypography.titleMedium(
                  color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return IncrementalListView(
      controller: controller,
      padding: padding,
      resetKey: resetKey,
      itemCount: dealers.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final dealer = dealers[index];
        final allowedRadius = dealer.geofenceRadiusM ??
            (dealer.customer is CustomerEntity
                ? (dealer.customer as CustomerEntity).geofenceRadiusM
                : null) ??
            defaultRadius;

        double? distance;
        if (originLat != null && originLng != null && dealer.lat != null && dealer.lng != null) {
          distance = Geolocator.distanceBetween(originLat!, originLng!, dealer.lat!, dealer.lng!);
        }

        final isPending = dealer.customer is CustomerEntity &&
            ((dealer.customer as CustomerEntity).syncStatus == 'pending' ||
             (dealer.customer as CustomerEntity).syncStatus == 'error');
        final clientUuid = (dealer.customer is CustomerEntity)
            ? (dealer.customer as CustomerEntity).clientUuid
            : null;
        final itemKey = clientUuid ?? 'dealer_${dealer.id}_$index';

        return PendingSyncDismissible(
          key: ValueKey('dismissible_$itemKey'),
          itemKey: itemKey,
          title: dealer.name,
          isPending: isPending,
          onConfirmDelete: () async {
            if (clientUuid != null) {
              return await ref.read(routeViewModelProvider.notifier).deletePendingCustomer(clientUuid);
            }
            return false;
          },
          child: CustomerCard.fromDealer(
            key: ValueKey(itemKey),
            dealer: dealer,
            distance: distance,
            showBorder: index != 0,
            onCheckIn: () => _handleCheckin(
              context,
              ref,
              dealer,
              allowedRadius: allowedRadius,
            ),
            onTap: dealer.customer is CustomerEntity
                ? () => context.push('/customers/detail', extra: dealer.customer)
                : null,
          ),
        );
      },
    );
  }

  Future<void> _handleCheckin(
    BuildContext context,
    WidgetRef ref,
    DealerEntity dealer, {
    int? allowedRadius,
  }) async {
    // 0.1. Kiểm tra phiên viếng thăm đang mở (§3 Luật 3)
    final checkInState = ref.read(checkInViewModelProvider);
    final routeState = ref.read(routeViewModelProvider);
    // Lượt ngày cũ đã có mã server không tính (#24894).
    bool dangMo(VisitEntity? v) => v != null && v.isOpen && !v.isPastDayServerVisit;
    VisitEntity? activeVisit = checkInState.visitId != 0 && dangMo(checkInState.visitEntity)
        ? checkInState.visitEntity
        : (dangMo(routeState.activeVisit) ? routeState.activeVisit : null);

    if (activeVisit == null) {
      try {
        final saved = await ref.read(visitRepositoryProvider).getActiveVisit();
        // Lượt NGÀY KHÁC lưu trên máy không khoá check-in (server chỉ chặn lượt treo cùng ngày — #24701).
        if (saved != null && saved.isOpen && saved.isCheckinToday) {
          activeVisit = saved;
        }
      } catch (_) {}
    }

    final targetCustomerId = dealer.customer is CustomerEntity
        ? (dealer.customer as CustomerEntity).id
        : int.tryParse(dealer.id.replaceAll(RegExp(r'[^\d]'), ''));
    // Điểm bán tạo ngoại tuyến (id 0) nhận diện bằng client_uuid — so id 0 = 0 là gộp mọi điểm chưa đồng bộ.
    final targetCustomerUuid = customerClientUuidOf(dealer.customer);

    // Nếu chính là điểm bán đang có phiên viếng thăm mở -> Vào tiếp tục ngay (§3 Luật 3)
    if (activeVisit != null && targetCustomerId != null && activeVisit.isAtCustomer(targetCustomerId, targetCustomerUuid)) {
      final dealerWithVisit = dealer.visit != null
          ? dealer
          : dealer.copyWith(visit: activeVisit, status: DealerVisitStatus.inProgress);
      ref.read(checkInViewModelProvider.notifier).initCheckinWithDealer(dealerWithVisit);
      if (context.mounted) {
        await context.push('/check-in', extra: dealerWithVisit);
        if (context.mounted) {
          ref.read(routeViewModelProvider.notifier).loadRouteDetail();
        }
      }
      return;
    }

    // Nếu điểm bán đang có phiên viếng thăm mở (§3 Luật 3) -> Vào tiếp tục ngay
    if (dealer.status == DealerVisitStatus.inProgress) {
      final dealerWithVisit = dealer.visit != null
          ? dealer
          : (activeVisit != null ? dealer.copyWith(visit: activeVisit) : dealer);
      ref.read(checkInViewModelProvider.notifier).initCheckinWithDealer(dealerWithVisit);
      if (context.mounted) {
        await context.push('/check-in', extra: dealerWithVisit);
        if (context.mounted) {
          ref.read(routeViewModelProvider.notifier).loadRouteDetail();
        }
      }
      return;
    }

    // Chặn mở lượt mới nếu ĐANG CÓ một lượt viếng thăm tại điểm bán khác chưa đóng (§3 Luật 3)
    if (activeVisit != null && targetCustomerId != null && !activeVisit.isAtCustomer(targetCustomerId, targetCustomerUuid)) {
      final activeDealerName = activeVisit.customerName.isNotEmpty
          ? activeVisit.customerName
          : (checkInState.checkinData?.dealer.name ?? 'Điểm bán khác');
      if (context.mounted) {
        final chosenDealer = await showActiveVisitBlockingDialog(
          context: context,
          ref: ref,
          activeVisit: activeVisit,
          activeDealerName: activeDealerName,
          targetDealerName: dealer.name,
        );
        if (chosenDealer != null && context.mounted) {
          ref.read(checkInViewModelProvider.notifier).initCheckinWithDealer(chosenDealer);
          await context.push('/check-in', extra: chosenDealer);
          if (context.mounted) {
            ref.read(routeViewModelProvider.notifier).loadRouteDetail();
          }
        }
      }
      return;
    }

    // 1. Kiểm tra nhanh quyền vị trí & trạng thái GPS từ RAM (0ms)
    final locState = ref.read(locationProvider);
    if (!locState.isReady) {
      // Chưa cấp quyền hoặc chưa bật GPS -> Mở dialog yêu cầu cấp quyền
      if (!context.mounted) return;
      await ref.read(locationServiceProvider).checkAndGetLocation(context);
      return;
    }

    // 2. Cảnh báo sớm khi đang ở xa (nếu điểm bán có toạ độ GPS) — màn check-in và server vẫn tự kiểm bán kính bằng
    // vị trí lúc check-in, đây chỉ là báo trước. Dùng vị trí gần nhất mà app đã lấy được (`LocationService` chỉ đổi
    // khi có màn/dịch vụ lấy vị trí — cùng nguồn `currentPointProvider` trả về, như bản trước): đọc tức thì, không chờ
    // GPS (không treo nút, không làm mới provider ⇒ không dựng lại các danh sách đang nghe nó). Chưa có ⇒ bỏ qua báo trước.
    // Theo đặc tả §3: Điểm bán không có toạ độ trong hồ sơ -> Luật 4 luôn cho qua
    final cachedPos = LocationService.currentCachedPosition;
    if (dealer.lat != null && dealer.lng != null && cachedPos != null) {
      var actualDistance = haversineMeters(
        cachedPos.latitude,
        cachedPos.longitude,
        dealer.lat!,
        dealer.lng!,
      );

      final mobileRules = ref.read(mobileRulesProvider);
      final effectiveRadius = allowedRadius ??
          dealer.geofenceRadiusM ??
          (dealer.customer is CustomerEntity
              ? (dealer.customer as CustomerEntity).geofenceRadiusM
              : null) ??
          mobileRules.visit.defaultRadiusM;

      // Bản cache có thể là vị trí ở điểm bán TRƯỚC / từ hàng giờ trước ⇒ báo "quá xa" oan khi người đã đứng tại điểm
      // bán. Cache nói xa thì lấy vị trí MỚI rồi tính lại; không lấy được thì cho vào màn check-in (màn đó tự kiểm lại).
      if (mobileRules.visit.requireGeofence && actualDistance > effectiveRadius) {
        final locationService = ref.read(locationServiceProvider);
        // Máy chỉ cấp vị trí GẦN ĐÚNG ⇒ "cách xa" là do làm mờ toạ độ (GPS mới cũng không cứu): dẫn bật vị trí chính xác
        // ngay — kiểm TRƯỚC khi chờ GPS để khỏi bắt người dùng chờ tới 8 giây rồi mới thấy hộp thoại.
        if (!context.mounted) return;
        // Chỉ khi khoảng lệch còn trong tầm làm mờ (≤ 5 km): xa thật hàng chục km thì vẫn báo khoảng cách thật.
        if (actualDistance <= 5000 && await locationService.warnIfReducedAccuracy(context)) return;
        // Vị trí trên có thể đã cũ (vị trí ở điểm bán trước) ⇒ lấy vị trí MỚI tính lại; không lấy được thì cho vào màn
        // check-in (màn đó tự kiểm lại). Đang chờ GPS mà bấm lần nữa ⇒ bỏ qua, không mở màn check-in hai lần.
        if (!context.mounted || _dangLayViTriMoi) return;
        _dangLayViTriMoi = true;
        // Chờ GPS tới 8 giây ⇒ báo cho người dùng biết app đang làm gì (bấm thêm trong lúc này bị bỏ qua).
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Đang lấy vị trí GPS…'), duration: Duration(seconds: 8)));
        final Position? fresh;
        try {
          fresh = await locationService.getFreshPosition();
        } finally {
          _dangLayViTriMoi = false;
        }
        if (context.mounted) ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
        if (!context.mounted) return;
        actualDistance = fresh == null
            ? 0
            : haversineMeters(fresh.latitude, fresh.longitude, dealer.lat!, dealer.lng!);
        if (actualDistance > effectiveRadius) {
          showCheckinDistanceWarningDialog(
            context,
            dealerName: dealer.name,
            distanceMeters: actualDistance,
            allowedRadiusMeters: effectiveRadius,
            lat: dealer.lat,
            lng: dealer.lng,
            address: dealer.address,
          );
          return;
        }
      }
    }

    if (!context.mounted) return;

    // 3. Khởi tạo sẵn dữ liệu điểm bán và vào màn check-in tức thì
    ref.read(checkInViewModelProvider.notifier).initCheckinWithDealer(dealer);
    if (context.mounted) {
      await context.push('/check-in', extra: dealer);
      if (context.mounted) {
        ref.read(routeViewModelProvider.notifier).loadRouteDetail();
      }
    }
  }
}

