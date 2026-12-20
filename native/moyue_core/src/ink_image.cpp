#include "moyue_core.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>

namespace {
// 亮度和对比度用 double 计算，写入行缓冲时才转成 float，保持原来的舍入顺序。
double boostedLuma(const uint8_t* rgb, bool dark) {
  const double raw = (rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722) / 255.0;
  const double centered = 2.0 * raw - 1.0;
  double value = raw + 0.14 * (raw - 0.5) * (1.0 - centered * centered);
  value = std::clamp(value, 0.0, 1.0);
  if (dark) value = 1.0 - value;
  return value * 255.0;
}
}  // namespace

int moyue_ink_quantize(uint8_t* pixels, uint32_t width, uint32_t height,
                       const uint32_t* ramp, uint8_t dark) {
  if (!pixels || !ramp || !width || !height) return MOYUE_INVALID;
  if (width > SIZE_MAX / height / 4 || size_t{width} > SIZE_MAX / sizeof(float) / 2)
    return MOYUE_TOO_LARGE;

  // 误差只传播到本行和下一行，两行交替使用即可。
  auto* rows = static_cast<float*>(std::malloc(2 * sizeof(float) * width));
  if (!rows) return MOYUE_NO_MEMORY;
  float* current = rows;
  float* next = rows + width;
  const size_t stride = size_t{width} * 4;
  for (size_t x = 0; x < width; ++x)
    current[x] = static_cast<float>(boostedLuma(pixels + x * 4, dark));

  constexpr double step = 255.0 / 15.0;
  for (uint32_t y = 0; y < height; ++y) {
    auto* row = pixels + y * stride;
    const bool hasNext = y + 1 < height;
    if (hasNext) {
      for (size_t x = 0; x < width; ++x)
        next[x] = static_cast<float>(boostedLuma(row + stride + x * 4, dark));
    }

    for (size_t x = 0; x < width; ++x) {
      const double value = std::clamp<double>(current[x], 0.0, 255.0);
      const int level = static_cast<int>(std::round(value / step));
      const double error = value - level * step;

      // Floyd–Steinberg 扩散顺序为右、左下、下、右下。每次相加后写回单精度。
      if (x + 1 < width) current[x + 1] += error * (7.0 / 16.0);
      if (hasNext) {
        if (x > 0) next[x - 1] += error * (3.0 / 16.0);
        next[x] += error * (5.0 / 16.0);
        if (x + 1 < width) next[x + 1] += error * (1.0 / 16.0);
      }

      // 均匀灰阶仅用于计算误差，最终颜色取自主题色表，原透明度不变。
      const uint32_t color = ramp[level];
      auto* pixel = row + x * 4;
      pixel[0] = static_cast<uint8_t>(color >> 16);
      pixel[1] = static_cast<uint8_t>(color >> 8);
      pixel[2] = static_cast<uint8_t>(color);
    }
    std::swap(current, next);
  }
  std::free(rows);
  return MOYUE_OK;
}
