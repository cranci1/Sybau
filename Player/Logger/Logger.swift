//
//  Logger.swift
//  Sybau
//

import Foundation

public class Logger: @unchecked Sendable {
    public static let shared = Logger()
    
    struct LogEntry {
        let message: String
        let type: String
        let timestamp: Date
    }
    
    private let queue = DispatchQueue(label: "me.cranci.mpv.logger")
    private var logs: [LogEntry] = []
    private let logFileURL: URL
    private let maxFileSize = 1024 * 512
    private let maxLogEntries = 1000
    
    private var fileHandle: FileHandle?
    private var currentFileSize: UInt64 = 0
    
    private let logFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd-MM HH:mm:ss"
        return f
    }()
    
    private init() {
        let supportDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        logFileURL = supportDir.appendingPathComponent("sybau_player.log")
        openLogFile()
    }
    
    deinit {
        try? fileHandle?.close()
    }
    
    // MARK: - Public API
    
    public func log(_ message: String, type: String = "General") {
        let entry = LogEntry(message: message, type: type, timestamp: Date())
        
        queue.async {
            self.logs.append(entry)
            if self.logs.count > self.maxLogEntries {
                let dropCount = min(self.logs.count - self.maxLogEntries + 100, self.logs.count)
                self.logs.removeFirst(dropCount)
            }
            self.saveLogToFile(entry)
            self.debugLog(entry)
            
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: NSNotification.Name("LoggerNotification"),
                    object: nil,
                    userInfo: [
                        "message": message,
                        "type": type,
                        "timestamp": entry.timestamp
                    ]
                )
            }
        }
    }
    
    public func getLogs() -> String {
        queue.sync {
            self.logs.map {
                "[\(self.logFormatter.string(from: $0.timestamp))] [\($0.type)] \($0.message)"
            }.joined(separator: "\n----\n")
        }
    }
    
    public func getLogsAsync() async -> String {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = self.logs.map {
                    "[\(self.logFormatter.string(from: $0.timestamp))] [\($0.type)] \($0.message)"
                }.joined(separator: "\n----\n")
                continuation.resume(returning: result)
            }
        }
    }
    
    public func clearLogs() {
        queue.async {
            self.logs.removeAll()
            self.resetLogFile()
        }
    }
    
    public func clearLogsAsync() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.logs.removeAll()
                self.resetLogFile()
                continuation.resume()
            }
        }
    }
    
    // MARK: - Private Helpers
    
    private func openLogFile() {
        if !FileManager.default.fileExists(atPath: logFileURL.path) {
            FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        }
        
        fileHandle = try? FileHandle(forUpdating: logFileURL)
        fileHandle?.seekToEndOfFile()
        
        let attributes = try? FileManager.default.attributesOfItem(atPath: logFileURL.path)
        currentFileSize = (attributes?[.size] as? UInt64) ?? 0
    }
    
    private func resetLogFile() {
        try? fileHandle?.close()
        fileHandle = nil
        currentFileSize = 0
        try? FileManager.default.removeItem(at: logFileURL)
        FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        openLogFile()
    }
    
    private func saveLogToFile(_ log: LogEntry) {
        let logString = "[\(logFormatter.string(from: log.timestamp))] [\(log.type)] \(log.message)\n---\n"
        
        guard let data = logString.data(using: .utf8) else {
            print("Failed to encode log string to UTF-8")
            return
        }
        
        if fileHandle == nil {
            openLogFile()
        }
        
        if currentFileSize + UInt64(data.count) > maxFileSize {
            truncateLogFile()
        }
        
        guard let handle = fileHandle else { return }
        
        do {
            try handle.write(contentsOf: data)
            currentFileSize += UInt64(data.count)
        } catch {
            print("Error writing log file: \(error)")
            resetLogFile()
            if let handle = fileHandle {
                try? handle.write(contentsOf: data)
                currentFileSize = UInt64(data.count)
            }
        }
    }
    
    private func truncateLogFile() {
        try? fileHandle?.close()
        fileHandle = nil
        
        var keptContent = ""
        if let content = try? String(contentsOf: logFileURL, encoding: .utf8), !content.isEmpty {
            let entries = content.components(separatedBy: "\n---\n")
            if entries.count > 10 {
                let keepCount = entries.count / 2
                keptContent = Array(entries.suffix(keepCount)).joined(separator: "\n---\n")
            }
        }
        
        if let truncatedData = keptContent.data(using: .utf8) {
            try? truncatedData.write(to: logFileURL)
        } else {
            FileManager.default.createFile(atPath: logFileURL.path, contents: nil)
        }
        
        openLogFile()
    }
    
    private func debugLog(_ entry: LogEntry) {
#if DEBUG
        print("[\(logFormatter.string(from: entry.timestamp))] [\(entry.type)] \(entry.message)")
#endif
    }
}
