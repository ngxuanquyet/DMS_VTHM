import '../../domain/entities/contacts_stale_notice.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import '../../../../core/constants/search_target.dart';
import '../../../../core/map/goong_models.dart';
import '../../../../core/map/goong_providers.dart';
import '../../../../core/utils/string_utils.dart';
import '../../../route/data/services/route_api_service.dart';
import '../../../route/presentation/viewmodels/route_view_model.dart';
import '../../../visit/domain/entities/visit_entity.dart';
import '../../data/datasources/customer_local_data_source.dart';
import '../../data/repositories/customer_repository_impl.dart';
import '../../domain/entities/customer_dynamic_column.dart';
import '../../domain/entities/customer_entity.dart';
import '../../domain/entities/customer_meta_entity.dart';
import '../../domain/repositories/customer_repository.dart';

enum CustomerFilterTab {
  all,
  pendingSync,
  today,
  visited,
  pending,
  pendingApproval,
}

class CustomerState {
  final List<CustomerEntity> allCustomers;
  final List<CustomerDynamicColumn> dynamicColumns;
  final CustomerMetaData meta;
  final String searchQuery;
  final SearchTarget searchTarget;
  final CustomerFilterTab selectedTab;
  final String? selectedRoute;
  final List<String> assignedRoutes;
  final String? selectedCustomerType;
  final String? selectedChannel;
  final bool isLoading;
  final String? errorMessage;
  final bool isSortedByDistance;

  /// Điểm bán đã ghé xong hôm nay — khoá [visitedTodayKeys].
  final Set<String> visitedToday;

  const CustomerState({
    this.allCustomers = const [],
    this.dynamicColumns = const [],
    this.meta = const CustomerMetaData(),
    this.searchQuery = '',
    this.searchTarget = SearchTarget.all,
    this.selectedTab = CustomerFilterTab.all,
    this.selectedRoute,
    this.assignedRoutes = const [],
    this.selectedCustomerType,
    this.selectedChannel,
    this.isLoading = false,
    this.errorMessage,
    // Mặc định xếp theo khoảng cách (chủ hệ thống chốt 04/12/2026) — menu tròn / bộ lọc vẫn tắt được.
    this.isSortedByDistance = true,
    this.visitedToday = const {},
  });

  CustomerState copyWith({
    List<CustomerEntity>? allCustomers,
    List<CustomerDynamicColumn>? dynamicColumns,
    CustomerMetaData? meta,
    String? searchQuery,
    SearchTarget? searchTarget,
    CustomerFilterTab? selectedTab,
    String? selectedRoute,
    bool clearRoute = false,
    List<String>? assignedRoutes,
    String? selectedCustomerType,
    bool clearCustomerType = false,
    String? selectedChannel,
    bool clearChannel = false,
    bool? isLoading,
    String? errorMessage,
    bool? isSortedByDistance,
    Set<String>? visitedToday,
  }) {
    return CustomerState(
      allCustomers: allCustomers ?? this.allCustomers,
      dynamicColumns: dynamicColumns ?? this.dynamicColumns,
      meta: meta ?? this.meta,
      searchQuery: searchQuery ?? this.searchQuery,
      searchTarget: searchTarget ?? this.searchTarget,
      selectedTab: selectedTab ?? this.selectedTab,
      selectedRoute: clearRoute ? null : (selectedRoute ?? this.selectedRoute),
      assignedRoutes: assignedRoutes ?? this.assignedRoutes,
      selectedCustomerType: clearCustomerType ? null : (selectedCustomerType ?? this.selectedCustomerType),
      selectedChannel: clearChannel ? null : (selectedChannel ?? this.selectedChannel),
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
      isSortedByDistance: isSortedByDistance ?? this.isSortedByDistance,
      visitedToday: visitedToday ?? this.visitedToday,
    );
  }

  bool isVisited(CustomerEntity c) =>
      c.visitStatus == CustomerVisitStatus.visited ||
      (c.id > 0 && visitedToday.contains('id:${c.id}')) ||
      ((c.clientUuid ?? '').isNotEmpty && visitedToday.contains('uuid:${c.clientUuid}'));

