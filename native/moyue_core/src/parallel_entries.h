#pragma once

#include "moyue_core.h"

#include <algorithm>
#include <atomic>
#include <thread>

/**
 * @brief 按索引分配 ZIP 条目，各线程独立压缩或扫描，全部结束后再返回。
 * @param count   批次条目数。
 * @param threads 包含调用线程在内的线程上限。
 * @param process 处理单个条目，参数为条目索引和工作线程编号，返回状态码。
 * @return 全部完成返回 MOYUE_OK，失败返回工作线程报告的错误码。
 */
template<class Process>
int parallelEntries(size_t count, unsigned threads, Process process)
{
    std::atomic<size_t> next{0};      // 下一个待领取的条目索引
    std::atomic<int> error{MOYUE_OK}; // 线程间共享的错误码

    /**
     * @brief 领取尚未处理的条目，每个结果区只由领取该条目的线程写入。
     * @param slot 线程编号，0 表示调用线程。
     */
    auto worker = [&](size_t slot)
    {
        /* 任一线程报告错误后，其他线程停止领取新任务。 */
        while (!error.load())
        {
            const auto i = next.fetch_add(1, std::memory_order_relaxed);

            /* 索引达到条目数时，本批任务已全部分配。 */
            if (i >= count)
            {
                return;
            }

            /* 处理失败时发布错误码，让其他线程结束循环。 */
            if (int status = process(i, slot))
            {
                error = status;
            }
        }
    };
    std::thread workers[3];

    /* 启动线程可能失败。保留已启动的线程，统一在后面等待其退出。 */
    try
    {
        /* 调用线程也执行 worker，因此最多再启动三个工作线程。 */
        const size_t limit = std::min<size_t>({threads, count, 4});
        for (size_t i = 1; i < limit; ++i)
        {
            workers[i - 1] = std::thread(worker, i);
        }
    }
    catch (const std::exception&)
    {
        error = MOYUE_IO_ERROR;
    }
    worker(0);

    /* 等待实际启动的线程，确保读取结果或释放批次前不再有并发写入。 */
    for (auto& t : workers)
    {
        /* 线程数不足四个或启动失败时，部分槽位为空。 */
        if (t.joinable())
        {
            t.join();
        }
    }
    return error.load();
}
