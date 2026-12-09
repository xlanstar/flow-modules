#ifndef MALLOC_COUNTER_H
#define MALLOC_COUNTER_H

#include <stdint.h>

/// Starts counting heap allocations (including `realloc`) made on the calling thread, from zero. Returns 0, or -1 if
/// another `malloc_logger` is installed (MallocStackLogging).
int malloc_counter_start(void);

/// Stops counting and returns the count.
uint64_t malloc_counter_stop(void);

#endif
