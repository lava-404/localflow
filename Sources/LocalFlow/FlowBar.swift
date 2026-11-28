import AppKit
import Combine
import SwiftUI

/// Small floating pill that shows recording / processing state. Never takes focus.
final class FlowPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FlowBarController {
    private let panel: FlowPanel
    private var cancellables = Set<AnyCancellable>()
    private let controller: DictationController
    private let settings = SettingsStore.shared

    init(controller: DictationController) {
        self.controller = controller
        panel = FlowPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 52),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: FlowBarView(controller: controller))
        host.frame = panel.contentRect(forFrameRect: panel.frame)
        panel.contentView = host

        controller.$phase.receive(on: DispatchQueue.main).sink { [weak self] phase in self?.apply(phase) }.store(in: &cancellables)
        settings.$data.map(\.showBarWhenIdle).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.apply(controller.phase) }.store(in: &cancellables)
    }

    private func apply(_ phase: DictationController.Phase) {
        var interactive = false
        var visible = true
        switch phase {
        case .idle: visible = settings.data.showBarWhenIdle
        case .recording(let locked): interactive = locked
        default: break
        }
        panel.ignoresMouseEvents = !interactive
        if visible { position(); panel.orderFrontRegardless() } else { panel.orderOut(nil) }
    }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.minY + 24))
    }
}

struct FlowBarView: View {
    @ObservedObject var controller: DictationController

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            content
                .padding(.horizontal, 16)
                .frame(height: 40)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: controller.phase)
    }

    @ViewBuilder private var content: some View {
        switch controller.phase {
        case .idle:
            Capsule().fill(.secondary.opacity(0.6)).frame(width: 36, height: 5)
        case .recording(let locked):
            HStack(spacing: 12) {
                Waveform(levels: controller.levels)
                    .frame(width: 112, height: 22)
                if locked {
                    Button { controller.handle(.cancel) } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                        .buttonStyle(.plain).help("Cancel (Esc)")
                    Button { controller.stopAndProcess() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 11)).foregroundStyle(.white)
                            .frame(width: 22, height: 22).background(Circle().fill(Color.red))
                    }.buttonStyle(.plain).help("Stop and insert")
                } else {
                    Text("Listening").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
            }
        case .processing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Writing…").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
        case .message(let text, let isError):
            HStack(spacing: 8) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(isError ? Color.orange : Color.secondary)
                Text(text).font(.system(size: 12, weight: .medium)).lineLimit(2).frame(maxWidth: 240, alignment: .leading)
            }
        }
    }
}

struct Waveform: View {
    let levels: [Float]
    var body: some View {
        GeometryReader { geo in
            let count = levels.count
            let barWidth = geo.size.width / CGFloat(count * 2)
            HStack(alignment: .center, spacing: barWidth) {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: barWidth, height: max(3, CGFloat(levels[i]) * geo.size.height))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .center)
        }
    }
}
