import SwiftUI
import AppKit

@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?
    private weak var model: EQModel?

    func show(model: EQModel, startAtStep: Int = 0) {
        self.model = model
        if let existing = window {
            existing.contentView = NSHostingView(
                rootView: OnboardingView(model: model, initialStep: startAtStep) { [weak self] in
                    self?.close()
                }
            )
            existing.center()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingView(
            rootView: OnboardingView(model: model, initialStep: startAtStep) { [weak self] in
                self?.close()
            }
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 500),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to BandEQ"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isReleasedWhenClosed = false
        win.standardWindowButton(.miniaturizeButton)?.isHidden = true
        win.standardWindowButton(.zoomButton)?.isHidden = true
        win.backgroundColor = .clear
        win.isOpaque = false
        win.contentView = hosting
        win.center()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = win
    }

    func close() {
        window?.close()
    }
}

struct OnboardingView: View {
    @ObservedObject var model: EQModel
    @State private var step: Int
    @State private var enableEQOnFinish = true
    let onFinish: () -> Void

    private let totalSteps = 3

    init(model: EQModel, initialStep: Int = 0, onFinish: @escaping () -> Void) {
        self.model = model
        _step = State(initialValue: min(max(initialStep, 0), 2))
        self.onFinish = onFinish
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case 0:
                    welcomeStep
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))
                case 1:
                    permissionStep
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))
                default:
                    preferencesStep
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                                removal: .move(edge: .leading).combined(with: .opacity)))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 36)
            .padding(.top, 28)
            .padding(.bottom, 16)
            .animation(.easeInOut(duration: 0.24), value: step)

            Divider()

            footer
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
        .frame(width: 540, height: 500)
        .background(.ultraThinMaterial)
        .onAppear {
            model.refreshLaunchAtLoginStatus()
        }
    }

    // MARK: Step 1 — Welcome

    private var welcomeStep: some View {
        VStack(spacing: 22) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 88, height: 88)
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 6)

                Text("Welcome to BandEQ")
                    .font(.system(size: 26, weight: .bold))

                Text("Parametric audio equalization, right from your menu bar.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 14) {
                featureRow(
                    symbol: "waveform.path.ecg",
                    color: .blue,
                    title: "5-Band Parametric EQ & Live Spectrum",
                    detail: "Fine-tune frequency, gain, and Q with a real-time soundwave graph."
                )
                featureRow(
                    symbol: "macwindow.on.rectangle",
                    color: .indigo,
                    title: "System-Wide or Per-App Control",
                    detail: "Equalize all Mac audio or target Safari, Spotify, Music, Chrome, and Firefox."
                )
                featureRow(
                    symbol: "slider.horizontal.below.square.filled.and.square",
                    color: .cyan,
                    title: "Custom Profiles",
                    detail: "Save up to 5 personalized tunings for headphones, speakers, or late-night listening."
                )
            }
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
    }

    // MARK: Step 2 — Audio Permission

    private var permissionStep: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 60, height: 60)
                    Image(systemName: "speaker.wave.2.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Color.accentColor)
                }

                Text("Allow System Audio Capture")
                    .font(.system(size: 22, weight: .bold))

                Text("BandEQ uses macOS CoreAudio Process Taps to shape audio locally in real time.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                privacyBullet("Processed 100% locally on your Mac with ultra-low latency")
                privacyBullet("Never records, stores, or transmits your audio")
                privacyBullet("Only needs System Audio Recording — never Screen Recording")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )

            permissionStatusBanner

            HStack(spacing: 10) {
                Button {
                    model.requestAudioPermission()
                } label: {
                    HStack(spacing: 6) {
                        if model.permissionState == .checking {
                            ProgressView().controlSize(.small)
                        }
                        Text(model.permissionState == .granted ? "Re-check Permission" : "Request Permission")
                    }
                    .frame(minWidth: 145)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.permissionState == .checking)

                Button("Open System Settings") {
                    model.openAudioPrivacySettings()
                }
                .controlSize(.large)
            }
        }
    }

    @ViewBuilder
    private var permissionStatusBanner: some View {
        switch model.permissionState {
        case .unknown:
            Label("Click \"Request Permission\" to prompt macOS for audio access.", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .checking:
            Label("Waiting for macOS audio capture permission…", systemImage: "hourglass")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .granted:
            Label("Audio capture permission is ready.", systemImage: "checkmark.circle.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(.green)
        case .needsAttention(let message):
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        }
    }

    // MARK: Step 3 — Startup & Preferences

    private var preferencesStep: some View {
        VStack(spacing: 18) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 60, height: 60)
                    Image(systemName: "slider.vertical.3")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

                Text("You’re All Set")
                    .font(.system(size: 22, weight: .bold))

                Text("Choose how BandEQ starts and which audio it processes.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 0) {
                settingRow(
                    title: "Open at Login",
                    subtitle: "Start BandEQ automatically when you log in to your Mac"
                ) {
                    Toggle("", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                }

                if model.launchAtLoginRequiresApproval {
                    HStack {
                        Text("Approval needed in Login Items.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Open Login Items") { model.openLoginItemsSettings() }
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }

                if let err = model.launchAtLoginError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 10)
                }

                Divider().padding(.horizontal, 14)

                settingRow(
                    title: "Equalize All System Audio",
                    subtitle: model.global
                        ? "Applies to every app playing audio on your Mac"
                        : "Only applies to the apps you toggle on in BandEQ"
                ) {
                    Toggle("", isOn: $model.global)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }

                Divider().padding(.horizontal, 14)

                settingRow(
                    title: "Activate EQ Immediately",
                    subtitle: "Turn on audio processing as soon as setup closes"
                ) {
                    Toggle("", isOn: $enableEQOnFinish)
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )

            HStack(spacing: 8) {
                Image(systemName: "slider.vertical.3")
                    .foregroundStyle(Color.accentColor)
                Text("Look for the BandEQ icon in the top-right menu bar anytime you want to adjust your sound.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.08)))
        }
    }

    // MARK: Footer & Helpers

    private var footer: some View {
        HStack {
            if step > 0 {
                Button("Back") { step -= 1 }
                    .controlSize(.large)
            } else {
                Spacer().frame(width: 64)
            }

            Spacer()

            HStack(spacing: 6) {
                ForEach(0..<totalSteps, id: \.self) { idx in
                    Capsule()
                        .fill(idx == step ? Color.accentColor : Color.secondary.opacity(0.3))
                        .frame(width: idx == step ? 18 : 6, height: 6)
                        .animation(.easeInOut(duration: 0.2), value: step)
                }
            }

            Spacer()

            if step < totalSteps - 1 {
                Button("Continue") { step += 1 }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Get Started") { finishSetup() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func finishSetup() {
        model.hasCompletedOnboarding = true
        if enableEQOnFinish && !model.running {
            model.start()
        }
        onFinish()
    }

    private func featureRow(symbol: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.16))
                    .frame(width: 34, height: 34)
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func privacyBullet(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.green)
                .font(.caption)
            Text(text)
                .font(.caption)
        }
    }

    private func settingRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
