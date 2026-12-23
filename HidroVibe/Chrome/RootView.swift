import HidroVibeKit
import SwiftUI

struct RootView: View {
    let model: AppModel
    let onboarding: OnboardingModel
    let notes: NotesModel
    private var activeModel: AppModel { onboarding.practice?.model ?? model }

    var body: some View {
        ZStack {
            WindowTransparencyBackground(amount: ThemeStore.shared.prefs.board.transparency).ignoresSafeArea()
            if let practice = onboarding.practice {
                PracticeBoardView(session: practice, onboarding: onboarding)
            } else {
                if model.projectPath == nil {
                    // The perf harness (HV_SPIKE_COUNT) puts its cards on the bare board, with no project.
                    if SpikeHarness.isActive {
                        BoardRepresentable(controller: model.board).id(ObjectIdentifier(model.board)).ignoresSafeArea()
                    } else {
                        Color(nsColor: Theme.boardCanvas).ignoresSafeArea() // theme-audit: allow (launcher: the only canvas paint when no board is shown)
                        LauncherView(model: model)
                    }
                } else {
                    BoardRepresentable(controller: model.board).id(ObjectIdentifier(model.board)).ignoresSafeArea()
                    VStack(spacing: 0) {
                        TopBarView(model: model)
                        // The Notes panel (⌘4) takes the space between the top bar and the bottom row, so it never
                        // covers the pills, at any window height.
                        NotesPanelRow(notes: notes)
                        // The global resume toast and the usage pill sit left of the zoom pill, on the bottom row:
                        // there they clear a default-placed card even at the 600 pt minimum window height.
                        HStack(alignment: .bottom, spacing: 10) {
                            // What the zoomed-on terminal is working on (the "N live" list), under it. In this row,
                            // right of the rail, so it shrinks before it can cover the toast or the pills.
                            Spacer(minLength: 60)
                            LiveCaptionView(model: model)
                            Spacer(minLength: 0)
                            if onboarding.floatingTip == .resume && !model.resumeOffers.isEmpty {
                                TipBubble(text: Tip.resume.text) { onboarding.dismissFloatingTip() }
                            }
                            if !model.resumeOffers.isEmpty { GlobalResumeToast(model: model) }
                            UsagePillView(model: model)
                            ZoomPillView(model: model)
                        }
                        .padding(14)
                    }
                    HStack(alignment: .bottom, spacing: 10) {
                        LeftRailView(model: model).padding(.leading, 14)
                        if onboarding.floatingTip == .fitAll {
                            TipBubble(text: Tip.fitAll.text) { onboarding.dismissFloatingTip() }
                        }
                        Spacer()
                    }
                }
            }
            if let screen = onboarding.screen {
                WelcomeFlowView(onboarding: onboarding, screen: screen)
            }
            if let notice = onboarding.practice?.model.notice ?? model.notice {
                VStack {
                    Spacer()
                    Text(notice).font(.system(size: 12)).foregroundStyle(Theme.textColor)
                        .padding(10).background(Theme.cardColor, in: RoundedRectangle(cornerRadius: 10))
                        .onTapGesture { if let practice = onboarding.practice, practice.model.notice != nil { practice.model.notice = nil } else { model.notice = nil } }
                        .padding(.bottom, 60)
                }
            }
            // UI tests read the active theme here.
            Rectangle().fill(Color.black.opacity(0.01)).frame(width: 1, height: 1) // theme-audit: allow (invisible UI-test probe)
                .accessibilityElement()
                .accessibilityIdentifier("theme-probe")
                .accessibilityLabel("Theme")
                .accessibilityValue(ThemeStore.shared.resolved.chrome.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .sheet(isPresented: Binding(get: { onboarding.signingIn != nil }, set: { if !$0 { onboarding.signInFinished() } })) {
            if let agent = onboarding.signingIn, let path = onboarding.searchPath {
                SignInTerminalSheet(agent: agent, searchPath: path, onDone: { onboarding.signInFinished() },
                                    onExited: { onboarding.checkAgents() })
            }
        }
        .background(MainWindowCloseGuardInstaller())
        .sheet(isPresented: Binding(get: { activeModel.fleet.mapOpen }, set: { activeModel.fleet.mapOpen = $0 })) { MissionMapView(model: activeModel) }
        .sheet(isPresented: Binding(get: { activeModel.fleet.loopsOpen }, set: { activeModel.fleet.loopsOpen = $0 })) { LoopsPanelView(model: activeModel) }
    }
}
