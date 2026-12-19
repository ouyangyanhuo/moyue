#include "moyue_core.h"
#include "sha-256.h"

#include <cstdio>
#include <cstdlib>
#include <new>
#include <zlib.h>

// 从 open 到 close 保留同一条目的解压和校验状态。一次 write 的输入
// 可能产生多块输出，也可能要等下一块输入到达后才能继续解压。
struct MoyueEntry {
  FILE* file;
  uint64_t expected;
  MoyueDigest digest{};
  Sha_256 sha;
  z_stream stream{};
  bool finished = false;  // 仅在 DEFLATE 流到达 Z_STREAM_END 时置位。
  uint8_t buffer[64 * 1024];

  // STORE 和 DEFLATE 共用这个出口。先限制实际写入量，再用同一块数据
  // 更新 CRC32 和 SHA-256，省去解压后重新读取临时文件的开销。
  int emit(const uint8_t* data, uint32_t size) {
    if (digest.size + size > expected) return MOYUE_TOO_LARGE;
    if (std::fwrite(data, 1, size, file) != size) return MOYUE_IO_ERROR;

    digest.size += size;
    digest.crc32 = crc32(digest.crc32, data, size);
    sha_256_write(&sha, data, size);
    return MOYUE_OK;
  }
};

MoyueEntry* moyue_entry_open(const MoyuePathChar* path, uint32_t method,
                             uint64_t expected_size) {
  // 用 malloc 分配内存，再原地构造，避免引入 C++ 运行库的分配器。
  // 当前成员均可平凡析构，文件和 zlib 状态在 close 中显式释放。
  void* memory = std::malloc(sizeof(MoyueEntry));
  if (!memory) return nullptr;
  auto* entry = new (memory) MoyueEntry;

  entry->expected = expected_size;
#ifdef _WIN32
  entry->file = _wfopen(path, L"wb");
#else
  entry->file = std::fopen(path, "wb");
#endif
  if (!entry->file) {
    std::free(entry);
    return nullptr;
  }

  // ZIP 内的 DEFLATE 数据没有 zlib 封装头和校验尾，负窗口位数选用裸流模式。
  if (method == 8 && inflateInit2(&entry->stream, -MAX_WBITS) != Z_OK) {
    std::fclose(entry->file);
    std::free(entry);
    return nullptr;
  }
  // 初始化时绑定结果缓冲区，sha_256_close 会直接把摘要写到这里。
  sha_256_init(&entry->sha, entry->digest.sha256);
  return entry;
}

int moyue_entry_write(MoyueEntry* entry, const uint8_t* data, uint32_t size) {
  auto& stream = entry->stream;
  // STORE 没有初始化解压器，输入就是要写入文件的原文。
  if (!stream.state) return entry->emit(data, size);
  if (entry->finished) return MOYUE_INVALID;

  stream.next_in = const_cast<Bytef*>(data);
  stream.avail_in = size;
  do {
    stream.next_out = entry->buffer;
    stream.avail_out = sizeof(entry->buffer);
    const int status = inflate(&stream, Z_NO_FLUSH);
    // 输出刚好填满时，即使输入已用完也要再调一次，排出待输出的数据。
    // 此时 Z_BUF_ERROR 表示本轮无法继续，等下一块输入即可。
    if (status == Z_BUF_ERROR && !stream.avail_in) break;
    if (status != Z_OK && status != Z_STREAM_END) return MOYUE_INVALID;

    const auto produced = sizeof(entry->buffer) - stream.avail_out;
    const int error = entry->emit(entry->buffer, produced);
    if (error) return error;
    if (status == Z_STREAM_END) {
      // Dart 已按条目切分输入，流结束后不应再有多余的压缩数据。
      entry->finished = true;
      if (stream.avail_in) return MOYUE_INVALID;
      return MOYUE_OK;
    }
  } while (stream.avail_in || !stream.avail_out);
  return MOYUE_OK;
}

int moyue_entry_close(MoyueEntry* entry, MoyueDigest* result) {
  // STORE 只需核对长度。DEFLATE 还必须读到流结束标记，以识别截断的条目。
  const bool complete = !entry->stream.state || entry->finished;
  if (entry->stream.state) inflateEnd(&entry->stream);
  // fclose 会刷出剩余数据。关闭成功后才返回摘要，交给 Dart 核对 ZIP 头。
  int status = MOYUE_OK;
  if (std::fclose(entry->file) != 0) {
    status = MOYUE_IO_ERROR;
  } else if (result) {
    if (complete && entry->digest.size == entry->expected) {
      sha_256_close(&entry->sha);
      *result = entry->digest;
    } else {
      status = MOYUE_INVALID;
    }
  }
  std::free(entry);
  return status;
}
