import AppKit
import CommHarnessCore
import SwiftUI

public struct CoachDrillsView: View {
    @ObservedObject var vm: AppViewModel

    @State private var selectedDrill: CoachDrill = CoachDrill.allDrills[0]
    @State private var userResponse: String = ""
    @State private var feedback: CoachFeedback?
    @State private var isBusy: Bool = false

    public init(vm: AppViewModel) {
        self.vm = vm
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // PAUSE Framework quick bar
                VStack(alignment: .leading, spacing: 4) {
                    Text("PAUSE Framework · Communication & Filter Training")
                        .font(.system(size: 13, weight: .semibold))
                    Text("P Pause · A Assess stakes · U Understand their view · S Select (or stay silent/wait) · E Express cleanly")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))

                // Drill selector
                HStack(spacing: 8) {
                    Text("Drill:").font(.system(size: 12, weight: .medium))
                    Picker("", selection: $selectedDrill) {
                        ForEach(CoachDrill.allDrills) { drill in
                            Text("\(drill.category) — \(drill.title)").tag(drill)
                        }
                    }
                    .labelsHidden()
                    Spacer()
                    Text(selectedDrill.domain.displayLabel)
                        .font(.system(size: 10.5, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }

                // Scenario card
                VStack(alignment: .leading, spacing: 6) {
                    Text(selectedDrill.prompt)
                        .font(.system(size: 12.5))
                    Text("Focus: \(selectedDrill.hint)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))

                // User response
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your response (or write why you'd wait / say nothing):")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextEditor(text: $userResponse)
                        .font(.system(size: 12.5))
                        .frame(height: 92)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.15)))
                }

                HStack {
                    Button("Evaluate with Coach") {
                        Task { await submitDrill() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(userResponse.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isBusy)

                    Button("Clear") {
                        userResponse = ""
                        feedback = nil
                    }
                    .buttonStyle(.bordered)

                    Spacer()
                    if isBusy { ProgressView().scaleEffect(0.65) }
                }

                // 7-part structured Coach Feedback
                if let fb = feedback {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Coach Feedback · \(fb.providerId)")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Button("Copy Alternative") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(fb.alternativeResponse, forType: .string)
                                vm.statusBanner = "Copied alternative response."
                            }
                            .controlSize(.mini)
                        }

                        sectionRow("1. What worked", fb.whatWorked)
                        sectionRow("2. What went wrong", fb.whatWentWrong)
                        if !fb.socialImpact.isEmpty {
                            sectionRow("3. Likely social impact", fb.socialImpact)
                        }
                        sectionRow("4. Natural alternative", fb.alternativeResponse, highlighted: true)
                        if !fb.whyBetter.isEmpty {
                            sectionRow("5. Why it works better", fb.whyBetter)
                        }

                        if !fb.scores.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("6. Evidenced Scores (0–10)").font(.system(size: 11, weight: .semibold))
                                WrapScoresView(scores: fb.scores)
                            }
                        }

                        if !fb.nextExercise.isEmpty {
                            sectionRow("7. Next drill", fb.nextExercise)
                        }
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func sectionRow(_ title: String, _ text: String, highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12))
                .textSelection(.enabled)
                .padding(highlighted ? 8 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(highlighted ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private func submitDrill() async {
        isBusy = true
        defer { isBusy = false }
        feedback = await vm.engine.runCoachDrill(drill: selectedDrill, userResponse: userResponse)
        await vm.refresh()
    }
}

private struct WrapScoresView: View {
    let scores: [String: Int]

    var body: some View {
        let items = scores.sorted { $0.key < $1.key }
        HStack(spacing: 6) {
            ForEach(items, id: \.key) { k, v in
                Text("\(k): \(v)/10")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
        }
    }
}
