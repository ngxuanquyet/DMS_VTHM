import 'dart:isolate';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../errors/app_exceptions.dart';
import '../network/api_client.dart';
import '../utils/string_utils.dart';
import 'erp_link_request_service.dart' show isSalesCustomerCode;

/// Một khách ERP trong danh mục tải về máy (`GET /crm/customer-erp-link-requests/catalog`, #24327). Không có SĐT/MST.
class ErpCatalogItem {
  /// Mã để NỐI: mã khách hàng One `KH…` (#26264). Từ bản 22 (#26369) dòng không có mã khách One bị bỏ — không còn nối theo mã ERP
  /// (bản lưu máy đời cũ mang mã ERP tự rơi, lượt tải lại kế tiếp thay bản mới).
  final String code;

  /// Mã ERP của khách (chỉ khi [code] là mã khách One và khách có mã) — để tìm + hiển thị.
  final String? erpCode;
  final String name;
  final String? shortName;
  final String? address;

  /// Kênh bán hàng Bravo (`sales_channel.id`) — chỉ khách thuộc [ErpCatalog.channels] mới nối được.
  final int? channelId;
  final String? channelName;

  /// Chuỗi đã bỏ dấu + chữ thường để tìm (tên · mã · tên viết tắt · địa chỉ).
  final String _haystack;

  ErpCatalogItem({
    required this.code,
    required this.name,
    this.shortName,
    this.address,
    this.channelId,
    this.channelName,
    this.erpCode,
  }) : _haystack = StringUtils.toUnaccentedLower([name, code, erpCode ?? '', shortName ?? '', address ?? ''].join(' '));

  /// Đọc cả HAI dạng: dạng server (`code` = mã ERP, `sales_customer_code` = mã khách One — #26264; khách tiềm năng chỉ có
  /// `sales_customer_code`) và dạng lưu máy ([toJson]: `code` = mã để nối, `erp_code`). Mã để nối không phải mã khách One ⇒ rỗng
  /// (dòng bị [ErpCatalog.fromJson] bỏ).
  factory ErpCatalogItem.fromJson(Map<String, dynamic> json) {
    final kh = json['sales_customer_code']?.toString();
    final coMaKhach = kh != null && kh.isNotEmpty;
    final erp = coMaKhach ? json['code']?.toString() : json['erp_code']?.toString();
    final luuMay = json['code']?.toString() ?? '';
    return ErpCatalogItem(
        code: coMaKhach ? kh : (isSalesCustomerCode(luuMay) ? luuMay : ''),
        erpCode: (erp != null && erp.isNotEmpty) ? erp : null,
        name: json['name']?.toString() ?? '',
        shortName: json['short_name']?.toString(),
        address: json['address']?.toString(),
        channelId: (json['channel_id'] as num?)?.toInt(),
        channelName: json['channel_name']?.toString(),
      );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'erp_code': erpCode,
        'name': name,
        'short_name': shortName,
        'address': address,
        'channel_id': channelId,
        'channel_name': channelName,
      };
}

/// Danh mục khách ERP + bộ kênh được nối ([channels]; rỗng = mọi kênh). Bản lưu máy đời cũ (khoá `roles`, trước khi bỏ vai
/// 05/11/2026) không có `channels` ⇒ coi như mọi kênh, lượt tải lại kế tiếp thay bản mới.
class ErpCatalog {
  final List<int> channels;
  final List<ErpCatalogItem> items;
  final Map<String, ErpCatalogItem> _byCode;

  ErpCatalog({required this.channels, required this.items}) : _byCode = {for (final i in items) i.code: i};

  factory ErpCatalog.fromJson(Map<String, dynamic> data) => ErpCatalog(
        channels: data['channels'] is List
            ? (data['channels'] as List).map((e) => int.tryParse(e.toString())).whereType<int>().toList()
            : const [],
        items: [
          for (final key in const ['items', 'prospects'])
            if (data[key] is List)
              ...(data[key] as List)
                  .whereType<Map>()
                  .map((e) => ErpCatalogItem.fromJson(Map<String, dynamic>.from(e)))
                  .where((i) => i.code.isNotEmpty),
        ],
      );

  ErpCatalogItem? byCode(String code) => _byCode[code];

  /// Khách thuộc kênh [channelId] có được nối không — [channels] rỗng ⇒ mọi kênh; có danh sách mà khách không rõ kênh ⇒ không.
  bool allowsChannel(int? channelId) => channels.isEmpty || (channelId != null && channels.contains(channelId));

