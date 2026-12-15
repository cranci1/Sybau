//
//  MusicProgressSlider.swift
//  Sybau
//

import UIKit

final class MusicProgressSlider: UIControl {
    var onPreview: ((Double?) -> Void)?
    var onSeek: ((Double) -> Void)?
    var step: Double = 15
    var highlights: [IntroDBSegmentHighlight] = [] { didSet { setNeedsDisplay() } }
    private var timeline = PlaybackTimeline()
    private var preview: Double?
    private var time: Double { preview ?? timeline.displayPosition }
    private let elapsed = UILabel()
    private let remaining = UILabel()
    private let chapter = UILabel()
    private let fill = UIView()
    private let thumb = UIView()
    
#if os(tvOS)
    private let scale: CGFloat = 1.8
#else
    private let scale: CGFloat = 1
#endif
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "Playback position"
        for label in [elapsed, remaining, chapter] {
            label.font = .monospacedDigitSystemFont(ofSize: 13 * scale, weight: .medium)
            label.textColor = .white.withAlphaComponent(0.9)
            addSubview(label)
        }
        chapter.textAlignment = .center
        chapter.font = .systemFont(ofSize: 13 * scale, weight: .semibold)
        remaining.textAlignment = .right
        for part in [fill, thumb] {
            part.backgroundColor = .white
            part.isUserInteractionEnabled = false
            addSubview(part)
        }
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOpacity = 0.35
        thumb.layer.shadowRadius = 3
        thumb.layer.shadowOffset = .zero
        update(timeline)
    }
    
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    
    func update(_ timeline: PlaybackTimeline) {
        let animate = preview == nil && window != nil && alpha > 0 && !UIAccessibility.isReduceMotionEnabled
        && timeline.duration == self.timeline.duration && abs(timeline.displayPosition - time) < 1
        self.timeline = timeline
        if !timeline.canScrub { cancelPreview() }
        accessibilityTraits = timeline.canScrub ? .adjustable : .staticText
        refresh()
        if animate {
            UIView.animate(withDuration: 0.12, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
                self.layoutIfNeeded()
            }
        }
    }
    
    private func refresh() {
        let clock = PlaybackTimeline.clock
        let chapterTitle = timeline.chapter(at: time)?.title
        elapsed.text = clock(time)
        chapter.text = chapterTitle
        remaining.text = timeline.duration > 0 ? "−" + clock(ceil(timeline.duration - time)) : nil
        var description = clock(time)
        if timeline.duration > 0 { description += " of " + clock(timeline.duration) }
        if let chapterTitle { description += ", " + chapterTitle }
        accessibilityValue = description
        setNeedsLayout()
        setNeedsDisplay()
    }
    
    private var expanded: Bool { preview != nil || isFocused }
    
    private var bar: CGRect {
        let thickness: CGFloat = expanded ? 10 : 6
        return CGRect(x: 0, y: (15 - thickness / 2) * scale, width: bounds.width, height: thickness * scale)
    }
    
    private func x(_ seconds: Double) -> CGFloat {
        guard timeline.duration > 0 else { return 0 }
        return bounds.width * min(1, max(0, seconds / timeline.duration))
    }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        let width = max(elapsed.intrinsicContentSize.width, remaining.intrinsicContentSize.width).rounded(.up)
        let y = 24 * scale
        elapsed.frame = CGRect(x: 0, y: y, width: width, height: 22 * scale)
        remaining.frame = CGRect(x: bounds.width - width, y: y, width: width, height: elapsed.bounds.height)
        let inset = width + 10 * scale
        chapter.frame = CGRect(x: inset, y: y, width: max(0, bounds.width - inset * 2), height: elapsed.bounds.height)
        fill.frame = CGRect(x: 0, y: bar.minY, width: x(time), height: bar.height)
        fill.layer.cornerRadius = bar.height / 2
        let diameter = (expanded ? 20 : 12) * scale
        thumb.bounds.size = CGSize(width: diameter, height: diameter)
        thumb.center = CGPoint(x: x(time), y: bar.midY)
        thumb.layer.cornerRadius = diameter / 2
        thumb.isHidden = !timeline.canScrub
    }
    
    override func draw(_ rect: CGRect) {
        guard timeline.duration > 0, let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        UIBezierPath(roundedRect: bar, cornerRadius: bar.height / 2).addClip()
        context.setFillColor(UIColor.white.withAlphaComponent(0.22).cgColor)
        context.fill(bar)
        func drawRange(_ start: Double, _ end: Double, color: UIColor) {
            guard end > start else { return }
            context.setFillColor(color.cgColor)
            context.fill(CGRect(x: x(start), y: bar.minY, width: x(end) - x(start), height: bar.height))
        }
        for range in timeline.buffered {
            drawRange(range.lowerBound, range.upperBound, color: .white.withAlphaComponent(0.33))
        }
        for highlight in highlights {
            drawRange(highlight.start, highlight.end, color: highlight.color.withAlphaComponent(0.85))
        }
        context.restoreGState()
        context.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
        for chapter in timeline.chapters where chapter.time > 0 && chapter.time < timeline.duration {
            context.fill(CGRect(x: x(chapter.time) - scale, y: bar.minY - 4 * scale, width: 2 * scale, height: 3 * scale))
        }
    }
    
#if os(tvOS)
    override var canBecomeFocused: Bool { timeline.canScrub }
    
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        setNeedsLayout()
        setNeedsDisplay()
    }
    
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        switch presses.first?.type {
        case .leftArrow: accessibilityDecrement()
        case .rightArrow: accessibilityIncrement()
        default: super.pressesBegan(presses, with: event)
        }
    }
#else
    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard timeline.canScrub else { return false }
        previewTime(for: touch)
        return true
    }
    
    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        guard preview != nil else { return false }
        previewTime(for: touch)
        return true
    }
    
    private func previewTime(for touch: UITouch) {
        let fraction = min(1, max(0, touch.location(in: self).x / max(1, bounds.width)))
        preview = timeline.duration * fraction
        onPreview?(preview)
        refresh()
    }
    
    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        guard let preview else { return }
        self.preview = nil
        onSeek?(preview)
        onPreview?(nil)
        refresh()
    }
    
    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        cancelPreview()
    }
#endif
    
    private func cancelPreview() {
        guard preview != nil else { return }
        preview = nil
        onPreview?(nil)
        refresh()
    }
    
    override func accessibilityIncrement() { if timeline.canScrub { onSeek?(time + step) } }
    override func accessibilityDecrement() { if timeline.canScrub { onSeek?(time - step) } }
}
