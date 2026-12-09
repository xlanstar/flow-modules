#include "MallocCounter.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>

// libmalloc calls this after every allocation and free in every zone. Not public API; tests only (as Flow's
// Benchmarks/MallocCounter).
typedef void(malloc_logger_t)(uint32_t type, uintptr_t arg1, uintptr_t arg2, uintptr_t arg3, uintptr_t result,
                              uint32_t num_hot_frames_to_skip);
extern malloc_logger_t *malloc_logger;

// libmalloc's MALLOC_LOG_TYPE_ALLOCATE; realloc logs ALLOCATE | DEALLOCATE.
#define LOG_TYPE_ALLOCATE 2u

static _Atomic uint64_t counted_thread;
static _Atomic uint64_t count;

// Runs inside malloc on every thread: must not allocate, lock, or call back into malloc.
static void hook(uint32_t type, uintptr_t arg1, uintptr_t arg2, uintptr_t arg3, uintptr_t result,
                 uint32_t num_hot_frames_to_skip) {
    (void)arg1, (void)arg2, (void)arg3, (void)result, (void)num_hot_frames_to_skip;
    if (!(type & LOG_TYPE_ALLOCATE)) return;
    uint64_t self = 0;
    pthread_threadid_np(NULL, &self);
    if (atomic_load_explicit(&counted_thread, memory_order_relaxed) == self) {
        atomic_fetch_add_explicit(&count, 1, memory_order_relaxed);
    }
}

int malloc_counter_start(void) {
    if (malloc_logger != NULL && malloc_logger != hook) return -1;
    uint64_t self = 0;
    pthread_threadid_np(NULL, &self);
    atomic_store_explicit(&count, 0, memory_order_relaxed);
    atomic_store_explicit(&counted_thread, self, memory_order_release);
    malloc_logger = hook;
    return 0;
}

uint64_t malloc_counter_stop(void) {
    if (malloc_logger == hook) malloc_logger = NULL;
    atomic_thread_fence(memory_order_seq_cst);
    atomic_store_explicit(&counted_thread, 0, memory_order_relaxed);
    return atomic_load_explicit(&count, memory_order_relaxed);
}
