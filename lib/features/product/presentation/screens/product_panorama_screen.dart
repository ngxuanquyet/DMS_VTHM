import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:panorama_viewer/panorama_viewer.dart';

import '../../../../core/localization/app_strings.dart';
import '../../../../core/localization/language_provider.dart';
import '../../domain/entities/product_entities.dart';
import '../product_strings.dart';
import '../widgets/product_common.dart';
import '../widgets/product_share_button.dart';

/// Mở trình xem ảnh 360° toàn màn cho một ảnh panorama ([ProductAsset.isPanorama]).
Future<void> openProductPanorama(BuildContext context, {required ProductAsset asset, required String shareBaseName}) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => ProductPanoramaScreen(asset: asset, shareBaseName: shareBaseName),
    ),
  );
}

/// Trình xem 360° (#26976): kéo để xoay, chụm hai ngón để phóng, nghiêng điện thoại nhìn quanh (nút bật/tắt), chia sẻ bản
/// PHẲNG (`large_url`) như ảnh thường. Ảnh equirectangular (`view_url`, vài MB) CHỈ tải khi mở màn này.
class ProductPanoramaScreen extends ConsumerStatefulWidget {
  final ProductAsset asset;
  final String shareBaseName;

  /// Dựng ImageProvider từ URL — mặc định ảnh mạng; test thay bằng ảnh trong bộ nhớ.
  final ImageProvider Function(String url) imageFor;

  const ProductPanoramaScreen({
    super.key,
    required this.asset,
    required this.shareBaseName,
    this.imageFor = _networkImage,
  });

  static ImageProvider _networkImage(String url) => NetworkImage(url);

  @override
  ConsumerState<ProductPanoramaScreen> createState() => _ProductPanoramaScreenState();
}

enum _LoadState { loading, ready, expired, failed }

class _ProductPanoramaScreenState extends ConsumerState<ProductPanoramaScreen> {
  ImageProvider? _image;
  _LoadState _state = _LoadState.loading;
  bool _started = false;

  /// Giữ ảnh đã tải trong bộ nhớ tới khi đóng màn (ImageCache có thể đẩy ảnh lớn ra giữa chừng) + nghe lỗi về sau.
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageStreamCompleterHandle? _keepAlive;

  /// Mặc định TẮT: cầm máy nằm ngang trên bàn (đưa khách xem) mà bật cảm biến thì khung nhìn chúi xuống sàn.
  bool _sensor = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load();
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  /// Thả giữ + bỏ ảnh 4096×2048 (~32 MB giải nén) khỏi ImageCache — mở nhiều ảnh không dồn bộ nhớ.
  void _release() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _keepAlive?.dispose();
    _stream = null;
    _listener = null;
    _keepAlive = null;
    _image?.evict();
  }

  _LoadState _stateOf(Object error) {
    final code = error is NetworkImageLoadException ? error.statusCode : null;
    return isExpiredImageLinkStatus(code) ? _LoadState.expired : _LoadState.failed;
  }

  Future<void> _load() async {
    _release();
    final url = productImageUrl(widget.asset.viewUrl);
    if (url == null) {
      setState(() => _state = _LoadState.failed);
      return;
    }
    final image = widget.imageFor(url);
    _image = image;
    setState(() => _state = _LoadState.loading);
    Object? error;
    // Tải trước vào ImageCache (có lỗi ⇒ biết mã HTTP); PanoramaViewer sau đó lấy lại đúng provider này từ bộ đệm.
    await precacheImage(image, context, onError: (e, _) => error = e);
    if (!mounted || _image != image) return;
    final err = error;
    if (err != null) {
      setState(() => _state = _stateOf(err));
      return;
    }
    // cùng cấu hình PanoramaViewer resolve ⇒ chung một completer trong ImageCache
    final stream = image.resolve(const ImageConfiguration());
    final listener = ImageStreamListener((_, __) {}, onError: (e, _) {
      if (mounted) setState(() => _state = _stateOf(e));
    });
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
    _keepAlive = stream.completer?.keepAlive();
    setState(() => _state = _LoadState.ready);
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(stringsProvider);
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Colors.black,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_state == _LoadState.ready)
              PanoramaViewer(
                // Dựng lại khi bật/tắt cảm biến: gói chỉ khởi động vòng cập nhật khung nhìn ở initState (sensorControl khác
                // none) — đổi sensorControl lúc đang chạy thì góc nhìn đứng hình.
                key: ValueKey(_sensor),
                sensorControl: _sensor ? SensorControl.orientation : SensorControl.none,
                minZoom: 1,
                maxZoom: 5,
                child: Image(image: _image!),
              )
            else
              Center(child: _status(strings)),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                padding: EdgeInsets.only(top: top + 4, left: 4, right: 4, bottom: 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: strings.close,
                      icon: const Icon(Icons.close_rounded, color: Colors.white, size: 26),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    Expanded(
                      child: Text(
                        [widget.shareBaseName, widget.asset.kindName].whereType<String>().join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (_state == _LoadState.ready)
                      IconButton(
                        tooltip: _sensor ? strings.productPanoramaSensorOff : strings.productPanoramaSensorOn,
                        onPressed: () => setState(() => _sensor = !_sensor),
                        icon: Icon(
                          _sensor ? Icons.screen_rotation_rounded : Icons.screen_lock_rotation_rounded,
                          color: _sensor ? const Color(0xFF10B981) : Colors.white,
                        ),
                      ),
                    ProductShareButton(url: productImageUrl(widget.asset.imageUrl), fileBaseName: widget.shareBaseName),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _status(AppStrings strings) {
    switch (_state) {
      case _LoadState.loading:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.white70),
            const SizedBox(height: 12),
            Text(strings.productPanoramaLoading, style: const TextStyle(color: Colors.white70)),
          ],
        );
      case _LoadState.expired:
      case _LoadState.failed:
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 56),
              const SizedBox(height: 12),
              Text(
                _state == _LoadState.expired ? strings.productPanoramaExpired : strings.productPanoramaFailed,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 15),
              ),
              // Lỗi tạm (mạng) ⇒ thử lại tại chỗ; link hết hạn thì thử lại vô ích (phải kéo tải lại chi tiết lấy link mới).
              if (_state == _LoadState.failed)
                TextButton(
                  onPressed: _load,
                  child: Text(strings.retry, style: const TextStyle(color: Color(0xFF10B981))),
                ),
            ],
          ),
        );
      case _LoadState.ready:
        return const SizedBox.shrink();
    }
  }
}