  /// Từ chung của tên cửa hàng/pháp nhân — không dùng để so khi gợi ý theo tên (mọi khách đều có "cửa hàng", "công ty").
  static const Set<String> _tuChung = {
    'cua', 'hang', 'ch', 'cong', 'ty', 'cty', 'tnhh', 'mtv', 'tm', 'dv', 'sx', 'xd', 'va', 'thuong', 'mai', 'dich', 'vu',
    'san', 'xuat', 'dai', 'ly', 'npp', 'nha', 'phan', 'phoi', 'shop', 'vlxd', 'vat', 'lieu', 'xay', 'dung', 'co',
  };

  /// Gợi ý theo TÊN điểm bán ngay trên máy — dự phòng khi máy chủ không gợi ý được (mất mạng, quá hạn): khách có tên chứa
  /// nhiều từ "riêng" (bỏ [_tuChung]) của tên điểm bán nhất, chỉ trong kênh được nối; phải khớp ≥ một nửa số từ riêng. Tên toàn từ chung ⇒ rỗng.
  List<ErpCatalogItem> suggestByName(String? storeName, {int limit = 8}) {
    final tu = StringUtils.toUnaccentedLower(storeName ?? '')
        .split(RegExp(r'[^a-z0-9]+'))
        .where((w) => w.length >= 2 && !_tuChung.contains(w))
        .toSet();
    if (tu.isEmpty) return const [];
    final can = (tu.length / 2).ceil();
    final diem = <ErpCatalogItem, int>{};
    for (final i in items) {
      if (!allowsChannel(i.channelId)) continue;
      final ten = StringUtils.toUnaccentedLower(i.name).split(RegExp(r'[^a-z0-9]+')).toSet();
      final khop = tu.where(ten.contains).length;
      if (khop >= can) diem[i] = khop;
    }
    final kq = diem.keys.toList()
      ..sort((a, b) {
        final d = diem[b]!.compareTo(diem[a]!);
        return d != 0 ? d : a.name.compareTo(b.name);
      });
    return kq.take(limit).toList();
  }

  /// Tìm trên máy theo tên/mã/tên viết tắt/địa chỉ (chỉ khách thuộc kênh được nối), gõ không dấu được; từ 2 ký tự; khớp đầu
  /// tên/mã xếp trước.
  List<ErpCatalogItem> search(String query, {int limit = 30}) {
    final q = StringUtils.toUnaccentedLower(query).trim();
    if (q.length < 2) return const [];
    final words = q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final hits = items.where((i) => allowsChannel(i.channelId) && words.every(i._haystack.contains)).toList();
    int rank(ErpCatalogItem i) {
      if (i.code.toLowerCase() == q) return 0;
      if (i.code.toLowerCase().startsWith(q) || StringUtils.toUnaccentedLower(i.name).startsWith(q)) return 1;
      return StringUtils.toUnaccentedLower(i.name).contains(q) ? 2 : 3;
    }

    hits.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.compareTo(b.name);
    });
    return hits.take(limit).toList();
  }
}

final erpCatalogServiceProvider = Provider<ErpCatalogService>((ref) {
  return ErpCatalogService(ref.watch(apiClientProvider));
});

/// Danh mục khách ERP cho bước nối điểm bán — CHẠY ĐƯỢC KHI MẤT MẠNG (chủ hệ thống chốt 27/10/2026, #24327).
///
/// Cùng khuôn với `GeoCatalogService`: bộ nhớ → tệp trong thư mục tài liệu của app → server (khi tới hạn hỏi lại). Lỗi mạng
/// KHÔNG ném — trả bản đang có; chưa từng tải ⇒ `null` (bước nối chỉ còn ô "Chưa xác định NPP").
class ErpCatalogService {
  final ApiClient _apiClient;

  ErpCatalogService(this._apiClient);

  static ErpCatalog? _memory;
  static Future<ErpCatalog?>? _loading;
  static DateTime? _checkedAt;

  /// Lượt tải gần nhất bị máy chủ từ chối 403 (tài khoản không có quyền xem danh mục — vd không có mã NV, #26220). Khung chọn đọc cờ
  /// này để báo «không có quyền» thay vì «cần mạng»; tải được lần sau thì tự gỡ.
  static bool forbidden = false;

