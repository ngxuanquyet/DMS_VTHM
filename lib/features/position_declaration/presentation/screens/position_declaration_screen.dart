import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import '../../../../core/map/app_map_location_card.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/services/anti_fraud_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_snackbar.dart';
import '../../../../core/widgets/camera_permission_dialog.dart';
import '../../../../core/widgets/form_fields/form_field_parts.dart';
import '../../../../core/widgets/form_fields/form_template_parts.dart';
import '../../../../core/widgets/voice_input_mic_button.dart';
import '../../../forms/domain/entities/market_form_entity.dart';
import '../../../forms/presentation/widgets/dynamic_renderer/ref_customer_field_widget.dart';
import '../../../route/presentation/viewmodels/open_visit.dart';
import '../../../route/presentation/viewmodels/route_view_model.dart';
import '../../../route/presentation/widgets/active_visit_blocking_dialog.dart';
import '../states/position_declaration_state.dart';
import '../viewmodels/position_declaration_view_model.dart';

/// Khối ảo cho ô chọn điểm bán liên quan — [RefCustomerFieldWidget] nhận cấu hình theo khối biểu mẫu.
const _outletBlock = MarketFormBlockEntity(
  ref: 'outlet_id',
  type: 'field',
  required: true,
  resolved: MarketFormResolvedEntity(
    code: 'outlet_id',
    label: 'Điểm bán liên quan',
    inputType: 'ref_customer',
    description: 'Không tính là lượt viếng thăm điểm bán này',
  ),
);

class PositionDeclarationScreen extends ConsumerStatefulWidget {
  const PositionDeclarationScreen({super.key});

  @override
  ConsumerState<PositionDeclarationScreen> createState() =>
      _PositionDeclarationScreenState();
}

