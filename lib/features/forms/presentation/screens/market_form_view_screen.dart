import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/dynamic_form/matrix_photo_key.dart';
import '../../../../core/widgets/form_fields/form_template_parts.dart';
import '../../../visit/domain/entities/visit_history_entity.dart';
import '../../data/models/market_form_model.dart';
import '../../domain/entities/market_form_entity.dart';
import '../widgets/dynamic_renderer/market_form_renderer.dart';

/// XEM phiếu biểu mẫu đã nộp (chốt 09/12/2026): vẽ lại ĐÚNG form như lúc điền với các ô đã điền, mọi ô khoá — không sửa,
/// không nộp. Dùng cho thẻ phiếu đã nộp trong lượt đang mở và nút «Xem phiếu» ở chi tiết lượt (lịch sử viếng thăm).
class MarketFormViewScreen extends StatelessWidget {
  /// Tên biểu mẫu.
  final String title;

  /// Dòng phụ dưới tiêu đề — «Đã nộp lúc …» hoặc «Đang chờ gửi lên máy chủ».
  final String? subtitle;

  /// Ô của form: ảnh chụp schema LÚC NỘP (phiếu đã lên máy chủ) hoặc cấu hình đang có trên máy (phiếu chờ gửi).
  final List<MarketFormBlockEntity> blocks;

  /// Câu trả lời đã nộp (khoá = mã ô).
  final Map<String, dynamic> answers;

  /// Ngữ cảnh điểm bán cho điều kiện hiển thị (ô có câu trả lời luôn hiện — [MarketFormRenderer.readOnly]).
  final Map<String, dynamic> customerContext;

  /// Hồ sơ điểm bán (ô ma trận «cập nhật hiện trạng» hiện số hiện trạng ở ô chưa sửa).
  final Map<String, dynamic> customerData;

  /// Tên điểm bán ở chân thẻ đầu form — cũng là tên hiện ở ô điểm bán (`ref_customer`), không phải tra lại máy chủ.
  final String? dealerName;

  /// Điểm bán của lượt (ô điểm bán không có câu trả lời thì hiện điểm bán này).
  final int? customerId;

  final bool isSurvey;

  const MarketFormViewScreen({
    super.key,
    required this.title,
    required this.blocks,
    required this.answers,
    this.subtitle,
    this.customerContext = const {},
    this.customerData = const {},
    this.dealerName,
    this.customerId,
    this.isSurvey = true,
  });

