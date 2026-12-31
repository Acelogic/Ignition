import Foundation

struct LogLine: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
    let timestamp: Date

    static func == (lhs: LogLine, rhs: LogLine) -> Bool {
        lhs.id == rhs.id
    }
}

/// Owns a resumed DispatchSource and its cancellation. Marked Sendable because
/// cancel() only forwards to the thread-safe DispatchSource.
private final class LogFileTail: @unchecked Sendable {
    let source: DispatchSourceFileSystemObject

    init(source: DispatchSourceFileSystemObject) {
        self.source = source
    }

    nonisolated func cancel() {
        source.cancel()
    }
}

@MainActor
class LogTailService: ObservableObject {
    @Published var lines: [LogLine] = []
    @Published var isActive = false
    @Published var errorMessage: String?

    private var stdoutTail: LogFileTail?
    private var stderrTail: LogFileTail?

    private let maxLines = 5000

    func startTailing(stdoutPath: String?, stderrPath: String?) {
        stop()
        lines = []
        errorMessage = nil
        isActive = true

        if let path = stdoutPath {
            stdoutTail = startTailingFile(path: path, isError: false)
        }
        if let path = stderrPath {
            stderrTail = startTailingFile(path: path, isError: true)
        }

        if stdoutTail == nil && stderrTail == nil {
            errorMessage = "Could not open any log files"
            isActive = false
        }
    }

    func stop() {
        stdoutTail?.cancel()
        stderrTail?.cancel()
        stdoutTail = nil
        stderrTail = nil
        isActive = false
    }

    func clear() {
        lines = []
    }

    private func startTailingFile(path: String, isError: Bool) -> LogFileTail? {
        let expandedPath = NSString(string: path).expandingTildeInPath
        let fm = FileManager.default

        guard fm.fileExists(atPath: expandedPath),
              fm.isReadableFile(atPath: expandedPath) else {
            return nil
        }

        guard let handle = FileHandle(forReadingAtPath: expandedPath) else {
            return nil
        }

        // Seek to last 100KB for initial content
        let fileSize = handle.seekToEndOfFile()
        let seekOffset = fileSize > 102400 ? fileSize - 102400 : 0
        handle.seek(toFileOffset: seekOffset)

        // Read initial content
        let initialData = handle.readDataToEndOfFile()
        if let text = String(data: initialData, encoding: .utf8) {
            var initialLines = text.components(separatedBy: .newlines)
            // If we seeked past the start, drop partial first line
            if seekOffset > 0 {
                initialLines = Array(initialLines.dropFirst())
            }
            for line in initialLines where !line.isEmpty {
                appendLine(line, isError: isError)
            }
        }

        // Set up kqueue monitoring
        let fd = Darwin.open(expandedPath, O_RDONLY | O_EVTONLY)
        guard fd >= 0 else {
            try? handle.close()
            return nil
        }

        let queue = DispatchQueue(
            label: "com.acelogic.ignition.logtail.\(isError ? "stderr" : "stdout")",
            qos: .userInitiated
        )
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.extend, .delete, .rename],
            queue: queue
        )

        // These handlers run on the background queue, so they must be explicitly
        // nonisolated (@Sendable). Without this, Swift 6 infers @MainActor from
        // the enclosing method and traps at runtime on the isolation check.
        source.setEventHandler { @Sendable [weak self, weak source] in
            guard let source else { return }
            let flags = source.data
            if flags.contains(.delete) || flags.contains(.rename) {
                // File rotated — re-open after brief delay
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    self?.handleFileRotation(path: expandedPath, isError: isError)
                }
                return
            }

            let newData = handle.readDataToEndOfFile()
            guard let text = String(data: newData, encoding: .utf8) else { return }
            let newLines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
            guard !newLines.isEmpty else { return }

            Task { @MainActor [weak self] in
                for line in newLines {
                    self?.appendLine(line, isError: isError)
                }
            }
        }

        // The source queue owns closing both descriptors: doing it from stop()
        // on the main actor could race with an in-flight read or close twice.
        source.setCancelHandler { @Sendable in
            try? handle.close()
            Darwin.close(fd)
        }

        source.resume()

        return LogFileTail(source: source)
    }

    private func handleFileRotation(path: String, isError: Bool) {
        if isError {
            stderrTail?.cancel()
            stderrTail = nil
            stderrTail = startTailingFile(path: path, isError: true)
        } else {
            stdoutTail?.cancel()
            stdoutTail = nil
            stdoutTail = startTailingFile(path: path, isError: false)
        }
    }

    private func appendLine(_ text: String, isError: Bool) {
        let line = LogLine(text: text, isError: isError, timestamp: Date())
        lines.append(line)
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
    }

    deinit {
        stdoutTail?.cancel()
        stderrTail?.cancel()
    }
}
