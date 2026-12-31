import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/localization/language_provider.dart';
import '../../../../core/location/location_provider.dart';
import '../../../../core/network/connectivity_provider.dart';
import '../../../../core/network/refresh_outcome.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/sync/sync_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_error_dialog.dart';
import '../../../../core/widgets/app_loading.dart';
import '../../../../core/widgets/app_snackbar.dart';
import '../../../../core/widgets/sync_progress.dart';
import '../../../customer/data/repositories/customer_repository_impl.dart';
import '../../../customer/presentation/screens/add_customer_screen.dart';
import '../../../customer/presentation/viewmodels/customer_view_model.dart';
import '../../../forms/data/services/route_customers_service.dart';
import '../../../forms/domain/entities/market_form_entity.dart';
import '../../../forms/presentation/screens/market_form_fill_screen.dart';
import '../../../forms/presentation/states/forms_state.dart';
import '../../../forms/presentation/viewmodels/forms_view_model.dart';
import '../../../route/presentation/viewmodels/route_view_model.dart';
import '../../../../core/services/anti_fraud_service.dart';
import '../states/home_state.dart';
import '../widgets/festive_greeting.dart';
import '../viewmodels/festive_branch_provider.dart';
import '../viewmodels/home_view_model.dart';
import 'package:intl/intl.dart';
import '../../../../core/database/database_provider.dart';
import '../../../../core/localization/app_strings.dart';
import '../../../../core/services/app_notification_service.dart';
import '../../../../core/services/geo_catalog_service.dart';
import '../../../../core/widgets/notification_permission_dialog.dart';
import '../../../attendance/presentation/states/attendance_state.dart';
import '../../../attendance/presentation/viewmodels/attendance_view_model.dart';
import '../../../notifications/presentation/viewmodels/notifications_view_model.dart';
import '../widgets/attendance_punch_reminder.dart';
import '../widgets/attendance_summary_card.dart';
import '../widgets/greeting_header.dart';
import '../widgets/home_form_shortcuts.dart';
import '../widgets/home_quick_actions.dart';
import '../../../daily_report/domain/entities/daily_activity_entity.dart';
import '../../../daily_report/presentation/widgets/daily_activity_timeline_card.dart';
import '../../../employee_tracking/presentation/services/employee_tracking_service.dart';
import '../../../../core/services/erp_catalog_service.dart';
import '../../../../core/services/product_catalog_service.dart';
import '../../../visit/domain/entities/visit_entity.dart';
import '../../../../core/widgets/app_refresh_indicator.dart';
import '../../../consent/data/privacy_consent_service.dart';
import '../../../position_declaration/data/repositories/position_declaration_repository_impl.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with WidgetsBindingObserver {
  /// Lượt đồng bộ đang chạy (trả số bước tải hỏng), `null` khi rảnh.
  Future<int>? _syncRun;

  /// Ngày của dòng thời gian đang hiện.
  DateTime _shownDay = DateTime.now();
  bool _isOpeningNpp = false;
  int? _openingShortcutId;
  static DateTime? _lastAutoSyncTime;
  final GlobalKey _attendanceActionKey = GlobalKey();
  Timer? _punchReminderTimer;

  /// Chưa đồng ý điều khoản (cổng ≠ accepted) — thu GPS, đồng bộ, hỏi quyền, nhắc chấm công đều đợi.
  bool _consentPending = true;
  bool _servicesStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 🔴 Đồng ý điều khoản + xử lý dữ liệu cá nhân TRƯỚC: thu vị trí, đồng bộ, hỏi quyền chỉ chạy khi cổng mở
      // (Luật 91/2025). Splash/Login đã kiểm; lối vào nào chưa kiểm thì kiểm ở đây (lớp phủ tự hiện nếu cần).
      final gate = ref.read(privacyConsentGateProvider.notifier);
      if (ref.read(privacyConsentGateProvider) == ConsentGateStatus.unknown) gate.check();
      ref.listenManual(privacyConsentGateProvider, (_, status) => _onConsentStatus(status), fireImmediately: true);
    });
    // Nhắc chấm công: dò mỗi giây tới khi đủ điều kiện hiện (dữ liệu chấm công + dashboard đã tải, Home đang ở trên
    // cùng — không có hộp thoại/màn khác đè) hoặc hết lý do nhắc; dò thay vì nghe state vì hộp thoại khởi động
    // (quyền thông báo, cảnh báo gian lận) đóng lúc nào không có sự kiện.
    if (!AttendancePunchReminder.shownThisLaunch) {
      _punchReminderTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tryShowPunchReminder());
    }
  }

  @override
  void dispose() {
    _punchReminderTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_consentPending) return;
      _refreshAttendanceOnResume();
      // App để nền qua đêm: dòng thời gian không mang ngày ⇒ nạp lại (đọc dữ liệu trong máy), không để hoạt động hôm qua dưới «hôm nay».
      final now = DateTime.now();
      if (!DateUtils.isSameDay(_shownDay, now)) {
        _shownDay = now;
        ref.read(homeViewModelProvider.notifier).loadDashboard(isRefresh: true);
      }
      // Quay lại app: kiểm «Vị trí chính xác» (#27336) — tự đóng hộp thoại khi vừa bật lại trong Cài đặt; nhắc lại chỉ khi vừa tắt.
      unawaited(ref.read(locationProvider.notifier).checkPreciseAccuracy());
      // Quay lại app: làm mới ngầm danh mục khách ERP nếu lần tải gần nhất đã quá 10 phút (#24327).
      ref.read(erpCatalogServiceProvider).refreshInBackground(
            online: ref.read(connectivityProvider).isOnline,
            minAge: const Duration(minutes: 10),
          );
    }
  }

  void _onConsentStatus(ConsentGateStatus status) {
    _consentPending = status != ConsentGateStatus.accepted;
    if (_consentPending || _servicesStarted || !mounted) return;
    _servicesStarted = true;
    _checkAndAutoSync();
    ref.read(employeeTrackingProvider.notifier).startService();
    // Vào màn chính (đã đồng ý điều khoản): kiểm chủ động «Vị trí chính xác» (#27336) — lúc mở app lượt kiểm GPS đầu không hiện hộp thoại.
    unawaited(ref.read(locationProvider.notifier).checkPreciseAccuracy());
  }

  void _tryShowPunchReminder() {
    if (!mounted || AttendancePunchReminder.shownThisLaunch) {
      _punchReminderTimer?.cancel();
      return;
    }
    if (_consentPending) return;
    final att = ref.read(attendanceViewModelProvider);
    final dashboard = ref.read(homeViewModelProvider).dashboard;
    final today = att.config?.currentToday;
    if (att.status != AttendanceStatus.loaded || att.config == null || dashboard == null) return;

    final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final punched = (today?.punchCount ?? 0) > 0 ||
        att.history.any((p) => p.punchAt.startsWith(todayStr)) ||
        dashboard.attendance.isCheckedIn;
    // Ngày nghỉ: khối today (nếu đúng hôm nay) hoặc lịch ca tuần — bộ đệm cấu hình cũ không còn mang ca hôm nay.
    final dayOff = today?.shift?.status == 'day_off' ||
        att.shifts.any((s) => s.workDate == todayStr && s.status == 'day_off');
    if (punched || dayOff) {
      _punchReminderTimer?.cancel();
      return;
    }

    // Chỉ hiện khi trang chủ đang thật sự ở trước mặt người dùng.
    if (!_isHomeOnTop()) return;

    final shown = AttendancePunchReminder.show(
      context: context,
      targetKey: _attendanceActionKey,
      strings: ref.read(stringsProvider),
      userName: dashboard.greeting.userName,
      onPunchNow: () async {
        await context.push('/attendance');
        if (mounted) ref.read(homeViewModelProvider.notifier).loadDashboard(isRefresh: true);
      },
    );
    if (shown) _punchReminderTimer?.cancel();
  }

  Future<void> _refreshAttendanceOnResume() async {
    try {
      // Tự động kiểm tra và cập nhật ca làm việc mới nhất nếu admin vừa đổi ca
      ref.read(attendanceViewModelProvider.notifier).loadInitialData();
    } catch (_) {}
  }

  Future<void> _checkAndAutoSync() async {
    final now = DateTime.now();
    // Luôn làm mới quy tắc mobile/khoảng cách mới nhất khi vào ứng dụng
    ref.read(mobileRulesProvider.notifier).fetchRules();

    // 🔴 KIỂM TRA GIAN LẬN & TOÀN VẸN THIẾT BỊ KHI NHÂN VIÊN VÀO APP
    if (mounted) {
      ref.read(antiFraudServiceProvider).checkAndWarnOnAppEntry(context);
    }

    // 🔔 KIỂM TRA QUYỀN THÔNG BÁO (NẾU CHƯA CẤP THÌ HIỆN YÊU CẦU CẤP QUYỀN)
    if (mounted) {
      final language = ref.read(languageProvider);
      final strings = AppStrings(language);
      NotificationPermissionDialog.checkAndRequestPermission(
        context,
        strings: strings,
      );
    }

    // Tự động đồng bộ các dữ liệu về form, khách hàng, tuyến,... ngay khi vào máy
    if (_lastAutoSyncTime == null || now.difference(_lastAutoSyncTime!).inMinutes >= 5) {
      _lastAutoSyncTime = now;
      final isOnline = ref.read(connectivityProvider).isOnline;
      if (isOnline) {
        _handleSyncAll();
      }
    }

    // 🔔 KIỂM TRA VÀ KÍCH HOẠT CÁC THÔNG BÁO NHẮC NHỞ THEO KHUNG GIỜ
    try {
      final db = ref.read(appDatabaseProvider);
      final pendingCount = await db.countPendingSync();
      final notifService = ref.read(appNotificationServiceProvider);
      final routeState = ref.read(routeViewModelProvider);

      await notifService.checkDailyReminders(
            totalDealers: routeState.routeDetail?.totalDealers,
            routeName: routeState.selectedRoute,
            pendingSyncCount: pendingCount,
          );
      ref.invalidate(unreadNotificationCountProvider);
    } catch (_) {}
  }

  /// Trang chủ đang ở trước mặt người dùng. `mounted` không đủ: đổi tab hay mở màn khác phủ lên thì Trang chủ vẫn mounted.
  bool _isHomeOnTop() =>
      !(rootNavigatorKey.currentState?.canPop() ?? true) &&
      GoRouter.of(context).routerDelegate.currentConfiguration.uri.path == '/home';

  /// Nút «Thêm mới NPP»: mở biểu mẫu thu thập có mã cấu hình ở server (`forms.home_npp_form_code`, mobile-rules) trong
  /// danh sách biểu mẫu thu thập được giao cho người dùng (có mạng tải mới, mất mạng dùng bản lưu).
  Future<void> _openNppForm() async {
    if (_isOpeningNpp) return;
    final code = ref.read(mobileRulesProvider).forms.homeNppFormCode;
    if (code.isEmpty) {
      AppSnackBar.showInvalid(context, 'Chưa cấu hình biểu mẫu cho nút Thêm mới NPP.');
      return;
    }
    setState(() => _isOpeningNpp = true);
    MarketFormConfigEntity? form;
    try {
      final forms = await ref.read(getAvailableFormsUseCaseProvider)(kind: 'collect');
      form = forms.where((f) => f.code == code).firstOrNull;
    } catch (e) {
      // Mất mạng mà máy chưa từng tải biểu mẫu (cài mới / tài khoản mới), hoặc server lỗi.
      if (mounted && _isHomeOnTop()) AppSnackBar.showError(context, 'Không tải được biểu mẫu Thêm mới NPP. Kiểm tra mạng rồi thử lại.');
      return;
    } finally {
      if (mounted) setState(() => _isOpeningNpp = false);
    }
    // Mạng chậm, người dùng đã sang màn khác trong lúc chờ ⇒ thôi, không bật phiếu đè lên.
    if (!mounted || !_isHomeOnTop()) return;
    if (form == null) {
      AppSnackBar.showInvalid(context, 'Bạn chưa được giao biểu mẫu Thêm mới NPP.');
      return;
    }
    await _openCollectForm(form);
  }

  /// Lối tắt biểu mẫu: tải lại danh sách rồi mới mở — app để nền qua đêm thì biểu mẫu có thể đã tắt / hết hạn, không để nhân viên
  /// điền xong mới bị từ chối. Mất mạng dùng bản đang có.
  Future<void> _openShortcut(MarketFormConfigEntity form) async {
    if (_openingShortcutId != null) return;
    setState(() => _openingShortcutId = form.configId);
    await ref.read(formsViewModelProvider.notifier).loadForms();
    if (!mounted) return;
    setState(() => _openingShortcutId = null);
    if (!_isHomeOnTop()) return; // đã sang màn khác trong lúc chờ
    final fresh = ref.read(formsViewModelProvider).marketForms.where((f) => f.configId == form.configId).firstOrNull;
    if (fresh == null) {
      AppSnackBar.showInvalid(context, 'Biểu mẫu «${form.homeTitle}» không còn áp dụng cho bạn.');
      return;
    }
    await _openCollectForm(fresh);
  }

  /// Mở phiếu thu thập từ Trang chủ; nộp xong thì nạp lại Trang chủ.
  Future<void> _openCollectForm(MarketFormConfigEntity form) async {
    final nop = await context.push<bool>('/forms/fill', extra: MarketFormFillArgs(config: form, kind: 'collect'));
    if (nop == true && mounted) ref.read(homeViewModelProvider.notifier).loadDashboard(isRefresh: true);
  }

  /// Nút «Thêm mới điểm bán»: như màn Điểm bán / Tuyến — đóng màn thêm thì nạp lại danh sách điểm bán (điểm vừa thêm hiện ngay).
  Future<void> _openAddOutlet() async {
    await context.push('/customers/add');
    if (mounted) ref.read(customerViewModelProvider.notifier).loadCustomers(isRefresh: false);
  }

  /// Gọi tất cả các API để đồng bộ dữ liệu mới nhất:
  /// - Quy tắc vận hành (/dms/mobile-rules)
  /// - Danh sách điểm bán theo tuyến (/dms/routes/customers)
  /// - Khách hàng (/dms/customers)
  /// - Cấu hình form thêm khách hàng & danh mục (/dms/customer-form-schema, /dms/customers/meta)
  /// - Biểu mẫu thị trường (/dms/forms)
  /// - Tuyến bán hàng & lượt viếng thăm hôm nay (/dms/routes, /dms/visits/today)
  /// - Dashboard trang chủ (/dms/dashboard)
  /// - Đẩy hàng đợi ngoại tuyến nếu có
  ///
  /// [notify] = false khi kéo xuống: `AppRefreshIndicator` tự báo kết quả theo máy chủ, không báo hai lần.
  Future<void> _handleSyncAll({bool notify = true}) async {
    final running = _syncRun;
    if (running != null) {
      // Kéo xuống lúc app đang tự đồng bộ ⇒ chờ CHÍNH lượt đó rồi mới báo kết quả, không báo «thành công» khi chưa xong.
      if (await running > 0) RefreshOutcome.record(reachedServer: false);
      return;
    }
    final run = _syncRun = _syncAll(notify: notify);
    try {
      await run;
    } finally {
      _syncRun = null;
    }
  }

  Future<int> _syncAll({required bool notify}) async {

    // Thanh tiến trình 0→100% theo 9 bước bên dưới (chủ hệ thống 10/11/2026).
    final progress = SyncProgress.show(context, total: 9);

    int failureCount = 0;

    // 1. Cập nhật rules thị trường (/dms/mobile-rules)
    try {
      await progress.step('Cập nhật quy tắc thị trường', () => ref.read(mobileRulesProvider.notifier).fetchRules(forceRefresh: true));
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi fetchRules: $e');
      failureCount++;
    }

    // 2. Cập nhật danh sách điểm bán theo tuyến (/dms/routes/customers)
    try {
      await progress.step('Tải điểm bán theo tuyến', () => ref.read(routeCustomersServiceProvider).getRouteCustomers(forceRefresh: true));
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi getRouteCustomers: $e');
      failureCount++;
    }

    // 3. Cập nhật khách hàng (/dms/customers)
    final listVersion = mounted ? ref.read(customerCacheVersionProvider) : null;
    try {
      await progress.step('Tải danh sách điểm bán', () => ref.read(customerViewModelProvider.notifier).loadCustomers(isRefresh: true));
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi loadCustomers: $e');
      failureCount++;
    }

    // Bước trên nuốt lỗi mạng (trả bản trong máy) ⇒ chỉ coi là đã tải khi bản trong máy THẬT SỰ mới; không thì bước tuyến tải lại.
    final customersDownloaded = mounted && ref.read(customerCacheVersionProvider) != listVersion;

    // 3b. Cập nhật form thêm khách hàng & danh mục (/dms/customer-form-schema, /dms/customers/meta)
    try {
      final customerRepo = ref.read(customerRepositoryProvider);
      await progress.step('Tải cấu hình biểu mẫu điểm bán', () => Future.wait([
            customerRepo.getCustomerFormSchema(forceRefresh: true),
            customerRepo.getCustomerMeta(forceRefresh: true),
          ]));
      ref.invalidate(customerFormSchemaProvider);
      ref.invalidate(customerMetaProvider);
      ref.invalidate(userAssignedRoutesProvider);
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi làm mới schema form: $e');
    }

    // Đăng xuất giữa chừng (Trang chủ bị huỷ) ⇒ dừng, không tải tiếp cho tài khoản vừa thoát. Vẫn phải đóng thanh tiến trình:
    // nó thuộc ScaffoldMessenger gốc nên không mất theo Trang chủ.
    if (!mounted) {
      await progress.finish();
      return failureCount;
    }

    // 3b'. Danh mục đơn vị hành chính (/geo/catalog, #24072) — tải về máy LÚC CÓ MẠNG để ô Tỉnh → Xã chạy được khi ra
    // thị trường mất sóng. Hỏi kèm `version`: không đổi thì server trả vài chục byte. Lỗi không ném (dùng bản đã lưu).
    // KHÔNG chờ: lần đầu là ~450 KB — chờ ở đây là chặn các bước đồng bộ sau trên mạng yếu. Không `force`: service tự hỏi
    // lại server theo nhịp 6 giờ (danh mục chỉ đổi khi có nghị quyết) — review 23/10.
    unawaited(ref.read(geoCatalogServiceProvider).load());
    // 3b''. Danh mục khách ERP cho bước nối điểm bán (#24327) — "Đồng bộ" và lúc vào app luôn tải lại NGẦM (admin vừa đổi
    // kênh theo vai thì NV thấy ngay), không chặn các bước sau.
    ref.read(erpCatalogServiceProvider).refreshInBackground(online: ref.read(connectivityProvider).isOnline);
    // 3b'''. Danh mục mã hàng cho ô mã SKU hàng của ta trong ma trận SOS (27/11/2026) — tìm được khi mất sóng; tải lại sau 12 giờ.
    ref.read(productCatalogServiceProvider).refreshInBackground(online: ref.read(connectivityProvider).isOnline);

    // 3b''''. Danh mục lý do khai báo vị trí — có sẵn trong máy để khai được khi mất sóng. Lỗi thì dùng bản đã lưu.
    unawaited(ref
        .read(positionDeclarationRepositoryProvider)
        .getActiveReasons(forceRefresh: true)
        .then<void>((_) {}, onError: (Object e) => debugPrint('[HomeScreenSync] Lỗi tải lý do khai báo vị trí: $e')));

    // 3c. Cập nhật biểu mẫu thị trường (/dms/forms)
    try {
      await progress.step('Tải biểu mẫu thị trường', () => ref.read(formsViewModelProvider.notifier).loadForms());
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi loadForms: $e');
    }

    // 4. Cập nhật tuyến bán hàng & lượt viếng thăm hôm nay
    try {
      await progress.step('Tải tuyến & lượt viếng thăm', () => ref.read(routeViewModelProvider.notifier).loadRouteDetail(isRefresh: true, customersJustRefreshed: customersDownloaded));
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi loadRouteDetail: $e');
      failureCount++;
    }

    // 5. Cập nhật dashboard trang chủ & trạng thái chấm công
    try {
      await progress.step('Cập nhật trang chủ', () => ref.read(homeViewModelProvider.notifier).loadDashboard(isRefresh: true));
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi loadDashboard: $e');
      failureCount++;
    }

    // 5b. Cập nhật ca làm việc mới nhất & đặt lại lịch nhắc nếu admin đổi ca
    try {
      await progress.step('Cập nhật ca làm việc', () => ref.read(attendanceViewModelProvider.notifier).loadInitialData());
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi cập nhật ca làm việc: $e');
    }

    // 6. Đẩy dữ liệu ngoại tuyến nếu có
    try {
      await progress.step('Gửi dữ liệu ngoại tuyến', () => ref.read(syncServiceProvider).syncQueue(force: true));
    } catch (e) {
      debugPrint('[HomeScreenSync] Lỗi syncQueue: $e');
    }
    // `finish` tự đóng thanh CỦA MÌNH — đừng `hideCurrentSnackBar()` thêm: lúc đó snackbar đang hiện có thể của màn khác.
    await progress.finish();

    if (!mounted || !notify) return failureCount;

    if (failureCount >= 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: Colors.white),
              SizedBox(width: 8),
              Expanded(
                child: Text('Không thể đồng bộ. Vui lòng kiểm tra kết nối mạng.'),
              ),
            ],
          ),
          backgroundColor: AppColors.error,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.white),
              SizedBox(width: 8),
              Expanded(
                child: Text('Đồng bộ thành công!'),
              ),
            ],
          ),
          backgroundColor: Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
    return failureCount;
  }

  @override
  Widget build(BuildContext context) {
    final homeState = ref.watch(homeViewModelProvider);
    final homeVM = ref.read(homeViewModelProvider.notifier);
    final strings = ref.watch(stringsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final attState = ref.watch(attendanceViewModelProvider);
    final isFestive = ref.watch(mobileRulesProvider.select((r) => r.festive.isActive(DateTime.now())));
    // Lối tắt biểu mẫu (#27819): cùng danh sách với tab Biểu mẫu — tải mới khi vào app / kéo xuống, mất mạng dùng bản trong máy.
    final shortcutForms = homeShortcutForms(
      ref.watch(formsViewModelProvider.select((s) => s.marketForms)),
      ref.watch(mobileRulesProvider.select((r) => r.forms.homeShortcutMax)),
    );
    final festiveBranch = isFestive ? ref.watch(festiveBranchProvider).valueOrNull : null;

    // Mở app lúc mất sóng, máy chưa có bản lưu biểu mẫu ⇒ có mạng lại thì tải để lối tắt hiện ra.
    ref.listen<bool>(connectivityProvider.select((s) => s.isOnline), (_, online) {
      if (online && ref.read(formsViewModelProvider).status == FormsStatus.error) {
        ref.read(formsViewModelProvider.notifier).loadForms();
      }
    });

    ref.listen<HomeState>(homeViewModelProvider, (prev, next) {
      if (next.status == HomeStatus.error &&
          next.errorMessage != null &&
          next.errorMessage != prev?.errorMessage) {
        AppErrorDialog.show(
          context,
          title: 'Lỗi tải trang chủ',
          message: next.errorMessage!,
          onRetry: () => homeVM.loadDashboard(isRefresh: true),
        );
      }
    });

    return Scaffold(
      backgroundColor: isDark ? AppColors.darkBackground : AppColors.surface,
      body: homeState.status == HomeStatus.loading && homeState.dashboard == null
          ? const Center(
              child: AppLoading(size: 220),
            )
          : homeState.status == HomeStatus.error && homeState.dashboard == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 48, color: AppColors.error),
                        const SizedBox(height: 12),
                        Text(
                          homeState.errorMessage ?? strings.error,
                          textAlign: TextAlign.center,
                          style: AppTypography.bodyMedium(
                            color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: () => homeVM.loadDashboard(),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: Text(strings.retry),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : AppRefreshIndicator(
                  color: AppColors.primaryContainer,
                  // Kéo xuống = đồng bộ toàn bộ (thay nút «Đồng bộ» đã nhường chỗ cho «Khai báo vị trí», 26/12/2026).
                  onRefresh: () => _handleSyncAll(notify: false),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.marginMobile,
                      vertical: AppSpacing.stackMd,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Greeting
                        if (homeState.dashboard?.greeting != null)
                          if (isFestive)
                            FestiveGreeting(
                              branch: festiveBranch,
                              child: GreetingHeader(greeting: homeState.dashboard!.greeting),
                            )
                          else
                            GreetingHeader(greeting: homeState.dashboard!.greeting),
                        const SizedBox(height: AppSpacing.stackLg),

                        // Card trạng thái chấm công
                        AttendanceSummaryCard(attendance: homeState.dashboard?.attendance, festive: isFestive),
                        const SizedBox(height: AppSpacing.stackMd),

                        // Thao tác nhanh dạng card màu (Chấm công · Viếng thăm / Thêm mới NPP · Thêm mới điểm bán / Báo cáo · Khai báo vị trí)
                        HomeQuickActions(
                          onAttendanceReturn: () => homeVM.loadDashboard(isRefresh: true),
                          onAddNpp: _openNppForm,
                          onAddOutlet: _openAddOutlet,
                          isOpeningNpp: _isOpeningNpp,
                          attendanceKey: _attendanceActionKey,
                        ),
                        HomeFormShortcuts(forms: shortcutForms, onOpen: _openShortcut, openingId: _openingShortcutId),
                        const SizedBox(height: AppSpacing.stackLg),

                        // Dòng thời gian hoạt động trong ngày (Daily Activity Timeline)
                        if (homeState.dashboard != null) ...[
                          Builder(
                            builder: (context) {
                              final now = DateTime.now();
                              final todayStr = DateFormat('yyyy-MM-dd').format(now);
                              final routeState = ref.watch(routeViewModelProvider);

                              // Bắt đầu từ các hoạt động gần đây của dashboard (nếu có)
                              final activityItems = <DailyActivityEntity>[];

                              if (homeState.dashboard?.recentActivities != null) {
                                for (final e in homeState.dashboard!.recentActivities) {
                                  final isAttOut = e.title.contains('Ra') || e.title.toLowerCase().contains('ra');
                                  final isVisitIn = e.title.contains('Check-in');
                                  final isVisitOut = e.title.contains('Hoàn thành');
                                  final isPosDecl = e.title.contains('vị trí');

                                  final DailyActivityType type;
                                  if (e.title.contains('Chấm công')) {
                                    type = isAttOut ? DailyActivityType.attendanceOut : DailyActivityType.attendanceIn;
                                  } else if (isVisitIn) {
                                    type = DailyActivityType.checkIn;
                                  } else if (isVisitOut) {
                                    type = DailyActivityType.checkOut;
                                  } else if (isPosDecl) {
                                    type = DailyActivityType.positionDeclaration;
                                  } else {
                                    type = DailyActivityType.formSubmission;
                                  }

                                  activityItems.add(
                                    DailyActivityEntity(
                                      id: e.id,
                                      time: e.time,
                                      title: e.title,
                                      subtitle: '${e.highlight} ${e.suffix}'.trim(),
                                      type: type,
                                      customerName: e.highlight,
                                      photos: e.photos,
                                      lat: e.lat,
                                      lng: e.lng,
                                      isHighlight: e.isPrimary,
                                    ),
                                  );
                                }
                              }

                              // 1. Hợp nhất tức thời các lượt chấm công trong ngày từ attState.history
                              for (int i = 0; i < attState.history.length; i++) {
                                final p = attState.history[i];
                                final punchAt = p.punchAt;
                                final isToday = p.punchAtDateTime != null
                                    ? DateFormat('yyyy-MM-dd').format(p.punchAtDateTime!) == todayStr
                                    : punchAt.startsWith(todayStr);

                                if (isToday) {
                                  final punchId = 'att_${p.id > 0 ? p.id : (p.clientUuid.isNotEmpty ? p.clientUuid : i)}';
                                  String directionLabel = p.directionLabel ?? '';
                                  if (directionLabel.isEmpty) {
                                    directionLabel = (p.direction == 'in' || p.directionLabel == 'Vào') ? 'Vào' : 'Ra';
                                  }
                                  final isOut = directionLabel == 'Ra' || p.direction == 'out';
                                  final formattedTime = p.punchAtDateTime != null
                                      ? DateFormat('HH:mm').format(p.punchAtDateTime!.toLocal())
                                      : p.timeFormatted;
                                  final photoUrls = p.photos.map((ph) => ph.getFullUrl(AppConstants.baseUrl)).toList();

                                  final existingIdx = activityItems.indexWhere((a) =>
                                      a.id == punchId ||
                                      (a.type == DailyActivityType.attendanceIn && a.time == formattedTime) ||
                                      (a.type == DailyActivityType.attendanceOut && a.time == formattedTime));

                                  if (existingIdx >= 0) {
                                    // Cập nhật lại ảnh chụp để không bị mất khi xem chi tiết
                                    if (photoUrls.isNotEmpty) {
                                      final old = activityItems[existingIdx];
                                      activityItems[existingIdx] = DailyActivityEntity(
                                        id: old.id,
                                        time: formattedTime,
                                        title: old.title,
                                        subtitle: old.subtitle,
                                        type: old.type,
                                        customerName: old.customerName,
                                        customerAddress: old.customerAddress,
                                        photos: photoUrls,
                                        notes: old.notes,
                                        lat: old.lat,
                                        lng: old.lng,
                                        isHighlight: old.isHighlight,
                                      );
                                    }
                                  } else {
                                    activityItems.add(
                                      DailyActivityEntity(
                                        id: punchId,
                                        time: formattedTime,
                                        title: 'Chấm công $directionLabel',
                                        subtitle: '${p.geofenceName ?? 'Địa bàn làm việc'} ${p.isOutsideGeofence ? '(Ngoài vùng)' : '(Trong vùng)'}'.trim(),
                                        type: isOut ? DailyActivityType.attendanceOut : DailyActivityType.attendanceIn,
                                        customerName: p.geofenceName ?? 'Địa bàn làm việc',
                                        photos: photoUrls,
                                        lat: p.lat,
                                        lng: p.lng,
                                        isHighlight: !isOut,
                                      ),
                                    );
                                  }
                                }
                              }

                              // 2. Hợp nhất tức thời các lượt viếng thăm trong ngày từ routeState (theo từng mốc check-in / check-out)
                              final visitsToProcess = <VisitEntity>[];
                              for (final v in routeState.todayVisits) {
                                if (!v.isCancelled) {
                                  final vDate = v.visitDate ?? (v.checkinAt != null ? DateFormat('yyyy-MM-dd').format(v.checkinAt!.toLocal()) : '');
                                  if (vDate.isEmpty || vDate == todayStr) {
                                    visitsToProcess.add(v);
                                  }
                                }
                              }
                              if (routeState.activeVisit != null && !routeState.activeVisit!.isCancelled) {
                                if (!visitsToProcess.any((v) => v.id == routeState.activeVisit!.id)) {
                                  visitsToProcess.add(routeState.activeVisit!);
                                }
                              }

                              for (final v in visitsToProcess) {
                                // Mốc Check-in của lượt viếng thăm
                                if (v.checkinAt != null) {
                                  final checkinTime = DateFormat('HH:mm').format(v.checkinAt!.toLocal());
                                  final inId = 'visit_in_${v.id > 0 ? v.id : (v.clientUuid ?? v.customerId)}_$checkinTime';

                                  final existingInIdx = activityItems.indexWhere((a) =>
                                      a.id == inId ||
                                      (a.type == DailyActivityType.checkIn &&
                                          (a.customerName == v.customerName || a.title.contains(v.customerName)) &&
                                          a.time == checkinTime));

                                  if (existingInIdx >= 0) {
                                    if (v.photoUrls.isNotEmpty) {
                                      final old = activityItems[existingInIdx];
                                      activityItems[existingInIdx] = DailyActivityEntity(
                                        id: old.id,
                                        time: old.time,
                                        title: old.title,
                                        subtitle: old.subtitle,
                                        type: old.type,
                                        customerName: v.customerName,
                                        customerAddress: v.customerAddress ?? old.customerAddress,
                                        photos: v.photoUrls,
                                        notes: v.closedNote ?? old.notes,
                                        lat: v.checkoutLat ?? old.lat,
                                        lng: v.checkoutLng ?? old.lng,
                                        isHighlight: old.isHighlight,
                                      );
                                    }
                                  } else {
                                    activityItems.add(
                                      DailyActivityEntity(
                                        id: inId,
                                        time: checkinTime,
                                        title: v.isOpen ? 'Đang viếng thăm: ${v.customerName}' : 'Check-in: ${v.customerName}',
                                        subtitle: v.customerAddress ?? (v.isOnRoute ? '(Trong tuyến)' : '(Ngoài tuyến)'),
                                        type: DailyActivityType.checkIn,
                                        customerName: v.customerName,
                                        customerAddress: v.customerAddress,
                                        photos: v.photoUrls,
                                        notes: v.closedNote,
                                        lat: v.checkoutLat,
                                        lng: v.checkoutLng,
                                        isHighlight: v.isOpen,
                                      ),
                                    );
                                  }
                                }

                                // Mốc Hoàn thành (Check-out) của lượt viếng thăm
                                if (v.checkoutAt != null) {
                                  final checkoutTime = DateFormat('HH:mm').format(v.checkoutAt!.toLocal());
                                  final outId = 'visit_out_${v.id > 0 ? v.id : (v.clientUuid ?? v.customerId)}_$checkoutTime';

                                  final existingOutIdx = activityItems.indexWhere((a) =>
                                      a.id == outId ||
                                      (a.type == DailyActivityType.checkOut &&
                                          (a.customerName == v.customerName || a.title.contains(v.customerName)) &&
                                          a.time == checkoutTime));

                                  final durationText = v.durationSeconds != null ? ' • ${(v.durationSeconds! / 60).round()}p' : '';
                                  final resultText = v.visitResult == 'closed' ? '(Đóng cửa)' : '(Mở cửa)';

                                  if (existingOutIdx >= 0) {
                                    if (v.photoUrls.isNotEmpty) {
                                      final old = activityItems[existingOutIdx];
                                      activityItems[existingOutIdx] = DailyActivityEntity(
                                        id: old.id,
                                        time: old.time,
                                        title: old.title,
                                        subtitle: old.subtitle,
                                        type: old.type,
                                        customerName: v.customerName,
                                        customerAddress: v.customerAddress ?? old.customerAddress,
                                        photos: v.photoUrls,
                                        notes: v.closedNote ?? old.notes,
                                        lat: v.checkoutLat ?? old.lat,
                                        lng: v.checkoutLng ?? old.lng,
                                        isHighlight: false,
                                      );
                                    }
                                  } else {
                                    activityItems.add(
                                      DailyActivityEntity(
                                        id: outId,
                                        time: checkoutTime,
                                        title: 'Hoàn thành: ${v.customerName}',
                                        subtitle: 'Kết quả: $resultText$durationText',
                                        type: DailyActivityType.checkOut,
                                        customerName: v.customerName,
                                        customerAddress: v.customerAddress,
                                        photos: v.photoUrls,
                                        notes: v.closedNote,
                                        lat: v.checkoutLat,
                                        lng: v.checkoutLng,
                                        isHighlight: false,
                                      ),
                                    );
                                  }
                                }
                              }

                              // 3. Sắp xếp toàn bộ hoạt động theo đúng tiến trình mốc thời gian trong ngày (chronological order)
                              int parseTimeToMinutes(String timeStr) {
                                try {
                                  final clean = timeStr.trim();
                                  final parts = clean.split(':');
                                  if (parts.length >= 2) {
                                    final h = int.tryParse(parts[0]) ?? 0;
                                    final m = int.tryParse(parts[1]) ?? 0;
                                    return h * 60 + m;
                                  }
                                } catch (_) {}
                                return 0;
                              }

                              activityItems.sort((a, b) {
                                final mA = parseTimeToMinutes(a.time);
                                final mB = parseTimeToMinutes(b.time);
                                if (mA != mB) {
                                  return mA.compareTo(mB);
                                }
                                if (a.type == DailyActivityType.checkIn && b.type == DailyActivityType.checkOut) {
                                  return -1;
                                }
                                if (a.type == DailyActivityType.checkOut && b.type == DailyActivityType.checkIn) {
                                  return 1;
                                }
                                return 0;
                              });

                              return DailyActivityTimelineCard(
                                title: 'Dòng thời gian hôm nay',
                                activities: activityItems,
                              );
                            },
                          ),
                          const SizedBox(height: AppSpacing.stackLg),
                        ],

                        if (homeState.dashboard == null) ...[
                          const SizedBox(height: AppSpacing.stackLg),
                          AppEmptyState(
                            icon: Icons.dashboard_outlined,
                            title: 'Chưa có dữ liệu trang chủ',
                            description: 'Bấm nút Tải lại bên dưới để cập nhật dữ liệu mới nhất.',
                            actionText: 'Tải lại dữ liệu',
                            onAction: () => homeVM.loadDashboard(isRefresh: true),
                          ),
                        ],

                        const SizedBox(height: 32),
                      ],
                    ),
                  ),
                ),
    );
  }
}
