import AppKit

/// Visual content + drag/click handling for one HUD panel.
final class HUDContentView: NSView {
    var onToggle: (() -> Void)?
    var onDragEnded: ((NSWindow) -> Void)?
    var onShowContextMenu: ((NSView, NSEvent) -> Void)?
    var isInteractive = false
    var dragThreshold: CGFloat = 4
    /// Screen this HUD instance belongs to (drag stays within it).
    weak var assignedScreen: NSScreen?

    /// Matches the visible rounded pill (panel is slightly larger for padding).
    private var backdropSize: CGFloat = 140
    private var sizeConstraints: [NSLayoutConstraint] = []
    private var iconConstraints: [NSLayoutConstraint] = []
    private static let cornerRadius: CGFloat = 36

    /// System Liquid Glass on macOS 26+; falls back to a tinted `NSVisualEffectView` pre-26.
    private let backdrop = NSView()
    /// An `NSGlassEffectView` on macOS 26+, untyped here so the property doesn't force
    /// every reference site to be `#available`-gated.
    private var glass: NSView?
    /// Border/recording ring, layered above the glass (glass manages its own internal layers).
    private let ring = NSView()
    private let iconView = NSImageView()
    private let captionLabel = NSTextField(labelWithString: "")
    /// Red “update available” badge on the top-right of the pill.
    private let updateBadge = NSView()

    private var mouseDownScreenPoint: NSPoint?
    private var windowOriginAtDown: NSPoint?
    private var isDragging = false
    private var isRecording = false

    /// True between left mouseDown and mouseUp (keep the panel interactive while dragging).
    var isHandlingMouseSession: Bool { mouseDownScreenPoint != nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)

