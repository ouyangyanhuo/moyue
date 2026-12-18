#include "moyue_core.h"

#include <algorithm>
#include <atomic>
#include <cstdio>
#include <cstring>
#include <memory>
#include <new>
#include <thread>
#include <vector>
#include <zlib.h>

namespace {
constexpr uint32_t MiB = 1u << 20;
constexpr uint32_t batchLimit = 16 * MiB;
constexpr uint16_t store = 0, deflated = 8;
using File = std::unique_ptr<FILE, decltype(&std::fclose)>;

File openFile(const MoyuePathChar* path, bool writing) {
#ifdef _WIN32
  FILE* f = _wfopen(path, writing ? L"wb" : L"rb");
#else
  FILE* f = std::fopen(path, writing ? "wb" : "rb");
#endif
  if (!f) throw MOYUE_IO_ERROR;
  return File(f, std::fclose);
}

// 路径、条目名和内存输入由 Dart 的 Arena 持有，直到 run 返回、线程全部退出。
struct Entry {
  const char* name;
  const MoyuePathChar* path;
  const uint8_t* data;
  uint32_t size;
  uint16_t method;
  uint16_t nameLength;
  uint32_t offset = 0, crc = 0, packed = 0;
  uint32_t capacity = 0;
  std::unique_ptr<uint8_t[]> result{};
};

// ZIP 整数均为小端。显式写字段，不依赖编译器的结构体对齐规则。
struct Header {
  uint8_t bytes[46];
  unsigned size = 0;

  void u16(uint16_t n) {
    bytes[size++] = static_cast<uint8_t>(n);
    bytes[size++] = static_cast<uint8_t>(n >> 8);
  }
  void u32(uint32_t n) {
    u16(static_cast<uint16_t>(n));
    u16(static_cast<uint16_t>(n >> 16));
  }
};

// 只有调用线程操作 ZIP 文件。限额包括文件头、名称、数据和中央目录。
struct Output {
  FILE* file;
  uint32_t limit;
  uint32_t position = 0;

  void write(const void* data, uint32_t size) {
    if (size > limit - position) throw MOYUE_TOO_LARGE;
    if (std::fwrite(data, 1, size, file) != size) throw MOYUE_IO_ERROR;
    position += size;
  }

  void header(const Entry& e, bool central) {
    Header h;
    h.u32(central ? 0x02014b50 : 0x04034b50);
    if (central) h.u16(20);      // 创建程序版本
    h.u16(20);                   // 解压所需版本 2.0
    h.u16(1 << 11);              // UTF-8 文件名
    h.u16(e.method);
    h.u16(0);
    h.u16(0x21);                 // DOS 日期 1980-01-01，文档时间由 meta.json 保存
    h.u32(e.crc);
    h.u32(e.packed);
    h.u32(e.size);
    h.u16(e.nameLength);
    h.u16(0);                    // 无扩展字段
    if (central) {
      h.u16(0);                  // 注释长度
      h.u16(0);                  // 起始磁盘
      h.u16(0);                  // 内部属性
      h.u32(0);                  // 外部属性
      h.u32(e.offset);
    }
    write(h.bytes, h.size);
    write(e.name, e.nameLength);
  }

  // 顺序流式写入时，等数据写完再回填本地头中的 CRC 和两个长度。
  void patch(const Entry& e) {
    Header h;
    h.u32(e.crc);
    h.u32(e.packed);
    h.u32(e.size);
    if (std::fseek(file, e.offset + 14, SEEK_SET) ||
        std::fwrite(h.bytes, 1, h.size, file) != h.size ||
        std::fseek(file, position, SEEK_SET)) throw MOYUE_IO_ERROR;
  }

  void finish(const std::vector<Entry>& entries) {
    const uint32_t start = position;
    for (const auto& e : entries) header(e, true);
    Header h;
    h.u32(0x06054b50);
    h.u32(0);                   // 不分卷
    h.u16(entries.size());
    h.u16(entries.size());
    h.u32(position - start);
    h.u32(start);
    h.u16(0);
    write(h.bytes, h.size);
  }
};

struct Deflater {
  z_stream stream{};
#ifdef _WIN32
  // Windows 实测 zlib 偶尔返回成功却产生错误的压缩流。在压缩线程中分块
  // 解码并核对原文，避免把坏包交给分享端，也无需重新打开 ZIP。
  z_stream check{};
  uint8_t decoded[32 * 1024];
  uint32_t crc = 0;

