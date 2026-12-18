#include "moyue_core.h"

uint32_t moyue_core_abi_version(void) {
  // 压缩和解压接口是可选扩展，Dart 分别检查导出符号，仍兼容版本 1。
  return 1;
}