  int get totalCount => allCustomers.where((c) => !c.isRejectedApproval).length;
  int get pendingSyncCount => allCustomers.where((c) => !c.isRejectedApproval && (c.syncStatus == 'pending' || c.syncStatus == 'error')).length;
  int get todayCount => allCustomers.where((c) => !c.isRejectedApproval && c.isToday).length;
  int get visitedCount => allCustomers.where((c) => !c.isRejectedApproval && isVisited(c)).length;
  int get pendingCount => allCustomers.where((c) => !c.isRejectedApproval && !isVisited(c)).length;
  int get pendingApprovalCount => allCustomers.where((c) => c.isPendingApproval).length;
  int get rejectedCount => allCustomers.where((c) => c.isRejectedApproval).length;

  int get activeFiltersCount {
    int count = 0;
    if (selectedTab != CustomerFilterTab.all) count++;
    if (selectedRoute != null && selectedRoute != 'Tất cả tuyến') count++;
    if (selectedCustomerType != null && selectedCustomerType != 'Tất cả loại') count++;
    if (selectedChannel != null && selectedChannel != 'Tất cả kênh') count++;
    return count;
  }

  List<String> get availableRoutes {
    final set = <String>{'Tất cả tuyến'};
    // 1. Tuyến được giao cho nhân viên thị trường (GET /dms/routes/mine)
    for (final r in assignedRoutes) {
      final trimmed = r.trim();
      if (!CustomerEntity.isInvalidOrProvinceRoute(trimmed)) {
        set.add(trimmed);
      }
    }
    // 2. Tuyến thực tế của khách hàng (loại trừ điểm bán bị từ chối)
    for (final c in allCustomers) {
      if (c.isRejectedApproval) continue;
      if (c.routes.isNotEmpty) {
        for (final r in c.routes) {
          final trimmed = r.trim();
          if (!CustomerEntity.isInvalidOrProvinceRoute(trimmed, provinceName: c.provinceName)) {
            set.add(trimmed);
          }
        }
      } else if (!CustomerEntity.isInvalidOrProvinceRoute(c.route, provinceName: c.provinceName)) {
        set.add(c.route.trim());
      }
    }
    return set.toList();
  }

  List<String> get availableCustomerTypes {
    final set = <String>{'Tất cả loại'};
    for (final ct in meta.customerTypes) {
      if (ct.name.trim().isNotEmpty) set.add(ct.name.trim());
    }
    for (final c in allCustomers) {
      if (c.isRejectedApproval) continue;
      if (c.type.trim().isNotEmpty) set.add(c.type.trim());
    }
    return set.toList();
  }

  List<String> get availableChannels {
    final set = <String>{'Tất cả kênh'};
    // #23682: chỉ Kênh Bravo có trên điểm bán (`erpChannels`). KHÔNG lấy `meta.channels` — đó là danh mục kênh MobiWork cũ
    // (`crm_channel`), chọn vào là bộ lọc (chỉ so `erpChannels`) ra rỗng.
    for (final c in allCustomers) {
      if (c.isRejectedApproval) continue;
      for (final ec in c.erpChannels) {
        if (ec.name.trim().isNotEmpty) {
          set.add(ec.name.trim());
        } else if (ec.code.trim().isNotEmpty) {
          set.add(ec.code.trim());
        }
      }
    }
    return set.toList();
  }
}

final customerViewModelProvider =
    StateNotifierProvider.autoDispose<CustomerViewModel, CustomerState>((ref) {
  final repository = ref.read(customerRepositoryProvider);
  final routeApiService = ref.read(routeApiServiceProvider);
  final vm = CustomerViewModel(repository, routeApiService: routeApiService);
  // Tải ngầm ghi xong bản mới vào máy ⇒ nạp lại từ máy, không hiện vòng tải.
  ref.listen(customerCacheVersionProvider, (_, __) => vm.loadCustomers(silent: true));
  return vm;
});

