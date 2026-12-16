import AppKit
import CommHarnessCore
import SwiftUI

/// Non-activating floating NSPanel — appears over Slack/apps without stealing keyboard focus.
public final class NonActivatingPanel: NSPanel {
    public init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.isFloatingPanel = true
        self.level = .floating
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = true
        self.hidesOnDeactivate = false
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }
}

@MainActor
public final class OverlayController: ObservableObject {
    @Published public var currentDecision: EvaluationDecision?
    @Published public var rewriteResult: RewriteResult?
    @Published public var isLoadingRewrite: Bool = false
    @Published public var cooldownRemaining: Int = 0

    private var chipPanel: NonActivatingPanel?
    private var detailPanel: NonActivatingPanel?
    private var cooldownTimer: Timer?

    public var onApplyText: ((String) -> Void)?
    public var onRequestRewrite: ((String) -> Void)? // mode: "minimal_edit" | "condense" | "buy_time"
    public var onParkDraft: ((Int) -> Void)?
    public var onLogNoAction: (() -> Void)?
    public var onSendOriginal: (() -> Void)?
    public var onOpenScratchpad: (() -> Void)?

    public init() {}

    public func updateChip(decision: EvaluationDecision?) {
        self.currentDecision = decision
        guard let decision else {
            hideChip()
            return
        }
        if decision.presentation.dotStyle == "hidden" && decision.presentation.chipText.isEmpty {
            hideChip()
            return
        }
        showChip(decision: decision)
    }

    public func showInterventionPanel(decision: EvaluationDecision, rewrite: RewriteResult? = nil) {
        self.currentDecision = decision
        self.rewriteResult = rewrite
        startCooldown(seconds: decision.cooldownSeconds)

        if detailPanel == nil {
            let panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 270))
            self.detailPanel = panel
        }
        guard let panel = detailPanel else { return }

        let view = InterventionPanelView(controller: self)
        panel.contentView = NSHostingView(rootView: view)
        positionBottomRight(panel: panel, yOffset: 84)
        panel.orderFrontRegardless()
    }

    public func hideAll() {
        hideChip()
        hideDetailPanel()
    }

    public func hideChip() {
        chipPanel?.orderOut(nil)
    }

    public func hideDetailPanel() {
        cooldownTimer?.invalidate()
        cooldownTimer = nil
        detailPanel?.orderOut(nil)
    }

    private func showChip(decision: EvaluationDecision) {
        if chipPanel == nil {
            let panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 32))
            self.chipPanel = panel
        }
        guard let panel = chipPanel else { return }

        let view = StealthChipView(
            presentation: decision.presentation,
            onTap: { [weak self] in
                guard let self, let dec = self.currentDecision else { return }
                self.showInterventionPanel(decision: dec, rewrite: self.rewriteResult)
                if self.rewriteResult == nil && dec.severity != .c3 {
                    self.onRequestRewrite?(dec.decisionSupport?.detected == true ? "buy_time" : "minimal_edit")
                }
            }
        )
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        panel.setContentSize(NSSize(width: max(42, size.width + 8), height: max(28, size.height + 4)))
        panel.contentView = hosting
        positionBottomRight(panel: panel, yOffset: 42)
        panel.orderFrontRegardless()
    }

    private func positionBottomRight(panel: NSPanel, yOffset: CGFloat) {
        guard let screen = NSScreen.main else { return }
        let frame = screen.visibleFrame
        let x = frame.maxX - panel.frame.width - 20
        let y = frame.minY + yOffset
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func startCooldown(seconds: Int) {
        cooldownTimer?.invalidate()
        cooldownRemaining = seconds
        guard seconds > 0 else { return }
        cooldownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.cooldownRemaining > 0 {
                    self.cooldownRemaining -= 1
                } else {
                    self.cooldownTimer?.invalidate()
                    self.cooldownTimer = nil
                }
            }
        }
    }
}

struct StealthChipView: View {
    let presentation: DisplayPresentation
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                if !presentation.chipText.isEmpty {
                    Text(presentation.chipText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(presentation.stealthMode ? Color.secondary : Color.primary)
                        .lineLimit(1)
                }
                if !presentation.audienceBadge.isEmpty && presentation.audienceBadge != "·" {
                    Text(presentation.audienceBadge)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(presentation.stealthMode ? 0.12 : 0.18), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private var dotColor: Color {
        switch presentation.dotStyle {
        case "red": return Color.red.opacity(0.85)
        case "amber": return Color.orange.opacity(0.85)
        case "muted_alert": return Color.primary.opacity(0.7) // Monochrome in Office Stealth mode
        default: return Color.secondary.opacity(0.65)
        }
    }
}

struct InterventionPanelView: View {
    @ObservedObject var controller: OverlayController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let dec = controller.currentDecision {
                HStack {
                    Circle()
                        .fill(dec.presentation.stealthMode ? Color.primary.opacity(0.65) : (dec.verdict == .red ? Color.red : Color.orange))
                        .frame(width: 8, height: 8)
                    Text(dec.presentation.headline.isEmpty ? "draft check" : dec.presentation.headline)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(dec.presentation.audienceBadge)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                    Button("✕") { controller.hideDetailPanel() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let sub = dec.presentation.subline, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                if let ifThen = dec.ifThenReminder, !dec.presentation.stealthMode {
                    Text("Your rule: \(ifThen)")
                        .font(.system(size: 11, weight: .medium))
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                }

                if let firstMem = dec.recalledMemories.first {
                    Text("\(dec.presentation.stealthMode ? "note" : "Second Brain"): \(firstMem.title) — \(firstMem.excerpt)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                if controller.isLoadingRewrite {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.6)
                        Text("Drafting option…").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                } else if let rw = controller.rewriteResult {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rw.rewritten)
                            .font(.system(size: 12))
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
                        if !rw.passedInvariants && !rw.rejectedReasons.isEmpty {
                            Text("Check: \(rw.rejectedReasons.joined(separator: ", "))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                // Action row: Apply / Buy Time / Park (Wait) / Original
                HStack(spacing: 6) {
                    if let rw = controller.rewriteResult, dec.severity != .c3 {
                        Button("Apply") {
                            controller.onApplyText?(rw.rewritten)
                            controller.hideDetailPanel()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else if dec.severity != .c3 {
                        Button("Tighten") { controller.onRequestRewrite?("minimal_edit") }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }

                    Button("Buy Time") {
                        controller.onRequestRewrite?("buy_time")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Wait 20m") {
                        controller.onParkDraft?(20)
                        controller.hideDetailPanel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Spacer()

                    if dec.severity == .c3 && controller.cooldownRemaining > 0 {
                        Text("\(controller.cooldownRemaining)s")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Keep") {
                            controller.onSendOriginal?()
                            controller.hideDetailPanel()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 380)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
    }
}
