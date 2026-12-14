import 'package:curved_navigation_bar/curved_navigation_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../features/product/presentation/product_strings.dart';
import '../../features/product/presentation/providers/product_providers.dart';
import '../localization/language_provider.dart';

/// Chỉ số NHÁNH của `StatefulShellRoute` (app_router) — cố định, không phụ thuộc quyền. Thanh tab chỉ ẩn bớt nút:
/// người không có quyền xem Sản phẩm thấy 5 nút, chỉ số nhánh của Biểu mẫu / Cá nhân vẫn là 4 / 5.
class NavBranch {
  NavBranch._();

  static const int home = 0;
  static const int customers = 1;
  static const int routes = 2;
  static const int products = 3;
  static const int forms = 4;
  static const int profile = 5;

  /// Đường gốc của từng nhánh, đúng thứ tự chỉ số.
  static const List<String> paths = ['/home', '/customers', '/routes', '/products', '/forms', '/profile'];
}

/// Nhánh hiện trên thanh tab, theo thứ tự nút: vị trí nút (CurvedNavigationBar) ↔ chỉ số nhánh.
List<int> visibleNavBranches({required bool showProducts}) => [
      for (var b = 0; b < NavBranch.paths.length; b++)
        if (b != NavBranch.products || showProducts) b,
    ];

/// Provider phát tín hiệu đóng floating circular menu khi user chuyển tab
final closeFloatingMenuProvider = StateProvider<int>((ref) => 0);

class VthmBottomNavBar extends ConsumerWidget {
  /// Chỉ số NHÁNH đang mở ([NavBranch]), không phải vị trí nút.
  final int currentIndex;

  /// Nhận chỉ số NHÁNH ([NavBranch]) của nút vừa bấm.
  final ValueChanged<int>? onTap;

  const VthmBottomNavBar({
    super.key,
    required this.currentIndex,
    this.onTap,
  });

  void _handleTap(BuildContext context, WidgetRef ref, int branch) {
    ref.read(closeFloatingMenuProvider.notifier).state++;

    if (onTap != null) {
      onTap!(branch);
      return;
    }

    if (branch == currentIndex) return;
    context.go(NavBranch.paths[branch]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final strings = ref.watch(stringsProvider);
    final branches = visibleNavBranches(showProducts: ref.watch(productCatalogAccessProvider));
    // Nhánh đang mở bị ẩn: khoảnh khắc mất quyền giữa phiên khi đang ở nhánh Sản phẩm (MainShellScaffold chuyển ngay về
    // Trang chủ; vào thẳng /products khi không có quyền thì route tự chuyển về /home) ⇒ tạm đứng ở nút đầu.
    final position = branches.indexOf(currentIndex);

    Widget item(int branch, String tooltip, IconData icon) => Tooltip(
          message: tooltip,
          child: Icon(
            icon,
            size: 26,
            color: currentIndex == branch
                ? Colors.white
                : (isDark ? Colors.white70 : const Color(0xFF64748B)),
          ),
        );

    final all = <int, Widget>{
      NavBranch.home: item(NavBranch.home, strings.navHome, Icons.home_rounded),
      NavBranch.customers: item(NavBranch.customers, strings.navCustomers, Icons.storefront_rounded),
      NavBranch.routes: item(NavBranch.routes, strings.navRoutes, Icons.alt_route_rounded),
      NavBranch.products: item(NavBranch.products, strings.navProducts, Icons.grid_view_rounded),
      NavBranch.forms: item(NavBranch.forms, strings.navForms, Icons.assignment_rounded),
      NavBranch.profile: item(NavBranch.profile, strings.navProfile, Icons.person_rounded),
    };

    return CurvedNavigationBar(
      // Số nút đổi (đổi tài khoản có / không quyền) ⇒ dựng lại: thanh cong tính vị trí theo số nút lúc tạo.
      key: ValueKey(branches.length),
      index: position < 0 ? 0 : position,
      height: 64.0,
      backgroundColor: Colors.transparent,
      color: isDark ? const Color(0xFF1E293B) : Colors.white,
      buttonBackgroundColor: const Color(0xFF10B981), // Emerald brand color
      animationCurve: Curves.easeInOutCubic,
      animationDuration: const Duration(milliseconds: 350),
      onTap: (pos) => _handleTap(context, ref, branches[pos]),
      items: [for (final b in branches) all[b]!],
    );
  }
}