  void verify(Bytef* data, unsigned size, bool last, const Entry& e) {
    if (!check.state && inflateInit2(&check, -MAX_WBITS) != Z_OK) throw MOYUE_IO_ERROR;
    check.next_in = data;
    check.avail_in = size;
    while (check.avail_in || last) {
      check.next_out = decoded;
      check.avail_out = sizeof(decoded);
      const int rc = inflate(&check, Z_NO_FLUSH);
      if (rc != Z_OK && rc != Z_STREAM_END) throw MOYUE_INVALID;
      crc = crc32(crc, decoded, sizeof(decoded) - check.avail_out);
      if (rc == Z_STREAM_END) {
        if (check.avail_in || check.total_out != e.size || crc != e.crc)
          throw MOYUE_INVALID;
        break;
      }
    }
  }
#endif

  Deflater() {
    // ZIP 存储裸 DEFLATE 流，级别 1 与原 Dart 编码器一致。
    if (deflateInit2(&stream, Z_BEST_SPEED, Z_DEFLATED, -MAX_WBITS, 8,
                     Z_DEFAULT_STRATEGY) != Z_OK) throw MOYUE_IO_ERROR;
  }
  ~Deflater() {
#ifdef _WIN32
    if (check.state) inflateEnd(&check);
#endif
    deflateEnd(&stream);
  }
};

struct Buffers {
  uint8_t input[64 * 1024], output[64 * 1024];
};

// 并行任务写入自己的结果槽；大文件和 STORE 直接输出，不缓存整个条目。
void encode(Entry& e, Buffers& buf, Output* out) {
  File file(nullptr, std::fclose);
  if (e.path) file = openFile(e.path, false);
  std::unique_ptr<Deflater> encoder;
  if (e.method == deflated) encoder = std::make_unique<Deflater>();
  if (!out) e.result.reset(new uint8_t[e.capacity]);

  uint32_t read = 0;
  do {
    const uint32_t n = std::min<uint32_t>(sizeof(buf.input), e.size - read);
    const uint8_t* data = buf.input;
    if (file) {
      if (std::fread(buf.input, 1, n, file.get()) != n) throw MOYUE_IO_ERROR;
    } else if (n) {
      data = e.data + read;
    }
    read += n;
    e.crc = crc32(e.crc, data, n);
    if (!encoder) {
      out->write(data, n);
      e.packed += n;
      continue;
    }

    auto& z = encoder->stream;
    z.next_in = const_cast<Bytef*>(data);
    z.avail_in = n;
    const bool last = read == e.size;
    // 空文件同样需要 Z_FINISH，直到 zlib 输出完整的结束标记。
    do {
      z.next_out = out ? buf.output : e.result.get() + e.packed;
      z.avail_out = out ? sizeof(buf.output)
                        : std::min<uint32_t>(sizeof(buf.output), e.capacity - e.packed);
      const auto available = z.avail_out;
      const int rc = deflate(&z, last ? Z_FINISH : Z_NO_FLUSH);
      if (rc != Z_OK && rc != Z_STREAM_END) throw MOYUE_IO_ERROR;
      const auto written = available - z.avail_out;
#ifdef _WIN32
      encoder->verify(z.next_out - written, written, rc == Z_STREAM_END, e);
#endif
      if (out && written) out->write(buf.output, written);
      e.packed += written;
      if (rc == Z_STREAM_END) break;
    } while (last || z.avail_in);
  } while (read < e.size);

  // 源文件长度可能在登记后改变，不允许静默截断。
  if (file && (std::fgetc(file.get()) != EOF || std::ferror(file.get())))
    throw MOYUE_IO_ERROR;
}

unsigned concurrency(const std::vector<Entry>& entries, unsigned requested) {
  unsigned count = 0;
  uint64_t total = 0;
  for (const auto& e : entries) {
    if (e.method != deflated || e.size >= batchLimit) continue;
    total += e.size;
    ++count;
  }
  if (!requested) {
    // 大量小文件的开销主要来自开关文件和初始化压缩器，只看总大小会低估工作量。
    if (total > 16 * MiB) requested = 4;
    else if (total > 8 * MiB || count >= 1024) requested = 3;
    else if (total > 2 * MiB) requested = 2;
    else requested = 1;
  }
  return std::max(1u, std::min({requested, 4u, count, std::thread::hardware_concurrency()}));
}

// 调用线程也参与压缩，最多另启三个线程。每个槽只由一个线程写，join 后按序读取。
void parallel(Entry* batch, size_t count, unsigned threads) {
  std::atomic<size_t> next{0};
  std::atomic<int> error{MOYUE_OK};
  auto worker = [&] {
    try {
      Buffers buf;
      while (!error.load()) {
        const auto i = next.fetch_add(1, std::memory_order_relaxed);
        if (i >= count) return;
        encode(batch[i], buf, nullptr);
      }
    } catch (MoyueStatus status) {
      error = status;
    } catch (...) {
      error = MOYUE_IO_ERROR;
    }
  };
  std::thread workers[3];
  try {
    for (unsigned i = 1; i < threads && i < count; ++i)
      workers[i - 1] = std::thread(worker);
  } catch (...) {
    error = MOYUE_IO_ERROR;
  }
  worker();
  for (auto& t : workers) if (t.joinable()) t.join();
  if (error.load()) throw static_cast<MoyueStatus>(error.load());
}
}  // namespace

