import Darwin
import Testing

private typealias MallocLogger = @convention(c) (UInt32, UInt, UInt, UInt, UInt, UInt32) -> Void

// The thread that counts, which is also the only one to write the count.
nonisolated(unsafe) private var countingThread: pthread_t?
nonisolated(unsafe) private var allocationCount = 0

/// Counts the calling thread's heap allocations between `start` and `stop`. `TestFilterSegment.encodeAllocations` only
/// counts those for frames that are all new.
final class AllocationCount {
    private let logger: UnsafeMutablePointer<MallocLogger?>
    private(set) var count = 0

    init() throws {
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "malloc_logger"))
        logger = symbol.assumingMemoryBound(to: MallocLogger?.self)
        try #require(logger.pointee == nil, "another malloc logger is installed")
    }

    func start() {
        (countingThread, allocationCount) = (pthread_self(), 0)
        logger.pointee = { type, _, _, _, _, _ in
            // MALLOC_LOG_TYPE_ALLOCATE
            if type & 2 != 0, pthread_equal(pthread_self(), countingThread) != 0 { allocationCount += 1 }
        }
    }

    func stop() {
        logger.pointee = nil
        count = allocationCount
        countingThread = nil
    }
}
