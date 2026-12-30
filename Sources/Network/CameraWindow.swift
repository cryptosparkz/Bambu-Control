import AppKit
import AVFoundation

/// A printer owns its own camera window. No stream runs until the user opens it.
/// Closing the window or losing the printer discards both the frame and the credentials.
@MainActor
final class CameraWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var config: CameraConfig?
    private var client: RTSPCameraClient?
    private var surface: CameraSurface?
    private var failed = false

    func show(config printer: PrinterConfig, accessCode: String) {
        guard LAN.isAddress(printer.host), PrinterConfig.isSerial(printer.serial), !accessCode.isEmpty else { return }
        if let window, config?.serial == printer.serial, config?.host == printer.host {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }

        close()
        config = CameraConfig(host: printer.host, serial: printer.serial, accessCode: accessCode)
        let frame = NSRect(x: 0, y: 0, width: 720, height: 405)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "\(printer.name) Camera"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.backgroundColor = .black
        window.contentMinSize = NSSize(width: 320, height: 180)
        window.contentAspectRatio = frame.size
        let surface = CameraSurface(frame: frame)
        surface.retry.target = self
        surface.retry.action = #selector(retry)
        self.surface = surface
        window.contentView = surface
        window.center()
        self.window = window
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        start()
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        stop()
        window?.delegate = nil
        window = nil
        config = nil
        surface = nil
        failed = false
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window else { return }
        if window.occlusionState.contains(.visible) {
            start()
        } else {
            stop()
        }
    }

    @objc private func retry() {
        failed = false
        start()
    }

    private func start() {
        guard !failed, client == nil, let config else { return }
        surface?.connecting()
        let client = RTSPCameraClient(config)
        client.onEvent = { [weak self, weak client] event in
            MainActor.assumeIsolated {
                guard let self, let client, client === self.client else { return }
                self.handle(event)
            }
        }
        self.client = client
        client.start()
    }

    private func stop() {
        client?.onEvent = nil
        client?.stop()
        client = nil
        surface?.clearFrame()
    }

    private func handle(_ event: CameraEvent) {
        switch event {
        case .started(let detail, let size):
            window?.subtitle = detail
            if size.width > 0, size.height > 0 { window?.contentAspectRatio = size }
        case .video(let sample, let keyframe):
            surface?.show(sample, keyframe: keyframe)
        case .failed(let error):
            stop()
            failed = true
            window?.subtitle = "Camera unavailable"
            surface?.showFailure(error.message)
        }
    }
}

private final class CameraSurface: NSView {
    private let video = AVSampleBufferDisplayLayer()
    private let spinner = NSProgressIndicator()
    private let message = NSTextField(wrappingLabelWithString: "")
    let retry = NSButton(title: "Try Again", target: nil, action: nil)
    private let overlay = NSStackView()
    private var needsKeyframe = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = CALayer()
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        video.frame = bounds
        video.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        video.videoGravity = .resizeAspect
        layer?.addSublayer(video)

        appearance = NSAppearance(named: .darkAqua)
        message.alignment = .center
        message.textColor = .white
        spinner.style = .spinning
        spinner.controlSize = .regular
        overlay.orientation = .vertical
        overlay.alignment = .centerX
        overlay.spacing = 12
        overlay.addArrangedSubview(spinner)
        overlay.addArrangedSubview(message)
        overlay.addArrangedSubview(retry)
        overlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(overlay)
        NSLayoutConstraint.activate([
            overlay.centerXAnchor.constraint(equalTo: centerXAnchor),
            overlay.centerYAnchor.constraint(equalTo: centerYAnchor),
            overlay.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.85)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func connecting() {
        message.stringValue = "Connecting to camera…"
        overlay.isHidden = false
        retry.isHidden = true
        spinner.isHidden = false
        spinner.startAnimation(nil)
    }

    func showFailure(_ description: String) {
        message.stringValue = description
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        retry.isHidden = false
        overlay.isHidden = false
    }

    func show(_ sample: CMSampleBuffer, keyframe: Bool) {
        let renderer = video.sampleBufferRenderer
        if renderer.status == .failed || renderer.requiresFlushToResumeDecoding {
            renderer.flush()
            needsKeyframe = true
        }
        if needsKeyframe {
            guard keyframe else { return }
            spinner.stopAnimation(nil)
            overlay.isHidden = true
            needsKeyframe = false
        }
        renderer.enqueue(sample)
    }

    func clearFrame() {
        spinner.stopAnimation(nil)
        video.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        needsKeyframe = true
    }
}
