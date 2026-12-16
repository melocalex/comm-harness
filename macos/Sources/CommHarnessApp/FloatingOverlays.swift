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
    @Published var privateMode = true
    @Published var previewVisible = false
    private var previewTask: Task<Void,Never>?
    func maskPreview() {
        previewTask?.cancel()
        previewVisible = false
    }
    func peek() {
        maskPreview()
        previewVisible = true
        previewTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.previewVisible = false
        }
    }

    @Published public var currentDecision: EvaluationDecision?
    @Published public var rewriteResult: RewriteResult?
    @Published public var isLoadingRewrite: Bool = false
    @Published public var cooldownRemaining: Int = 0

    private var chipPanel: NonActivatingPanel?
    private var statusText: String?

    func showStatus(_ text: String, ready: Bool, action: @escaping () -> Void) {
        if privateMode && text == "CGuard · Connected" { hideChip(); return }
        if statusText == text, chipPanel?.isVisible == true { return }
        let panel = chipPanel ?? NonActivatingPanel(contentRect: .zero)
        chipPanel = panel
        statusText = text
        let view = Button(action: action) {
            Label(text, systemImage: ready ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(ready ? Color.mint : Color.orange)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(Color.black.opacity(0.9), in: Capsule())
        }.buttonStyle(.plain).fixedSize()
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        positionBottomRight(panel: panel, yOffset: 14)
        panel.orderFrontRegardless()
    }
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

    public var isPanelVisible: Bool {
        detailPanel?.isVisible == true
    }

    public func showInterventionPanel(decision: EvaluationDecision, rewrite: RewriteResult? = nil, resetCooldown: Bool = true) {
        self.currentDecision = decision
        if let rewrite {
            self.rewriteResult = rewrite
        }
        let targetCooldown = max(decision.cooldownSeconds, (decision.severity >= .c2 || decision.action == .holdBurstNewline) ? 5 : 0)
        if resetCooldown || detailPanel?.isVisible != true {
            startCooldown(seconds: targetCooldown)
        }

        let alreadyVisible = detailPanel?.isVisible == true
        if detailPanel == nil {
            let panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 240))
            panel.contentView = NSHostingView(rootView: InterventionPanelView(controller: self))
            self.detailPanel = panel
        }
        guard let panel = detailPanel else { return }

        if let hosting = panel.contentView as? NSHostingView<InterventionPanelView> {
            let fit = hosting.fittingSize
            let height = max(210, fit.height)
            if let field = SlackAXAdapter().composerFrame(),
               let bounds = NSScreen.screens.first(where: { $0.frame.intersects(field) })?.visibleFrame {
                let panelWidth = max(420, min(580, field.width))
                panel.setContentSize(NSSize(width: panelWidth, height: height))
                let x = max(bounds.minX + 12, min(field.minX, bounds.maxX - panelWidth - 12))
                let aboveY = field.maxY + 14
                let y = aboveY + height <= bounds.maxY - 8
                    ? aboveY
                    : max(bounds.minY + 12, field.minY - height - 14)
                panel.setFrameOrigin(NSPoint(x: x, y: y))
            } else if !alreadyVisible {
                positionBottomRight(panel: panel, yOffset: 84)
            }
        }
        if !alreadyVisible {
            panel.orderFrontRegardless()
        }
    }

    public func hideAll() {
        hideChip()
        hideDetailPanel()
    }

    public func hideChip() {
        statusText = nil
        chipPanel?.orderOut(nil)
    }

    @Published var confirmRawArmed = false
    private var confirmTimer: Timer?
    func resetConfirmation() {
        maskPreview()
        confirmTimer?.invalidate()
        confirmRawArmed = false
    }
    func armConfirmation() {
        resetConfirmation()
        confirmRawArmed = true
        confirmTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.resetConfirmation() }
        }
    }

    public func hideDetailPanel() {
        resetConfirmation()
        cooldownTimer?.invalidate()
        cooldownTimer = nil
        detailPanel?.orderOut(nil)
    }

    private func showChip(decision: EvaluationDecision) {
        if privateMode { hideChip(); return }
        statusText = nil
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
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        guard let screen else { return }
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


    private let bgCard = Color(red: 0.08, green: 0.083, blue: 0.095)       // #141518
    private let bgHeader = Color(red: 0.095, green: 0.10, blue: 0.115)    // #18191d
    private let bgInset = Color(red: 0.06, green: 0.063, blue: 0.075)     // #0f1013
    private let bgTiming = Color(red: 0.11, green: 0.114, blue: 0.133)    // #1c1d22
    private let borderCard = Color(red: 0.227, green: 0.231, blue: 0.26)  // #3a3b42

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let dec = controller.currentDecision {
                let stealth = controller.privateMode || dec.presentation.stealthMode
                let isRed = dec.verdict == .red || dec.severity == .c3

                // 1. Top Header Strip
                HStack(spacing: 8) {
                    Circle()
                        .fill(stealth ? Color.gray : (isRed ? Color(red: 0.94, green: 0.27, blue: 0.27) : Color(red: 0.96, green: 0.62, blue: 0.04)))
                        .frame(width: 8, height: 8)
                    Text(headlineText(for: dec, stealth: stealth))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(white: 0.94))
                        .lineLimit(1)
                    Spacer()
                    if controller.cooldownRemaining > 0 {
                        Text("\(controller.cooldownRemaining)s hold")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(stealth ? Color(white: 0.8) : Color(red: 0.97, green: 0.44, blue: 0.44))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(stealth ? Color(white: 0.16) : Color(red: 0.17, green: 0.10, blue: 0.11), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(stealth ? Color(white: 0.24) : Color(red: 0.29, green: 0.13, blue: 0.15), lineWidth: 1))
                    } else {
                        Text(stealth ? "CGuard" : "Hold ready")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color(white: 0.65))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 6))
                    }
                    Button {
                        controller.hideDetailPanel()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(white: 0.55))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(bgHeader)

                Divider().overlay(Color(white: 0.16))

                VStack(alignment: .leading, spacing: 10) {
                    if !stealth {
                    // 2. Flag Chips Row
                    HStack(spacing: 6) {
                        ForEach(Array(reasonChips(for: dec, stealth: stealth).prefix(4).enumerated()), id: \.offset) { _, chip in
                            Text(chip.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(chip.fg)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(chip.bg, in: Capsule())
                                .overlay(Capsule().strokeBorder(chip.border, lineWidth: 1))
                        }
                    }

                    // 3. Timing Recommendation Strip
                    if let timing = timingText(for: dec, stealth: stealth) {
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 11))
                            Text(timing)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(stealth ? Color(white: 0.85) : Color(red: 0.96, green: 0.77, blue: 0.41))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(bgTiming, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(stealth ? Color(white: 0.2) : Color(red: 0.25, green: 0.21, blue: 0.13), lineWidth: 1))
                    }

                    }
                    if stealth && !controller.previewVisible {
                        HStack {
                            Text("Details hidden").foregroundStyle(Color.gray)
                            Spacer()
                            Button("Preview for 10s") { controller.peek() }
                                .disabled(controller.rewriteResult?.rewritten.isEmpty != false && dec.decisionSupport?.waitReplyOption.isEmpty != false)
                        }.font(.system(size: 12)).foregroundStyle(Color.white)
                    } else {
                    // 4. Inset Reformulated Draft Preview Box
                    VStack(alignment: .leading, spacing: 5) {
                        Text(stealth ? "Suggested phrasing" : (controller.isLoadingRewrite ? "Reformulating in your voice..." : "Reformulated (your voice)"))
                            .font(.system(size: 11))
                            .foregroundStyle(Color(white: 0.6))

                        if controller.isLoadingRewrite {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Preparing cleaner phrasing...")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color(white: 0.65))
                            }
                        } else if let rw = controller.rewriteResult, !rw.rewritten.isEmpty {
                            Text(rw.rewritten)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color(white: 0.95))
                                .fixedSize(horizontal: false, vertical: true)
                        } else if let waitOpt = dec.decisionSupport?.waitReplyOption, !waitOpt.isEmpty {
                            Text(waitOpt)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color(white: 0.95))
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Clear the draft and rewrite what you actually need, or wait before replying.")
                                .font(.system(size: 12))
                                .foregroundStyle(Color(white: 0.65))
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(bgInset, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(white: 0.16), lineWidth: 1))

                    }
                    // 5. Action Row
                    HStack(spacing: 7) {
                        let applyCandidate = controller.rewriteResult?.rewritten ?? dec.decisionSupport?.waitReplyOption
                        if stealth && controller.previewVisible { Button("Hide") { controller.maskPreview() } }
                        if stealth && !controller.previewVisible && applyCandidate?.isEmpty == false { EmptyView() }
                        else if let candidate = applyCandidate, !candidate.isEmpty {
                            Button {
                                controller.onApplyText?(candidate)
                                controller.hideDetailPanel()
                            } label: {
                                Text("Replace draft")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.07, green: 0.07, blue: 0.08))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                controller.onRequestRewrite?("minimal_edit")
                            } label: {
                                Text("Reformulate")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.07, green: 0.07, blue: 0.08))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            controller.onParkDraft?(15)
                            controller.hideDetailPanel()
                        } label: {
                            Text("Wait 15m")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color(white: 0.9))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(white: 0.22), lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Button {
                            controller.hideDetailPanel()
                        } label: {
                            Text("Keep editing")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color(white: 0.8))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(white: 0.2), lineWidth: 1))
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if controller.cooldownRemaining > 0 {
                            Text("Hold \(controller.cooldownRemaining)s")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color(white: 0.45))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(white: 0.18), lineWidth: 1))
                        } else if !controller.confirmRawArmed {
                            Button {
                                controller.armConfirmation()
                            } label: {
                                Text("Override…")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color(white: 0.55))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(white: 0.22), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                controller.resetConfirmation()
                                controller.onSendOriginal?()
                                controller.hideDetailPanel()
                            } label: {
                                Text(stealth ? "Confirm" : "Confirm send raw")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.99, green: 0.65, blue: 0.65))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color(red: 0.22, green: 0.09, blue: 0.10), in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(red: 0.48, green: 0.18, blue: 0.20), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(minWidth: 420, maxWidth: 580)
        .background(bgCard, in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(borderCard, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.48), radius: 18, x: 0, y: 10)
    }

    private struct ChipStyle {
        let label: String
        let fg: Color
        let bg: Color
        let border: Color
    }

    private func headlineText(for dec: EvaluationDecision, stealth: Bool) -> String {
        if stealth {
            return "Review before sending"
        }
        if dec.severity == .c3 || controller.rewriteResult?.providerId == "local-tone" {
            return "Hold on — blocked before sending"
        }
        return dec.presentation.headline.isEmpty ? "Pause — review before sending" : dec.presentation.headline
    }

    private func timingText(for dec: EvaluationDecision, stealth: Bool) -> String? {
        let hour = Calendar.current.component(.hour, from: Date())
        let isLate = hour >= 22 || hour < 7
        if stealth {
            return isLate ? "Suggested timing: wait 15m or morning" : "Suggested timing: pause 15m"
        }
        if let ds = dec.decisionSupport, ds.detected {
            return "Suggested time to answer: Wait \(ds.suggestedWaitMinutes)m before committing"
        }
        if isLate {
            return "Suggested time to answer: Wait until morning (or cool down 15m)"
        }
        if dec.severity == .c3 || dec.severity == .c2 {
            return "Suggested time to answer: Cool down 15m before replying"
        }
        return nil
    }

    private func reasonChips(for dec: EvaluationDecision, stealth: Bool) -> [ChipStyle] {
        var chips: [ChipStyle] = []
        let dangerFg = stealth ? Color(white: 0.82) : Color(red: 0.99, green: 0.65, blue: 0.65)
        let dangerBg = stealth ? Color(white: 0.14) : Color(red: 0.18, green: 0.09, blue: 0.10)
        let dangerBorder = stealth ? Color(white: 0.22) : Color(red: 0.36, green: 0.15, blue: 0.17)

        let warnFg = stealth ? Color(white: 0.82) : Color(red: 0.99, green: 0.83, blue: 0.30)
        let warnBg = stealth ? Color(white: 0.14) : Color(red: 0.17, green: 0.13, blue: 0.07)
        let warnBorder = stealth ? Color(white: 0.22) : Color(red: 0.35, green: 0.26, blue: 0.12)

        let neutralFg = Color(white: 0.72)
        let neutralBg = Color(red: 0.12, green: 0.13, blue: 0.16)
        let neutralBorder = Color(red: 0.20, green: 0.22, blue: 0.26)

        for r in dec.reasons {
            switch r.code {
            case .insultPerson, .threat, .slurGroup, .dehumanize:
                chips.append(ChipStyle(label: stealth ? "Tone check" : "Direct insult (C3)", fg: dangerFg, bg: dangerBg, border: dangerBorder))
            case .burstN:
                chips.append(ChipStyle(label: r.detail ?? "Burst hold", fg: warnFg, bg: warnBg, border: warnBorder))
            case .decisionPressure, .prematureCommitment:
                chips.append(ChipStyle(label: "Decision pressure", fg: warnFg, bg: warnBg, border: warnBorder))
            case .badTiming:
                chips.append(ChipStyle(label: "Late night", fg: warnFg, bg: warnBg, border: warnBorder))
            default:
                chips.append(ChipStyle(label: r.code.rawValue.replacingOccurrences(of: "_", with: " ").lowercased(), fg: neutralFg, bg: neutralBg, border: neutralBorder))
            }
        }
        if !dec.presentation.audienceBadge.isEmpty && dec.presentation.audienceBadge != "·" {
            chips.append(ChipStyle(label: dec.presentation.audienceBadge, fg: neutralFg, bg: neutralBg, border: neutralBorder))
        }
        return chips
    }
}
