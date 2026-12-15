//
//  PlaybackControls.swift
//  Sybau
//

import UIKit

final class PlaybackControls: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    
#if os(tvOS)
    static let scale: CGFloat = 1.65
#else
    static let scale: CGFloat = 1
    let volume = UISlider()
    let mute = button("speaker.wave.2.fill", label: "Mute")
#endif
    
    let close = button("xmark", label: "Close player")
    let pip = button("pip.enter", label: "Picture in Picture")
    let sizing = button("arrow.up.left.and.arrow.down.right", label: "Fill screen")
    let play = button("play.fill", label: "Play", size: 68, pointSize: 32)
    let backward = button("gobackward.15", label: "Skip back", size: 54, pointSize: 27)
    let forward = button("goforward.15", label: "Skip forward", size: 54, pointSize: 27)
    let subtitles = button("captions.bubble", label: "Subtitles")
    let more = button("ellipsis", label: "Playback options")
    let title = UILabel()
    let detail = UILabel()
    let timeline = MusicProgressSlider(frame: .zero)
    let transport = UIStackView()
    let header = UIStackView()
    let metadata = UIStackView()
    
    private static func button(_ symbol: String, label: String, size: CGFloat = 44, pointSize: CGFloat = 18) -> UIButton {
        let button = UIButton(type: .system)
        let config = UIImage.SymbolConfiguration(pointSize: pointSize * scale, weight: .semibold)
        button.setImage(UIImage(systemName: symbol, withConfiguration: config), for: .normal)
        button.accessibilityLabel = label
        button.tintColor = .white
        button.backgroundColor = UIColor(white: 0.1, alpha: 0.62)
        button.layer.cornerRadius = size * scale / 2
        button.layer.borderWidth = 0.5
        button.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        let width = button.widthAnchor.constraint(equalToConstant: size * scale)
        // Hidden arranged subviews collapse to zero width.
        width.priority = .defaultHigh
        width.isActive = true
        button.heightAnchor.constraint(equalToConstant: size * scale).isActive = true
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        let gradient = layer as! CAGradientLayer
        gradient.colors = [0.72, 0.06, 0.06, 0.86].map { UIColor.black.withAlphaComponent($0).cgColor }
        gradient.locations = [0, 0.32, 0.58, 1]
        
        let scale = Self.scale
        for row in [header, transport, metadata] {
            row.translatesAutoresizingMaskIntoConstraints = false
            row.alignment = .center
            row.spacing = 8 * scale
            addSubview(row)
        }
        let spacer = UIView()
        spacer.isUserInteractionEnabled = false
        [close, pip, spacer].forEach(header.addArrangedSubview)
#if !os(tvOS)
        volume.value = 1
        volume.minimumTrackTintColor = .white
        volume.maximumTrackTintColor = .white.withAlphaComponent(0.3)
        volume.accessibilityLabel = "Player volume"
        let volumeWidth = volume.widthAnchor.constraint(equalToConstant: 104)
        volumeWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([volumeWidth, volume.heightAnchor.constraint(equalToConstant: 44)])
        volume.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [volume, mute].forEach(header.addArrangedSubview)
#endif
        header.addArrangedSubview(sizing)
        
        transport.spacing = 24 * scale
        [backward, play, forward].forEach(transport.addArrangedSubview)
        title.textColor = .white
        title.font = .systemFont(ofSize: 21 * scale, weight: .bold)
        detail.textColor = .white.withAlphaComponent(0.8)
        detail.font = .systemFont(ofSize: 14 * scale, weight: .medium)
        for label in [title, detail] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = UIStackView(arrangedSubviews: [detail, title])
        labels.spacing = 2 * scale
        labels.axis = .vertical
        [labels, subtitles, more].forEach(metadata.addArrangedSubview)
        subtitles.isHidden = true
        subtitles.showsMenuAsPrimaryAction = true
        more.showsMenuAsPrimaryAction = true
        
        addSubview(timeline)
        timeline.translatesAutoresizingMaskIntoConstraints = false
        let safe = safeAreaLayoutGuide
        let margin = 20 * scale
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 10 * scale),
            header.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: margin),
            header.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -margin),
            transport.centerYAnchor.constraint(equalTo: centerYAnchor),
            transport.centerXAnchor.constraint(equalTo: centerXAnchor),
            timeline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            timeline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            timeline.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4 * scale),
            timeline.heightAnchor.constraint(equalToConstant: 48 * scale),
            metadata.leadingAnchor.constraint(equalTo: timeline.leadingAnchor),
            metadata.trailingAnchor.constraint(equalTo: timeline.trailingAnchor),
            metadata.bottomAnchor.constraint(equalTo: timeline.topAnchor, constant: -4 * scale)
        ])
    }
    
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    
    override func layoutSubviews() {
        super.layoutSubviews()
        let short = safeAreaLayoutGuide.layoutFrame.height < 310
        detail.isHidden = short || detail.text?.isEmpty != false
#if !os(tvOS)
        volume.isHidden = safeAreaLayoutGuide.layoutFrame.width < 310
#endif
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit is UIStackView ? nil : hit
    }
}
