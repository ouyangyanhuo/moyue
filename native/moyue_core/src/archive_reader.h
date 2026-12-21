#pragma once

#include <cstdio>
#include <cstdint>

/* 从当前文件位置解压一个条目到内存。参数含义与 moyue_epub_read 一致。 */
int readArchiveEntry(FILE* file, uint32_t method, uint32_t compressed,
                     uint32_t size, uint32_t crc, uint8_t* output);
