//
//  PlaybackTimeline.swift
//  Sybau
//

import Foundation

struct PlaybackChapter: Equatable {
    let time: Double
    let title: String
    
    static func parse(_ entries: [[String: Any]]) -> [Self] {
        entries.enumerated().compactMap { index, entry in
            guard let time = entry["time"] as? Double, time.isFinite, time >= 0 else { return nil }
            let title = (entry["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Self(time: time, title: title.isEmpty ? "Chapter \(index + 1)" : title)
        }.sorted { $0.time < $1.time }
    }
}

struct PlaybackTimeline {
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var hasEnded = false
    private(set) var isSeekable = false
    private(set) var pendingTarget: Double?
    private var seekStarted: TimeInterval = 0
    private var hasPosition = false
    var chapters: [PlaybackChapter] = []
    var buffered: [ClosedRange<Double>] = []
    
    var displayPosition: Double { pendingTarget ?? position }
    var canScrub: Bool { isSeekable && duration > 0 }
    var canSave: Bool { hasPosition && duration > 0 && pendingTarget == nil }
    
    func chapter(at time: Double) -> PlaybackChapter? {
        chapters.last { $0.time <= time }
    }
    
    mutating func setSeekable(_ value: Bool) {
        isSeekable = value
        if !value { pendingTarget = nil }
    }
    
    mutating func update(position seconds: Double, duration length: Double, now: TimeInterval) {
        guard seconds.isFinite, length.isFinite, !hasEnded else { return }
        duration = max(0, length)
        if let target = pendingTarget {
            guard abs(target - seconds) < 1 || now - seekStarted >= 3 else { return }
            pendingTarget = nil
            hasPosition = true
        }
        position = clamped(seconds)
        if position > 0 { hasPosition = true }
    }
    
    mutating func seek(to seconds: Double, now: TimeInterval) -> Double? {
        guard isSeekable, seconds.isFinite else { return nil }
        let target = clamped(seconds)
        pendingTarget = target
        seekStarted = now
        hasEnded = false
        return target
    }
    
    mutating func seekFailed() {
        pendingTarget = nil
    }
    
    mutating func finish() {
        hasEnded = true
        pendingTarget = nil
        if duration > 0 {
            position = duration
            hasPosition = true
        }
    }
    
    private func clamped(_ time: Double) -> Double {
        max(0, duration > 0 ? min(time, duration) : time)
    }
    
    static func bufferedRanges(_ entries: [[String: Any]]) -> [ClosedRange<Double>] {
        entries.compactMap { entry in
            guard let start = entry["start"] as? Double, let end = entry["end"] as? Double,
                  start.isFinite, end.isFinite, end > max(start, 0) else { return nil }
            return max(start, 0)...end
        }
    }
    
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return "00:00" }
        let total = Int(seconds)
        let minutes = (total / 60) % 60
        let suffix = String(format: "%02d:%02d", minutes, total % 60)
        return total >= 3600 ? "\(total / 3600):\(suffix)" : suffix
    }
}