        if #available(macOS 26.0, *) {
            // No opaque view behind the glass: an opaque backing would sample only its
            // own static color and travel with the window, killing the live desktop
            // refraction/specular that makes glass read as glass while dragging.
            // `tintColor` washes the glass without blocking what's actually behind it.
            let glassView = NSGlassEffectView()
            glassView.cornerRadius = Self.cornerRadius
            glassView.style = .regular
            glassView.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(glassView)
            NSLayoutConstraint.activate([
                glassView.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                glassView.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                glassView.topAnchor.constraint(equalTo: backdrop.topAnchor),
                glassView.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            ])
            glass = glassView
        } else {
            backdrop.wantsLayer = true
            backdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
            backdrop.layer?.cornerRadius = Self.cornerRadius
            backdrop.layer?.masksToBounds = true

            let material = NSVisualEffectView()
            material.material = .hudWindow
            material.blendingMode = .withinWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = Self.cornerRadius
            material.layer?.masksToBounds = true
            material.alphaValue = 0.35
            material.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(material)
            NSLayoutConstraint.activate([
                material.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                material.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                material.topAnchor.constraint(equalTo: backdrop.topAnchor),
                material.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            ])
        }

        ring.wantsLayer = true
        ring.layer?.backgroundColor = NSColor.clear.cgColor
        ring.layer?.cornerRadius = Self.cornerRadius
        ring.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ring)

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .white
        iconView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iconView)

        captionLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        captionLabel.textColor = NSColor.white.withAlphaComponent(0.95)
        captionLabel.alignment = .center
        captionLabel.isSelectable = false
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionLabel)

        updateBadge.wantsLayer = true
        updateBadge.layer?.backgroundColor = NSColor.systemRed.cgColor
        updateBadge.layer?.cornerRadius = 6
        updateBadge.layer?.masksToBounds = true
        updateBadge.isHidden = true
        updateBadge.translatesAutoresizingMaskIntoConstraints = false
        // Above material / icon so the red dot stays readable.
        addSubview(updateBadge)

        sizeConstraints = [backdrop.widthAnchor.constraint(equalToConstant: backdropSize),
                           backdrop.heightAnchor.constraint(equalToConstant: backdropSize)]
        iconConstraints = [iconView.widthAnchor.constraint(equalToConstant: 72),
                           iconView.heightAnchor.constraint(equalToConstant: 72)]
        NSLayoutConstraint.activate(sizeConstraints + iconConstraints + [
            backdrop.centerXAnchor.constraint(equalTo: centerXAnchor),
            backdrop.centerYAnchor.constraint(equalTo: centerYAnchor),

            ring.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            ring.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            ring.topAnchor.constraint(equalTo: backdrop.topAnchor),
            ring.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),

            iconView.centerXAnchor.constraint(equalTo: backdrop.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: backdrop.centerYAnchor, constant: -10),

            captionLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 6),
            captionLabel.centerXAnchor.constraint(equalTo: backdrop.centerXAnchor),
            captionLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backdrop.leadingAnchor, constant: 8),
            captionLabel.trailingAnchor.constraint(lessThanOrEqualTo: backdrop.trailingAnchor, constant: -8),

            updateBadge.widthAnchor.constraint(equalToConstant: 12),
            updateBadge.heightAnchor.constraint(equalToConstant: 12),
            updateBadge.topAnchor.constraint(equalTo: backdrop.topAnchor, constant: 12),
            updateBadge.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureToast(
        muted: Bool,
        hold: HUDHoldKind = .none,
        updateAvailable: Bool = false,
        recording: Bool = false,
        large: Bool = false,
        highContrast: Bool = false
    ) {
        isRecording = recording
        backdropSize = large ? 210 : 140
        sizeConstraints.forEach { $0.constant = backdropSize }
        iconConstraints.forEach { $0.constant = large ? 108 : 72 }
        captionLabel.font = .systemFont(ofSize: large ? 20 : 13, weight: .semibold)
        setAccessibilityElement(isInteractive)
        setAccessibilityRole(.button)
        setAccessibilityLabel(muted ? L10n.menuUnmuteMic : L10n.menuMuteMic)
        setAccessibilityValue(muted ? L10n.hudMuted : L10n.hudUnmuted)
        let name = muted ? "mic.slash.fill" : "mic.fill"
        let config = NSImage.SymbolConfiguration(pointSize: 58, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        iconView.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        iconView.contentTintColor = .white

        if let holdCaption = hold.caption {
            captionLabel.stringValue = holdCaption
        } else {
            captionLabel.stringValue = muted ? L10n.hudMuted : L10n.hudUnmuted
        }

        let holding = hold != .none
        if #available(macOS 26.0, *), let glass = glass as? NSGlassEffectView {
            // Regular glass can become nearly white over a bright window, making the white
            // microphone disappear. A restrained dark tint preserves refraction while keeping
            // the symbol and caption legible on both light and dark backgrounds.
            let tintAlpha: CGFloat
            if holding {
                tintAlpha = muted ? 0.42 : 0.34
            } else {
                tintAlpha = muted ? 0.34 : 0.28
            }
            glass.tintColor = NSColor.black.withAlphaComponent(tintAlpha)
            glass.alphaValue = 0.9
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = isInteractive
            }
        } else {
            backdrop.layer?.backgroundColor = muted
                ? NSColor.black.withAlphaComponent(holding ? 0.72 : 0.62).cgColor
                : NSColor.black.withAlphaComponent(holding ? 0.60 : 0.50).cgColor
        }
        ring.layer?.backgroundColor = highContrast ? NSColor.black.cgColor : nil
        if recording {
            ring.layer?.borderWidth = 2.5
            ring.layer?.borderColor = NSColor.systemRed.cgColor
        } else if highContrast {
            ring.layer?.borderWidth = 3
            ring.layer?.borderColor = NSColor.white.cgColor
        } else if holding {
            ring.layer?.borderWidth = 2
            ring.layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        } else {
            ring.layer?.borderWidth = 0
            ring.layer?.borderColor = nil
        }

        setUpdateAvailable(updateAvailable)

        if isInteractive {
            toolTip = L10n.hudTooltipInteractive
        } else if holding {
            toolTip = L10n.hudTooltipHolding
        } else {
            toolTip = nil
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isInteractive, let onToggle else { return false }
        onToggle()
        return true
    }

    func setUpdateAvailable(_ available: Bool) {
        updateBadge.isHidden = !available
    }

    func setStopWarningBlinking(_ active: Bool) {
        guard let layer = ring.layer else { return }
        if active {
            guard layer.animation(forKey: "stopWarningBlink") == nil else { return }
            let resting = NSColor.systemRed.withAlphaComponent(0.15).cgColor
            let flash = NSColor.systemOrange.cgColor
            let blink = CAKeyframeAnimation(keyPath: "borderColor")
            blink.values = [resting, flash, resting, flash, resting, resting]
            blink.keyTimes = [0, 0.08, 0.16, 0.24, 0.32, 1]
            blink.duration = 1.6
            blink.calculationMode = .discrete
            blink.repeatCount = .infinity
            layer.add(blink, forKey: "stopWarningBlink")
        } else {
            layer.removeAnimation(forKey: "stopWarningBlink")
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Global screen point on the visible rounded pill?
    func containsInteractiveScreenPoint(_ screenPoint: NSPoint) -> Bool {
        guard let window, window.isVisible, window.frame.contains(screenPoint) else { return false }
        let local = convert(window.convertPoint(fromScreen: screenPoint), from: nil)
        return roundedPillPath.contains(local)
    }

    private var roundedPillBounds: NSRect {
        let s = backdropSize
        return NSRect(
            x: (bounds.width - s) / 2,
            y: (bounds.height - s) / 2,
            width: s,
            height: s
        )
    }

    private var roundedPillPath: NSBezierPath {
        NSBezierPath(roundedRect: roundedPillBounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
    }

    override func resetCursorRects() {
        if isInteractive {
            addCursorRect(roundedPillBounds, cursor: .openHand)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isInteractive || isRecording else { return super.hitTest(point) }
        // Content view is the window root (no superview); point is already local.
        // Own the whole pill so icon/caption don’t steal the drag.
        return roundedPillPath.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isInteractive, let window, event.type == .leftMouseDown else {
            super.mouseDown(with: event)
            return
        }
        mouseDownScreenPoint = NSEvent.mouseLocation
        windowOriginAtDown = window.frame.origin
        isDragging = false
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isInteractive,
              let window,
              let startScreen = mouseDownScreenPoint,
              let startOrigin = windowOriginAtDown
        else {
            super.mouseDragged(with: event)
            return
        }

        let now = NSEvent.mouseLocation
        let dx = now.x - startScreen.x
        let dy = now.y - startScreen.y
        if !isDragging, hypot(dx, dy) >= dragThreshold {
            isDragging = true
        }
        guard isDragging else { return }

        var origin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
        let boundsScreen = assignedScreen ?? window.screen
        if let boundsScreen {
            origin = clamp(origin, size: window.frame.size, to: boundsScreen.visibleFrame)
        }
        window.setFrameOrigin(origin)
    }

    override func mouseUp(with event: NSEvent) {
        if isInteractive, event.type == .leftMouseUp, mouseDownScreenPoint != nil {
            NSCursor.pop()
            if isDragging, let window {
                onDragEnded?(window)
            } else {
                onToggle?()
            }
            mouseDownScreenPoint = nil
            windowOriginAtDown = nil
            isDragging = false
            window?.invalidateCursorRects(for: self)
        } else {
            super.mouseUp(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard isInteractive || isRecording else {
            super.rightMouseDown(with: event)
            return
        }
        onShowContextMenu?(self, event)
    }

    private func clamp(_ origin: NSPoint, size: NSSize, to visible: NSRect) -> NSPoint {
        let minX = visible.minX
        let maxX = visible.maxX - size.width
        let minY = visible.minY
        let maxY = visible.maxY - size.height
        return NSPoint(
            x: min(max(origin.x, minX), max(maxX, minX)),
            y: min(max(origin.y, minY), max(maxY, minY))
        )
    }
}