class _PositionDeclarationScreenState
    extends ConsumerState<PositionDeclarationScreen> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  /// Lượt gửi đang chờ kết quả là của CHÍNH màn này.
  bool _submittedHere = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final vm = ref.read(positionDeclarationViewModelProvider.notifier);
      vm.fetchCurrentLocation(context);
      // Danh mục lý do đổi trên One là thấy ngay lần mở màn này, không đợi mở lại app.
      vm.loadReasons(forceRefresh: true);
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(positionDeclarationViewModelProvider);
    final vm = ref.read(positionDeclarationViewModelProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final minPhotos = ref.watch(mobileRulesProvider).position.minPhotos;

    // Lắng nghe lỗi hoặc thông báo thành công
    ref.listen<PositionDeclarationState>(positionDeclarationViewModelProvider,
        (prev, next) {
      // Lịch sử → «Khai báo mới» chồng thêm một màn khai báo dùng chung state ⇒ chỉ màn ĐÃ GỬI báo kết quả gửi (kể cả khi
      // hộp thoại mất mạng đang đè lên), lỗi khác thì màn trên cùng báo.
      if (!_submittedHere && ModalRoute.of(context)?.isCurrent == false) return;
      if (next.errorMessage != null &&
          next.errorMessage != prev?.errorMessage) {
        AppSnackBar.showError(context, next.errorMessage);
        vm.clearMessage();
      } else if (next.successMessage != null &&
          next.successMessage != prev?.successMessage) {
        _titleController.clear();
        _noteController.clear();

        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (dialogCtx) => AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.check_circle_rounded, color: AppColors.success, size: 28),
                SizedBox(width: 10),
                Text('Thành công', style: TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
            content: Text(
              next.successMessage!,
              style: const TextStyle(fontSize: 14, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(dialogCtx);
                  context.push('/position-declaration/history');
                },
                child: const Text(
                  'XEM LỊCH SỬ',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () {
                  Navigator.pop(dialogCtx);
                  // Còn hộp thoại / màn khác đè lên thì chỉ đóng thông báo này, không đóng nhầm thứ đang đè.
                  if (mounted &&
                      ModalRoute.of(context)?.isCurrent == true &&
                      Navigator.canPop(context)) {
                    Navigator.pop(context);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('ĐÓNG'),
              ),
            ],
          ),
        );
        vm.clearMessage();
      }
    });

    final hasCoords = state.lat != null && state.lng != null;
    final accuracy = state.accuracyM;

    return Scaffold(
      backgroundColor: FormTemplateTokens.pageBg(isDark),
      appBar: FormTemplateAppBar(
        title: 'Khai báo vị trí',
        subtitle: 'Báo nơi đang làm việc kèm ảnh chụp',
        onBack: () => Navigator.maybePop(context),
        extraActions: [
          IconButton(
            icon: const Icon(Icons.history_rounded),
            color: FormTemplateTokens.bodyText(isDark),
            tooltip: 'Lịch sử khai báo',
            onPressed: () => context.push('/position-declaration/history'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FormSectionCard(
                      badgeText: '1',
                      title: 'Lý do khai báo',
                      trailingTag: 'Bắt buộc',
                      children: [
                        _buildReasonSelector(context, state, vm, isDark),
                        if (state.selectedReason?.requiresOutlet ?? false) ...[
                          const SizedBox(height: 14),
                          // Ô chọn điểm bán dùng chung với biểu mẫu (tìm không dấu, xếp theo khoảng cách, có bản lưu khi mất mạng).
                          RefCustomerFieldWidget(
                            block: _outletBlock,
                            isRequired: true,
                            selectedId: state.outletId,
                            onChanged: vm.setOutlet,
                          ),
                        ],
                        const SizedBox(height: 12),
                      ],
                    ),
                    FormSectionCard(
                      badgeText: '2',
                      title: 'Vị trí hiện tại',
                      trailingTag: !hasCoords
                          ? 'Bắt buộc'
                          : (accuracy != null && accuracy > 0
                              ? 'Sai số ±${accuracy.round()} m'
                              : 'Đã ghim vị trí'),
                      children: [
                        AppMapLocationCard(
                          title: '',
                          lat: state.lat,
                          lng: state.lng,
                          accuracyM: accuracy,
                          initialAddress: state.address,
                          mapHeight: 220,
                          updateButtonText: 'CẬP NHẬT LẠI VỊ TRÍ',
                          emptyHint: 'Bấm nút bên dưới để lấy vị trí nơi bạn đang đứng',
                          isLocating: state.isFetchingLocation,
                          onLocate: () => vm.fetchCurrentLocation(context),
                          onLocationChanged: vm.setResolvedAddress,
                          onCleared: vm.clearLocation,
                        ),
                        if (hasCoords && (state.selectedReason?.officeOnly ?? false)) _buildOfficeStatus(state, isDark),
                      ],
                    ),
                    FormSectionCard(
                      badgeText: '3',
                      title: 'Ảnh chụp chứng minh',
                      description: 'Chỉ chụp trực tiếp từ camera',
                      trailingTag: state.photos.isEmpty && minPhotos > 0
                          ? 'Bắt buộc'
                          : '${state.photos.length}/10 ảnh',
                      children: [
                        _buildPhotoSection(context, state, vm, isDark, minPhotos),
                        const SizedBox(height: 12),
                      ],
                    ),
                    FormSectionCard(
                      badgeText: '4',
                      title: 'Thông tin bổ sung',
                      trailingTag: 'Tùy chọn',
                      children: _buildAdditionalInfo(isDark),
                    ),
                  ],
                ),
              ),
            ),
            FormBottomDock(
              child: _buildSubmitButton(context, state, vm, minPhotos),
            ),
          ],
        ),
      ),
    );
  }

  /// Đang ở văn phòng nào / còn cách bao xa — chỉ hiện với lý do «chỉ tại văn phòng».
  Widget _buildOfficeStatus(PositionDeclarationState state, bool isDark) {
    final near = ref.watch(mobileRulesProvider).position.nearestOffice(state.lat!, state.lng!);
    if (near == null) return const SizedBox.shrink();
    final inside = near.gapM <= 0;
    final color = inside
        ? (isDark ? AppColors.primaryFixedDim : FormTemplateTokens.badgeGreen)
        : (isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(inside ? Icons.check_circle_rounded : Icons.wrong_location_outlined, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              inside
                  ? 'Đang ở ${near.office.name}'
                  : 'Chưa ở văn phòng. Gần nhất là ${near.office.name}, còn cách '
                      '${PositionDeclarationViewModel.formatGap(near.gapM)}.',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.35, color: color),
            ),
          ),
        ],
      ),
    );
  }

  /// Còn lượt viếng thăm đang mở ⇒ hộp chặn dùng chung với check-in, có nút vào thẳng lượt đó để check-out hoặc huỷ.
  Future<bool> _blockedByOpenVisit() async {
    final active = await ref.read(openVisitFinderProvider)();
    if (active == null) return false;
    if (!mounted) return true;
    final dealer = await showActiveVisitBlockingDialog(
      context: context,
      ref: ref,
      activeVisit: active,
      activeDealerName: active.customerName.isNotEmpty ? active.customerName : 'Điểm bán',
      blockedReason: 'Bạn chưa thể khai báo vị trí khi lượt viếng thăm này chưa kết thúc.',
      blockedInstruction: 'Hãy check-out hoặc huỷ lượt, rồi quay lại gửi khai báo.',
    );
    if (dealer != null && mounted) {
      ref.read(checkInViewModelProvider.notifier).initCheckinWithDealer(dealer);
      await context.push('/check-in', extra: dealer);
      if (mounted) await ref.read(positionDeclarationViewModelProvider.notifier).ensureFreshLocation(context, force: true);
    }
    return true;
  }

  Widget _buildReasonSelector(
    BuildContext context,
    PositionDeclarationState state,
    PositionDeclarationViewModel vm,
    bool isDark,
  ) {
    final selected = state.selectedReason;

    var accent = selected?.colorValue ?? AppColors.primary;
    // Xanh đậm mặc định chìm hẳn trên nền tối.
    if (isDark && accent == AppColors.primary) accent = AppColors.primaryFixedDim;

    return Material(
      color: selected != null
          ? accent.withValues(alpha: isDark ? 0.16 : 0.06)
          : (isDark ? AppColors.darkSurfaceContainer : const Color(0xFFF8FAFC)),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected != null
              ? accent.withValues(alpha: 0.4)
              : FormTemplateTokens.cardBorder(isDark),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showReasonPickerModal(context, vm, isDark),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(Icons.work_outline_rounded, size: 20, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      selected != null ? selected.displayName : 'Chọn lý do khai báo',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: selected != null
                            ? FormTemplateTokens.headingText(isDark)
                            : FormTemplateTokens.mutedText(isDark),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      selected != null ? 'Nhấn để đổi lý do' : 'Nhấn để chọn từ danh mục',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: FormTemplateTokens.mutedText(isDark),
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 24,
                color: FormTemplateTokens.mutedText(isDark),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showReasonPickerModal(
    BuildContext context,
    PositionDeclarationViewModel vm,
    bool isDark,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      // Đọc lại state trong bảng chọn: danh mục có thể vừa làm mới xong khi bảng đang mở.
      builder: (_) => Consumer(builder: (ctx, ref, _) {
        final state = ref.watch(positionDeclarationViewModelProvider);
        return SafeArea(
          child: Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.7,
            ),
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Chọn lý do khai báo',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                if (state.reasons.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24.0),
                    child: Center(
                      child: Text('Chưa có danh mục lý do khả dụng'),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: state.reasons.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final reason = state.reasons[index];
                        final isSelected =
                            state.selectedReason?.id == reason.id;

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 4,
                          ),
                          leading: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: reason.colorValue.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: reason.colorValue.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Text(
                              reason.code,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: reason.colorValue,
                              ),
                            ),
                          ),
                          title: Text(
                            reason.name,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: isSelected
                                  ? AppColors.primary
                                  : (isDark
                                      ? AppColors.darkOnSurface
                                      : AppColors.onSurface),
                            ),
                          ),
                          trailing: isSelected
                              ? const Icon(Icons.check_circle_rounded,
                                  color: AppColors.primary)
                              : null,
                          onTap: () {
                            vm.selectReason(reason);
                            Navigator.pop(ctx);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      }),
    );
  }


  Widget _buildPhotoSection(
    BuildContext context,
    PositionDeclarationState state,
    PositionDeclarationViewModel vm,
    bool isDark,
    int minPhotos,
  ) {
    // Chưa có ảnh: nút chụp trải hết bề ngang kèm yêu cầu số ảnh; có ảnh rồi thì thành ô đầu dải ảnh.
    if (state.photos.isEmpty) {
      return _buildCameraTile(
        context,
        vm,
        isDark,
        hint: minPhotos > 0
            ? 'Bắt buộc chụp ít nhất $minPhotos ảnh\nchứng minh tại địa điểm'
            : 'Không bắt buộc, tối đa 10 ảnh',
      );
    }

    return SizedBox(
      height: 96,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          if (state.photos.length < 10) ...[
            _buildCameraTile(context, vm, isDark),
            const SizedBox(width: 10),
          ],

          // Danh sách ảnh đã chụp
          for (int i = 0; i < state.photos.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Stack(
              children: [
                Container(
                  width: 90,
                  height: 96,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isDark
                          ? AppColors.darkOutlineVariant
                          : AppColors.outlineVariant,
                    ),
                    image: DecorationImage(
                      image: FileImage(state.photos[i]),
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => vm.removePhoto(i),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// Nút chụp ảnh từ CAMERA (theo §3). [hint] ≠ null: dạng rộng kèm dòng nhắc (chưa có ảnh nào).
  Widget _buildCameraTile(
    BuildContext context,
    PositionDeclarationViewModel vm,
    bool isDark, {
    String? hint,
  }) {
    final green = isDark ? AppColors.primaryFixedDim : FormTemplateTokens.badgeGreen;
    final icon = Icon(Icons.camera_alt_rounded, size: 26, color: green);
    final label = Text(
      'Chụp ảnh',
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: green),
    );

    return Material(
      color: FormTemplateTokens.onlinePillBg(isDark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: FormTemplateTokens.onlinePillBorder(isDark)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          final hasPermission = await CameraPermissionDialog.checkAndRequestPermission(
            context,
            featureName: 'khai báo vị trí',
            customDescription: 'Ứng dụng cần quyền Camera để chụp ảnh hiện trường tại vị trí khai báo. Vui lòng cấp quyền Máy ảnh trong Cài đặt thiết bị.',
          );
          if (!hasPermission) return;
          vm.takePhotoFromCamera();
        },
        child: hint == null
            ? SizedBox(
                width: 90,
                height: 96,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [icon, const SizedBox(height: 6), label],
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: FormTemplateTokens.softMintBg(isDark),
                        shape: BoxShape.circle,
                      ),
                      child: icon,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          label,
                          const SizedBox(height: 2),
                          Text(
                            hint,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: FormTemplateTokens.mutedText(isDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  List<Widget> _buildAdditionalInfo(bool isDark) {
    return [
      const FormFieldLabel(label: 'Tiêu đề / Mục đích'),
      const SizedBox(height: kFormLabelGap),
      TextField(
        controller: _titleController,
        maxLength: 500,
        style: formFieldTextStyle(isDark),
        decoration: formFieldDecoration(
          isDark: isDark,
          hintText: 'VD: Đi họp tại chi nhánh Cần Thơ',
          suffixIcon: _buildMicButton('Tiêu đề', _titleController),
        ),
      ),
      const SizedBox(height: 4),
      const FormFieldLabel(label: 'Ghi chú thêm'),
      const SizedBox(height: kFormLabelGap),
      TextField(
        controller: _noteController,
        maxLength: 1000,
        minLines: 3,
        maxLines: 4,
        style: formFieldTextStyle(isDark),
        decoration: formFieldDecoration(
          isDark: isDark,
          hintText: 'Nhập nội dung chi tiết công việc nếu có...',
          suffixIcon: _buildMicButton('Ghi chú', _noteController),
        ),
      ),
      const SizedBox(height: 8),
    ];
  }

  Widget _buildMicButton(String fieldName, TextEditingController controller) {
    return VoiceInputMicButton(
      fieldName: fieldName,
      currentText: controller.text,
      onTextRecognized: (text) {
        controller.text = text;
        controller.selection = TextSelection.fromPosition(
          TextPosition(offset: text.length),
        );
      },
    );
  }

  Widget _buildSubmitButton(
    BuildContext context,
    PositionDeclarationState state,
    PositionDeclarationViewModel vm,
    int minPhotos,
  ) {
    final isSubmitting =
        state.status == PositionDeclarationStatus.submitting;

    return AppButton(
      text: 'GỬI KHAI BÁO VỊ TRÍ',
      variant: AppButtonVariant.gradient,
      icon: Icons.send_rounded,
      isLoading: isSubmitting,
      loadingText: 'ĐANG GỬI KHAI BÁO...',
      width: double.infinity,
      height: 46,
      onPressed: () async {
        if (state.selectedReason == null) {
          AppSnackBar.showError(
            context,
            'Vui lòng chọn một lý do khai báo trước khi gửi.',
          );
          return;
        }
        if (state.lat == null || state.lng == null) {
          AppSnackBar.showError(
            context,
            'Vui lòng xác định vị trí GPS trước khi gửi khai báo.',
          );
          return;
        }
        final problem = vm.reasonProblem();
        if (problem != null) {
          AppSnackBar.showError(context, problem);
          return;
        }
        if (state.photos.length < minPhotos) {
          AppSnackBar.showError(
            context,
            'Vui lòng chụp ít nhất $minPhotos ảnh chứng minh trước khi gửi khai báo.',
          );
          vm.setPhotoRequiredError();
          return;
        }

        if (await _blockedByOpenVisit() || !context.mounted) return;
        // Màn mở lâu (vừa đi chỗ khác) ⇒ đo lại vị trí; điều kiện văn phòng xét lại theo chỗ mới.
        if (!await vm.ensureFreshLocation(context) || !context.mounted) return;
        final movedProblem = vm.reasonProblem();
        if (movedProblem != null) {
          AppSnackBar.showError(context, movedProblem);
          return;
        }
        final current = ref.read(positionDeclarationViewModelProvider);

        // 🔴 KIỂM TRA CHỐNG GIAN LẬN TRƯỚC KHI GỬI KHAI BÁO VỊ TRÍ
        final pos = Position(
          latitude: current.lat!,
          longitude: current.lng!,
          timestamp: DateTime.now(),
          accuracy: current.accuracyM ?? 0,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
          isMocked: current.isMockLocation,
        );

        final fraudCheck = await ref.read(antiFraudServiceProvider).validateAction(
          context,
          position: pos,
          actionType: AntiFraudActionType.positionDeclaration,
          actionTitle: 'Khai báo vị trí',
        );
        if (!fraudCheck.isAllowed) return;

        _submittedHere = true;
        try {
          await vm.submitDeclaration(
            title: _titleController.text,
            note: _noteController.text,
          );
        } finally {
          _submittedHere = false;
        }
      },
    );
  }
}