/// Khoá (`id:…` / `uuid:…`) các điểm bán có lượt ĐÃ kết thúc hôm nay, không tính lượt huỷ — cùng nghĩa «Đã ghé» của màn Tuyến.
Set<String> visitedTodayKeys(List<VisitEntity> visits, DateTime now) {
  final today = DateFormat('yyyy-MM-dd').format(now);
  return {
    for (final v in visits)
      if (!v.isCancelled &&
          !v.isOpen &&
          (v.visitDate ?? (v.checkinAt == null ? today : DateFormat('yyyy-MM-dd').format(v.checkinAt!.toLocal()))) == today) ...[
        if (v.customerId > 0) 'id:${v.customerId}',
        if ((v.customerClientUuid ?? '').isNotEmpty) 'uuid:${v.customerClientUuid}',
      ],
  };
}

class CustomerViewModel extends StateNotifier<CustomerState> {
  final CustomerRepository _repository;
  final RouteApiService? routeApiService;

  /// Số thứ tự lượt nạp THƯỜNG — lượt thường bắt đầu sau cùng thắng. Lượt nạp NGẦM không tăng số này nên không bao
  /// giờ thay được lượt thường (lượt thường có thể mang lượt viếng thăm vừa check-in, và tự đọc bản mới trong máy).
  int _loadSeq = 0;
  int _normalLoadsInFlight = 0;

  /// Lượt ngầm cũng loại nhau: chỉ lượt ngầm bắt đầu sau cùng được áp.
  int _silentSeq = 0;

  /// Có báo "tải ngầm xong" tới lúc lượt thường đang chạy — lượt thường có thể đã đọc bản CŨ trong máy trước khi tải
  /// ngầm ghi xong (đúng lỗi tuyến 1.090 điểm hiện 199), nên chạy lại lượt ngầm ngay khi lượt thường xong.
  bool _silentPending = false;

  /// Số tín hiệu «có bản mới» đã tới trong lúc lượt thường chạy. Lượt làm mới tự sinh đúng MỘT (lượt tải của chính nó, xong trước
  /// khi đọc máy); nhiều hơn là có bản khác ⇒ vẫn phải nạp lại.
  int _silentSignals = 0;

  CustomerViewModel(
    this._repository, {
    this.routeApiService,
  }) : super(const CustomerState()) {
    loadCustomers();
  }

