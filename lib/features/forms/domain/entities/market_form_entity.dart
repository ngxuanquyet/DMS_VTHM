import 'dart:convert';

import '../../../../core/dynamic_form/choice_other.dart';
import '../../../../core/dynamic_form/formula_evaluator.dart';
import '../../../../core/dynamic_form/repeat_group.dart';
import '../../../../core/dynamic_form/list_field.dart';

/// Entity cấu hình biểu mẫu thị trường
class MarketFormConfigEntity {
  final int configId;
  final int formId;
  final String code;
  final String name;
  /// Mô tả biểu mẫu soạn ở Thư viện biểu mẫu (`fld_form.description`); `null`/rỗng = không có.
  final String? description;
  final String kind; // 'survey' | 'collect'
  final bool isRequired;
  final int sortOrder;
  final MarketFormSchemaEntity schema;
  final String visitScope; // 'all' | 'first' | 'repeat' (§1 SPEC-2026-10-18)

  /// Mốc tải bản biểu mẫu này CÓ CHỮ KÝ của server (`schema_token`) — gửi kèm phiếu: phiếu ngoại tuyến theo bản cũ được kiểm
  /// theo bản lúc điền (#25869). `null` = server cũ.
  final String? schemaToken;

  /// Điền sẵn ngược từ thực thể đích (`prefill` của `/dms/forms/available`, #26436): mã ô → giá trị hiện tại của điểm bán đang
  /// đứng (vd NPP đang nối). Màn điền đặt làm giá trị ban đầu (DƯỚI nháp) và gửi lại phần đã hiện làm `target_base`.
  final Map<String, dynamic> prefill;

  /// Hiện thành ô ở Trang chủ (`home_shortcut`, #27819).
  final bool homeShortcut;

  /// Mã biểu tượng của ô Trang chủ (`home_icon`).
  final String homeIcon;

  final String? _homeTitle;

  const MarketFormConfigEntity({
    required this.configId,
    required this.formId,
    required this.code,
    required this.name,
    this.description,
    required this.kind,
    required this.isRequired,
    required this.sortOrder,
    required this.schema,
    this.visitScope = 'all',
    this.schemaToken,
    this.prefill = const {},
    this.homeShortcut = false,
    this.homeIcon = 'clipboard',
    String? homeTitle,
  }) : _homeTitle = homeTitle;

  /// Tên trên ô Trang chủ; máy chủ không gửi thì lấy tên biểu mẫu.
  String get homeTitle {
    final t = _homeTitle?.trim() ?? '';
    return t.isEmpty ? name : t;
  }

  /// Mô tả đã cắt khoảng trắng; `null` khi không có gì để hiện.
  String? get descriptionText {
    final d = description?.trim();
    return (d == null || d.isEmpty) ? null : d;
  }

  bool get isSurvey => kind == 'survey';
  bool get isCollect => kind == 'collect';
  bool get isScopeFirst => visitScope == 'first';
  bool get isScopeRepeat => visitScope == 'repeat';
  bool get isScopeAll => visitScope == 'all';
}

/// Entity schema chứa danh sách blocks
class MarketFormSchemaEntity {
  final List<MarketFormBlockEntity> blocks;

  const MarketFormSchemaEntity({
    required this.blocks,
  });
}

/// Entity block
class MarketFormBlockEntity {
  final String ref;
  final String type;
  final bool required;
  final int colSpan;
  final dynamic showIf;
  /// Bắt buộc THEO ĐIỀU KIỆN (`required_if`, #25067) — ô vẫn hiện, chỉ đòi điền khi cây đúng; `null` = không.
  final dynamic requiredIf;
  /// «Ẩn trên app (vẫn gửi dữ liệu)» (`hidden_on_app`, chốt 20/11/2026): KHÔNG vẽ ô nhưng vẫn gửi giá trị tự điền (mặc định theo
  /// phòng, công thức, điểm bán / tuyến của lượt) — renderer giữ widget sống ngoài màn hình để nó vẫn tự điền.
  final bool hiddenOnApp;
  final MarketFormResolvedEntity resolved;

