import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../../core/constants/app_constants.dart';
import '../../../../../core/theme/app_colors.dart';
import '../../../../../core/theme/app_spacing.dart';
import '../../../../../core/theme/app_typography.dart';
import '../../../data/models/form_photo_model.dart';
import '../../../data/models/market_form_submission_model.dart';
import '../../../domain/entities/market_form_entity.dart';
import '../../../domain/services/dynamic_rule_evaluator.dart';
import 'currency_field_widget.dart';
import '../../../../../core/dynamic_form/widgets/display_matrix_field_widget.dart';
import '../../../../../core/dynamic_form/widgets/product_sku_picker.dart';
import '../../../../../core/dynamic_form/matrix_photo_key.dart';
import '../../../../../core/widgets/note_field_widget.dart';
import '../../../../../core/widgets/form_fields/form_field_parts.dart';
import '../../../../../core/widgets/form_fields/form_template_parts.dart';
import '../../../../../core/dynamic_form/widgets/heading_field_widget.dart';
import 'ref_customer_field_widget.dart';
import 'route_field_widget.dart';
import '../../../../../core/widgets/location_field_widget.dart';
import '../../../../../core/widgets/erp_partner_field_widget.dart';
import '../../../../../core/widgets/geo_select_field_widget.dart';
import '../../../../../core/dynamic_form/bool_labels.dart';
import '../../../../../core/dynamic_form/choice_other.dart';
import '../../../../../core/dynamic_form/formula_evaluator.dart';
import '../../../../../core/dynamic_form/models/dynamic_form_field.dart';
import '../../../../../core/dynamic_form/repeat_group.dart';
import '../../../../../core/dynamic_form/widgets/repeat_group_field_widget.dart';
import '../../../../../core/dynamic_form/widgets/choice_other_input.dart';
import '../../../../../core/dynamic_form/widgets/formula_field_widget.dart';
import '../../../../../core/utils/number_text.dart';
import '../../../../../core/utils/phone_utils.dart';
import '../../../../../core/utils/string_utils.dart';
import '../../../data/services/form_suggest_store.dart';
import '../../../../../core/widgets/voice_input_mic_button.dart';
import '../../../../../core/utils/photo_watermark_helper.dart';
import '../../../../../core/utils/photo_temp_files.dart';
import '../../../../../core/widgets/camera_permission_dialog.dart';

/// Mục ảnh quản lý trạng thái tải lên và hiển thị cục bộ
class FormPhotoEntry {
  String localPath;
  String? token;
  String? previewUrl;
  bool isUploading;
  String? uploadError;

  FormPhotoEntry({
    required this.localPath,
    this.token,
    this.previewUrl,
    this.isUploading = false,
    this.uploadError,
  });

  String get fullPreviewUrl {
    if (previewUrl == null || previewUrl!.isEmpty) return '';
    if (previewUrl!.startsWith('http://') ||
        previewUrl!.startsWith('https://')) {
      return previewUrl!;
    }
    final clean = previewUrl!.startsWith('/') ? previewUrl! : '/$previewUrl';
    return '${AppConstants.baseUrl}$clean';
  }
}

class MarketFormRenderer extends StatefulWidget {
  final List<MarketFormBlockEntity> blocks;
  final Map<String, dynamic> initialAnswers;
  final Map<String, dynamic> customerContext;
  final ValueChanged<Map<String, dynamic>>? onChanged;
  final int? defaultCustomerId;
  final String? defaultCustomerName;
  final String? defaultCustomerCode;
  final String? defaultCustomerAddress;
  final bool lockCustomer;

  /// Tuyến ưu tiên để TỰ ĐIỀN ô `ref_dms_route` (tuyến của lượt viếng thăm, rồi tuyến của điểm bán) — chỉ điền id có
  /// trong danh sách tuyến của NV.
  final List<int> defaultRouteIds;

  /// `data` của hồ sơ điểm bán đang viếng thăm (ô động) — ô ma trận bật "Cập nhật hiện trạng điểm bán"
  /// (`config.update_customer_field`) hiện số hiện trạng ở ô chưa sửa, % SOS tính cả ma trận (#24789, chốt 06/11/2026).
  final Map<String, dynamic> customerData;
  final int defaultMaxPhotos;
  final Future<FormPhotoModel> Function(File file)? onUploadPhoto;

  /// Gợi ý từ các phiếu đã nộp theo mã ô (ô chữ bật `config.suggest_from_history`, [FormSuggestStore]) — rỗng ⇒ ô chữ thường.
  final Map<String, List<String>> suggestions;

  /// Người dùng CHẠM một gợi ý của ô [code] (không phải gõ tay trùng chữ) — màn chứa tự điền cả phiếu theo phiếu cũ.
  final void Function(String code, String value)? onSuggestionSelected;

  /// XEM phiếu đã nộp (chốt 09/12/2026): vẽ đúng form như lúc điền với câu trả lời [initialAnswers], mọi ô KHOÁ — không gõ,
  /// không chọn, không chụp / xoá ảnh (vẫn bấm phóng ảnh, vẫn cuộn bảng ma trận). Ô có câu trả lời luôn hiện dù điều kiện
  /// hiển thị (tính theo ngữ cảnh lúc xem, có thể thiếu) cho là ẩn.
  final bool readOnly;

  /// Chế độ xem: tên LÚC NỘP của điểm bán đã chọn ở ô `ref_customer` (`answer_labels` của chi tiết lượt, id → «Tên (mã)») —
  /// điểm ngoài danh sách tuyến hôm nay vẫn hiện tên thay «Điểm bán #id».
  final Map<String, dynamic> answerLabels;

  /// Bản gốc «Ghi vào» (giá trị điền sẵn từ điểm bán lúc MỞ phiếu, kể cả khi mở lại từ nháp — #27324): khối nhóm có dòng ở đây mà người
  /// dùng xoá hết thẻ ⇒ gửi `[]` để máy chủ gỡ.
  final Map<String, dynamic> targetBase;

  const MarketFormRenderer({
    super.key,
    required this.blocks,
    this.initialAnswers = const {},
    this.customerContext = const {},
    this.onChanged,
    this.defaultCustomerId,
    this.defaultCustomerName,
    this.defaultCustomerCode,
    this.defaultCustomerAddress,
    this.lockCustomer = false,
    this.defaultRouteIds = const [],
    this.customerData = const {},
    this.defaultMaxPhotos = 10,
    this.onUploadPhoto,
    this.suggestions = const {},
    this.onSuggestionSelected,
    this.readOnly = false,
    this.answerLabels = const {},
    this.targetBase = const {},
  });

  @override
  State<MarketFormRenderer> createState() => MarketFormRendererState();
}

class MarketFormRendererState extends State<MarketFormRenderer> {
  final Map<String, dynamic> _answers = {};
  final Map<String, String> _errors = {};
  final Map<String, TextEditingController> _textControllers = {};

  /// Khoá + FocusNode theo mã ô — nộp còn lỗi thì cuộn tới ô lỗi ĐẦU TIÊN, ô gõ chữ/số thì focus luôn.
  final Map<String, GlobalKey> _blockKeys = {};

  /// Khoá dòng lỗi của ô ma trận SOS — dòng lỗi nằm cuối ô (dưới bảng + ô ảnh), cuộn tới đầu ô thì câu lỗi khuất.
  final Map<String, GlobalKey> _matrixErrorKeys = {};
  final Map<String, FocusNode> _focusNodes = {};
  final Map<String, List<FormPhotoEntry>> _photoEntries = {};
  Map<String, bool> _visibilityMap = {};

  /// Mã ô đang BẮT BUỘC THEO ĐIỀU KIỆN (`required_if`, #25067) — tính lại cùng nhịp với [_visibilityMap].
  Set<String> _requiredIfCodes = {};

  /// Bắt buộc HIỆU LỰC của một ô: cờ `required` của khối HOẶC điều kiện `required_if` đang đúng (server cùng luật).
  bool _req(MarketFormBlockEntity block) =>
      block.required ||
      _requiredIfCodes.contains(block.resolved.code) ||
      (block.ref.isNotEmpty && _requiredIfCodes.contains(block.ref));

  /// Ô chọn đang chọn «Khác…» (xem [ChoiceOther]): mã ô → chuỗi đang gõ (đã trim, có thể rỗng). Trạng thái giao diện —
  /// câu trả lời chỉ chứa chuỗi gõ tay thật.
  final Map<String, String> _otherText = {};

  /// Kết quả các ô CÔNG THỨC (chưa định dạng, đã làm tròn theo `decimals`), tính trên TOÀN BỘ câu trả lời (kể cả ô ẩn)
  /// như server — không nằm trong [_answers] nên không gửi lên (server tự tính lại và lưu).
  Map<String, num?> _formulaValues = {};

  TextEditingController _getController(String code, String initial) {
    if (!_textControllers.containsKey(code)) {
      _textControllers[code] = TextEditingController(text: initial);
    }
    return _textControllers[code]!;
  }

  /// Trả về bản đồ đường dẫn ảnh cục bộ trên máy phục vụ lưu trữ offline (§5)
  Map<String, List<String>> getLocalPhotoPaths() {
    final Map<String, List<String>> map = {};
    _photoEntries.forEach((code, entries) {
      // Ảnh khôi phục từ bản nháp chỉ có token (không còn tệp trên máy) ⇒ đưa TOKEN vào danh sách, đúng vị trí: hàng đợi
      // giữ nguyên token đó và thay cả danh sách — bỏ đi thì lượt tải lại làm rơi ảnh.
      final paths = entries
          .map((e) => e.localPath.isNotEmpty ? e.localPath : (e.token ?? ''))
          .where((p) => p.isNotEmpty)
          .toList();
      if (paths.isNotEmpty) {
        map[code] = paths;
      }
    });
    return map;
  }

  /// Ảnh ĐÃ tải lên (có token) còn tệp trên máy: token → tệp. Nháp phiếu giữ token trong câu trả lời; tệp này chỉ là bản
  /// dự phòng khi token hết hạn trên server (dọn ảnh chưa nộp sau 1 ngày) — xem [FormDraftStore].
  Map<String, String> get uploadedPhotoFiles => {
    for (final l in _photoEntries.values)
      for (final e in l)
        if ((e.token ?? '').isNotEmpty &&
            e.localPath.isNotEmpty &&
            !isUploadedPhotoToken(e.localPath))
          e.token!: e.localPath,
  };

  /// Còn ảnh đang đóng dấu / tải lên — chưa vào câu trả lời, rời màn lúc này là mất ảnh.
  bool get hasUploadingPhotos =>
      _photoEntries.values.any((l) => l.any((e) => e.isUploading));

  /// Ô ma trận đang có ô đếm gõ sai dạng (vd `2,5,`) — bước Lưu chặn, không lặng lẽ bỏ số khỏi tổng.
  final Map<String, bool> _matrixInvalid = {};

  /// Câu trả lời "xác nhận" của ô ma trận bắt buộc chưa sửa ô nào (lượt nộp đang xét) — xem [_syncMatrixAnswer].
  final Map<String, dynamic> _matrixConfirm = {};

  /// Số hiện trạng điểm bán cho ô ma trận có ô đích `config.update_customer_field` (#24789); không có ⇒ rỗng.
  DisplayMatrixCounts _hintCountsOf(dynamic config) =>
      DisplayMatrixFieldWidget.countsOf(_hintValueOf(config));

  /// Giá trị ô ma trận ĐÍCH của hồ sơ điểm bán (`config.update_customer_field`, #24789); không có ⇒ `null`.
  dynamic _hintValueOf(dynamic config) {
    final target = config is Map ? config['update_customer_field'] : null;
    return target is String && target.isNotEmpty
        ? widget.customerData[target]
        : null;
  }

  /// Mã SKU đã chạm trong phiếu (`skus` của câu trả lời — loại có khoá là người dùng đã chọn, kể cả bỏ hết); chưa có ⇒ `null`.
  Map? _rawSkus(String code) {
    final cur = _answers[code];
    return cur is Map && cur['skus'] is Map ? cur['skus'] as Map : null;
  }

  /// Mã SKU HIỆU LỰC theo loại (own_skus, 27/11/2026): loại người dùng đã chạm lấy mã đã chọn; loại chưa chạm lấy mã đang lưu ở
  /// hồ sơ điểm bán (ô đích của phiếu cập nhật hiện trạng — chủ hệ thống chốt «điền sẵn mã đang lưu»).
  Map<String, List<Map<String, dynamic>>> _matrixSkusOf(
    MarketFormBlockEntity block,
  ) {
    final out = DisplayMatrixFieldWidget.skusOf(
      _hintValueOf(block.resolved.configMap),
    );
    final raw = _rawSkus(block.resolved.code);
    raw?.forEach((t, list) {
      out['$t'] = [
        if (list is List)
          for (final x in list)
            if (x is Map && DisplayMatrixFieldWidget.skuIdOf(x) != null)
              Map<String, dynamic>.from(x),
      ];
    });
    return out;
  }