  /// [silent]: nạp lại ngầm (sau lượt tải ngầm) — không bật vòng tải, danh sách đang xem giữ nguyên tới khi có bản mới.
  Future<void> loadCustomers({bool isRefresh = false, bool silent = false}) async {
    // Đang có lượt thường chạy ⇒ bỏ lượt ngầm (lượt thường tự đọc bản mới trong máy).
    if (silent && _normalLoadsInFlight > 0) {
      _silentPending = true;
      _silentSignals++;
      return;
    }
    final seq = silent ? _loadSeq : ++_loadSeq;
    final silentSeq = silent ? ++_silentSeq : _silentSeq;
    final signalsAtStart = _silentSignals;
    if (!silent) {
      _normalLoadsInFlight++;
      state = state.copyWith(isLoading: true, errorMessage: null);
    }
    try {
      // LUÔN nạp ĐỦ: từ khoá chỉ lọc phía máy ([filteredCustomersProvider] — khớp cả tên/SĐT người liên hệ trong nhóm
      // lặp, #26289). Lấy tập con theo từ khoá (lọc SQL/API) thì xoá ô tìm kiếm xong danh sách vẫn cụt (setSearchQuery
      // không nạp lại) và trượt điểm bán chỉ có SĐT trong nhóm.
      final customers = await _repository.getCustomers(forceRefresh: isRefresh);
      final meta = await _repository.getCustomerMeta(forceRefresh: isRefresh);

      List<String> assignedRouteNames = [];
      final routeMap = <int, String>{};
      if (routeApiService != null) {
        try {
          final myRoutes = await routeApiService!.getMyRoutes();
          for (final r in myRoutes) {
            final trimmed = r.name.trim();
            if (trimmed.isNotEmpty) {
              assignedRouteNames.add(trimmed);
              routeMap[r.id] = trimmed;
            }
          }
        } catch (_) {}
      }

      final resolvedCustomers = customers.map((c) {
        final cleanRoutes = c.routes
            .where((r) => !CustomerEntity.isInvalidOrProvinceRoute(r, provinceName: c.provinceName))
            .toList();
        final hasValidRoutes = cleanRoutes.isNotEmpty;

        if (!hasValidRoutes && c.routeIds.isNotEmpty && routeMap.isNotEmpty) {
          final mappedNames = c.routeIds.map((id) => routeMap[id]).whereType<String>().toList();
          if (mappedNames.isNotEmpty) {
            return c.copyWith(
              routes: mappedNames,
              route: mappedNames.join(', '),
            );
          }
        }
        if (!hasValidRoutes) {
          final isRouteClean = !CustomerEntity.isInvalidOrProvinceRoute(c.route, provinceName: c.provinceName);
          return c.copyWith(
            routes: isRouteClean ? [c.route] : const [],
            route: isRouteClean ? c.route : 'Chưa phân tuyến',
          );
        }
        return c.copyWith(
          routes: cleanRoutes,
          route: cleanRoutes.join(', '),
        );
      }).toList();

      // Lượt thường mới hơn (hoặc lượt ngầm mới hơn) đã bắt đầu ⇒ bỏ kết quả lượt này.
      if (!mounted || seq != _loadSeq || (silent && silentSeq != _silentSeq)) return;
      // Lượt làm mới đọc máy SAU khi chính nó tải xong và kết quả ĐƯỢC ÁP ⇒ tín hiệu «có bản mới» của lượt tải đó đã dùng, không
      // nạp lại lần nữa. Lượt bị bỏ ở trên thì giữ tín hiệu — không thì màn kẹt bản cũ.
      if (isRefresh && !silent && _silentSignals - signalsAtStart <= 1) _silentPending = false;
      state = state.copyWith(
        allCustomers: CustomerLocalDataSource.deduplicateCustomers(resolvedCustomers),
        assignedRoutes: assignedRouteNames,
        dynamicColumns: meta.dynamicColumns.isNotEmpty ? meta.dynamicColumns : state.dynamicColumns,
        meta: meta,
        isLoading: false,
      );
    } catch (e) {
      if (!mounted || silent || seq != _loadSeq) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Không thể tải danh sách điểm bán: ${e.toString()}',
      );
    } finally {
      if (!silent) _normalLoadsInFlight--;
      if (_silentPending && _normalLoadsInFlight == 0 && mounted) {
        _silentPending = false;
        unawaited(loadCustomers(silent: true));
      }
    }
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setSearchTarget(SearchTarget target) {
    state = state.copyWith(searchTarget: target);
  }

  void selectTab(CustomerFilterTab tab) {
    state = state.copyWith(selectedTab: tab);
  }

  void selectRoute(String? route) {
    state = state.copyWith(selectedRoute: route, clearRoute: route == null);
  }

  void selectCustomerType(String? type) {
    state = state.copyWith(selectedCustomerType: type, clearCustomerType: type == null);
  }

  void selectChannel(String? channel) {
    state = state.copyWith(selectedChannel: channel, clearChannel: channel == null);
  }

  /// Lượt viếng thăm hôm nay đổi (màn Tuyến nạp, check-out) ⇒ cập nhật «Đã ghé» / «Chưa ghé».
  void setTodayVisits(List<VisitEntity> visits) {
    final keys = visitedTodayKeys(visits, DateTime.now());
    if (!setEquals(keys, state.visitedToday)) state = state.copyWith(visitedToday: keys);
  }

  void resetFilters() {
    state = state.copyWith(
      selectedTab: CustomerFilterTab.all,
      clearRoute: true,
      clearCustomerType: true,
      clearChannel: true,
    );
  }

  void toggleSortByDistance([bool? value]) {
    state = state.copyWith(
      isSortedByDistance: value ?? !state.isSortedByDistance,
    );
  }

  Future<CustomerEntity> createCustomer(Map<String, dynamic> data) async {
    final entity = await _repository.createCustomer(data);
    // Gọi từ màn Thêm khi tab Điểm bán chưa mở (provider autoDispose — `ref.read` dựng rồi huỷ ngay): điểm bán ĐÃ tạo, chỉ
    // bỏ bước cập nhật danh sách; ghi `state` sau dispose là assert ⇒ màn báo lỗi, nháp không bỏ (#26462).
    if (!mounted) return entity;
    final list = List<CustomerEntity>.from(state.allCustomers)
      ..removeWhere((c) =>
          (entity.clientUuid != null && c.clientUuid == entity.clientUuid) ||
          (entity.id > 0 && c.id == entity.id) ||
          (entity.code.isNotEmpty && !entity.code.startsWith('PENDING_') && c.code == entity.code))
      ..insert(0, entity);
    state = state.copyWith(allCustomers: CustomerLocalDataSource.deduplicateCustomers(list));
    return entity;
  }