  /// Mở phiếu đã lên máy chủ từ chi tiết lượt ([VisitHistoryFormEntity] mang ảnh chụp schema lúc nộp). Phiếu cũ không có ảnh
  /// chụp ⇒ không có khuôn để vẽ form, trả `false` để nơi gọi báo.
  static Future<bool> openSubmitted(
    BuildContext context,
    VisitHistoryFormEntity form, {
    String? dealerName,
    int? customerId,
    Map<String, dynamic> customerContext = const {},
    Map<String, dynamic> customerData = const {},
  }) async {
    final snapshot = form.formSchemaSnapshot;
    if (snapshot == null) return false;
    final blocks = MarketFormSchemaModel.fromJson(snapshot).toEntity().blocks;
    if (blocks.isEmpty) return false;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MarketFormViewScreen(
        title: form.formName,
        subtitle: form.submittedAt == null ? 'Phiếu đã nộp' : 'Đã nộp lúc ${form.submittedAt}',
        blocks: blocks,
        answers: form.answers,
        customerContext: customerContext,
        customerData: customerData,
        dealerName: dealerName,
        customerId: customerId,
        isSurvey: form.kind != 'collect',
      ),
    ));
    return true;
  }

  /// Câu trả lời của phiếu CHỜ GỬI trong hàng đợi (dòng `form_submission`): ảnh chưa tải lên nằm ở `_local_photo_paths`
  /// (bản chép trong thư mục hàng đợi) — ghép vào ô ảnh để xem được không cần mạng.
  static Map<String, dynamic> queuedAnswers(SyncQueueEntry entry) {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    final answers = payload['answers'] is Map
        ? Map<String, dynamic>.from(payload['answers'] as Map)
        : <String, dynamic>{};
    final local = payload['_local_photo_paths'];
    if (local is Map) {
      local.forEach((key, paths) {
        if (paths is List && hasPhotoSlot(answers, '$key')) {
          applyPhotoList(answers, '$key', [for (final p in paths) '$p']);
        }
      });
    }
    return answers;
  }

  /// Phiếu chờ gửi vẽ bằng cấu hình ĐANG có trên máy: lựa chọn admin đã gỡ SAU lúc nộp vẫn là câu trả lời sẽ gửi đi ⇒ thêm lại
  /// thành lựa chọn (nhãn = giá trị) để ô chọn hiện đúng, không trống.
  static List<MarketFormBlockEntity> withAnsweredOptions(
    List<MarketFormBlockEntity> blocks,
    Map<String, dynamic> answers,
  ) {
    const chon = {'select', 'radio', 'multiselect', 'checkbox'};
    return [
      for (final b in blocks)
        // Ô cho nhập «Khác…»: giá trị ngoài danh sách là chữ người dùng gõ — renderer tự chọn «Khác…» + điền chữ, không thêm lại.
        if (!chon.contains(b.resolved.inputType.toLowerCase()) || b.resolved.allowOther)
          b
        else
          () {
            final v = answers[b.resolved.code];
            final daCo = {for (final o in b.resolved.options) o.value};
            final thieu = [
              for (final x in (v is List ? v : [v]))
                if (x != null && '$x'.trim().isNotEmpty && !daCo.contains('$x')) '$x',
            ];
            if (thieu.isEmpty) return b;
            final r = b.resolved;
            return MarketFormBlockEntity(
              ref: b.ref,
              type: b.type,
              required: b.required,
              colSpan: b.colSpan,
              showIf: b.showIf,
              requiredIf: b.requiredIf,
              hiddenOnApp: b.hiddenOnApp,
              resolved: MarketFormResolvedEntity(
                code: r.code,
                label: r.label,
                inputType: r.inputType,
                config: r.config,
                description: r.description,
                options: [...r.options, for (final x in thieu) MarketFormOptionEntity(value: x, label: x)],
                validation: r.validation,
                maxFiles: r.maxFiles,
                minFiles: r.minFiles,
                groupItems: r.groupItems,
              ),
            );
          }(),
    ];
  }

  /// Dòng hàng đợi của phiếu cấu hình [configId] trong lượt [visitClientUuid] (mới nhất trước), hoặc `null`.
  static SyncQueueEntry? findQueued(List<SyncQueueEntry> entries, String visitClientUuid, int configId) {
    for (final e in entries) {
      if (e.parentUuid != visitClientUuid) continue;
      try {
        final payload = jsonDecode(e.payload);
        if (payload is Map && (payload['config_id'] as num?)?.toInt() == configId) return e;
      } catch (_) {
        // Dòng hỏng ⇒ bỏ qua.
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: FormTemplateTokens.pageBg(isDark),
      appBar: FormTemplateAppBar(
        title: title,
        subtitle: subtitle,
        onBack: () => Navigator.of(context).maybePop(),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FormHeroCard(
              categoryIcon: isSurvey ? Icons.storefront_outlined : Icons.assignment_outlined,
              categoryLabel: isSurvey ? 'Khảo sát điểm bán' : 'Thu thập thị trường',
              requiredTag: 'Chỉ xem — không sửa được',
              title: title,
              footerText: dealerName,
            ),
            const SizedBox(height: 16),
            MarketFormRenderer(
              blocks: blocks,
              initialAnswers: answers,
              customerContext: customerContext,
              customerData: customerData,
              defaultCustomerId: customerId,
              defaultCustomerName: dealerName,
              lockCustomer: customerId != null,
              readOnly: true,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