  /// Mục GÕ TAY của hồ sơ điểm bán (số hiện trạng) — hàng / cột của chúng hiện cùng số cũ (đợt 2).
  /// Chỉ mục có SỐ hiện trạng (mục chỉ có ảnh thì phiếu không hiện / không gửi — khỏi cột gỡ được mà hiện lại).
  DisplayMatrixCustom _hintCustomOf(MarketFormBlockEntity block) {
    final v = _hintValueOf(block.resolved.configMap);
    return DisplayMatrixCustom.fromValue(v)
        .onlyUsed(DisplayMatrixFieldWidget.countsOf(v), const {});
  }

  /// Mục gõ tay HIỆU LỰC của ô: của câu trả lời (người dùng thêm) ∪ của hồ sơ điểm bán.
  DisplayMatrixCustom _matrixCustomOf(MarketFormBlockEntity block) =>
      DisplayMatrixCustom.fromValue(_answers[block.resolved.code])
          .merge(_hintCustomOf(block));

  /// Cấu hình HIỆU LỰC (danh mục + mục gõ tay) — bảng, kiểm số, khối ảnh dùng cái này.
  DisplayMatrixConfig _matrixEff(MarketFormBlockEntity block) =>
      _matrixOf(block).withCustom(_matrixCustomOf(block));

  /// Mục gõ tay GỬI LÊN: mọi mục người dùng thêm + mục của hồ sơ mà phiếu có dùng (server đòi mọi mã `x_…` có trong `custom`).
  DisplayMatrixCustom _sendCustom(
    MarketFormBlockEntity block,
    DisplayMatrixCustom c,
    DisplayMatrixCounts counts,
    Map photos,
  ) => c.minusUnused(_hintCustomOf(block), counts, photos);

  /// Danh mục ô ma trận đã đọc từ `config` — bất biến suốt màn điền, đọc một lần mỗi ô.
  final Map<String, DisplayMatrixConfig> _matrixCfg = {};

  DisplayMatrixConfig _matrixOf(MarketFormBlockEntity block) =>
      _matrixCfg.putIfAbsent(
        block.resolved.code,
        () => DisplayMatrixConfig.fromConfig(block.resolved.configMap),
      );

  Set<String> get _matrixCodes => {
    for (final b in widget.blocks)
      if (_isMatrixBlock(b)) b.resolved.code,
  };

  bool _isMatrixBlock(MarketFormBlockEntity block) =>
      block.resolved.inputType.toLowerCase() == 'display_matrix';

  int _resolveMaxFiles(MarketFormBlockEntity block) {
    if (block.resolved.maxFiles > 0) {
      return block.resolved.maxFiles.clamp(1, 10);
    }
    return widget.defaultMaxPhotos.clamp(1, 10);
  }

  /// Số ảnh tối thiểu hiệu lực — chỉ ô `image` (như server ImageFieldLimits), không vượt tối đa.
  int _resolveMinFiles(MarketFormBlockEntity block) => block.resolved.isImage
      ? block.resolved.minFiles.clamp(0, _resolveMaxFiles(block))
      : 0;