  /// Hỏi lại server sau 1 giờ — admin đổi kênh được nối hoặc Bravo thêm khách thì app thấy trong ngày.
  static const _recheckAfter = Duration(hours: 1);

  static const _fileName = 'erp_catalog.json';

  /// Bản đang nhớ trong tiến trình (không chờ mạng / tệp) — `null` khi chưa nạp lần nào.
  static ErpCatalog? get memory => _memory;

  /// Thời hạn làm MỚI khi máy đã có bản lưu — bấm Lưu không treo theo mạng yếu; quá hạn thì dùng bản đã lưu.
  static const _refreshTimeout = Duration(seconds: 6);

  /// Thời hạn tải LẦN ĐẦU (chưa có bản lưu, ~800 KB) — đủ cho mạng 3G; hỏng thì lần Lưu sau thử lại ngay.
  static const _firstTimeout = Duration(seconds: 25);

  /// Nạp danh mục: bộ nhớ → tệp → server (chỉ khi [online] và tới hạn, hoặc [force]). Không ném lỗi.
  Future<ErpCatalog?> load({required bool online, bool force = false}) {
    return _loading ??= _load(online, force).whenComplete(() => _loading = null);
  }

  Future<ErpCatalog?> _load(bool online, bool force) async {
    _memory ??= await _readFile();
    final due = _checkedAt == null || DateTime.now().difference(_checkedAt!) > _recheckAfter;
    if (!online || (_memory != null && !force && !due)) return _memory;

    // Đã có bản lưu ⇒ đóng dấu TRƯỚC khi gọi: lượt lỗi/quá hạn cũng lùi một giờ, không để mỗi lần bấm Lưu lại chờ mạng.
    // Chưa có ⇒ chỉ đóng dấu khi tải xong (bên dưới), lần sau thử lại ngay.
    final coBanLuu = _memory != null;
    if (coBanLuu) _checkedAt = DateTime.now();
    try {
      final response = await _apiClient
          .get('/dms/outlet-erp-link-requests/catalog')
          .timeout(coBanLuu ? _refreshTimeout : _firstTimeout);
      final data = response is Map ? response['data'] : null;
      if (data is Map) {
        _checkedAt = DateTime.now();
        _memory = ErpCatalog.fromJson(Map<String, dynamic>.from(data));
        await _writeFile(_memory!);
      }
    } catch (e) {
      // Mất mạng / server lỗi: dùng bản đã lưu. 403 «không có quyền» ghi cờ riêng cho khung chọn.
      forbidden = isPermissionDenied(e);
      return _memory;
    }
    forbidden = false;
    return _memory;
  }

  /// Làm mới NGẦM (không chờ): nút "Đồng bộ" và lúc vào app ([minAge] = `null` ⇒ luôn tải lại); quay lại app từ nền chỉ tải
  /// lại khi lần tải gần nhất đã cũ hơn [minAge] — tránh tải lại danh mục mỗi lần chuyển qua lại giữa các app.
  void refreshInBackground({required bool online, Duration? minAge}) {
    if (!online) return;
    final cu = minAge == null || _checkedAt == null || DateTime.now().difference(_checkedAt!) > minAge;
    if (!cu) return;
    // Đang có lượt tải (vd khung chọn vừa mở) ⇒ `load()` sẽ trả lại CHÍNH lượt đó và bỏ `force` — chờ nó xong rồi tải lại.
    final dangChay = _loading;
    unawaited(dangChay == null
        ? load(online: true, force: true)
        : dangChay.whenComplete(() => load(online: true, force: true)));
  }

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<ErpCatalog?> _readFile() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final text = await f.readAsString();
      // Giải mã + dựng danh mục trong isolate riêng — không khựng luồng giao diện khi mở biểu mẫu.
      return await Isolate.run(() {
        final raw = jsonDecode(text);
        return raw is Map ? ErpCatalog.fromJson(Map<String, dynamic>.from(raw)) : null;
      });
    } catch (_) {
      return null; // tệp hỏng ⇒ coi như chưa có
    }
  }

  Future<void> _writeFile(ErpCatalog catalog) async {
    try {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      final payload = {
        'channels': catalog.channels,
        'items': catalog.items.map((i) => i.toJson()).toList(),
      };
      await tmp.writeAsString(await Isolate.run(() => jsonEncode(payload)));
      await tmp.rename(f.path);
    } catch (_) {
      // Không ghi được — lần sau tải lại.
    }
  }
}