  const MarketFormBlockEntity({
    required this.ref,
    required this.type,
    required this.required,
    this.colSpan = 12,
    this.showIf,
    this.requiredIf,
    this.hiddenOnApp = false,
    required this.resolved,
  });

  bool get isPresentation =>
      resolved.inputType == 'heading' ||
      resolved.inputType == 'divider' ||
      resolved.inputType == 'note';

  bool get isImage => resolved.isImage;
  bool get isLocation => resolved.isLocation;
  int get maxFiles => resolved.maxFiles;
}

/// Entity trường nhập liệu đã giải mã
class MarketFormResolvedEntity {
  final String code;
  final String label;
  final String inputType;
  final dynamic config;
  final String? description;
  final List<MarketFormOptionEntity> options;
  final MarketFormValidationEntity? validation;
  final int maxFiles; // Số lượng ảnh tối đa của ô (mặc định 10 theo config hệ thống, kẹp trần 10 theo §1)
  /// Số ảnh tối thiểu (`config.min_files`, 0 = không đòi) — như server: chỉ áp khi ô ĐÃ có ảnh; ô trống do `required` quyết.
  final int minFiles;

  /// NHÓM TRƯỜNG LẶP (`inputType = group_table`): ô con dạng `{ref, required, resolved}`; rỗng với ô khác.
  final List<dynamic> groupItems;

  const MarketFormResolvedEntity({
    required this.code,
    required this.label,
    required this.inputType,
    this.config,
    this.description,
    this.options = const [],
    this.validation,
    this.maxFiles = 10,
    this.minFiles = 0,
    this.groupItems = const [],
  });

  bool get isRepeatGroup => inputType.toLowerCase() == 'group_table';

  /// Đặc tả nhóm trường lặp (số dòng ở `config.min_rows`/`max_rows`, ô con ở [groupItems]).
  RepeatGroupSpec get repeatGroup => RepeatGroupSpec.fromEngineItems(groupItems, _configMap);

  bool get isImage => inputType.toLowerCase() == 'image';
  bool get isLocation => inputType.toLowerCase() == 'location';

  /// Ô lưu DANH SÁCH giá trị — điều kiện hiển thị đọc nó như danh sách (#24038, cùng luật server `listFieldCodes`).
  bool get isListValued {
    final c = _configMap;
    final hasOptions = options.isNotEmpty || phpNotEmpty(c?['options']) || phpNotEmpty(c?['catalog']);
    return isListFieldType(inputType.toLowerCase(), hasOptions: hasOptions, multiple: phpNotEmpty(c?['multiple']));
  }

  /// Ô CÔNG THỨC (`input_type = formula`): cấu hình `config.formula` / `format` / `decimals` / `blank_if_missing`;
  /// `null` = ô khác hoặc thiếu biểu thức.
  FormulaConfig? get formula {
    if (inputType.toLowerCase() != 'formula') return null;
    return FormulaConfig.fromMap(_configMap, exprKey: 'formula', blankKey: 'blank_if_missing');
  }

  /// Ô chọn (select / radio / multiselect / checkbox có lựa chọn) cho nhập «Khác…» (`config.allow_other`) — xem
  /// [ChoiceOther].
  bool get allowOther => options.isNotEmpty && ChoiceOther.enabledIn({'config': _configMap});

  /// `config` dạng Map (server có thể gửi chuỗi JSON); `null` nếu không đọc được.
  Map? get configMap => _configMap;

  Map? get _configMap {
    var cfg = config;
    if (cfg is String && cfg.trim().startsWith('{')) {
      try {
        cfg = jsonDecode(cfg);
      } catch (_) {
        return null;
      }
    }
    return cfg is Map ? cfg : null;
  }
}

/// Lựa chọn cho ô select, multiselect, radio, checkbox
class MarketFormOptionEntity {
  final String value;
  final String label;

  const MarketFormOptionEntity({
    required this.value,
    required this.label,
  });
}

/// Điều kiện ràng buộc validation
class MarketFormValidationEntity {
  final num? min;
  final num? max;
  final int? minLength;
  final int? maxLength;

  const MarketFormValidationEntity({
    this.min,
    this.max,
    this.minLength,
    this.maxLength,
  });
}