  @override
  void dispose() {
    for (final c in _textControllers.values) {
      c.dispose();
    }
    for (final n in _focusNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// Mã các ô điểm bán của biểu mẫu (kiểu `ref_customer` hoặc mã điểm bán quen) — hàng đợi cần để đổi id điểm bán tạo
  /// ngoại tuyến sang id server ở ĐÚNG các ô này (#25875): payload hàng đợi không mang kiểu ô.
  Set<String> outletFieldCodes() => {
    for (final b in widget.blocks)
      if (_isCustomerBlock(b)) b.resolved.code,
  };

  bool _isCustomerBlock(MarketFormBlockEntity block) {
    final type = block.resolved.inputType.toLowerCase();
    if (type == 'ref_customer') return true;
    final code = block.resolved.code.toLowerCase();
    return code == 'customer_id' ||
        code == 'khach_hang_id' ||
        code == 'diem_ban_khao_sat';
  }

  bool _isCustomerNameBlock(MarketFormBlockEntity block) {
    final code = block.resolved.code.toLowerCase();
    return code == 'customer_name' ||
        code == 'ten_khach_hang' ||
        code == 'ten_diem_ban';
  }

  bool _isCustomerCodeBlock(MarketFormBlockEntity block) {
    final code = block.resolved.code.toLowerCase();
    return code == 'customer_code' ||
        code == 'ma_khach_hang' ||
        code == 'ma_diem_ban';
  }

  @override
  void initState() {
    super.initState();
    _answers.addAll(widget.initialAnswers);
    // Chế độ xem: hiện ĐÚNG câu trả lời đã nộp — không gỡ lựa chọn admin đã bỏ, không tự điền mặc định / điểm bán.
    if (!widget.readOnly) _dropRemovedOptions();

    // Khởi tạo danh sách ảnh cho các ô ảnh / tệp từ initialAnswers
    for (final block in widget.blocks) {
      if (block.isImage || block.resolved.inputType.toLowerCase() == 'file') {
        final code = block.resolved.code;
        final rawVal = _answers[code];
        final List<FormPhotoEntry> entries = [];
        if (rawVal is List) {
          for (final item in rawVal) {
            final str = item.toString().trim();
            if (str.isEmpty) continue;
            if (str.length == 32 && !str.contains('/') && !str.contains(r'\')) {
              // Token hex 32 ký tự
              entries.add(
                FormPhotoEntry(
                  localPath: '',
                  token: str,
                  previewUrl: '/dms/form-photos/public/$str',
                ),
              );
            } else {
              // File cục bộ
              entries.add(FormPhotoEntry(localPath: str));
            }
          }
        } else if (rawVal is String && rawVal.trim().isNotEmpty) {
          final str = rawVal.trim();
          if (str.length == 32 && !str.contains('/') && !str.contains(r'\')) {
            entries.add(
              FormPhotoEntry(
                localPath: '',
                token: str,
                previewUrl: '/dms/form-photos/public/$str',
              ),
            );
          } else {
            entries.add(FormPhotoEntry(localPath: str));
          }
        }
        if (entries.isNotEmpty) {
          _photoEntries[code] = entries;
        }
      }
    }

    // Ô ma trận trưng bày: ảnh theo loại ở `photos.<mã loại>` (token hoặc đường dẫn máy của bản nháp ngoại tuyến).
    for (final block in widget.blocks) {
      if (!_isMatrixBlock(block)) continue;
      final raw = _answers[block.resolved.code];
      final photos = raw is Map ? raw['photos'] : null;
      if (photos is! Map) continue;
      final nhanAnh = {
        for (final t in _matrixEff(block).types)
          if (t.maxPhotos > 0) t.code,
      };
      photos.forEach((type, list) {
        // Loại đã thôi nhận ảnh / không còn trong ô: ảnh cũ của bản nháp không nạp — gửi đi là server từ chối.
        if (list is! List || !nhanAnh.contains('$type')) return;
        final entries = <FormPhotoEntry>[
          for (final item in list)
            if ('$item'.trim().isNotEmpty)
              isUploadedPhotoToken('$item')
                  ? FormPhotoEntry(
                      localPath: '',
                      token: '$item',
                      previewUrl: '/dms/form-photos/public/$item',
                    )
                  : FormPhotoEntry(localPath: '$item'),
        ];
        if (entries.isNotEmpty)
          _photoEntries[matrixPhotoKey(block.resolved.code, '$type')] = entries;
      });
    }

    // Tự động gán defaultCustomerId cho các ô ref_customer hoặc ô khách hàng
    if (widget.defaultCustomerId != null && !widget.readOnly) {
      for (final block in widget.blocks) {
        if (_isCustomerBlock(block)) {
          final code = block.resolved.code;
          if (widget.lockCustomer ||
              !_answers.containsKey(code) ||
              _answers[code] == null) {
            _answers[code] = widget.defaultCustomerId;
          }
        }
      }
    }

    if (widget.lockCustomer && !widget.readOnly) {
      for (final block in widget.blocks) {
        if (_isCustomerNameBlock(block) && widget.defaultCustomerName != null) {
          final code = block.resolved.code;
          if (!_answers.containsKey(code) || _answers[code] == null) {
            _answers[code] = widget.defaultCustomerName;
          }
        } else if (_isCustomerCodeBlock(block) &&
            widget.defaultCustomerCode != null) {
          final code = block.resolved.code;
          if (!_answers.containsKey(code) || _answers[code] == null) {
            _answers[code] = widget.defaultCustomerCode;
          }
        }
      }
    }

    // #23819: ô Kênh/Tuyến bật "tự điền theo phòng ban" — server gửi `config.default` tính cho chính người đăng nhập.
    // Chỉ điền ô CÒN TRỐNG (câu trả lời nháp đã có thì giữ); lựa chọn của app là CHUỖI nên đổi giá trị về chuỗi để ô chọn
    // khớp được (ô chọn nhiều: server gửi mảng).
    for (final block in widget.blocks) {
      final cfg = block.resolved.config;
      final code = block.resolved.code;
      if (widget.readOnly || code.isEmpty || cfg is! Map || cfg['default'] == null) continue;
      final current = _answers[code];
      final trong =
          current == null ||
          (current is String && current.trim().isEmpty) ||
          (current is List && current.isEmpty);
      if (!trong) continue;
      final d = cfg['default'];
      _answers[code] = d is List
          ? d.map((e) => e.toString()).toList()
          : d.toString();
    }

    // Ô Tuyến bán hàng: giá trị là SỐ NGUYÊN id tuyến (nháp / mặc định có thể là chuỗi số).
    for (final block in widget.blocks) {
      if (block.resolved.inputType.toLowerCase() != 'ref_dms_route') continue;
      final code = block.resolved.code;
      final id = RouteFieldWidget.idOf(_answers[code]);
      if (id == null) {
        _answers.remove(code);
      } else {
        _answers[code] = id;
      }
    }

    // Ô cho nhập «Khác…»: câu trả lời (nháp / bản ghi cũ) có giá trị ngoài danh sách ⇒ chọn sẵn «Khác…».
    for (final block in widget.blocks) {
      final other = _allowsOther(block) ? _foreignOf(block) : null;
      if (other != null) _otherText[block.resolved.code] = other;
    }

    if (widget.readOnly) _headingsForAnswers = _headingsOfAnsweredBlocks();
    _recomputeVisibility();
    _autoDefaults = {
      for (final e in _answers.entries)
        if (!widget.initialAnswers.containsKey(e.key))
          e.key: _encodeOrNull(e.value),
    };
  }

  /// Giá trị renderer TỰ điền lúc dựng (mặc định của ô, điểm bán / tuyến của lượt) — không phải người dùng nhập.
  Map<String, String?> _autoDefaults = const {};

  static String? _encodeOrNull(Object? v) {
    try {
      return jsonEncode(v);
    } catch (_) {
      return null;
    }
  }

  /// Ô [code] còn đúng giá trị renderer tự điền lúc dựng ([_autoDefaults]) — màn chứa không coi là "người dùng đã nhập".
  bool isAutoDefault(String code) =>
      _autoDefaults.containsKey(code) &&
      _autoDefaults[code] != null &&
      _autoDefaults[code] == _encodeOrNull(_answers[code]);

  /// Câu trả lời dựng sẵn (nháp / tự điền từ phiếu cũ / bản ghi cũ) mang lựa chọn admin ĐÃ GỠ khỏi ô chọn: ô không hiện nó
  /// (người dùng không bỏ được) mà server từ chối «ngoài danh sách» ⇒ phiếu không bao giờ nộp được, nộp ngoại tuyến thì chết
  /// trong hàng đợi (rà soát 24/11/2026). Bỏ giá trị lạ; ô cho nhập «Khác…» giữ MỘT giá trị lạ (đúng luật server).
  void _dropRemovedOptions() {
    for (final block in widget.blocks) {
      // Bảng lặp: cùng luật cho ô chọn CON của từng dòng — chỉ xét ô cấp một thì dòng mang lựa chọn đã gỡ vẫn bị server
      // từ chối (rà soát 24/11/2026).
      if (block.resolved.isRepeatGroup) {
        final code = block.resolved.code;
        final rows = RepeatGroupSpec.rowsOf(_answers[code]);
        if (rows.isEmpty) continue;
        final kept = block.resolved.repeatGroup.dropRemovedOptions(rows);
        if (!identical(kept, rows)) _answers[code] = kept;
        continue;
      }
      final type = block.resolved.inputType.toLowerCase();
      if (!const {
            'select',
            'radio',
            'checkbox',
            'multiselect',
          }.contains(type) ||
          block.resolved.options.isEmpty)
        continue;
      final code = block.resolved.code;
      final val = _answers[code];
      if (val == null) continue;
      final opts = _optionValues(block).toList();
      final allowOther = _allowsOther(block);
      if (val is List) {
        final other = allowOther ? ChoiceOther.foreignMulti(val, opts) : null;
        final kept = ChoiceOther.composeMulti<dynamic>(val, opts, other);
        if (kept.length != val.length) _answers[code] = kept;
      } else if (!allowOther && ChoiceOther.foreignSingle(val, opts) != null) {
        _answers.remove(code);
      }
    }
  }

  bool _isMultiChoice(MarketFormBlockEntity block) => const {
    'checkbox',
    'multiselect',
  }.contains(block.resolved.inputType.toLowerCase());

  /// Ô chọn (select / radio / multiselect / checkbox) có bật «Cho phép nhập giá trị khác».
  bool _allowsOther(MarketFormBlockEntity block) =>
      block.resolved.allowOther &&
      const {
        'select',
        'radio',
        'checkbox',
        'multiselect',
      }.contains(block.resolved.inputType.toLowerCase());

  Iterable<String> _optionValues(MarketFormBlockEntity block) =>
      block.resolved.options.map((o) => o.value);
  Iterable<String> _optionLabels(MarketFormBlockEntity block) =>
      block.resolved.options.map((o) => o.label);

  /// Giá trị ngoài danh sách đang nằm trong câu trả lời của ô; `null` nếu không có.
  String? _foreignOf(MarketFormBlockEntity block) {
    final val = _answers[block.resolved.code];
    return _isMultiChoice(block)
        ? ChoiceOther.foreignMulti(val, _optionValues(block))
        : ChoiceOther.foreignSingle(val, _optionValues(block));
  }

  /// Bật / tắt «Khác…». Bật: ô chọn một bỏ lựa chọn cũ (chờ gõ); tắt: ô chọn nhiều bỏ chuỗi gõ tay.
  void _setOtherActive(MarketFormBlockEntity block, bool active) {
    final code = block.resolved.code;
    setState(() {
      if (active) {
        _otherText[code] = '';
        if (!_isMultiChoice(block)) _answers.remove(code);
      } else {
        _otherText.remove(code);
        if (_isMultiChoice(block)) {
          final list =
              (_answers[code] as List?)?.map((e) => e.toString()) ??
              const <String>[];
          _answers[code] = ChoiceOther.composeMulti(
            list,
            _optionValues(block),
            null,
          );
        }
      }
      _errors.remove(code);
      _recomputeVisibility();
    });
    widget.onChanged?.call(_answers);
  }

  /// Người dùng gõ giá trị «Khác» (đã trim) — ghi THẲNG làm giá trị ô (chọn nhiều: thêm vào sau các lựa chọn đã tích).
  void _updateOtherText(MarketFormBlockEntity block, String text) {
    final code = block.resolved.code;
    _otherText[code] = text;
    if (_isMultiChoice(block)) {
      final list =
          (_answers[code] as List?)?.map((e) => e.toString()) ??
          const <String>[];
      _updateTypedValue(
        code,
        ChoiceOther.composeMulti(
          list,
          _optionValues(block),
          text,
          optionLabels: _optionLabels(block),
        ),
      );
    } else {
      _updateTypedValue(code, text.isEmpty ? null : text);
    }
  }

  /// Ô gõ «Khác» hiện dưới ô chọn đang chọn «Khác…».
  Widget _buildOtherInput(MarketFormBlockEntity block) =>
      ChoiceOtherInput(
        key: ValueKey('choice_other_${block.resolved.code}'),
        initialText: _otherText[block.resolved.code],
        onChanged: (t) => _updateOtherText(block, t),
      );

  @override
  void didUpdateWidget(covariant MarketFormRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.blocks != widget.blocks ||
        oldWidget.customerContext != widget.customerContext) {
      _recomputeVisibility();
    }
  }

  /// Tính toán lại trạng thái ẩn/hiện của tất cả các block theo quy tắc §3 & §7
  /// Ô công thức tính TRƯỚC; `show_if` đọc số đã tính (ô ẩn vẫn coi là rỗng khi so điều kiện). Ô ĐANG ẨN không được nộp (`visibleCodes`
  /// ở [validateAndCollect]) nên server tính công thức KHÔNG có giá trị của nó ⇒ app cũng bỏ câu trả lời của ô ẩn khi tính, lặp tới khi
  /// tập ẩn ổn định (trần 5 lượt, như web) — không thì số trên app khác số server lưu (#24605).
  void _recomputeVisibility() {
    final configs = {
      for (final b in widget.blocks)
        if (b.resolved.formula != null && b.resolved.code.isNotEmpty)
          b.resolved.code: b.resolved.formula!,
    };
    Map<String, bool> hienAn(Map<String, num?> f) => DynamicRuleEvaluator.computeVisibility(
          blocks: widget.blocks,
          answers: f.isEmpty ? _answers : {..._answers, ...f},
          customerContext: widget.customerContext,
        );
    var f = FormulaEvaluator.computeAll(configs, _answers);
    var vis = hienAn(f);
    for (var i = 0; i < 5 && configs.isNotEmpty; i++) {
      final an = {
        for (final b in widget.blocks)
          if (b.resolved.code.isNotEmpty && !(vis[b.resolved.code] ?? vis[b.ref] ?? true)) b.resolved.code,
      };
      if (an.isEmpty) break;
      final tiep = FormulaEvaluator.computeAll(configs, Map<String, dynamic>.from(_answers)..removeWhere((k, _) => an.contains(k)));
      if (mapEquals(tiep, f)) break;
      f = tiep;
      vis = hienAn(f);
    }
    _formulaValues = f;
    final answers = _formulaValues.isEmpty
        ? _answers
        : {..._answers, ..._formulaValues};
    _visibilityMap = vis;
    final requiredBefore = _requiredIfCodes;
    _requiredIfCodes =
        DynamicRuleEvaluator.computeRequiredOf<MarketFormBlockEntity>(
          items: widget.blocks,
          requiredIfOf: (b) => b.requiredIf,
          keysOf: (b) => [b.resolved.code, b.ref],
          isListOf: (b) => b.resolved.isListValued,
          visibility: _visibilityMap,
          answers: answers,
          customerContext: widget.customerContext,
        );
    // Ô vừa THÔI bắt buộc theo điều kiện: gỡ lỗi «… không được để trống» đang treo (dấu * đã mất). Chỉ ô KHÔNG bắt buộc tĩnh
    // và đang RỖNG — lỗi treo ở đó chắc chắn là lỗi trống, không gỡ nhầm lỗi định dạng / số ảnh.
    for (final c in requiredBefore.difference(_requiredIfCodes)) {
      final b = widget.blocks
          .where((x) => x.resolved.code == c || x.ref == c)
          .firstOrNull;
      if (b != null &&
          !b.required &&
          DynamicRuleEvaluator.isEmptyValue(_answers[c]))
        _errors.remove(c);
    }
  }

  /// Trả về bản sao các câu trả lời hiện tại
  Map<String, dynamic> get currentAnswers =>
      Map<String, dynamic>.from(_answers);

  /// Danh sách các mục ảnh theo mã trường
  Map<String, List<FormPhotoEntry>> get photoEntries => _photoEntries;

  /// Danh sách các mã code thuộc nhóm trình bày (không thu dữ liệu)
  Set<String> get _presentationCodes {
    return widget.blocks
        .where((b) => b.isPresentation)
        .map((b) => b.resolved.code)
        .toSet();
  }

  /// Kiểm tra điều kiện show_if của một block (dựa trên visibility map đã duyệt theo thứ tự)
  bool _isBlockVisible(MarketFormBlockEntity block) {
    final code = block.resolved.code;
    final ref = block.ref;
    if (widget.readOnly && (_coGiaTri(_answers[code]) || _headingsForAnswers.contains(code))) return true;
    return _visibilityMap[code] ?? _visibilityMap[ref] ?? true;
  }

  /// Chế độ xem: tiêu đề (cấp 1 và cấp 2) đứng trên một ô có câu trả lời — ô đó hiện thì tiêu đề của nó cũng hiện, không thì ô
  /// rơi vào thẻ của mục trước.
  Set<String> _headingsForAnswers = const {};

  Set<String> _headingsOfAnsweredBlocks() {
    final out = <String>{};
    String? muc;
    String? mucCon;
    for (final b in widget.blocks) {
      if (b.resolved.inputType.toLowerCase() == 'heading') {
        if (DynamicFormField.headingLevelOf({'config': b.resolved.configMap}) == 2) {
          mucCon = b.resolved.code;
        } else {
          muc = b.resolved.code;
          mucCon = null;
        }
      } else if (!b.isPresentation && _coGiaTri(_answers[b.resolved.code])) {
        if (muc != null) out.add(muc);
        if (mucCon != null) out.add(mucCon);
      }
    }
    return out;
  }

  /// Câu trả lời có nội dung (không null / chuỗi trắng / danh sách hay map rỗng).
  static bool _coGiaTri(dynamic v) =>
      v != null &&
      !(v is String && v.trim().isEmpty) &&
      !(v is Iterable && v.isEmpty) &&
      !(v is Map && v.isEmpty);

  /// Chế độ xem ([MarketFormRenderer.readOnly]): chặn chạm + focus của ô. Ô tự khoá phần sửa thì để nguyên — ô ảnh / ma trận
  /// (ẩn nút chụp / xoá, ô số chỉ đọc: còn bấm phóng ảnh, cuộn ngang bảng), ô chữ / số (ô chỉ đọc: còn cuộn đọc hết chữ dài),
  /// ô vị trí.
  Widget _lockForView(MarketFormBlockEntity block, Widget child) {
    if (!widget.readOnly) return child;
    // Nhóm lặp giữ chặn chạm: ô con không có ảnh để phóng, mỗi loại ô con tự giữ `isReadOnly` là thêm chỗ có thể sót.
    const tuKhoa = {
      'image', 'file', 'display_matrix', 'text', 'textarea', 'phone', 'number', 'currency', 'location', 'address', 'dia_chi',
      'gps',
    };
    if (tuKhoa.contains(block.resolved.inputType.toLowerCase())) return child;
    return IgnorePointer(child: ExcludeFocus(child: child));
  }

  /// Validate toàn bộ form và trả về câu trả lời đã làm sạch (hoặc null nếu có lỗi)
  Map<String, dynamic>? validateAndGetAnswers() {
    if (widget.lockCustomer && widget.defaultCustomerId != null) {
      for (final block in widget.blocks) {
        if (_isCustomerBlock(block)) {
          _answers[block.resolved.code] = widget.defaultCustomerId;
        }
      }
    }

    _recomputeVisibility();
    _matrixConfirm.clear();
    final Map<String, String> newErrors = {};

    /// Nhóm trường lặp đã BỎ dòng không điền gì — chỉ vào bản gửi đi, KHÔNG ghi ngược [_answers]: ghi ngược là thẻ trống
    /// người dùng vừa thêm biến mất khỏi màn hình ngay khi bấm nộp.
    final Map<String, dynamic> nhomGon = {};

    for (final block in widget.blocks) {
      if (block.isPresentation) continue;
      // Ô đang ẩn được MIỄN kiểm tra bắt buộc (§5)
      if (!_isBlockVisible(block)) continue;
      // Ô công thức: chỉ đọc, không bắt buộc, không gửi (server tự tính)
      if (_isFormulaBlock(block)) continue;
      final code = block.resolved.code;
      // Ô «Ẩn trên app (vẫn gửi dữ liệu)»: nhân viên không thấy ô nên app không kiểm (server kiểm) — TRỪ ô đang bắt buộc (kể cả
      // theo điều kiện) mà nguồn tự điền không ra giá trị: HIỆN ô ra (giữ hiện suốt phiên) và kiểm như ô thường.
      if (block.hiddenOnApp && !_hienLai.contains(code)) {
        if (!(_req(block) && DynamicRuleEvaluator.isEmptyValue(_answers[code])))
          continue;
        _hienLai.add(code);
      }

      final label = block.resolved.label.isNotEmpty
          ? block.resolved.label
          : code;

      // Nhóm trường lặp: bỏ dòng không điền gì, rồi kiểm số dòng + ô con bắt buộc của từng dòng (cùng luật server); nhóm
      // rỗng thì không gửi khoá.
      if (block.resolved.isRepeatGroup) {
        final spec = block.resolved.repeatGroup;
        final gon = spec.pruneEmpty(RepeatGroupSpec.rowsOf(_answers[code]));
        final err = spec.validate(gon, label: label, isRequired: _req(block));
        if (err != null) newErrors[code] = err;
        // Ô SĐT của dòng gửi số ĐÃ chuẩn hoá (chỉ chữ số) như ô SĐT đơn.
        // Nhóm rỗng mà bản gốc điền sẵn có dòng (#27324) ⇒ gửi `[]` (người dùng xoá hết thẻ); không thì không gửi khoá.
        nhomGon[code] = gon.isEmpty
            ? (RepeatGroupSpec.rowsOf(widget.targetBase[code]).isNotEmpty ? <Map<String, dynamic>>[] : null)
            : spec.normalizePhones(gon);
        continue;
      }

      // Ô ma trận trưng bày (#24767): cùng luật server — ô trống = 0 (C1); ảnh tối thiểu chỉ bắt khi loại có số > 0 (C2).
      if (_isMatrixBlock(block)) {
        final err = _syncMatrixAnswer(block, validate: true);
        if (err != null) newErrors[code] = err;
        continue;
      }

      // Xử lý riêng cho ô ảnh (§1, §2, §3)
      if (block.isImage || block.resolved.inputType.toLowerCase() == 'file') {
        final entries = _photoEntries[code] ?? [];
        if (_req(block) && entries.isEmpty) {
          newErrors[code] = '$label không được để trống.';
          continue;
        }
        final maxAllowed = _resolveMaxFiles(block);
        if (entries.length > maxAllowed) {
          newErrors[code] = '$label chỉ cho phép tối đa $maxAllowed ảnh.';
          continue;
        }
        final minAllowed = _resolveMinFiles(block);
        if (entries.isNotEmpty && entries.length < minAllowed) {
          newErrors[code] = '$label cần ít nhất $minAllowed ảnh.';
          continue;
        }
        if (entries.isNotEmpty) {
          // LUÔN gửi mảng các token (hoặc local path nếu offline chưa có token) (§3)
          _answers[code] = entries
              .map(
                (e) => (e.token != null && e.token!.isNotEmpty)
                    ? e.token!
                    : e.localPath,
              )
              .where((s) => s.isNotEmpty)
              .toList();
        } else {
          _answers.remove(code);
        }
        continue;
      }

      var val = _answers[code];

      // Xử lý riêng cho ô vị trí (§2, §3, §4)
      if (block.isLocation) {
        if (val == null || DynamicRuleEvaluator.isEmptyValue(val)) {
          if (_req(block)) {
            newErrors[code] = '$label không được để trống.';
          }
          continue;
        }

        if (val is! Map) {
          newErrors[code] = '$label có giá trị không hợp lệ.';
          continue;
        }

        final latVal = val['lat'];
        final lngVal = val['lng'];
        final addrVal = val['address']?.toString();

        final inputType = block.resolved.inputType.toLowerCase();
        // Theo LOẠI Ô, không theo mã/nhãn: ô `location` server luôn đòi toạ độ (05/11/2026).
        final isPureAddressField =
            inputType == 'address' || inputType == 'dia_chi';

        // Chỉ có address hoặc chỉ một nửa toạ độ
        if (latVal == null || lngVal == null) {
          if (isPureAddressField) {
            // Đối với field địa chỉ trong form động: luôn cho phép nhập/sửa địa chỉ mà không bắt buộc toạ độ GPS
            if (addrVal != null && addrVal.trim().isNotEmpty) {
              final maxLen = block.resolved.validation?.maxLength ?? 500;
              if (addrVal.trim().length > maxLen) {
                newErrors[code] = '$label không được vượt quá $maxLen ký tự.';
              }
              continue;
            } else if (_req(block)) {
              newErrors[code] = '$label không được để trống.';
              continue;
            }
          } else {
            // Đối với trường vị trí / toạ độ kho / GPS
            if (addrVal != null && addrVal.trim().isNotEmpty) {
              newErrors[code] = '$label cần có toạ độ GPS — bấm "Lấy vị trí".';
            } else if (_req(block)) {
              newErrors[code] = '$label không được để trống.';
            }
            continue;
          }
        }

        final numLat = latVal is num
            ? latVal
            : double.tryParse(latVal.toString());
        final numLng = lngVal is num
            ? lngVal
            : double.tryParse(lngVal.toString());
        final accuracyVal = val['accuracy'];
        final numAcc = accuracyVal is num
            ? accuracyVal
            : (accuracyVal != null
                  ? double.tryParse(accuracyVal.toString())
                  : null);

        if (numLat == null ||
            numLng == null ||
            numLat < -90 ||
            numLat > 90 ||
            numLng < -180 ||
            numLng > 180 ||
            (numAcc != null && numAcc < 0)) {
          newErrors[code] = '$label có giá trị không hợp lệ.';
          continue;
        }

        final maxLen = block.resolved.validation?.maxLength ?? 500;
        if (addrVal != null && addrVal.trim().length > maxLen) {
          newErrors[code] = '$label không được vượt quá $maxLen ký tự.';
          continue;
        }

        continue;
      }

      // Ô cho nhập «Khác…»: đã chọn «Khác…» mà chưa gõ (ô bắt buộc) / quá trần ⇒ lỗi; ô chọn nhiều giữ tối đa MỘT chuỗi
      // gõ tay (server từ chối nhiều hơn).
      if (_allowsOther(block)) {
        final active = _otherText.containsKey(code);
        final other = _otherText[code];
        final loi = ChoiceOther.validate(
          active: active,
          required: _req(block),
          other: other,
        );
        if (loi != null) {
          newErrors[code] = loi;
          continue;
        }
        if (val is List) {
          val = _answers[code] = ChoiceOther.composeMulti(
            val.map((e) => e.toString()),
            _optionValues(block),
            active ? other : null,
            optionLabels: _optionLabels(block),
          );
        }
      }

      // 1. Kiểm tra bắt buộc (required) - 0, "0", false không phải rỗng (§2 Luật 1)
      final isEmpty = DynamicRuleEvaluator.isEmptyValue(val);

      if (_req(block) && isEmpty) {
        newErrors[code] = '$label không được để trống.';
        continue;
      }

      // Ô số điện thoại (theo LOẠI ô): chuẩn hoá rồi kiểm dạng số VN như server; gửi số ĐÃ chuẩn hoá (chỉ chữ số).
      if (!isEmpty && block.resolved.inputType.toLowerCase() == 'phone') {
        final loi = PhoneUtils.validate(val);
        if (loi != null) {
          newErrors[code] = loi;
          continue;
        }
        val = _answers[code] = PhoneUtils.normalize(val.toString());
      }

      if (block.resolved.inputType.toLowerCase() == 'number' && NumberText.isMalformed(val)) {
        newErrors[code] = '$label ${NumberText.malformedError}';
        continue;
      }

      // 2. Kiểm tra validation nếu có giá trị
      if (!isEmpty && block.resolved.validation != null) {
        final v = block.resolved.validation!;
        if (val is num) {
          if (v.min != null && val < v.min!) {
            newErrors[code] = '$label tối thiểu là ${v.min}.';
          } else if (v.max != null && val > v.max!) {
            newErrors[code] = '$label tối đa là ${v.max}.';
          }
        } else if (val is String) {
          if (v.minLength != null && val.trim().length < v.minLength!) {
            newErrors[code] = '$label phải có ít nhất ${v.minLength} ký tự.';
          } else if (v.maxLength != null && val.trim().length > v.maxLength!) {
            newErrors[code] =
                '$label không được vượt quá ${v.maxLength} ký tự.';
          }
        }
      }
    }

    setState(() {
      _errors.clear();
      _errors.addAll(newErrors);
    });

    if (newErrors.isNotEmpty) {
      _focusBlock(newErrors.keys.first);
      return null;
    }

    // Lấy danh sách các mã trường đang hiển thị để loại bỏ ô ẩn khi nộp (§5, §9) — ô công thức không gửi
    final visibleCodes = widget.blocks
        .where(
          (b) => !b.isPresentation && !_isFormulaBlock(b) && _isBlockVisible(b),
        )
        .map((b) => b.resolved.code)
        .toSet();

    final imageCodes = widget.blocks
        .where((b) => b.isImage || b.resolved.inputType.toLowerCase() == 'file')
        .map((b) => b.resolved.code)
        .toSet();

    final maTran = _matrixCodes;

    // Làm sạch: Bỏ các trường rỗng, ô trình bày, và ô đang ẩn (§5, §9)
    return MarketFormSubmissionModel.sanitizeAnswers(
      // Ô ma trận chỉ mang `custom` (thêm thẻ / cột mà chưa nhập gì) là ô rỗng — server coi là rỗng.
      {..._answers, ..._matrixConfirm, ...nhomGon}..removeWhere(
        (k, v) => v == null || (maTran.contains(k) && !displayMatrixHasData(v)),
      ),
      presentationCodes: _presentationCodes,
      allowedCodes: visibleCodes,
      imageCodes: imageCodes,
      keepEmptyLists: {for (final e in nhomGon.entries) if (e.value is List && (e.value as List).isEmpty) e.key},
    );
  }

  /// Ô gõ chữ / số: nội dung do chính ô giữ (controller theo mã ô / initialValue) ⇒ KHÔNG dựng lại cả biểu mẫu ở mỗi
  /// phím (biểu mẫu là một Column dựng hết mọi ô); chỉ dựng lại khi ẩn/hiện các ô khác thay đổi hoặc cần xoá lỗi đang hiện.
  void _updateTypedValue(String code, dynamic value) {
    if (widget.readOnly) return; // chế độ xem: câu trả lời đứng yên (ô ẩn vẫn sống ngoài màn hình, có thể tự điền)
    if (value == null || (value is String && value.isEmpty)) {
      _answers.remove(code);
    } else {
      _answers[code] = value;
    }
    final hadError = _errors.remove(code) != null;
    final visibilityBefore = _visibilityMap;
    final formulasBefore = _formulaValues;
    final requiredBefore = _requiredIfCodes;
    _recomputeVisibility();
    // Dấu * của ô bắt buộc theo điều kiện đổi theo chữ đang gõ ⇒ cũng phải dựng lại.
    if (hadError ||
        !mapEquals(visibilityBefore, _visibilityMap) ||
        !mapEquals(formulasBefore, _formulaValues) ||
        !setEquals(requiredBefore, _requiredIfCodes)) {
      setState(() {});
    }
    widget.onChanged?.call(_answers);
  }

  void _updateValue(String code, dynamic value) {
    if (widget.readOnly) return; // chế độ xem: câu trả lời đứng yên
    setState(() {
      if (value == null || (value is String && value.isEmpty)) {
        _answers.remove(code);
      } else {
        _answers[code] = value;
      }
      _errors.remove(code);
      _recomputeVisibility();
    });
    widget.onChanged?.call(_answers);
  }

  FocusNode _focusNodeOf(String code) =>
      _focusNodes.putIfAbsent(code, FocusNode.new);

  /// Câu lỗi của ô lỗi ĐẦU TIÊN (theo thứ tự biểu mẫu) sau lần [validateAndGetAnswers] gần nhất — để màn chứa báo đúng lý do
  /// (thiếu ảnh ma trận, chưa đủ số thương hiệu…) thay vì câu chung; `null` khi không có lỗi.
  String? get firstErrorMessage {
    for (final b in widget.blocks) {
      final e = _errors[b.resolved.code];
      if (e != null) return e;
    }
    return null;
  }

  /// Cuộn tới ô [code]; ô gõ chữ/số thì focus luôn (bật bàn phím). Ô khác KHÔNG cất bàn phím: ô đang gõ (vd ô số ma
  /// trận) ghi giá trị khi mất focus ⇒ xoá luôn lỗi vừa báo.
  void _focusBlock(String code) {
    final node = _focusNodes[code];
    if (node != null && node.context != null && node.canRequestFocus) {
      node.requestFocus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Ô ma trận: cuộn tới DÒNG LỖI (cuối ô), đặt thấp trên màn để ô ảnh ngay trên nó cũng hiện.
      final loi = _matrixErrorKeys[code]?.currentContext;
      final target = loi ?? _blockKeys[code]?.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOutCubic,
          alignment: loi != null ? 0.75 : 0.15,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final visibleBlocks = _dropEmptySections(
      widget.blocks.where(_isBlockVisible).toList(),
    );

    bool isSectionHeading(MarketFormBlockEntity b) =>
        b.resolved.inputType.toLowerCase() == 'heading' &&
        DynamicFormField.headingLevelOf({'config': b.resolved.configMap}) != 2;

    // Nhóm các khối theo từng mục cấp 1 (mỗi mục là một thẻ trắng bo góc theo UI mới).
    final sections =
        <
          ({MarketFormBlockEntity? heading, List<MarketFormBlockEntity> items})
        >[];
    for (final block in visibleBlocks) {
      if (isSectionHeading(block)) {
        sections.add((heading: block, items: []));
      } else {
        if (sections.isEmpty) sections.add((heading: null, items: []));
        sections.last.items.add(block);
      }
    }

    var sectionIndex = 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final sec in sections)
          if (sec.heading == null && sec.items.every(_anTrenApp))
            for (final block in sec.items)
              _buildHiddenBlock(block, context, isDark)
          else
            _buildSectionCard(
              context,
              isDark,
              heading: sec.heading,
              badgeText: sec.heading == null
                  ? null
                  : FormSectionCard.badgeFor(sec.heading!.resolved.label, sectionIndex++),
              items: sec.items,
            ),
      ],
    );
  }

  Widget _buildHiddenBlock(
    MarketFormBlockEntity block,
    BuildContext context,
    bool isDark,
  ) => _hideOnApp(
    block,
    KeyedSubtree(
      key: _blockKeys.putIfAbsent(block.resolved.code, GlobalKey.new),
      child: _buildBlock(context, block, isDark),
    ),
  );

  Widget _buildSectionCard(
    BuildContext context,
    bool isDark, {
    required MarketFormBlockEntity? heading,
    required String? badgeText,
    required List<MarketFormBlockEntity> items,
  }) {
    final hasVisibleItems = items.any((b) => !_anTrenApp(b));
    final children = groupUnderSubheadings(
      items.map(
        (block) => (
          headingLevel: block.resolved.inputType.toLowerCase() == 'heading'
              ? DynamicFormField.headingLevelOf({
                  'config': block.resolved.configMap,
                })
              : null,
          child: _hideOnApp(
            block,
            Padding(
              // Khoá theo mã ô: ô ẩn/hiện theo điều kiện làm các ô dồn chỗ — không khoá thì trạng thái (mở/thu ô hướng
              // dẫn, đã tự điền tuyến…) nhảy sang ô khác hoặc dựng lại từ đầu.
              key: ValueKey('block_${block.resolved.code}'),
              padding: const EdgeInsets.only(bottom: AppSpacing.stackMd),
              child: KeyedSubtree(
                key: _blockKeys.putIfAbsent(block.resolved.code, GlobalKey.new),
                child: _lockForView(block, _buildBlock(context, block, isDark)),
              ),
            ),
          ),
        ),
      ),
    );

    return FormSectionCard(
      title: heading?.resolved.label,
      description: heading?.resolved.description,
      badgeText: badgeText,
      hasVisibleBody: hasVisibleItems,
      headerKey: heading == null ? null : _blockKeys.putIfAbsent(heading.resolved.code, GlobalKey.new),
      children: children,
    );
  }

  /// Ô «Ẩn trên app (vẫn gửi dữ liệu)»: giữ widget SỐNG ngoài màn hình (không chiếm chỗ, không vẽ, không bấm / focus được) —
  /// widget vẫn tự điền (ô Tuyến chọn tuyến của lượt ngay trong widget), giá trị vẫn vào câu trả lời.
  Widget _hideOnApp(MarketFormBlockEntity block, Widget child) =>
      _anTrenApp(block) ? Offstage(child: ExcludeFocus(child: child)) : child;

  /// Mục (tiêu đề cấp 1 tới tiêu đề cấp 1 kế) mà MỌI ô nhập đều «Ẩn trên app» ⇒ bỏ luôn ô trình bày của mục (tiêu đề, ghi
  /// chú, tiêu đề con) — không vẽ một khung chỉ có chữ. Ô ẩn vẫn giữ (sống ngoài màn hình để tự điền). Cùng luật form điểm bán.
  List<MarketFormBlockEntity> _dropEmptySections(
    List<MarketFormBlockEntity> blocks,
  ) {
    bool moMuc(MarketFormBlockEntity b) =>
        b.resolved.inputType.toLowerCase() == 'heading' &&
        DynamicFormField.headingLevelOf({'config': b.resolved.configMap}) != 2;
    final out = <MarketFormBlockEntity>[];
    var i = 0;
    while (i < blocks.length) {
      if (!moMuc(blocks[i])) {
        out.add(blocks[i++]);
        continue;
      }
      var j = i + 1;
      while (j < blocks.length && !moMuc(blocks[j])) {
        j++;
      }
      final muc = blocks.sublist(i, j);
      final coNhapHien = muc.any((b) => !b.isPresentation && !_anTrenApp(b));
      out.addAll(
        coNhapHien || muc.every((b) => b.isPresentation)
            ? muc
            : muc.where((b) => !b.isPresentation),
      );
      i = j;
    }
    return out;
  }

  /// Ô «Ẩn trên app» đã phải HIỆN RA vì bắt buộc mà trống lúc nộp ([validateAndGetAnswers]) — giữ hiện suốt phiên.
  final Set<String> _hienLai = {};

  bool _anTrenApp(MarketFormBlockEntity block) =>
      block.hiddenOnApp && !_hienLai.contains(block.resolved.code);

  Widget _buildBlock(
    BuildContext context,
    MarketFormBlockEntity block,
    bool isDark,
  ) {
    final type = block.resolved.inputType.toLowerCase();

    if (type == 'formula') return _buildFormulaField(block, isDark);

    // 🔴 Vẽ theo LOẠI Ô server gửi, KHÔNG đoán theo mã ô: ô chữ mã `dia_chi…`/`address` từng bị vẽ thành ô Lấy vị trí ⇒ giá
    // trị thành object {address, lat, lng} mà server đòi chuỗi (rà soát loại ô 05/11/2026, cùng họ lỗi ô ảnh 03/11).
    switch (type) {
      case 'heading':
        return HeadingFieldWidget(
          code: block.resolved.code,
          title: block.resolved.label,
          description: block.resolved.description,
          level: DynamicFormField.headingLevelOf({
            'config': block.resolved.configMap,
          }),
        );
      case 'divider':
        return const Divider(height: 24, thickness: 1);
      case 'note':
        return _buildNote(block, isDark);
      case 'text':
        return _buildTextField(block, isDark, isMultiline: false);
      case 'phone':
        return _buildTextField(
          block,
          isDark,
          isMultiline: false,
          isPhone: true,
        );
      case 'textarea':
        return _buildTextField(block, isDark, isMultiline: true);
      case 'number':
        return _buildNumberField(block, isDark);
      case 'currency':
        return CurrencyFieldWidget(
          block: block,
          isRequired: _req(block),
          initialValue: _answers[block.resolved.code] as num?,
          errorText: _errors[block.resolved.code],
          readOnly: widget.readOnly,
          onChanged: (val) => _updateValue(block.resolved.code, val),
        );
      case 'boolean':
        return _buildBooleanField(block, isDark);
      case 'checkbox':
        return _buildCheckboxField(block, isDark);
      case 'radio':
        return _buildRadioField(block, isDark);
      case 'select':
        return _buildSelectField(block, isDark);
      case 'multiselect':
        return _buildMultiSelectField(block, isDark);
      case 'date':
        return _buildDateField(context, block, isDark);
      case 'image':
      case 'file':
        return _buildImageField(context, block, isDark);
      case 'display_matrix':
        return _buildDisplayMatrixField(context, block, isDark);
      case 'group_table':
        // Nhóm trường lặp: danh sách thẻ, mỗi đối tượng đủ ô con — widget dùng chung với form điểm bán.
        return RepeatGroupFieldWidget(
          field: DynamicFormField(
            code: block.resolved.code,
            label: block.resolved.label,
            type: DynamicFormFieldType.repeatGroup,
            helperText: block.resolved.description,
            isRequired: _req(block),
            isReadOnly: widget.readOnly,
          ),
          spec: block.resolved.repeatGroup,
          value: _answers[block.resolved.code],
          errorText: _errors[block.resolved.code],
          // Nhóm tự giữ dòng ⇒ cập nhật NHẸ (không dựng lại cả biểu mẫu mỗi phím; chỉ dựng lại khi ẩn/hiện/lỗi đổi).
          onChanged: (rows) => _updateTypedValue(block.resolved.code, rows),
        );
      case 'location':
      case 'address':
      case 'dia_chi':
      case 'gps':
        return _buildLocationField(block, isDark);
      case 'ref_customer':
        final currentVal = _answers[block.resolved.code];
        final int? answerId = currentVal is int
            ? currentVal
            : (currentVal != null ? int.tryParse(currentVal.toString()) : null);
        // Chế độ xem: đúng điểm bán ĐÃ NỘP (ô thu thập có thể chọn điểm khác điểm của lượt, hoặc để trống).
        final int? selectedId = widget.readOnly
            ? answerId
            : (widget.lockCustomer && widget.defaultCustomerId != null)
            ? widget.defaultCustomerId
            : answerId;
        // Tên / mã / địa chỉ mặc định là của điểm bán của lượt — chỉ gắn khi ô đang hiện đúng điểm đó.
        final laDiemCuaLuot = !widget.readOnly || selectedId == widget.defaultCustomerId;
        return RefCustomerFieldWidget(
          block: block,
          isRequired: _req(block),
          selectedId: widget.readOnly
              ? selectedId
              : selectedId ?? (widget.lockCustomer ? widget.defaultCustomerId : null),
          errorText: _errors[block.resolved.code],
          defaultCustomerName: laDiemCuaLuot
              ? widget.defaultCustomerName
              : widget.answerLabels['$selectedId']?.toString(),
          defaultCustomerCode: laDiemCuaLuot ? widget.defaultCustomerCode : null,
          defaultCustomerAddress: laDiemCuaLuot ? widget.defaultCustomerAddress : null,
          isReadOnly: widget.lockCustomer || widget.readOnly,
          onChanged: widget.lockCustomer || widget.readOnly
              ? (_) {}
              : (val) => _updateValue(block.resolved.code, val),
        );
      case 'ref_sales_customer':
        // Khách hàng One (#26264): tìm trên server; giá trị là MÃ chuỗi —
        // ô chọn một lưu một chuỗi, ô chọn nhiều (`config.multiple`) lưu mảng chuỗi.
        final cfg = block.resolved.config;
        final multiple = cfg is Map && cfg['multiple'] == true;
        return ErpPartnerFieldWidget(
          fieldCode: block.resolved.code,
          label: block.resolved.label.isNotEmpty
              ? block.resolved.label
              : block.resolved.code,
          description: block.resolved.description,
          isRequired: _req(block),
          multiple: multiple,
          selectedCodes: ErpPartnerFieldWidget.codesFromValue(
            _answers[block.resolved.code],
          ),
          errorText: _errors[block.resolved.code],
          // Ngoại lệ «Chưa xác định» ⇒ ô tick «Chưa xác định NPP» như form Thêm mới điểm bán (#26436).
          unknownValue: ErpPartnerFieldWidget.unknownValueOf(cfg),
          onChanged: (codes) => _updateValue(
            block.resolved.code,
            ErpPartnerFieldWidget.valueFromCodes(codes, multiple: multiple),
          ),
        );
      case 'ref_province':
      case 'ref_ward':
      case 'ref_old_province':
      case 'ref_old_district':
        return _buildGeoField(block);
      case 'ref_dms_route':
        return RouteFieldWidget(
          label: _buildLabel(block, isDark),
          selectedId: RouteFieldWidget.idOf(_answers[block.resolved.code]),
          preferredIds: widget.defaultRouteIds,
          decoration: formFieldDecoration(
            hintText: 'Chọn tuyến bán hàng...',
            isDark: isDark,
            errorText: _errors[block.resolved.code],
          ),
          onChanged: (id) => _updateValue(block.resolved.code, id),
        );
      default:
        return _buildTextField(block, isDark, isMultiline: false);
    }
  }

  // ==========================================
  // Ô TỈNH/THÀNH → XÃ/PHƯỜNG (#24072) · TỈNH CŨ → QUẬN/HUYỆN CŨ
  // ==========================================

  /// Ô Tỉnh/Xã (và Tỉnh cũ/Huyện cũ) theo danh mục đã lưu máy (chạy offline). Ô con lọc theo ô tỉnh ở `config.depends_on`
  /// (server tự nối với ô tỉnh đứng trên); đổi tỉnh ⇒ bỏ giá trị mọi ô con phụ thuộc. Giá trị là ID.
  Widget _buildGeoField(MarketFormBlockEntity block) {
    final r = block.resolved;
    final level = GeoLevel.fromInputType(r.inputType) ?? GeoLevel.province;
    final cha = _geoParentOf(block);
    final field = DynamicFormField(
      code: r.code,
      label: r.label.isNotEmpty ? r.label : r.code,
      type: DynamicFormFieldType.fromString(r.inputType),
      helperText: r.description,
      isRequired: _req(block),
    );
    return GeoSelectFieldWidget(
      field: field,
      level: level,
      provinceId: !level.isChild || cha == null
          ? null
          : GeoSelectFieldWidget.idOf(_answers[cha]),
      value: _answers[r.code],
      errorText: _errors[r.code],
      onChanged: (id) {
        final truoc = GeoSelectFieldWidget.idOf(_answers[r.code]);
        _updateValue(r.code, id);
        if (!level.isChild && truoc != id) {
          for (final b in widget.blocks) {
            if (_geoParentOf(b) == r.code &&
                _answers.containsKey(b.resolved.code)) {
              _updateValue(b.resolved.code, null);
            }
          }
        }
      },
    );
  }

  /// Mã ô tỉnh mà ô [block] lọc theo (`config.depends_on[0].field_code`), hoặc null.
  String? _geoParentOf(MarketFormBlockEntity block) {
    final cfg = block.resolved.config;
    final dep = cfg is Map ? cfg['depends_on'] : null;
    if (dep is List && dep.isNotEmpty && dep.first is Map) {
      return (dep.first as Map)['field_code']?.toString();
    }
    return null;
  }

  // ==========================================
  // Ô ĐỊA CHỈ + TOẠ ĐỘ GPS (LOCATION - SPEC 13/10/2026)
  // ==========================================

  Widget _buildLocationField(MarketFormBlockEntity block, bool isDark) {
    final code = block.resolved.code;
    final val = _answers[code];
    Map<String, dynamic>? locMap;
    if (val is Map<String, dynamic>) {
      locMap = Map<String, dynamic>.from(val);
    } else if (val is Map) {
      locMap = Map<String, dynamic>.from(val);
    } else if (val is String && val.trim().isNotEmpty) {
      locMap = {'address': val.trim()};
    }

    // Nếu trường chưa có toạ độ nhưng context điểm bán có toạ độ, tự điền khởi tạo (chế độ xem: hiện đúng câu trả lời)
    if (widget.readOnly) {
      // giữ nguyên locMap
    } else if (locMap != null && locMap['lat'] == null) {
      final custLat = widget.customerContext['lat'];
      final custLng = widget.customerContext['lng'];
      if (custLat != null && custLng != null) {
        locMap['lat'] = custLat;
        locMap['lng'] = custLng;
      }
    } else if (locMap == null &&
        widget.defaultCustomerAddress != null &&
        widget.defaultCustomerAddress!.isNotEmpty) {
      locMap = {
        'address': widget.defaultCustomerAddress,
        if (widget.customerContext['lat'] != null)
          'lat': widget.customerContext['lat'],
        if (widget.customerContext['lng'] != null)
          'lng': widget.customerContext['lng'],
      };
    }

    final coDiaChi = (locMap?['address'] ?? '').toString().trim().isNotEmpty;
    return LocationFieldWidget(
      label: block.resolved.label.isNotEmpty ? block.resolved.label : code,
      isRequired: _req(block),
      isReadOnly: widget.readOnly,
      // Chế độ xem: phiếu nộp chỉ có toạ độ ⇒ không hiện ô địa chỉ (ô tự dò địa chỉ từ toạ độ, hiện như người dùng đã nhập).
      showAddressInput: !widget.readOnly || coDiaChi,
      description: block.resolved.description,
      maxLength: block.resolved.validation?.maxLength ?? 500,
      errorText: _errors[code],
      value: locMap,
      // Chế độ xem: ô tự dò địa chỉ từ toạ độ lúc dựng — không ghi vào câu trả lời.
      onChanged: (newMap) {
        if (!widget.readOnly) _updateValue(code, newMap);
      },
    );
  }

  // ==========================================
  // NHÓM TRÌNH BÀY (HEADING / NOTE / DIVIDER)
  // ==========================================

  Widget _buildNote(MarketFormBlockEntity block, bool isDark) =>
      NoteFieldWidget(
        title: block.resolved.label,
        description: block.resolved.description,
      );

  // ==========================================
  // Ô NHẬP VĂN BẢN (TEXT & TEXTAREA)
  // ==========================================

  Widget _buildTextField(
    MarketFormBlockEntity block,
    bool isDark, {
    required bool isMultiline,
    bool isPhone = false,
  }) {
    final isCustomerField =
        _isCustomerBlock(block) ||
        _isCustomerNameBlock(block) ||
        _isCustomerCodeBlock(block);
    final isLocked = widget.readOnly || (widget.lockCustomer && isCustomerField);

    final code = block.resolved.code;
    final initial = _answers[code]?.toString() ?? '';
    final controller = _getController(code, initial);

    Widget field(TextEditingController controller, FocusNode? focusNode) =>
        TextFormField(
          controller: controller,
          focusNode: focusNode,
          readOnly: isLocked,
          maxLines: isMultiline ? 4 : 1,
          minLines: isMultiline ? 3 : 1,
          keyboardType: isMultiline
              ? TextInputType.multiline
              : (isPhone ? TextInputType.phone : TextInputType.text),
          // Ô số điện thoại: chỉ nhận chữ số + ký tự định dạng thường gặp; chuẩn hoá/kiểm lúc nộp ([PhoneUtils]).
          inputFormatters: isPhone
              ? [FilteringTextInputFormatter.allow(RegExp(r'[\d+ ().-]'))]
              : null,
          style: AppTypography.bodyMedium(
            color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
          ),
          decoration: formFieldDecoration(
            hintText: widget.readOnly
                ? '—'
                : isPhone
                ? 'Nhập số điện thoại...'
                : 'Nhập ${block.resolved.label.toLowerCase()}...',
            isDark: isDark,
            errorText: _errors[code],
            prefixIcon: isPhone
                ? Icon(
                    Icons.phone_outlined,
                    size: 18,
                    color: isDark
                        ? AppColors.darkOutline
                        : const Color(0xFF94A3B8),
                  )
                : null,
            suffixIcon: isLocked
                ? null
                : VoiceInputMicButton(
                    fieldName: block.resolved.label.isNotEmpty
                        ? block.resolved.label
                        : code,
                    // Tự ghép với chữ ĐANG có trong ô: ô chữ không còn dựng lại mỗi phím (_updateTypedValue) nên
                    // `currentText` truyền lúc dựng có thể đã cũ — ghép theo nó là mất phần vừa gõ.
                    appendText: false,
                    onTextRecognized: (recognized) {
                      final typed = controller.text.trim();
                      final text = typed.isEmpty
                          ? recognized
                          : '$typed $recognized';
                      controller.text = text;
                      controller.selection = TextSelection.fromPosition(
                        TextPosition(offset: text.length),
                      );
                      _updateValue(code, text);
                    },
                  ),
          ),
          onChanged: isLocked ? null : (val) => _updateTypedValue(code, val),
        );

    // Theo CỜ của ô, không theo danh sách: gợi ý tải về muộn (mạng chậm) mà đổi cây widget thì ô đang gõ bị dựng lại —
    // mất focus, bàn phím, chữ đang ghép dấu.
    final coGoiY =
        !isMultiline && !isLocked && FormSuggestStore.isEnabled(block);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: 8),
        if (coGoiY)
          _buildSuggestField(code, controller, isDark, field)
        else
          field(controller, isLocked ? null : _focusNodeOf(code)),
      ],
    );
  }

  /// Trần số gợi ý hiện trong khung thả xuống — bố cục (khung cao ~5 dòng, cuộn được), không phải tham số nghiệp vụ:
  /// số giá trị tải về máy do tham số server `form_suggest_max_values` quyết.
  static const int _maxSuggestShown = 20;

  /// Ô chữ có gợi ý từ các phiếu đã nộp (chủ hệ thống chốt 20/11/2026): ô trống không hiện gì, BẮT ĐẦU GÕ thì hiện các giá
  /// trị chứa chữ đang gõ (so không dấu); chạm một gợi ý ⇒ điền vào ô, vẫn gõ tay được giá trị mới.
  Widget _buildSuggestField(
    String code,
    TextEditingController controller,
    bool isDark,
    Widget Function(TextEditingController, FocusNode?) field,
  ) {
    return LayoutBuilder(
      builder: (context, box) => RawAutocomplete<String>(
        textEditingController: controller,
        focusNode: _focusNodeOf(code),
        optionsBuilder: (value) {
          // Ô đang báo lỗi (nộp hỏng ⇒ focus vào ô): không mở khung gợi ý đè lên câu lỗi; gõ tiếp là lỗi tự gỡ.
          if (_errors[code] != null) return const Iterable<String>.empty();
          final q = StringUtils.toUnaccentedLower(value.text.trim());
          if (q.isEmpty) return const Iterable<String>.empty();
          final dang = value.text.trim().toLowerCase();
          return (widget.suggestions[code] ?? const <String>[])
              .where(
                (s) =>
                    s.trim().toLowerCase() != dang &&
                    StringUtils.toUnaccentedLower(s).contains(q),
              )
              .take(_maxSuggestShown);
        },
        onSelected: (s) {
          _updateValue(code, s);
          widget.onSuggestionSelected?.call(code, s);
        },
        fieldViewBuilder: (context, c, f, _) => field(c, f),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            key: ValueKey('suggest_$code'),
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            color: isDark ? AppColors.darkSurface : Colors.white,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 240,
                maxWidth: box.maxWidth,
              ),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  for (final s in options)
                    InkWell(
                      onTap: () => onSelected(s),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.history_rounded,
                              size: 18,
                              color: isDark
                                  ? AppColors.darkOnSurfaceVariant
                                  : AppColors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                s,
                                style: AppTypography.bodyMedium(
                                  color: isDark
                                      ? AppColors.darkOnSurface
                                      : AppColors.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool _isFormulaBlock(MarketFormBlockEntity block) =>
      block.resolved.inputType.toLowerCase() == 'formula';

  // ==========================================
  // Ô CÔNG THỨC (FORMULA) — chỉ đọc, tự tính lại khi ô tham chiếu đổi
  // ==========================================

  Widget _buildFormulaField(MarketFormBlockEntity block, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: 8),
        FormulaValueBox(
          value: _formulaValues[block.resolved.code],
          config: block.resolved.formula,
        ),
      ],
    );
  }

  // ==========================================
  // Ô NHẬP SỐ (NUMBER)
  // ==========================================

  Widget _buildNumberField(MarketFormBlockEntity block, bool isDark) {
    final isLocked = widget.readOnly || (widget.lockCustomer && _isCustomerBlock(block));
    final code = block.resolved.code;
    final initial = NumberText.format(_answers[code]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: initial,
          focusNode: isLocked ? null : _focusNodeOf(code),
          readOnly: isLocked,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: AppTypography.bodyMedium(
            color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
          ),
          decoration: formFieldDecoration(
            hintText: widget.readOnly ? '—' : 'Nhập số...',
            isDark: isDark,
            errorText: _errors[code],
          ),
          onChanged: isLocked
              ? null
              : (val) => _updateTypedValue(code, NumberText.toAnswer(val)),
        ),
      ],
    );
  }

  // ==========================================
  // Ô BẬT TẮT (BOOLEAN)
  // ==========================================

  Widget _buildBooleanField(MarketFormBlockEntity block, bool isDark) {
    final code = block.resolved.code;
    final (yes, no) = BoolLabels.of({'config': block.resolved.config});
    return FormBoolChoiceTile(
      title: _buildLabel(block, isDark),
      value: BoolLabels.valueOf(_answers[code]),
      yesLabel: yes,
      noLabel: no,
      hasError: _errors.containsKey(code),
      onChanged: (val) => _updateValue(code, val),
    );
  }

  // ==========================================
  // Ô CHỌN MỘT (RADIO)
  // ==========================================

  Widget _buildRadioField(MarketFormBlockEntity block, bool isDark) {
    final code = block.resolved.code;
    final current = _answers[code];
    final allowOther = _allowsOther(block);
    final otherActive = allowOther && _otherText.containsKey(code);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: kFormLabelGapChoice),
        FormRadioGroup(
          options: _choiceOptions(block, allowOther),
          selectedKey: otherActive ? ChoiceOther.key : current?.toString(),
          hasError: _errors.containsKey(code),
          onChanged: (val) {
            if (val == ChoiceOther.key) {
              _setOtherActive(block, true);
            } else {
              _otherText.remove(code);
              _updateValue(code, val);
            }
          },
        ),
        if (otherActive) _buildOtherInput(block),
        if (_errors.containsKey(code)) FormFieldErrorText(_errors[code]!),
      ],
    );
  }

  /// Lựa chọn của ô (giá trị chuỗi) + «Khác…» cuối danh sách khi ô cho nhập khác.
  List<FormChoiceOption> _choiceOptions(
    MarketFormBlockEntity block,
    bool allowOther,
  ) => [
    ...block.resolved.options.map((o) => FormChoiceOption(o.value, o.label)),
    if (allowOther) const FormChoiceOption(ChoiceOther.key, ChoiceOther.label),
  ];

  /// Tích / bỏ tích một lựa chọn của ô chọn nhiều — «Khác…» bật/tắt ô gõ.
  void _toggleMulti(
    MarketFormBlockEntity block,
    List<String> currentList,
    Object? value,
    bool on,
  ) {
    if (value == ChoiceOther.key) {
      _setOtherActive(block, on);
      return;
    }
    final updated = List<String>.from(currentList);
    if (on) {
      updated.add(value as String);
    } else {
      updated.remove(value);
    }
    _updateValue(block.resolved.code, updated);
  }

  // ==========================================
  // Ô CHỌN NHIỀU (CHECKBOX)
  // ==========================================

  Widget _buildCheckboxField(MarketFormBlockEntity block, bool isDark) {
    final code = block.resolved.code;
    final currentList =
        (_answers[code] as List?)?.map((e) => e.toString()).toList() ?? [];
    final allowOther = _allowsOther(block);
    final otherActive = allowOther && _otherText.containsKey(code);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: kFormLabelGapChoice),
        FormCheckboxGroup(
          options: _choiceOptions(block, allowOther),
          isChecked: (v) =>
              v == ChoiceOther.key ? otherActive : currentList.contains(v),
          hasError: _errors.containsKey(code),
          onChanged: (v, on) => _toggleMulti(block, currentList, v, on),
        ),
        if (otherActive) _buildOtherInput(block),
        if (_errors.containsKey(code)) FormFieldErrorText(_errors[code]!),
      ],
    );
  }

  // ==========================================
  // Ô SELECT (DROPDOWN CHỌN MỘT)
  // ==========================================

  Widget _buildSelectField(MarketFormBlockEntity block, bool isDark) {
    final code = block.resolved.code;
    final current = _answers[code]?.toString();
    final options = block.resolved.options;
    final allowOther = _allowsOther(block);
    final otherActive = allowOther && _otherText.containsKey(code);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: kFormLabelGap),
        FormDropdown<String>(
          initialValue: otherActive
              ? ChoiceOther.key
              : (options.any((o) => o.value == current) ? current : null),
          items: [
            ...options.map(
              (o) => DropdownMenuItem(value: o.value, child: Text(o.label)),
            ),
            if (allowOther)
              const DropdownMenuItem(
                value: ChoiceOther.key,
                child: Text(ChoiceOther.label),
              ),
          ],
          hintText: widget.readOnly ? '—' : 'Chọn một giá trị...',
          errorText: _errors[code],
          onChanged: (val) {
            if (val == ChoiceOther.key) {
              _setOtherActive(block, true);
            } else {
              _otherText.remove(code);
              _updateValue(code, val);
            }
          },
        ),
        if (otherActive) _buildOtherInput(block),
      ],
    );
  }

  // ==========================================
  // Ô MULTISELECT (CHIPS CHỌN NHIỀU)
  // ==========================================

  Widget _buildMultiSelectField(MarketFormBlockEntity block, bool isDark) {
    final code = block.resolved.code;
    final currentList =
        (_answers[code] as List?)?.map((e) => e.toString()).toList() ?? [];
    final allowOther = _allowsOther(block);
    final otherActive = allowOther && _otherText.containsKey(code);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: kFormLabelGap),
        FormChipGroup(
          options: _choiceOptions(block, allowOther),
          isSelected: (v) =>
              v == ChoiceOther.key ? otherActive : currentList.contains(v),
          onSelected: (v, on) => _toggleMulti(block, currentList, v, on),
        ),
        if (otherActive) _buildOtherInput(block),
        if (_errors.containsKey(code)) FormFieldErrorText(_errors[code]!),
      ],
    );
  }

  // ==========================================
  // Ô CHỌN NGÀY (DATE)
  // ==========================================

  Widget _buildDateField(
    BuildContext context,
    MarketFormBlockEntity block,
    bool isDark,
  ) {
    final code = block.resolved.code;
    final current = _answers[code]?.toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(block, isDark),
        const SizedBox(height: kFormLabelGap),
        FormTapField(
          text: current ?? (widget.readOnly ? '—' : 'Chưa chọn ngày'),
          hasValue: current != null,
          errorText: _errors[code],
          suffixIcon: const Icon(Icons.calendar_today_rounded, size: 20),
          onTap: () async {
            final initialDate = current != null
                ? (DateTime.tryParse(current) ?? DateTime.now())
                : DateTime.now();
            final picked = await showDatePicker(
              context: context,
              initialDate: initialDate,
              firstDate: DateTime(2020),
              lastDate: DateTime(2035),
            );
            if (picked != null) {
              final formatted =
                  '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
              _updateValue(code, formatted);
            }
          },
        ),
      ],
    );
  }

  // ==========================================
  // Ô ẢNH / MÁY ẢNH (IMAGE & FILE) (§1, §2, §3)
  // ==========================================

  Widget _buildImageField(
    BuildContext context,
    MarketFormBlockEntity block,
    bool isDark,
  ) {
    final code = block.resolved.code;
    return _buildPhotoPicker(
      context,
      isDark,
      key: code,
      label: block.resolved.label,
      description: block.resolved.description,
      isRequired: _req(block),
      minFiles: _resolveMinFiles(block),
      maxFiles: _resolveMaxFiles(block),
      error: _errors[code],
    );
  }

  /// Bộ chụp ảnh dùng chung: ô ảnh (khoá = mã ô) và ảnh từng loại của ô ma trận (khoá [matrixPhotoKey]).
  Widget _buildPhotoPicker(
    BuildContext context,
    bool isDark, {
    required String key,
    required String label,
    String? watermark,
    String? description,
    bool isRequired = false,
    int minFiles = 0,
    required int maxFiles,
    String? error,
  }) {
    final entries = _photoEntries[key] ?? [];
    final canAddMore = entries.length < maxFiles;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FormFieldLabel(
          label: label,
          isRequired: isRequired,
          description: description,
          trailing: FormPhotoCountBadge(
            count: entries.length,
            max: maxFiles,
            min: minFiles,
          ),
        ),
        const SizedBox(height: kFormLabelGap),

        FormPhotoFrame(
          hasError: error != null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (entries.isNotEmpty) ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: entries
                      .map(
                        (entry) =>
                            _buildPhotoThumbnail(context, key, entry, isDark),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
              ],

              if (widget.readOnly)
                ...[
                  if (entries.isEmpty)
                    Text('Không có ảnh', style: TextStyle(fontSize: 13, color: isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant)),
                ]
              // Nút chụp ảnh
              else if (canAddMore)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: isDark
                        ? AppColors.primaryFixedDim
                        : AppColors.primary,
                    side: BorderSide(
                      color: isDark
                          ? AppColors.primaryFixedDim
                          : AppColors.primary,
                      width: 1.2,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.camera_alt_rounded, size: 20),
                  label: Text(
                    entries.isEmpty
                        ? 'Chụp ảnh $label'.trim()
                        : 'Chụp thêm ảnh (${entries.length}/$maxFiles)',
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  onPressed: () => _pickAndUploadPhoto(
                    context,
                    key,
                    watermark ?? label,
                    maxFiles,
                  ),
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color:
                        (isDark ? AppColors.primaryFixedDim : AppColors.primary)
                            .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Đã đủ $maxFiles ảnh tối đa',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (error != null) FormFieldErrorText(error),
      ],
    );
  }

  // ==========================================
  // Ô MA TRẬN TRƯNG BÀY SOS (#24767)
  // ==========================================

  Widget _buildDisplayMatrixField(
    BuildContext context,
    MarketFormBlockEntity block,
    bool isDark,
  ) {
    final code = block.resolved.code;
    final custom = _matrixCustomOf(block);
    final cfg = _matrixOf(block).withCustom(custom);
    return DisplayMatrixFieldWidget(
      fieldCode: code,
      label: block.resolved.label,
      description: block.resolved.description,
      isRequired: _req(block),
      config: cfg,
      counts: DisplayMatrixFieldWidget.countsOf(_answers[code]),
      // Số hiện trạng của điểm bán (ô đích của "Cập nhật hiện trạng điểm bán") — ô chưa sửa hiện số này, Tổng / % SOS tính cả
      // ma trận; câu trả lời chỉ mang ô đã sửa (chốt 06/11/2026).
      hintCounts: _hintCountsOf(block.resolved.configMap),
      custom: custom,
      readOnly: widget.readOnly,
      errorText: _errors[code],
      errorKey: _matrixErrorKeys.putIfAbsent(code, GlobalKey.new),
      onChanged: (counts, invalid) {
        _matrixInvalid[code] = invalid;
        final cur = _answers[code];
        final photos = cur is Map && cur['photos'] is Map
            ? cur['photos'] as Map
            : const {};
        // Xoá hết số, không ảnh, không mục gõ tay ⇒ ô RỖNG (điều kiện hiển thị "có giá trị" và bản nháp đọc đúng).
        _updateValue(
          code,
          displayMatrixValue(
            counts,
            photos,
            _sendCustom(block, _matrixCustomOf(block), counts, photos),
            skus: _rawSkus(code),
          ),
        );
      },
      // Thêm / bỏ mục gõ tay, xoá hàng / cột: ghép lại câu trả lời rồi lọc ảnh theo cấu hình mới. Chế độ xem: không nút thêm/xoá.
      onCustomChanged: widget.readOnly ? null : (c, counts, invalid) {
        _matrixInvalid[code] = invalid;
        // Ảnh của cột vừa gỡ bỏ luôn — thêm lại loại cùng tên không hiện lại ảnh cũ, bản nháp không mang ảnh mồ côi.
        final con = {
          for (final t in _matrixOf(
            block,
          ).withCustom(c.merge(_hintCustomOf(block))).types)
            t.code,
        };
        _photoEntries.removeWhere((k, _) {
          final p = splitMatrixPhotoKey(k);
          return p != null && p.$1 == code && !con.contains(p.$2);
        });
        final cur = _answers[code];
        final photos = cur is Map && cur['photos'] is Map
            ? (Map.of(cur['photos'] as Map)
                ..removeWhere((k, _) => !con.contains('$k')))
            : const {};
        _updateValue(
          code,
          displayMatrixValue(
            counts,
            photos,
            _sendCustom(block, c, counts, photos),
            skus: _rawSkus(code),
          ),
        );
        setState(() => _syncMatrixAnswer(block));
      },
      // Mã SKU hàng của ta của loại (own_skus) — dưới ảnh; điền sẵn mã đang lưu ở hồ sơ (phiếu cập nhật hiện trạng).
      skuSection: (t) => ProductSkuPicker(
        key: ValueKey('matrix_${code}_sku_${t.code}'),
        label:
            'Mã SKU hàng ${DisplayMatrixFieldWidget.ownBrandNames(cfg)} — ${t.name}',
        isRequired: true,
        readOnly: widget.readOnly,
        value: _matrixSkusOf(block)[t.code] ?? const [],
        onChanged: (list) {
          final cur = _answers[code];
          final raw = <String, dynamic>{
            ...?(cur is Map && cur['skus'] is Map
                ? (cur['skus'] as Map).cast<String, dynamic>()
                : null),
          };
          raw[t.code] = list;
          final counts = DisplayMatrixFieldWidget.countsOf(cur);
          final photos = cur is Map && cur['photos'] is Map
              ? cur['photos'] as Map
              : const {};
          _updateValue(
            code,
            displayMatrixValue(
              counts,
              photos,
              _sendCustom(block, _matrixCustomOf(block), counts, photos),
              skus: raw,
            ),
          );
          setState(() {});
        },
      ),
      photoSection: (t) => _buildPhotoPicker(
        context,
        isDark,
        key: matrixPhotoKey(code, t.code),
        label: 'Ảnh ${t.name}',
        // Đóng dấu ảnh theo nhãn ô như mọi ảnh biểu mẫu khác (không theo tên loại).
        watermark: block.resolved.label,
        minFiles: t.effectiveMinPhotos,
        maxFiles: t.maxPhotos.clamp(1, 10),
      ),
    );
  }

  /// Ghép số đếm + ảnh theo loại (+ mục gõ tay) vào câu trả lời của ô ma trận; [validate] ⇒ trả câu lỗi (cùng luật server)
  /// hoặc `null`. Không số, không ảnh, không mục gõ tay ⇒ gỡ câu trả lời (rỗng — luật bắt buộc quyết).
  String? _syncMatrixAnswer(
    MarketFormBlockEntity block, {
    bool validate = false,
  }) {
    final code = block.resolved.code;
    final custom = _matrixCustomOf(block);
    final cfg = _matrixOf(block).withCustom(custom);
    var counts = DisplayMatrixFieldWidget.onlyAsked(
      DisplayMatrixFieldWidget.countsOf(_answers[code]),
      cfg,
    );
    final photos = <String, List<String>>{};
    for (final t in cfg.types) {
      // Loại không chụp ảnh (max 0): ảnh còn sót của bản nháp cũ không gửi — server từ chối "không nhận ảnh".
      if (t.maxPhotos <= 0) continue;
      final list =
          (_photoEntries[matrixPhotoKey(code, t.code)] ??
                  const <FormPhotoEntry>[])
              .map(
                (e) => (e.token != null && e.token!.isNotEmpty)
                    ? e.token!
                    : e.localPath,
              )
              .where((s) => s.isNotEmpty)
              .toList();
      if (list.isNotEmpty) photos[t.code] = list;
    }
    // Ảnh cùng luật ô mã (#26221, 30/11/2026): bật own_skus ⇒ chỉ gửi ảnh loại có hàng của ta theo số HIỆU LỰC (ô trống giữ số hồ
    // sơ) — đúng tập ô ảnh đang hiện; ảnh còn sót của loại đã thôi hàng của ta không gửi.
    if (cfg.ownSkus) {
      final coAnh = DisplayMatrixFieldWidget.ownTypes(
        DisplayMatrixFieldWidget.withHints(
          counts,
          DisplayMatrixFieldWidget.onlyAsked(_hintCountsOf(block.resolved.configMap), cfg),
        ),
        cfg,
      );
      photos.removeWhere((k, _) => !coAnh.contains(k));
    }
    // Mã SKU (own_skus): lúc soạn giữ đúng mã đã CHẠM (chưa chạm = điền sẵn từ hồ sơ khi vẽ); lúc NỘP gửi mã HIỆU LỰC của mọi loại
    // biểu mẫu hỏi (kể cả mã điền sẵn) — server bỏ mã của loại không còn hàng của ta.
    // Phiếu thường: chỉ loại có hàng của ta theo số ĐÃ GÕ (server bỏ mã loại khác ⇒ giá trị chỉ-mã thành rỗng). Phiếu cập nhật hiện
    // trạng: mọi loại đang hỏi — ô trống giữ số hồ sơ, server ghép theo số hiệu lực.
    final capNhat =
        _hintValueOf(block.resolved.configMap) != null ||
        (block.resolved.configMap is Map &&
            '${(block.resolved.configMap as Map)['update_customer_field'] ?? ''}'
                .isNotEmpty);
    final coHangGo = DisplayMatrixFieldWidget.ownTypes(counts, cfg);
    final maHoi = {
      for (final t in cfg.types)
        if (capNhat || coHangGo.contains(t.code)) t.code,
    };
    // Ô chưa nhập gì (không số, không ảnh, chưa chạm ô mã) ⇒ không gửi mã điền sẵn — khỏi mỗi phiếu đẻ một dòng lịch sử SOS.
    final chamMa = _rawSkus(code) != null;
    final skusGui = !cfg.ownSkus
        ? null
        : validate && (counts.isNotEmpty || photos.isNotEmpty || chamMa)
        ? {
            for (final e in _matrixSkusOf(block).entries)
              if (maHoi.contains(e.key)) e.key: e.value,
          }
        : _rawSkus(code);
    final value = displayMatrixValue(
      counts,
      photos,
      _sendCustom(block, custom, counts, photos),
      skus: skusGui,
    );
    if (value == null) {
      _answers.remove(code);
    } else {
      _answers[code] = value;
    }
    if (!validate) return null;

    // Ô BẮT BUỘC, nhân viên không sửa ô nào nhưng bảng đang hiện số hiện trạng ⇒ coi là XÁC NHẬN số đó, gửi cả ma trận đang
    // hiện (chủ hệ thống chốt 06/11/2026). Để riêng ở [_matrixConfirm], chỉ vào câu gửi khi CẢ phiếu hợp lệ: ghi vào
    // [_answers] thì lượt nộp hỏng vì ô khác biến cả ma trận số cũ thành "đã sửa" — sửa thêm một ô là gửi số cũ đè số mới.
    if (_req(block) && counts.isEmpty) {
      counts = DisplayMatrixFieldWidget.onlyAsked(
        _hintCountsOf(block.resolved.configMap),
        cfg,
      );
      if (counts.isNotEmpty) {
        // Xác nhận số hiện trạng ⇒ gửi kèm mã HIỆU LỰC (khoá `skus` luôn có khi bật — server kiểm bắt buộc mã).
        final maXacNhan = cfg.ownSkus
            ? {
                for (final e in _matrixSkusOf(block).entries)
                  if (maHoi.contains(e.key)) e.key: e.value,
              }
            : null;
        _matrixConfirm[code] = displayMatrixValue(
          counts,
          photos,
          _sendCustom(block, custom, counts, photos),
          skus: maXacNhan,
        );
      }
    }

    final label = block.resolved.label.isNotEmpty ? block.resolved.label : code;
    if (_req(block) && counts.isEmpty && photos.isEmpty)
      return '$label không được để trống.';
    if (_matrixInvalid[code] == true)
      return '$label – có ô đếm nhập sai dạng số.';
    final cellErr = DisplayMatrixFieldWidget.countsError(counts, cfg);
    if (cellErr != null) return '$label – $cellErr';
    final anhErr = DisplayMatrixFieldWidget.photosError(counts, photos, cfg);
    if (anhErr != null) return '$label – $anhErr';
    // Số thương hiệu tối thiểu: ô trống giữ số hiện trạng của hồ sơ ⇒ đếm trên số HIỆU LỰC (server bỏ kiểm ô cập nhật hồ sơ).
    // Ô bỏ trống hẳn (không số, không ảnh) không bị đòi — như server; nhưng đã CHẠM ô mã (chỉ sửa mã) thì vẫn kiểm thiếu mã.
    final hieuLuc = DisplayMatrixFieldWidget.withHints(
      counts,
      DisplayMatrixFieldWidget.onlyAsked(
        _hintCountsOf(block.resolved.configMap),
        cfg,
      ),
    );
    if (counts.isEmpty && photos.isEmpty) {
      if (!chamMa) return null;
      final chiMaErr = DisplayMatrixFieldWidget.skusError(
        hieuLuc,
        _matrixSkusOf(block),
        cfg,
      );
      return chiMaErr == null ? null : '$label – $chiMaErr';
    }
    final hieuErr = DisplayMatrixFieldWidget.brandsError(hieuLuc, photos, cfg);
    if (hieuErr != null) return '$label – $hieuErr';
    // Mã SKU hàng của ta: loại có hàng của ta theo số HIỆU LỰC (ô trống giữ số hồ sơ) phải có mã — như ô mã đang hiện.
    final maErr = DisplayMatrixFieldWidget.skusError(
      hieuLuc,
      _matrixSkusOf(block),
      cfg,
    );
    return maErr == null ? null : '$label – $maErr';
  }

  Widget _buildPhotoThumbnail(
    BuildContext context,
    String key,
    FormPhotoEntry entry,
    bool isDark,
  ) {
    final hasLocal =
        entry.localPath.isNotEmpty && File(entry.localPath).existsSync();
    final hasRemote = entry.previewUrl != null && entry.previewUrl!.isNotEmpty;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onTap: () => _showImagePreviewDialog(context, entry),
          child: Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDark
                    ? AppColors.darkOutlineVariant
                    : AppColors.outlineVariant,
              ),
              color: isDark
                  ? AppColors.darkSurface
                  : AppColors.surfaceContainerHigh,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasLocal)
                    Image.file(
                      File(entry.localPath),
                      key: ValueKey(entry.localPath),
                      fit: BoxFit.cover,
                      cacheWidth: 720,
                    )
                  else if (hasRemote)
                    Image.network(
                      entry.fullPreviewUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Center(
                        child: Icon(
                          Icons.broken_image_rounded,
                          color: AppColors.error,
                        ),
                      ),
                      cacheWidth: 720,
                    )
                  else
                    const Center(
                      child: Icon(
                        Icons.photo_rounded,
                        size: 28,
                        color: Colors.grey,
                      ),
                    ),

                  // Trạng thái đang tải lên / xử lý ảnh
                  if (entry.isUploading)
                    Container(
                      color: Colors.black45,
                      child: const Center(
                        child: SizedBox(
                          width: 26,
                          height: 26,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.8,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),

                  // Trạng thái lỗi tải lên
                  if (!entry.isUploading && entry.uploadError != null)
                    Container(
                      color: Colors.black54,
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              color: AppColors.error,
                              size: 22,
                            ),
                            const SizedBox(height: 2),
                            InkWell(
                              onTap: () => _retryUploadPhoto(key, entry),
                              child: const Text(
                                'Thử lại',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  decoration: TextDecoration.underline,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),

        // Nút xoá ảnh
        if (!widget.readOnly)
        Positioned(
          top: -6,
          right: -6,
          child: GestureDetector(
            onTap: () => _removePhoto(key, entry),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: const BoxDecoration(
                color: AppColors.error,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.close_rounded,
                size: 12,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _showImagePreviewDialog(BuildContext context, FormPhotoEntry entry) {
    final hasLocal =
        entry.localPath.isNotEmpty && File(entry.localPath).existsSync();
    final hasRemote = entry.previewUrl != null && entry.previewUrl!.isNotEmpty;

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: InteractiveViewer(
                child: hasLocal
                    ? Image.file(File(entry.localPath), fit: BoxFit.contain)
                    : hasRemote
                    ? Image.network(entry.fullPreviewUrl, fit: BoxFit.contain)
                    : Container(
                        color: Colors.black,
                        height: 200,
                        child: const Center(
                          child: Text(
                            'Không thể tải ảnh',
                            style: TextStyle(color: Colors.white),
                          ),
                        ),
                      ),
              ),
            ),
            IconButton(
              icon: const Icon(
                Icons.cancel_rounded,
                color: Colors.white,
                size: 30,
              ),
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickAndUploadPhoto(
    BuildContext context,
    String code,
    String label,
    int maxFiles,
  ) async {
    final currentEntries = _photoEntries[code] ?? [];
    if (currentEntries.length >= maxFiles) return;

    // Chỉ cho phép chụp ảnh từ Camera
    final hasPermission =
        await CameraPermissionDialog.checkAndRequestPermission(
          context,
          featureName: 'khảo sát thị trường',
          customDescription: 'Ứng dụng cần quyền Camera để chụp ảnh khảo sát trực tiếp tại điểm bán. Vui lòng cấp quyền Máy ảnh trong Cài đặt thiết bị.',
        );
    if (!hasPermission) return;

    try {
      final picker = ImagePicker();
      final photo = await picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 1920,
        maxHeight: 1920,
        imageQuality: 85,
      );
      if (photo == null) return;

      // HIỂN THỊ NGAY LẬP TỨC BOX ẢNH VỚI VÒNG XOAY LOADING TRÊN GIAO DIỆN
      final entry = FormPhotoEntry(localPath: photo.path, isUploading: true);

      setState(() {
        if (!_photoEntries.containsKey(code)) {
          _photoEntries[code] = [];
        }
        _photoEntries[code]!.add(entry);
        _errors.remove(code);
      });

      // Thực hiện đóng dấu toạ độ và tải lên ngầm
      Future<void> Function()? discardRaw;
      try {
        final watermarked = await PhotoWatermarkHelper.addWatermark(
          imageFile: File(photo.path),
          locationName: label,
        );
        entry.localPath = watermarked.path;
        // Ảnh gốc máy ảnh bỏ SAU khi gửi xong (#24407): lúc đó ô ảnh / nháp đã trỏ sang bản gắn watermark từ lâu — xoá
        // ngay là ô đang vẽ (hoặc nháp đang chép) ảnh gốc báo lỗi. Không chặn bước gửi (app ở nền không có khung hình).
        discardRaw = () => PhotoTempFiles.deleteUnlessSame(File(photo.path), watermarked);

        if (widget.onUploadPhoto != null) {
          final result = await widget.onUploadPhoto!(watermarked);
          if (mounted) {
            setState(() {
              entry.token = result.token;
              entry.previewUrl = result.url;
              entry.isUploading = false;
              entry.uploadError = null;
              _updateAnswersForImageField(code);
            });
          }
        } else {
          if (mounted) {
            setState(() {
              entry.isUploading = false;
              _updateAnswersForImageField(code);
            });
          }
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            entry.isUploading = false;
            entry.uploadError = e.toString().replaceAll('AppException: ', '');
            _updateAnswersForImageField(code);
          });
        }
      } finally {
        await discardRaw?.call();
      }
    } catch (e) {
      debugPrint('[MarketFormRenderer] Lỗi chụp ảnh: $e');
    }
  }

  Future<void> _retryUploadPhoto(String code, FormPhotoEntry entry) async {
    if (widget.onUploadPhoto == null || entry.localPath.isEmpty) return;

    setState(() {
      entry.isUploading = true;
      entry.uploadError = null;
    });

    try {
      final result = await widget.onUploadPhoto!(File(entry.localPath));
      if (mounted) {
        setState(() {
          entry.token = result.token;
          entry.previewUrl = result.url;
          entry.isUploading = false;
          entry.uploadError = null;
          _updateAnswersForImageField(code);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          entry.isUploading = false;
          entry.uploadError = e.toString().replaceAll('AppException: ', '');
          _updateAnswersForImageField(code);
        });
      }
    }
  }

  void _removePhoto(String code, FormPhotoEntry entry) {
    setState(() {
      _photoEntries[code]?.remove(entry);
      if (_photoEntries[code]?.isEmpty ?? false) {
        _photoEntries.remove(code);
      }
      _updateAnswersForImageField(code);
    });
  }

  void _updateAnswersForImageField(String code) {
    // Ảnh của một loại trong ô ma trận: ghép lại câu trả lời của CẢ ô.
    final matrix = splitMatrixPhotoKey(code);
    if (matrix != null) {
      final block = widget.blocks
          .where((b) => b.resolved.code == matrix.$1)
          .firstOrNull;
      if (block != null) {
        _errors.remove(matrix.$1);
        _syncMatrixAnswer(block);
      }
      // Ảnh đổi ⇒ điều kiện hiển thị / bắt buộc theo ô ảnh tính lại NGAY (nơi gọi đều trong `setState`).
      _recomputeVisibility();
      widget.onChanged?.call(_answers);
      return;
    }
    final entries = _photoEntries[code] ?? [];
    if (entries.isNotEmpty) {
      _answers[code] = entries
          .map(
            (e) => (e.token != null && e.token!.isNotEmpty)
                ? e.token!
                : e.localPath,
          )
          .where((s) => s.isNotEmpty)
          .toList();
    } else {
      _answers.remove(code);
    }
    _recomputeVisibility();
    widget.onChanged?.call(_answers);
  }

  // ==========================================
  // HELPER WIDGETS
  // ==========================================

  Widget _buildLabel(MarketFormBlockEntity block, bool isDark) =>
      FormFieldLabel(
        label: block.resolved.label,
        isRequired: _req(block),
        description: block.resolved.description,
      );
}
