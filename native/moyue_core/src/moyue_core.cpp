#include "moyue_core.h"

/**
 * @brief 查询 Dart FFI 使用的核心库 ABI 版本。
 * @return 当前版本为 1。新增可选接口由 Dart 单独检查导出符号。
 */
uint32_t moyue_core_abi_version(void)
{
    return 1;
}