  Future<void> updateCustomer(int id, Map<String, dynamic> changes, {String? clientUuid}) async {
    try {
      CustomerEntity updated;
      try {
        updated = await _repository.updateCustomer(
          id: id,
          changes: changes,
          clientUuid: clientUuid,
        );
      } on ContactsStaleNotice catch (e) {
        // Đã lưu (nhóm người liên hệ theo bản máy chủ, #26311) — cập nhật danh sách rồi để màn sửa báo người dùng.
        _replace(id, clientUuid, e.updated);
        rethrow;
      }
      _replace(id, clientUuid, updated);
    } catch (e) {
      rethrow;
    }
  }

  /// Thay điểm bán [id] / [clientUuid] trong danh sách đang hiện bằng [updated].
  void _replace(int id, String? clientUuid, CustomerEntity updated) {
    if (!mounted) return; // cùng lý do [createCustomer]
    final list = List<CustomerEntity>.from(state.allCustomers);
    final index = list.indexWhere((c) => (clientUuid != null && c.clientUuid == clientUuid) || (id > 0 && c.id == id));
    if (index != -1) {
      list[index] = updated;
      state = state.copyWith(allCustomers: list);
    }
  }

  Future<bool> deletePendingCustomer(String clientUuid) async {
    try {
      final success = await _repository.deletePendingCustomer(clientUuid);
      if (success && mounted) {
        final list = List<CustomerEntity>.from(state.allCustomers)
          ..removeWhere((c) => c.clientUuid == clientUuid);
        state = state.copyWith(allCustomers: list);
      }
      return success;
    } catch (_) {
      return false;
    }
  }
}

/// Gốc xếp theo khoảng cách của màn Điểm bán — cùng luật màn Tuyến ([RouteViewModel.resortMinDistanceM]): chỉ đổi (⇒ xếp
/// lại, màn cuộn về đầu) khi chưa có gốc, lệch từ 200 m trở lên, hoặc người dùng bấm «Định vị» ([offer] `force`). GPS dao
/// động vài mét / mỗi lần lấy vị trí mới không đảo thứ tự dưới tay nhân viên (rà soát 05/12/2026). Khoảng cách HIỂN THỊ
/// vẫn theo vị trí mới nhất.
class CustomerSortOriginNotifier extends StateNotifier<GoongLatLng?> {
  CustomerSortOriginNotifier() : super(null);

  void offer(GoongLatLng p, {bool force = false}) {
    final o = state;
    if (force ||
        o == null ||
        Geolocator.distanceBetween(o.lat, o.lng, p.lat, p.lng) >= RouteViewModel.resortMinDistanceM) {
      state = p;
    }
  }
}

final customerSortOriginProvider = StateNotifierProvider<CustomerSortOriginNotifier, GoongLatLng?>((ref) {
  final n = CustomerSortOriginNotifier();
  ref.listen<AsyncValue<GoongLatLng?>>(currentPointProvider, (_, next) {
    final p = next.value;
    if (p != null) n.offer(p);
  }, fireImmediately: true);
  return n;
});

