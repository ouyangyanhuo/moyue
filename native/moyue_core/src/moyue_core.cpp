#include "moyue_core.h"

uint32_t moyue_core_abi_version(void) {
  // 解压接口是可选扩展，Dart 会单独检查导出符号，因此仍兼容版本 1。
  return 1;
}
