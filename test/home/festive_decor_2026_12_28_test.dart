import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/constants/app_assets.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/core/database/database_provider.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/rules/mobile_rules_service.dart';
import 'package:vthm_dms/core/widgets/app_loading.dart';
import 'package:vthm_dms/core/widgets/festive_animation.dart';
import 'package:vthm_dms/core/widgets/festive_blossom_loading.dart';
import 'package:vthm_dms/features/customer/data/repositories/customer_repository_impl.dart' show customerCacheVersionProvider;
import 'package:vthm_dms/features/home/presentation/viewmodels/festive_branch_provider.dart';
import 'package:vthm_dms/features/home/presentation/widgets/festive_greeting.dart';

/// Trang trí Tết đợt 2 (mockup docs/mockups/dms-tet-trang-tri-2026-12-28 duyệt 28/12/2026): hoa theo miền, hình chờ hoa mai.
MobileRules _rules(String start, String end) =>
    MobileRules(festive: FestiveRules(enabled: true, startDate: start, endDate: end));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('hoa theo miền', () {
    test('34 tỉnh thành: từ Huế trở vào hoa mai, Quảng Trị trở ra hoa đào', () {
      const mai = [
        'Huế', 'Đà Nẵng', 'Quảng Ngãi', 'Gia Lai', 'Khánh Hoà', 'Đắk Lắk', 'Lâm Đồng', 'Đồng Nai', 'Hồ Chí Minh', 'Tây Ninh', //
        'Đồng Tháp', 'Vĩnh Long', 'An Giang', 'Cần Thơ', 'Cà Mau',
      ];
      const dao = [
        'Hà Nội', 'Cao Bằng', 'Tuyên Quang', 'Điện Biên', 'Lai Châu', 'Sơn La', 'Lào Cai', 'Thái Nguyên', 'Lạng Sơn', //
        'Quảng Ninh', 'Bắc Ninh', 'Phú Thọ', 'Hải Phòng', 'Hưng Yên', 'Ninh Bình', 'Thanh Hoá', 'Nghệ An', 'Hà Tĩnh', 'Quảng Trị',
      ];
      expect(mai.length + dao.length, 34);
      for (final p in mai) {
        expect(festiveBranchFor({p: 1}), AppAssets.lunarBranchMai, reason: p);
      }
      for (final p in dao) {
        expect(festiveBranchFor({p: 1}), AppAssets.lunarBranch, reason: p);
      }
    });

    test('có tiền tố hành chính / cách viết dấu khác vẫn nhận đúng', () {
      for (final p in ['TP. Hồ Chí Minh', 'Thành phố Đà Nẵng', 'Tỉnh Khánh Hòa', 'Thừa Thiên - Huế']) {
        expect(festiveBranchFor({p: 1}), AppAssets.lunarBranchMai, reason: p);
      }
    });

    test('lẫn hai miền: so tổng số điểm bán, không theo tỉnh đông nhất; bằng nhau hoặc chưa có điểm bán ⇒ hoa đào', () {
      expect(festiveBranchFor({'Quảng Trị': 50, 'Huế': 40, 'Đà Nẵng': 30}), AppAssets.lunarBranchMai);
      expect(festiveBranchFor({'Quảng Trị': 40, 'Huế': 40}), AppAssets.lunarBranch);
      expect(festiveBranchFor({}), AppAssets.lunarBranch);
    });

    test('đếm theo điểm bán CỦA MÌNH trong máy, bỏ điểm bán của tài khoản khác và chưa có tỉnh', () async {
      final db = AppDatabase(NativeDatabase.memory(), 1);
      Future<void> add(String uuid, String? province, int owner) =>
          db.into(db.localCustomers).insert(LocalCustomersCompanion.insert(
                clientUuid: uuid,
                name: uuid,
                nameUnaccent: uuid,
                address: '',
                contactPerson: '',
                phone: '',
                provinceName: Value(province),
                ownerUserId: Value(owner),
              ));
      await add('a', 'Cần Thơ', 1);
      await add('b', null, 1);
      await add('c', '', 1);
      await add('d', 'Hà Nội', 2);
      await add('e', 'Hà Nội', 2);
      final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      expect(await db.countLocalCustomersByProvince(), {'Cần Thơ': 1});
      final sub = container.listen(festiveBranchProvider, (_, __) {});
      expect(await container.read(festiveBranchProvider.future), AppAssets.lunarBranchMai);
      sub.close();
      container.dispose();
      await db.close();
    });

    test('máy chưa có điểm bán ⇒ chưa quyết; tải về xong thì ra đúng hoa mai, không qua hoa đào', () async {
      final db = AppDatabase(NativeDatabase.memory(), 1);
      final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      final seen = <String>[];
      FestiveBlossomLoading.peach.value = true; // người miền Bắc vừa đăng xuất trên cùng máy
      final sub = container.listen(festiveBranchProvider, (_, v) {
        if (v.hasValue && !v.isLoading) seen.add(v.requireValue);
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(seen, isEmpty);
      expect(FestiveBlossomLoading.peach.value, isFalse, reason: 'không giữ hoa của người trước');
      await db.into(db.localCustomers).insert(LocalCustomersCompanion.insert(
          clientUuid: 'a', name: 'a', nameUnaccent: 'a', address: '', contactPerson: '', phone: '',
          provinceName: const Value('Cần Thơ'), ownerUserId: const Value(1)));
      container.read(customerCacheVersionProvider.notifier).state++;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(seen, [AppAssets.lunarBranchMai]);
      expect(FestiveBlossomLoading.peach.value, isFalse, reason: 'hình chờ cùng loại hoa với trang chủ');
      sub.close();
      container.dispose();
      await db.close();
    });

    test('đọc máy lỗi ⇒ hoa đào, hình chờ cùng loại', () async {
      final db = AppDatabase(NativeDatabase.memory(), 1);
      await db.customStatement('DROP TABLE local_customers');
      final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      final sub = container.listen(festiveBranchProvider, (_, __) {});
      expect(await container.read(festiveBranchProvider.future), AppAssets.lunarBranch);
      expect(FestiveBlossomLoading.peach.value, isTrue);
      FestiveBlossomLoading.peach.value = false;
      sub.close();
      container.dispose();
      await db.close();
    });

    test('chờ hết giờ mà vẫn chưa có điểm bán ⇒ hoa đào', () async {
      festiveBranchEmptyWait = const Duration(milliseconds: 20);
      addTearDown(() => festiveBranchEmptyWait = const Duration(seconds: 15));
      final db = AppDatabase(NativeDatabase.memory(), 1);
      final container = ProviderContainer(overrides: [appDatabaseProvider.overrideWithValue(db)]);
      final sub = container.listen(festiveBranchProvider, (_, __) {});
      expect(await container.read(festiveBranchProvider.future), AppAssets.lunarBranch);
      expect(FestiveBlossomLoading.peach.value, isTrue);
      FestiveBlossomLoading.peach.value = false;
      sub.close();
      container.dispose();
      await db.close();
    });

    test('hai ảnh cành hoa có thật trong gói app', () {
      expect(File(AppAssets.lunarBranch).existsSync(), isTrue);
      expect(File(AppAssets.lunarBranchMai).existsSync(), isTrue);
    });

    testWidgets('chưa biết miền ⇒ chưa vẽ cành hoa nhưng vẫn chừa đúng chỗ', (tester) async {
      Future<Size> pump(String? branch) async {
        await tester.pumpWidget(MaterialApp(
          home: Align(child: FestiveGreeting(branch: branch, child: const SizedBox(width: 100, height: 40))),
        ));
        return tester.getSize(find.byType(FestiveGreeting));
      }

      final empty = await pump(null);
      expect(find.byType(FestiveAnimation), findsNothing);
      expect(await pump(AppAssets.lunarBranchMai), empty);
      expect(tester.widget<FestiveAnimation>(find.byType(FestiveAnimation)).asset, AppAssets.lunarBranchMai);
    });
  });

  group('hình chờ', () {
    tearDown(() => MobileRulesNotifier.latest = MobileRulesNotifier.preloaded = null);

    testWidgets('trong ngày Tết là hoa mai, giữ nguyên khung ở mọi cỡ đang dùng', (tester) async {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      MobileRulesNotifier.latest = _rules(today, today);
      for (final size in [18.0, 24.0, 32.0, 48.0, 80.0, 140.0, 220.0]) {
        await tester.pumpWidget(MaterialApp(home: Center(child: AppLoading(size: size))));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(FestiveBlossomLoading), findsOneWidget);
        expect(tester.getSize(find.byType(AppLoading)), Size.square(size));
        expect(tester.getSize(find.byType(FestiveBlossomLoading)).width, lessThanOrEqualTo(size));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('ngoài ngày Tết hoặc chưa có luật ⇒ hình chờ thường', (tester) async {
      for (final rules in [null, _rules('2020-01-01', '2020-01-02')]) {
        MobileRulesNotifier.latest = rules;
        await tester.pumpWidget(MaterialApp(home: Center(child: AppLoading(key: UniqueKey(), size: 60))));
        expect(find.byType(FestiveBlossomLoading), findsNothing);
      }
    });
  });
}
