#pragma once

#include <stdint.h>

#if defined(_WIN32)
#define MOYUE_API __declspec(dllexport)
#else
#define MOYUE_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

// Increment only for incompatible changes to the exported C interface.
MOYUE_API uint32_t moyue_core_abi_version(void);

#ifdef __cplusplus
}
#endif
