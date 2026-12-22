import 'dart:convert';

import 'package:moyue_application/services/reading_progress_service.dart';

/// CSS-pixel positions stay independent of Android/iOS device pixel ratios.
String buildWebViewReadingProgressScript({
  required String channel,
  required String layout,
  required ReadingProgress? initial,
}) =>
    '''
(() => {
  window.__moyueReadingCleanup?.();
  const channel = window[${jsonEncode(channel)}];
  if (!channel) return;
  const initial = ${initial?.encode() ?? 'null'};
  const sameLayout = initial && initial.layout === ${jsonEncode(layout)};
  let restoring = !!initial;
  let active = false;
  let timer = 0;
  let restoreFrame = 0;
  const extent = () => Math.max(0,
    document.documentElement.scrollHeight - innerHeight,
    document.body ? document.body.scrollHeight - innerHeight : 0);
  const snapshot = () => restoring || !active ? null : ({
    offset: Math.max(0, scrollY), extent: extent()
  });
  const report = () => {
    clearTimeout(timer); timer = 0;
    if (restoring || !active) return;
    channel.postMessage(JSON.stringify(snapshot()));
  };
  const schedule = () => {
    if (restoring) return;
    active = true;
    if (!timer) timer = setTimeout(report, 200);
  };
  const takeOver = () => {
    restoring = false; active = true;
    cancelAnimationFrame(restoreFrame);
  };
  const restore = max => {
    const ratio = initial.extent > 0 ? initial.offset / initial.extent : 0;
    const target = Math.max(0, Math.min(max,
      sameLayout ? initial.offset : ratio * max));
    if (Math.abs(scrollY - target) > 0.5) {
      window.scrollTo({top: target, left: scrollX, behavior: 'instant'});
    }
  };
  addEventListener('scroll', schedule, {passive: true});
  addEventListener('scrollend', report, {passive: true});
  addEventListener('pointerdown', takeOver, {passive: true});
  addEventListener('touchstart', takeOver, {passive: true});
  addEventListener('wheel', takeOver, {passive: true});
  addEventListener('keydown', takeOver);
  addEventListener('pagehide', report);
  const visibility = () => { if (document.hidden) report(); };
  document.addEventListener('visibilitychange', visibility);
  window.__moyueReadingReport = report;
  window.__moyueReadingSnapshot = snapshot;
  window.__moyueReadingTakeOver = takeOver;
  window.__moyueReadingCleanup = () => {
    clearTimeout(timer); cancelAnimationFrame(restoreFrame);
    removeEventListener('scroll', schedule);
    removeEventListener('scrollend', report);
    removeEventListener('pointerdown', takeOver);
    removeEventListener('touchstart', takeOver);
    removeEventListener('wheel', takeOver);
    removeEventListener('keydown', takeOver);
    removeEventListener('pagehide', report);
    document.removeEventListener('visibilitychange', visibility);
  };
  if (initial) {
    const height = extent();
    restore(height);
    // 首帧排版可能改变正文高度，只校正一次。用户操作会取消这一帧。
    restoreFrame = requestAnimationFrame(() => {
      const nextHeight = extent();
      if (nextHeight !== height) restore(nextHeight);
      restoring = false;
    });
  }
})();
''';
