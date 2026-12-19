import AppKit

@MainActor
public final class AnimatedGIFLayerView: NSView {
    private let frames = GIFPreviewFrames()
    private var requestedPlayback = false
    private var requestedFPS = 1
    private var requiresActiveApp = true
    private var currentFrame = 0
    private var gifTimer: Timer?
    private var playbackFPS = 0
    private var observers: [NSObjectProtocol] = []

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layer?.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if let window {
            for name in [NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                         NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if note.name == NSWindow.willCloseNotification { self.stopPlayback() }
                        else { self.refreshPlayback() }
                    }
                })
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                         NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshPlayback() }
                })
            }
        }
        refreshFrameSizing()
        refreshPlayback()
    }

    public override func layout() {
        super.layout()
        refreshFrameSizing()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layer?.contentsScale = window?.backingScaleFactor ?? 2
        refreshFrameSizing()
    }

    private func refreshFrameSizing() {
        if frames.updateViewport(size: bounds.size, backingScale: window?.backingScaleFactor ?? 2) {
            layer?.contents = frames.image(at: currentFrame)
        }
    }

    public func configure(path: String, fps: Int, maxPixelSize: Int, plays: Bool, requiresActiveApp: Bool = true) {
        if frames.load(path: path, maximumPixelSize: maxPixelSize) {
            stopPlayback()
            currentFrame = 0
            refreshFrameSizing()
            layer?.contents = frames.image(at: 0)
        }

        requestedPlayback = plays
        requestedFPS = fps
        self.requiresActiveApp = requiresActiveApp
        refreshPlayback()
    }

    private func refreshPlayback() {
        if requestedPlayback, frames.count > 1, let window,
           window.isVisible, !window.isMiniaturized, (!requiresActiveApp || NSApp.isActive) {
            startPlayback(fps: requestedFPS)
        } else {
            stopPlayback()
        }
    }

    private func startPlayback(fps: Int) {
        let fps = max(fps, 1)
        guard gifTimer == nil || playbackFPS != fps else { return }
        stopPlayback()
        playbackFPS = fps
        let timer = Timer(timeInterval: 1.0 / Double(fps), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        gifTimer = timer
    }

    private func advanceFrame() {
        guard frames.count > 0 else { return }
        currentFrame = (currentFrame + 1) % frames.count
        layer?.contents = frames.image(at: currentFrame)
    }

    deinit {
        gifTimer?.invalidate()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    public func stopPlayback() {
        gifTimer?.invalidate()
        gifTimer = nil
        playbackFPS = 0
    }
}
