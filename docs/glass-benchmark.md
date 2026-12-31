# Ultra 玻璃性能测试

在同一台测试手机上固定刷新率、系统动效、亮度和方向，等待温度稳定。使用测试设备或独立用户空间，测试入口沿用应用包名，安装前请备份已有数据。这个入口使用内存中的列表和设置，不会导入测试文章或写入融合偏好。

在项目根目录运行以下命令，分别测量关闭和开启液态融合时的表现。多设备时在命令末尾增加 `-d 设备ID`。每次启动后不要触摸屏幕，等待输出三条 `MOYUE_GLASS` 记录。

```sh
flutter run --profile -t tool/glass_benchmark.dart
flutter run --profile -t tool/glass_benchmark.dart --dart-define=FUSION=true
```

| 场景 | 操作 |
| --- | --- |
| dock | 在首页实际 Dock 组件上连续往返拖动，松手选中最后一项 |
| toolbar | 连续拖动共用的玻璃工具栏，松手触发最后一项 |
| scroll | 在两组固定玻璃下方将列表滚动 3400 逻辑像素再返回 |

每个场景前先等待上一批帧统计送达，手势完成后留出收尾动画和统计回传时间。实际运行时会校验 Ultra、手势落点和最小样本数。建议分别重复三次，比较同一场景的中位结果。工具只衡量玻璃与列表合成，未覆盖书籍解码或真实书库查询。

- `buildP95Us` 和 `rasterP95Us` 分别记录 UI 线程与光栅线程的第 95 百分位耗时，单位为微秒。工具也输出 P50 和 P99。
- `overBudgetPct` 按设备报告的刷新率计算，任一阶段超过一帧预算就记一次。60 Hz 约 16.67 ms，120 Hz 约 8.33 ms。
- 光栅耗时包含渲染线程的工作和等待，不能直接推算 GPU 利用率或屏幕实际丢帧数。可在 DevTools 时间轴中查看 `Moyue Ultra` 标记，结合 Android 系统轨迹的 FrameTimeline 和设备支持的 GPU 计数器定位瓶颈。

自动化回归可以运行 `flutter test test/glass_benchmark_test.dart test/page_transition_performance_test.dart`。它验证手势、统计公式和玻璃重拍次数，性能数值以真机 Profile 结果为准。
