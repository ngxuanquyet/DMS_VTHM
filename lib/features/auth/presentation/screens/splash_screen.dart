import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/constants/app_assets.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/network/connectivity_provider.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/festive_animation.dart';
import '../../../profile/presentation/viewmodels/profile_view_model.dart';
import '../../../../core/router/app_router.dart';
import '../../../consent/data/privacy_consent_service.dart';
import '../../../../core/services/route_restoration_service.dart';
import '../../../home/presentation/viewmodels/festive_branch_provider.dart';
import '../viewmodels/auth_view_model.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> with SingleTickerProviderStateMixin {
  late AnimationController _progressController;
  late Animation<double> _progressAnimation;
  bool _isAuthenticated = false;
  bool _authCheckFinished = false;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(connectivityProvider.notifier).notifySplashStarted();
      }
    });

    // Progress bar animates strictly from 0.0 to 1.0
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    );

    _progressAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _progressController, curve: Curves.easeInOutCubic),
    );

    // Listen for animation completion: ONLY navigate after the progress bar reaches 100%
    _progressController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _navigateWhenReady();
      }
    });

    // Start loading progress immediately on Frame 1
    _progressController.forward();

    // Check auth in background
    _checkAuth();
  }

  Future<void> _checkAuth() async {
    try {
      _isAuthenticated = await ref.read(authViewModelProvider.notifier).checkAuth();
      if (_isAuthenticated) {
        ref.read(profileViewModelProvider.notifier).loadProfile();
        // Khôi phục thẳng vào màn đang làm dở thì Trang chủ chưa dựng ⇒ chọn hoa theo miền cho hình chờ ngay từ đây.
        if (MobileRulesNotifier.isFestiveToday) ref.read(festiveBranchProvider);

        // Kiểm đồng ý điều khoản trước khi vào app — chưa đồng ý thì lớp phủ che mọi màn (kể cả route khôi phục).
        await ref.read(privacyConsentGateProvider.notifier).check();

        // Kiểm tra xem có phiên làm việc cần khôi phục sau khi người dùng cấp quyền từ Cài đặt không.
        // Chưa đồng ý ⇒ KHÔNG khôi phục: màn khôi phục (check-in, chấm công) đọc GPS ngay khi mở, dù lớp phủ che.
        // Vẫn đọc-và-xoá khi chưa đồng ý: để lại thì lần mở sau nhảy về màn cũ đã hết ngữ cảnh.
        final consented = ref.read(privacyConsentGateProvider) == ConsentGateStatus.accepted;
        final pendingRoute = await RouteRestorationService.getAndClearPendingRestoreRoute();
        final restoreRoute = consented ? pendingRoute : null;
        if (restoreRoute != null && restoreRoute.isNotEmpty && restoreRoute != '/home') {
          if (mounted) {
            _progressController.stop();
            ref.read(connectivityProvider.notifier).notifySplashFinished();
            context.go(restoreRoute);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              rootScaffoldMessengerKey.currentState?.showSnackBar(
                const SnackBar(
                  content: Text('Đã khôi phục màn hình làm việc sau khi cấp quyền.'),
                  backgroundColor: AppColors.primary,
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 2),
                ),
              );
            });
            return;
          }
        }
      }
    } catch (_) {
      _isAuthenticated = false;
    } finally {
      _authCheckFinished = true;
      if (_progressController.isCompleted) {
        _navigateWhenReady();
      }
    }
  }

  void _navigateWhenReady() {
    if (!mounted) return;
    if (!_authCheckFinished) return;

    ref.read(connectivityProvider.notifier).notifySplashFinished();

    if (_isAuthenticated) {
      context.go('/home');
    } else {
      context.go('/login');
    }
  }

  @override
  void dispose() {
    _progressController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isFestive = ref.watch(mobileRulesProvider.select((r) => r.festive.isActive(DateTime.now())));
    final screen = MediaQuery.sizeOf(context);

    return Scaffold(
      backgroundColor: AppColors.surfaceBright,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  // Ngày Tết: hiệu ứng ở trên cùng, logo sát dưới. Cỡ hiệu ứng theo chỗ còn lại sau khối logo + tên app;
                  // quá chật (màn nằm ngang, chữ rất lớn) thì dùng bố cục thường.
                  final festiveLogo = screen.height < 700 ? 84.0 : 112.0;
                  // Cộng từng dòng theo cỡ riêng: Android 14+ phóng chữ nhỏ nhiều hơn chữ lớn.
                  final scaler = MediaQuery.textScalerOf(context);
                  final nameHeight = 32 + scaler.scale(28) * 52 / 45 + scaler.scale(12) * 16 / 11;
                  final festiveSize = [screen.width * 0.66, screen.height * 0.33, box.maxHeight - festiveLogo - nameHeight].reduce(math.min);
                  final showFestive = isFestive && festiveSize >= 120;
                  final logoSize = showFestive ? festiveLogo : 120.0;

                  return Column(
                    children: [
                      if (showFestive) ...[
                        FestiveAnimation(asset: AppAssets.happyNewYear, size: festiveSize),
                        const Spacer(),
                      ] else
                        const Spacer(flex: 3),

                      // Brand Identity Section
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Brand Logo
                              SvgPicture.asset(
                                AppAssets.logo,
                                key: const ValueKey('splash_logo'),
                                width: logoSize,
                                height: logoSize,
                              ),
                              const SizedBox(height: 18),

                              // Primary Brand Name
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  AppConstants.appName.toUpperCase(),
                                  maxLines: 1,
                                  style: AppTypography.displayLarge(
                                    color: AppColors.primary,
                                  ).copyWith(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 2.0,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 4),

                              // Subtitle
                              Text(
                                'VTHM GROUP',
                                style: AppTypography.labelSmall(
                                  color: AppColors.onSurfaceVariant,
                                ).copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.8,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const Spacer(flex: 3),
                    ],
                  );
                },
              ),
            ),

            // Brand Tagline
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                'Đi để đồng hành — giúp mỗi đối tác tự tin ra quyết định tốt nhất '
                'của chính họ, và mỗi quyết định ấy xây thêm một viên gạch cho '
                'thịnh vượng chung',
                textAlign: TextAlign.center,
                style: AppTypography.labelSmall(
                  color: AppColors.onSurfaceVariant,
                ).copyWith(
                  fontSize: 13,
                  fontStyle: FontStyle.italic,
                  fontWeight: FontWeight.w500,
                  height: 1.5,
                ),
              ),
            ),

            // Bottom Progress & Version Section
            Padding(
              padding: const EdgeInsets.fromLTRB(48, 24, 48, 36),
              child: Column(
                children: [
                  // Animated Progress Bar (width: 220px, height: 5px)
                  Container(
                    width: 220,
                    height: 5,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0E3E0),
                      borderRadius: AppRadius.roundedFull,
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: AnimatedBuilder(
                      animation: _progressAnimation,
                      builder: (context, child) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: _progressAnimation.value.clamp(0.0, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [
                                    AppColors.primaryContainer,
                                    AppColors.primary,
                                  ],
                                ),
                                borderRadius: AppRadius.roundedFull,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Version Text
                  Text(
                    AppConstants.appVersionSimple,
                    style: AppTypography.labelSmall(color: AppColors.outline).copyWith(
                      letterSpacing: 0.8,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
