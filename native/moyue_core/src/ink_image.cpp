#include "moyue_core.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>

/* 匿名命名空间内的亮度换算只供本文件使用。 */
namespace
{
    /**
     * @brief 按 RGB 权重计算亮度，并通过 S 曲线增强中间调对比度。
     * @param rgb  当前像素的前三个颜色分量。
     * @param dark 是否在增强对比度后反转亮度。
     * @return 范围为 0 到 255 的亮度值，写入行缓冲时才转为单精度。
     */
    double boostedLuma(const uint8_t* rgb, bool dark)
    {
        const double raw = (rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722) / 255.0;
        const double centered = 2.0 * raw - 1.0;
        double value = raw + 0.14 * (raw - 0.5) * (1.0 - centered * centered);
        value = std::clamp(value, 0.0, 1.0);

        /* 深色主题反转亮度，扩散方向和权重保持不变。 */
        if (dark)
        {
            value = 1.0 - value;
        }
        return value * 255.0;
    }
} // 匿名命名空间结束

/**
 * @brief 按 16 级灰度量化图像，扩散亮度误差并原地替换 RGB，保留透明度。
 * @param pixels 连续排列的 RGBA 字节，由调用方持有。
 * @param width  图像宽度，单位为像素。
 * @param height 图像高度，单位为像素。
 * @param ramp   按亮度排列的 16 个 0xRRGGBB 色值。
 * @param dark   非零时反转亮度。
 * @return 成功返回 MOYUE_OK，失败返回参数、尺寸或内存错误码。
 */
int moyue_ink_quantize(uint8_t* pixels, uint32_t width, uint32_t height, const uint32_t* ramp,
                       uint8_t dark)
{
    /* 量化至少需要一个像素和一张有效的色表。 */
    if (!pixels || !ramp || !width || !height)
    {
        return MOYUE_INVALID;
    }

    /* 检查整幅 RGBA 图像和两行误差缓冲区的字节数能否用 size_t 表示。 */
    if (width > SIZE_MAX / height / 4 || size_t{width} > SIZE_MAX / sizeof(float) / 2)
    {
        return MOYUE_TOO_LARGE;
    }

    // 误差只传播到本行和下一行，两行交替使用即可。
    auto* rows = static_cast<float*>(std::malloc(2 * sizeof(float) * width));

    /* 行缓冲分配失败时，原始像素尚未改动。 */
    if (!rows)
    {
        return MOYUE_NO_MEMORY;
    }
    float* current = rows;                   // 当前行亮度及累积误差
    float* next = rows + width;              // 下一行亮度及累积误差
    const size_t stride = size_t{width} * 4; // 每行 RGBA 字节数
    /* 首行没有来自上一行的误差，直接写入增强后的亮度。 */
    for (size_t x = 0; x < width; ++x)
    {
        current[x] = static_cast<float>(boostedLuma(pixels + x * 4, dark));
    }

    constexpr double step = 255.0 / 15.0; // 16 个灰阶之间有 15 个间隔
    /* 按行扫描，当前行已经包含上一行传来的量化误差。 */
    for (uint32_t y = 0; y < height; ++y)
    {
        auto* row = pixels + y * stride;
        const bool hasNext = y + 1 < height;

        /* 最后一行没有下邻像素，无需预读。 */
        if (hasNext)
        {
            /* 先填入下一行的原始亮度，再叠加本行扩散的误差。 */
            for (size_t x = 0; x < width; ++x)
            {
                next[x] = static_cast<float>(boostedLuma(row + stride + x * 4, dark));
            }
        }

        /* 从左向右取最近的灰阶，计算当前像素需要扩散的误差。 */
        for (size_t x = 0; x < width; ++x)
        {
            const double value = std::clamp<double>(current[x], 0.0, 255.0);
            const int level = static_cast<int>(std::round(value / step));
            const double error = value - level * step;

            /* 右侧像素接收 7/16。最右列直接舍去这部分误差。 */
            if (x + 1 < width)
            {
                current[x + 1] += error * (7.0 / 16.0);
            }

            /* 下一行依次接收左下、正下和右下三个方向的误差。 */
            if (hasNext)
            {
                /* 最左列没有左下像素。 */
                if (x > 0)
                {
                    next[x - 1] += error * (3.0 / 16.0);
                }
                next[x] += error * (5.0 / 16.0);

                /* 最右列没有右下像素。 */
                if (x + 1 < width)
                {
                    next[x + 1] += error * (1.0 / 16.0);
                }
            }

            // 均匀灰阶仅用于计算误差，最终颜色取自主题色表，原透明度不变。
            const uint32_t color = ramp[level];
            auto* pixel = row + x * 4;
            pixel[0] = static_cast<uint8_t>(color >> 16);
            pixel[1] = static_cast<uint8_t>(color >> 8);
            pixel[2] = static_cast<uint8_t>(color);
        }

        /* 交换两行指针，让下一轮直接使用累积好的亮度。 */
        std::swap(current, next);
    }
    std::free(rows);
    return MOYUE_OK;
}