/// Provider trả về danh sách khách hàng đã được lọc và sắp xếp theo vị trí gần nhất
final filteredCustomersProvider = Provider.autoDispose<List<CustomerWithDistance>>((ref) {
  final state = ref.watch(customerViewModelProvider);
  final livePoint = ref.watch(currentPointProvider).value;
  final sortOrigin = ref.watch(customerSortOriginProvider);

  // 1. Loại trừ điểm bán bị từ chối duyệt (hiển thị riêng tại RejectedCustomersScreen) và lọc theo tab
  var list = state.allCustomers.where((c) => !c.isRejectedApproval).where((c) {
    switch (state.selectedTab) {
      case CustomerFilterTab.all:
        return true;
      case CustomerFilterTab.pendingSync:
        return c.syncStatus == 'pending' || c.syncStatus == 'error';
      case CustomerFilterTab.today:
        return c.isToday;
      case CustomerFilterTab.visited:
        return state.isVisited(c);
      case CustomerFilterTab.pending:
        return !state.isVisited(c);
      case CustomerFilterTab.pendingApproval:
        return c.isPendingApproval;
    }
  }).toList();

  // 2. Lọc theo Tuyến khách hàng
  if (state.selectedRoute != null && state.selectedRoute != 'Tất cả tuyến') {
    list = list.where((c) {
      if (c.routes.isNotEmpty) {
        return c.routes.any((r) => r.trim() == state.selectedRoute) || c.route.trim() == state.selectedRoute;
      }
      return c.route.trim() == state.selectedRoute;
    }).toList();
  }

  // 3. Lọc theo Loại khách hàng
  if (state.selectedCustomerType != null && state.selectedCustomerType != 'Tất cả loại') {
    list = list.where((c) => c.type == state.selectedCustomerType).toList();
  }

  // 4. Lọc theo Kênh bán hàng
  if (state.selectedChannel != null && state.selectedChannel != 'Tất cả kênh') {
    final sel = state.selectedChannel!.trim();
    list = list.where((c) {
      // #23682: chỉ lọc theo Kênh Bravo — `channelName` cũ là tuyến MobiWork, trộn vào là lệch nghĩa.
      return c.erpChannels.any((e) => e.name.trim() == sel || e.code.trim() == sel);
    }).toList();
  }

  // 5. Lọc theo từ khóa tìm kiếm và tiêu chí (hỗ trợ không dấu §7.4)
  final rawQuery = state.searchQuery.trim();
  if (rawQuery.isNotEmpty) {
    final query = StringUtils.toUnaccentedLower(rawQuery);
    list = list.where((c) => state.searchTarget.matchesCustomer(c, query)).toList();
  }

  // 3. Tính khoảng cách và sắp xếp từ gần đến xa khi bật isSortedByDistance
  final result = list.map((customer) {
    double? distance;
    if (livePoint != null && customer.hasCoordinates) {
      distance = Geolocator.distanceBetween(
        livePoint.lat,
        livePoint.lng,
        customer.lat!,
        customer.lng!,
      );
    }
    return CustomerWithDistance(customer: customer, distanceMeters: distance);
  }).toList();

  if (state.isSortedByDistance && sortOrigin != null) {
    // Xếp theo khoảng cách tới GỐC (không phải vị trí mới nhất); hoà nhau (cùng không toạ độ) giữ thứ tự gốc — List.sort
    // không ổn định với danh sách > 32 phần tử, điểm không toạ độ bị xáo mỗi lần lọc.
    final keyed = [
      for (var i = 0; i < result.length; i++)
        (
          i,
          result[i],
          result[i].customer.hasCoordinates
              ? Geolocator.distanceBetween(
                  sortOrigin.lat, sortOrigin.lng, result[i].customer.lat!, result[i].customer.lng!)
              : null,
        ),
    ];
    keyed.sort((a, b) {
      final da = a.$3;
      final db = b.$3;
      if (da == null && db == null) return a.$1.compareTo(b.$1);
      if (da == null) return 1;
      if (db == null) return -1;
      final c = da.compareTo(db);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    return [for (final e in keyed) e.$2];
  }

  return result;
});

class CustomerWithDistance {
  final CustomerEntity customer;
  final double? distanceMeters;
  final String formattedDistance;

  CustomerWithDistance({
    required this.customer,
    this.distanceMeters,
  }) : formattedDistance = _formatDistance(distanceMeters);

  static String _formatDistance(double? d) {
    if (d == null) return '—';
    if (d < 1000) {
      return '${d.round()} m';
    }
    return '${(d / 1000).toStringAsFixed(1)} km';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomerWithDistance &&
          runtimeType == other.runtimeType &&
          customer == other.customer &&
          distanceMeters == other.distanceMeters;

  @override
  int get hashCode => customer.hashCode ^ (distanceMeters?.hashCode ?? 0);
}