struct MoyueWriter {
  const MoyuePathChar* target;
  uint32_t limit;
  std::vector<Entry> entries;

  int add(const char* name, const MoyuePathChar* path, const uint8_t* data,
          uint32_t size, uint32_t method) {
    const auto length = std::strlen(name);
    if (length > UINT16_MAX || entries.size() >= UINT16_MAX - 1) return MOYUE_TOO_LARGE;
    if (method != store && method != deflated) return MOYUE_INVALID;
    try {
      entries.push_back({name, path, data, size, static_cast<uint16_t>(method),
                         static_cast<uint16_t>(length)});
      return MOYUE_OK;
    } catch (...) {
      return MOYUE_IO_ERROR;
    }
  }

  void run(unsigned requested) {
    auto file = openFile(target, true);
    Output out{file.get(), limit};
    const unsigned threads = concurrency(entries, requested);
    std::unique_ptr<Deflater> bound;
    if (threads > 1) bound = std::make_unique<Deflater>();
    Buffers buf;
    size_t i = 0;
    while (i < entries.size()) {
      // 按最坏压缩长度排批，预算不足或遇到 STORE 就结束当前批次。
      size_t end = i;
      uint32_t remaining = batchLimit;
      while (bound && end < entries.size() && entries[end].method == deflated) {
        auto& e = entries[end];
        if (e.size > remaining) break;
        const auto capacity = deflateBound(&bound->stream, e.size);
        if (capacity > remaining) break;
        e.capacity = capacity;
        remaining -= capacity;
        ++end;
      }
      // 少量零碎文本夹在媒体之间时，避免为每一小组反复创建线程。
      const bool tiny = end - i < 64 && batchLimit - remaining < 128 * 1024;
      if (end - i < 2 || (!requested && tiny)) {
        do {
          auto& e = entries[i++];
          e.offset = out.position;
          out.header(e, false);
          encode(e, buf, &out);
          out.patch(e);
        } while (i < end);
        continue;
      }
      parallel(entries.data() + i, end - i, threads);
      for (; i < end; ++i) {
        auto& e = entries[i];
        e.offset = out.position;
        out.header(e, false);
        out.write(e.result.get(), e.packed);
        e.result.reset();
      }
    }
    out.finish(entries);
    if (std::fclose(file.release())) throw MOYUE_IO_ERROR;
  }
};

MoyueWriter* moyue_writer_open(const MoyuePathChar* path, uint32_t limit) {
  return new (std::nothrow) MoyueWriter{path, limit, {}};
}

int moyue_writer_add_file(MoyueWriter* writer, const char* name, const MoyuePathChar* source,
                          uint32_t size, uint32_t method) {
  return writer->add(name, source, nullptr, size, method);
}

int moyue_writer_add_bytes(MoyueWriter* writer, const char* name, const uint8_t* data,
                           uint32_t size, uint32_t method) {
  return writer->add(name, nullptr, data, size, method);
}

int moyue_writer_run(MoyueWriter* writer, uint32_t threads) {
  try {
    writer->run(threads);
    return MOYUE_OK;
  } catch (MoyueStatus status) {
    return status;
  } catch (...) {
    return MOYUE_IO_ERROR;
  }
}

void moyue_writer_close(MoyueWriter* writer) {
  delete writer;
}
