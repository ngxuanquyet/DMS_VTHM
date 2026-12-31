#!/usr/bin/env bash
# Dựng lại ảnh động cành đào / cành mai ở trang chủ từ ani_lunar.json và Thần Tài ló đầu ở nút menu nổi từ than_tai_lo_dau.json (chạy ở gốc dms-app; cần ffmpeg có libwebp, Pillow, numpy).
# Trang chủ dùng ảnh động dựng sẵn thay Lottie: Lottie vẽ lại ~250 nét + ~100 dải màu mỗi khung, làm giật khi cuộn (28/12/2026).
set -euo pipefail
tmp=$(mktemp -d); trap 'rm -r "$tmp"' EXIT
mkdir "$tmp/dao" "$tmp/mai" "$tmp/tai"
flutter test --no-pub --dart-define=OUT="$tmp/dao" tool/festive/render_frames_test.dart
# 92 dp × 3; vòng 6 giây × 20 khung/giây
flutter test --no-pub --dart-define=OUT="$tmp/tai" --dart-define=SRC=than_tai_lo_dau.json --dart-define=SIZE=276 --dart-define=FRAMES=120 \
  tool/festive/render_frames_test.dart
python3 tool/festive/recolor_mai.py "$tmp/dao" "$tmp/mai"
webp() {
  ffmpeg -loglevel error -y -framerate 20 -i "$tmp/$1/%03d.png" -c:v libwebp_anim -pix_fmt yuva420p -quality 82 -compression_level 6 -loop 0 \
    "assets/animations/animation_new_year/$2.webp"
}
webp dao ani_lunar & webp mai ani_lunar_mai & webp tai than_tai_lo_dau & wait
# Ảnh tĩnh khi hết lượt động
ffmpeg -loglevel error -y -i "$tmp/tai/000.png" -c:v libwebp -pix_fmt yuva420p -quality 90 assets/animations/animation_new_year/than_tai_lo_dau_tinh.webp
