import AppKit
import Metal
import QuickLookUI
import SceneKit

final class PieViewController: NSViewController, SCNSceneRendererDelegate, NSMenuItemValidation, QLPreviewPanelDataSource {
    var freshnessChanged: ((Float) -> Void)?
    var modeChanged: ((Int) -> Void)?

    private var scenes: [PieScene?] = [nil, nil]
    private var device: MTLDevice?
    private var mode = 0
    private var pie: PieScene? { scenes[mode] }
    private var modelURL: URL? { pie?.modelURL }
    private var sceneView: SCNView?
    private var lastTime: TimeInterval?
    private var clock: TimeInterval = 0
    private var showClock: Float = 0
    private var spins: [Double] = [0, 0]
    private var turntables = [true, false]
    private var freshness: Float = 1

    private static func makeScene(_ mode: Int, device: MTLDevice) -> PieScene? {
        let bundle = Bundle.main
        if mode == 0 {
            guard let url = bundle.url(forResource: "BlackberryPie", withExtension: "usdz") else { return nil }
            return try? PieScene(modelURL: url, device: device)
        }
        guard let url = bundle.url(forResource: "BlackberryPieSliced", withExtension: "usdz"),
            let json = bundle.url(forResource: "SliceShow", withExtension: "json"),
            let tracks = bundle.url(forResource: "SliceShow", withExtension: "bin")
        else { return nil }
        return try? PieScene(modelURL: url, device: device, show: (json, tracks))
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 1180, height: 780)
        guard let device = MTLCreateSystemDefaultDevice(), let pie = PieViewController.makeScene(0, device: device) else {
            let label = NSTextField(labelWithString: "The pie could not be loaded.")
            label.alignment = .center
            label.frame = frame
            view = label
            return
        }
        self.device = device
        scenes[0] = pie
        let sceneView = SCNView(frame: frame, options: [SCNView.Option.preferredDevice.rawValue: device])
        sceneView.scene = pie.scene
        sceneView.pointOfView = pie.cameraNode
        sceneView.backgroundColor = .black
        sceneView.antialiasingMode = .multisampling4X
        sceneView.preferredFramesPerSecond = 60
        sceneView.rendersContinuously = true
        sceneView.isPlaying = true
        sceneView.delegate = self
        sceneView.allowsCameraControl = true
        configureCameraControl(sceneView)
        self.sceneView = sceneView
        view = sceneView
        if UserDefaults.standard.integer(forKey: "startMode") == 1 {
            DispatchQueue.main.async { [weak self] in self?.setMode(1) }
        }
    }

    private func configureCameraControl(_ sceneView: SCNView) {
        let controller = sceneView.defaultCameraController
        controller.interactionMode = .orbitTurntable
        controller.target = pie?.target ?? SCNVector3Zero
        controller.inertiaEnabled = true
        controller.minimumVerticalAngle = 2
        controller.maximumVerticalAngle = 88
        controller.automaticTarget = false
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let pie else { return }
        let delta = min(time - (lastTime ?? time), 0.1)
        lastTime = time
        clock += delta
        if turntables[mode] {
            spins[mode] += delta * 0.14
            pie.pieNode.eulerAngles.y = CGFloat(spins[mode])
        }
        pie.update(time: clock, spin: spins[mode])
        if let show = pie.show {
            showClock += Float(delta)
            show.update(time: min(showClock, show.duration), delta: Float(delta))
        }
    }

    func setMode(_ value: Int) {
        guard value != mode, let device, let sceneView else { return }
        if scenes[value] == nil { scenes[value] = PieViewController.makeScene(value, device: device) }
        guard let next = scenes[value] else { return }
        mode = value
        next.steam.amount = freshness
        showClock = 0
        sceneView.scene = next.scene
        sceneView.pointOfView = next.cameraNode
        configureCameraControl(sceneView)
        modeChanged?(value)
        if QLPreviewPanel.sharedPreviewPanelExists(), QLPreviewPanel.shared().isVisible { QLPreviewPanel.shared().reloadData() }
    }

    @objc func modeControlChanged(_ sender: NSSegmentedControl) { setMode(sender.selectedSegment) }
    @objc func showWholePie(_ sender: Any?) { setMode(0) }
    @objc func showSlice(_ sender: Any?) { setMode(1) }
    @objc func replayCut(_ sender: Any?) {
        if mode == 0 { setMode(1) }
        showClock = 0
    }

    private func setFreshness(_ value: Float) {
        freshness = max(0, min(2, value))
        pie?.steam.amount = freshness
        freshnessChanged?(freshness)
    }

    @objc func freshnessSliderChanged(_ sender: NSSlider) { setFreshness(sender.floatValue) }
    @objc func moreSteam(_ sender: Any?) { setFreshness(freshness + 0.25) }
    @objc func lessSteam(_ sender: Any?) { setFreshness(freshness - 0.25) }
    @objc func toggleTurntable(_ sender: Any?) { turntables[mode].toggle() }

    @objc func resetView(_ sender: Any?) {
        guard let pie, let sceneView else { return }
        pie.placeCamera(azimuth: pie.home.azimuth, elevation: pie.home.elevation, distance: pie.home.distance)
        sceneView.pointOfView = pie.cameraNode
        configureCameraControl(sceneView)
    }

    @objc func revealModel(_ sender: Any?) {
        guard let modelURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([modelURL])
    }

    @objc func exportModel(_ sender: Any?) {
        guard let modelURL, let window = view.window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = modelURL.lastPathComponent
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let destination = panel.url else { return }
            try? FileManager.default.removeItem(at: destination)
            try? FileManager.default.copyItem(at: modelURL, to: destination)
        }
    }

    @objc func quickLookModel(_ sender: Any?) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleTurntable(_:)) {
            menuItem.state = turntables[mode] ? .on : .off
        } else if menuItem.action == #selector(showWholePie(_:)) {
            menuItem.state = mode == 0 ? .on : .off
        } else if menuItem.action == #selector(showSlice(_:)) {
            menuItem.state = mode == 1 ? .on : .off
        }
        return pie != nil
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { modelURL != nil }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { modelURL == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        modelURL as NSURL?
    }
}
