import AppKit

final class PieWindowController: NSWindowController, NSToolbarDelegate {
    private let pieController = PieViewController()
    private let slider = NSSlider(value: 1, minValue: 0, maxValue: 2, target: nil, action: nil)

    private let modeControl = NSSegmentedControl(labels: ["Whole", "Slice"], trackingMode: .selectOne, target: nil, action: nil)

    private static let mode = NSToolbarItem.Identifier("mode")
    private static let replay = NSToolbarItem.Identifier("replay")
    private static let freshness = NSToolbarItem.Identifier("freshness")
    private static let turntable = NSToolbarItem.Identifier("turntable")
    private static let reset = NSToolbarItem.Identifier("reset")
    private static let quickLook = NSToolbarItem.Identifier("quickLook")

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Blackberry Pie"
        window.subtitle = "Fresh out of the oven"
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 640, height: 480)
        window.backgroundColor = .black
        window.contentViewController = pieController
        window.setContentSize(NSSize(width: 1180, height: 780))
        window.center()
        window.setFrameAutosaveName("PieWindow")
        super.init(window: window)

        pieController.freshnessChanged = { [weak self] value in self?.slider.floatValue = value }
        pieController.modeChanged = { [weak self] value in
            self?.modeControl.selectedSegment = value
            self?.window?.subtitle = value == 0 ? "Fresh out of the oven" : "The first slice"
        }
        let toolbar = NSToolbar(identifier: "PieToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.mode, Self.replay, .flexibleSpace, Self.freshness, Self.turntable, Self.reset, Self.quickLook]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case Self.freshness:
            slider.target = pieController
            slider.action = #selector(PieViewController.freshnessSliderChanged(_:))
            slider.controlSize = .small
            let icon = NSImageView(image: NSImage(systemSymbolName: "flame", accessibilityDescription: nil) ?? NSImage())
            icon.contentTintColor = .secondaryLabelColor
            let stack = NSStackView(views: [icon, slider])
            stack.spacing = 6
            stack.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
            slider.widthAnchor.constraint(equalToConstant: 130).isActive = true
            item.view = stack
            item.label = "Freshness"
            item.toolTip = "Freshness"
        case Self.mode:
            modeControl.selectedSegment = 0
            modeControl.target = pieController
            modeControl.action = #selector(PieViewController.modeControlChanged(_:))
            item.view = modeControl
            item.label = "Model"
            item.toolTip = "Model"
        case Self.replay:
            configure(item, "Cut a Slice", "play.fill", #selector(PieViewController.replayCut(_:)))
        case Self.turntable:
            configure(item, "Turntable", "arrow.triangle.2.circlepath", #selector(PieViewController.toggleTurntable(_:)))
        case Self.reset:
            configure(item, "Reset View", "scope", #selector(PieViewController.resetView(_:)))
        case Self.quickLook:
            configure(item, "Quick Look", "eye", #selector(PieViewController.quickLookModel(_:)))
        default:
            return nil
        }
        return item
    }

    private func configure(_ item: NSToolbarItem, _ label: String, _ symbol: String, _ action: Selector) {
        item.label = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.isBordered = true
        item.target = pieController
        item.action = action
    }
}
