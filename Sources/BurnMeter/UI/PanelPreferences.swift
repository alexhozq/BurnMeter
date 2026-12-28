import AppKit
import SwiftUI

enum PanelTheme: String, CaseIterable {
    case system = "自动", light = "浅色", dark = "深色"
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum QuotaStyle: String, CaseIterable {
    case rings = "圆环", bars = "条形"
}

enum PanelCorner: String, CaseIterable {
    case topLeft = "左上", topRight = "右上", bottomLeft = "左下", bottomRight = "右下"

    func origin(size: CGSize, in frame: CGRect) -> CGPoint {
        let left = self == .topLeft || self == .bottomLeft
        let top = self == .topLeft || self == .topRight
        let dx = max(0, frame.width - size.width)
        let dy = max(0, frame.height - size.height)
        let x = min(12, dx / 2)
        let y = min(12, dy / 2)
        return CGPoint(x: frame.minX + (left ? x : dx - x), y: frame.minY + (top ? dy - y : y))
    }

    static func nearest(to point: CGPoint, in frame: CGRect) -> PanelCorner {
        if point.y >= frame.midY { return point.x < frame.midX ? .topLeft : .topRight }
        return point.x < frame.midX ? .bottomLeft : .bottomRight
    }
}

enum FlameDetails: String, CaseIterable {
    case minimal = "极简", cost = "燃速与费用", full = "完整信息"
}

enum PanelKey {
    static let hover = "BurnMeter.panel.hover"
    static let theme = "BurnMeter.panel.theme"
    static let style = "BurnMeter.panel.quotaStyle"
    static let opacity = "BurnMeter.panel.opacity"
    static let corner = "BurnMeter.panel.corner"
    static let locked = "BurnMeter.panel.locked"
}

struct PanelPreferences: View {
    @AppStorage(PanelKey.hover) private var hover = FlameDetails.cost
    @AppStorage(PanelKey.theme) private var theme = PanelTheme.system
    @AppStorage(PanelKey.style) private var style = QuotaStyle.rings
    @AppStorage(PanelKey.opacity) private var opacity = 0.85
    @AppStorage(PanelKey.corner) private var corner = PanelCorner.topRight
    @AppStorage(PanelKey.locked) private var locked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("外观主题", selection: $theme) {
                ForEach(PanelTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("额度样式", selection: $style) {
                ForEach(QuotaStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            HStack {
                Text("磨砂不透明度")
                Slider(value: $opacity, in: 0.35...1, step: 0.05)
                    .accessibilityLabel("磨砂不透明度")
                Text(opacity, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().frame(width: 38, alignment: .trailing)
            }
            Picker("贴边角落", selection: $corner) {
                ForEach(PanelCorner.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.disabled(locked)
            Toggle("锁定当前位置", isOn: $locked).toggleStyle(.switch)
            Text("解锁后拖动面板标题，松开时自动贴近最近的屏幕角落。")
                .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("火焰悬停", selection: $hover) {
                ForEach(FlameDetails.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .pickerStyle(.segmented)
    }
}

// Use the actual menu panel's display and visible frame (excluding Dock and menu bar).
struct PanelPlacement: NSViewRepresentable {
    @Binding var corner: PanelCorner
    let locked: Bool
    var handle = false

    final class Anchor: NSView {
        var corner: Binding<PanelCorner> = .constant(.topRight)
        var locked = false
        var handle = false
        var lastCorner: PanelCorner?
        static weak var draggingWindow: NSWindow?
        var isDragging = false
        override func hitTest(_ point: NSPoint) -> NSView? { handle && !locked ? super.hitTest(point) : nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window, !handle else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResizeNotification,
                         NSWindow.didChangeScreenNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(reposition),
                                                       name: name, object: window)
            }
            reposition()
        }

        @objc func reposition() {
            guard !handle else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window, window.isVisible,
                      let screen = window.screen, Self.draggingWindow !== window else { return }
                let point = self.corner.wrappedValue.origin(size: window.frame.size, in: screen.visibleFrame)
                if window.frame.origin != point { window.setFrameOrigin(point) }
            }
        }

        private var startMouse = NSPoint.zero
        private var startOrigin = NSPoint.zero
        override func mouseDown(with event: NSEvent) {
            guard handle, !locked, let window else { return }
            startMouse = NSEvent.mouseLocation
            startOrigin = window.frame.origin
            Self.draggingWindow = window
            isDragging = true
        }
        override func mouseDragged(with event: NSEvent) {
            guard isDragging, !locked, let window else { return }
            let mouse = NSEvent.mouseLocation
            window.setFrameOrigin(CGPoint(x: startOrigin.x + mouse.x - startMouse.x,
                                          y: startOrigin.y + mouse.y - startMouse.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard isDragging, let window, let screen = window.screen ?? NSScreen.main else { return }
            Self.draggingWindow = nil
            isDragging = false
            if !locked {
                corner.wrappedValue = .nearest(to: CGPoint(x: window.frame.midX, y: window.frame.midY),
                                               in: screen.visibleFrame)
            }
            window.setFrameOrigin(corner.wrappedValue.origin(size: window.frame.size, in: screen.visibleFrame))
        }
    }

    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.handle = handle
        return view
    }

    func updateNSView(_ view: Anchor, context: Context) {
        view.corner = $corner
        view.locked = locked
        if view.lastCorner != corner {
            view.lastCorner = corner
            view.reposition()
        }
    }
}
