#!/usr/bin/env bash
# Dựng lại assets/animations/animation_new_year/ani_lunar.webp từ ani_lunar.json (chạy ở gốc dms-app; cần ffmpeg có libwebp).
# Trang chủ dùng ảnh động dựng sẵn thay Lottie: Lottie vẽ lại ~250 nét + ~100 dải màu mỗi khung, làm giật khi cuộn (28/12/2026).
set -euo pipefail
tmp=$(mktemp -d); trap 'rm -r "$tmp"' EXIT
flutter test --no-pub --dart-define=OUT="$tmp" tool/festive/render_frames_test.dart
ffmpeg -loglevel error -y -framerate 20 -i "$tmp/%03d.png" -c:v libwebp_anim -pix_fmt yuva420p -quality 82 -compression_level 6 -loop 0 \
  assets/animations/animation_new_year/ani_lunar.webp
