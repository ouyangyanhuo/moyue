#pragma once

#include <cstdio>
#include <cstdint>

/* 从文件当前位置或内存中的压缩数据读取一个条目，两个输入源只传其中一个。 */
int readArchiveEntry(FILE* file, const uint8_t* data, uint32_t method,
                     uint32_t compressed, uint32_t size, uint32_t crc, uint8_t* output);
