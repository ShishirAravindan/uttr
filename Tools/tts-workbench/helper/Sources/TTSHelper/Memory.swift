import Darwin
import Foundation

/// The process's physical footprint, the figure Activity Monitor shows as Memory.
func physicalFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

/// Samples the footprint while work runs, since the kernel's lifetime peak
/// can't be reset between models.
final class FootprintSampler: @unchecked Sendable {
    private var peak: UInt64 = 0
    private var task: Task<Void, Never>?
    private let lock = NSLock()

    func start() {
        record()
        task = Task.detached { [weak self] in
            while !Task.isCancelled {
                self?.record()
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    func stop() -> UInt64 {
        task?.cancel()
        record()
        lock.lock(); defer { lock.unlock() }
        return peak
    }

    private func record() {
        let now = physicalFootprint()
        lock.lock(); defer { lock.unlock() }
        peak = max(peak, now)
    }
}
