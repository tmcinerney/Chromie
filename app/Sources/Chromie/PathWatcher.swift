import Foundation

/// Recursive FSEvents watcher. Refreshes character data when WoW writes SavedVariables.
final class PathWatcher {
    private var stream: FSEventStreamRef?
    private let paths: [String]
    private let latency: CFTimeInterval
    private let queue: DispatchQueue
    private let onChange: () -> Void

    init(paths: [String], latency: CFTimeInterval = 0.2, queue: DispatchQueue = .main, onChange: @escaping () -> Void) {
        self.paths = paths
        self.latency = latency
        self.queue = queue
        self.onChange = onChange
    }

    private final class CallbackBox {
        let onChange: () -> Void
        init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
    }

    func start() {
        guard stream == nil, !paths.isEmpty else { return }

        let box = CallbackBox(onChange)
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passRetained(box).toOpaque(),
            retain: { ptr in
                guard let ptr else { return nil }
                _ = Unmanaged<CallbackBox>.fromOpaque(ptr).retain()
                return UnsafeRawPointer(ptr)
            },
            release: { ptr in
                guard let ptr else { return }
                Unmanaged<CallbackBox>.fromOpaque(ptr).release()
            },
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<CallbackBox>.fromOpaque(info).takeUnretainedValue().onChange()
        }

        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let newStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            Unmanaged.passUnretained(box).release()
            return
        }
        Unmanaged.passUnretained(box).release()

        FSEventStreamSetDispatchQueue(newStream, queue)
        guard FSEventStreamStart(newStream) else {
            FSEventStreamInvalidate(newStream)
            FSEventStreamRelease(newStream)
            return
        }
        stream = newStream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    deinit { stop() }
}
