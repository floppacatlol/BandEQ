import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var model: EQModel
    @State private var isSavingProfile = false
    @State private var newProfileName = ""
    @FocusState private var nameFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let e = model.error {
                HStack(alignment: .top, spacing: 8) {
                    Text(e)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if case .needsAttention = model.permissionState {
                        Button("Settings") { model.openAudioPrivacySettings() }
                            .controlSize(.mini)
                    }
                }
            }
            Divider()
            sources
            curve
            ForEach($model.bands) { $band in bandRow($band) }
            HStack {
                Text("Preamp").frame(width: 60, alignment: .leading)
                Slider(value: $model.preamp, in: -12...6, step: 0.5)
                Text(String(format: "%+.1f dB", model.preamp)).monospacedDigit().frame(width: 62, alignment: .trailing)
            }
            Divider()
            profilesSection
            Divider()
            HStack {
                Menu("Presets") {
                    ForEach(EQModel.presets) { p in Button(p.name) { model.apply(p) } }
                }
                Button("Reset") { model.reset() }
                Spacer()
                Menu {
                    Toggle("Open at Login", isOn: Binding(
                        get: { model.launchAtLogin },
                        set: { model.setLaunchAtLogin($0) }
                    ))
                    if model.launchAtLoginRequiresApproval {
                        Button("Approve in Login Items…") { model.openLoginItemsSettings() }
                    }
                    Divider()
                    Button("Audio Permissions…") { model.openAudioPrivacySettings() }
                    Button("Show Setup Assistant…") { model.openSetup() }
                    Divider()
                    Button("Quit BandEQ") { NSApplication.shared.terminate(nil) }
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Settings & Permissions")
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(14)
        .onAppear {
            model.refreshLaunchAtLoginStatus()
        }
    }

    private var header: some View {
        HStack {
            Text("BandEQ").font(.headline)
            Spacer()
            Toggle("", isOn: Binding(get: { model.running }, set: { $0 ? model.start() : model.stop() }))
                .toggleStyle(.switch).labelsHidden()
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("All system audio", isOn: $model.global).onChange(of: model.global) { model.restart() }
            if !model.global {
                HStack {
                    ForEach(AppTarget.all) { t in
                        Toggle(t.name, isOn: Binding(get: { model.targets.contains(t.name) },
                                                     set: { _ in model.toggle(t); model.restart() }))
                            .toggleStyle(.button)
                    }
                }
                Text("Start playback in the app first, then flip the switch. Use it again after launching a new app.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Profiles (\(model.profiles.count)/\(EQModel.maxProfiles))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !isSavingProfile {
                    Button("Save Profile") {
                        newProfileName = ""
                        isSavingProfile = true
                        nameFieldFocused = true
                    }
                    .controlSize(.small)
                    .disabled(!model.canSaveMoreProfiles)
                    .help(model.canSaveMoreProfiles
                          ? "Save current EQ settings as a profile"
                          : "Maximum of \(EQModel.maxProfiles) profiles reached. Overwrite or delete one first.")
                }
            }

            if isSavingProfile {
                HStack(spacing: 6) {
                    TextField("Profile name", text: $newProfileName)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFieldFocused)
                        .onSubmit { commitSaveProfile() }
                    Button("Save") { commitSaveProfile() }
                        .buttonStyle(.borderedProminent)
                    Button("Cancel") {
                        isSavingProfile = false
                        newProfileName = ""
                    }
                }
                .controlSize(.small)
            }

            if !model.profiles.isEmpty {
                VStack(spacing: 4) {
                    ForEach(model.profiles) { profile in
                        let active = model.isActive(profile)
                        HStack(spacing: 6) {
                            Button {
                                model.apply(profile)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: active ? "checkmark.circle.fill" : "slider.horizontal.3")
                                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                    Text(profile.name)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.overwriteProfile(profile)
                            } label: {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Overwrite \"\(profile.name)\" with current EQ")

                            Button {
                                model.deleteProfile(profile)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Delete \"\(profile.name)\"")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(active ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08))
                        )
                    }
                }
            }
        }
    }

    private func commitSaveProfile() {
        model.saveProfile(named: newProfileName)
        isSavingProfile = false
        newProfileName = ""
    }

    private var curve: some View {
        EQCurveView(model: model)
    }

    private func bandRow(_ band: Binding<EQBand>) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(label(band.wrappedValue.frequency)).monospacedDigit().frame(width: 56, alignment: .leading)
                Slider(value: band.gain, in: -12...12, step: 0.5)
                Text(String(format: "%+.1f", band.wrappedValue.gain)).monospacedDigit().frame(width: 40, alignment: .trailing)
            }
            HStack {
                Text("Freq").font(.caption2).foregroundStyle(.secondary)
                Slider(value: Binding(get: { log10(band.wrappedValue.frequency) },
                                      set: { band.wrappedValue.frequency = pow(10, $0) }), in: log10(20)...log10(20000))
                Text("Q").font(.caption2).foregroundStyle(.secondary)
                Slider(value: band.q, in: 0.2...6).frame(width: 80)
            }.controlSize(.mini)
        }
    }

    private func label(_ f: Double) -> String { f >= 1000 ? String(format: "%.1f kHz", f / 1000) : String(format: "%.0f Hz", f) }
}

private struct EQCurveView: View {
    @ObservedObject var model: EQModel
    @State private var analyzer = SpectrumAnalyzer()
    @State private var isDecaying = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !model.running && !isDecaying)) { _ in
            let levels = analyzer.update(from: model.dsp, sampleRate: model.sampleRate, running: model.running)
            Canvas { ctx, size in
                let fmin = SpectrumAnalyzer.minFreq
                let fmax = SpectrumAnalyzer.maxFreq
                let range = 15.0
                func x(_ f: Double) -> CGFloat { CGFloat(log10(f / fmin) / log10(fmax / fmin)) * size.width }
                func y(_ db: Double) -> CGFloat { size.height / 2 - CGFloat(db / range) * size.height / 2 }

                // Reference grid
                var grid = Path()
                for f in [100.0, 1000, 10000] {
                    grid.move(to: CGPoint(x: x(f), y: 0))
                    grid.addLine(to: CGPoint(x: x(f), y: size.height))
                }
                grid.move(to: CGPoint(x: 0, y: y(0)))
                grid.addLine(to: CGPoint(x: size.width, y: y(0)))
                ctx.stroke(grid, with: .color(.secondary.opacity(0.3)), lineWidth: 0.5)

                // Live post-EQ spectrum wave behind the EQ curve
                if levels.count > 1 && levels.contains(where: { $0 > 0.002 }) {
                    let topPad: CGFloat = 4
                    let usableH = max(size.height - topPad, 1)
                    let pts: [CGPoint] = levels.enumerated().map { idx, val in
                        let px = CGFloat(idx) / CGFloat(levels.count - 1) * size.width
                        let py = size.height - CGFloat(val) * usableH
                        return CGPoint(x: px, y: py)
                    }

                    var waveStroke = Path()
                    waveStroke.move(to: pts[0])
                    for i in 1..<pts.count {
                        let prev = pts[i - 1]
                        let cur = pts[i]
                        let mid = CGPoint(x: (prev.x + cur.x) * 0.5, y: (prev.y + cur.y) * 0.5)
                        waveStroke.addQuadCurve(to: mid, control: prev)
                    }
                    waveStroke.addLine(to: pts[pts.count - 1])

                    var waveFill = waveStroke
                    waveFill.addLine(to: CGPoint(x: size.width, y: size.height))
                    waveFill.addLine(to: CGPoint(x: 0, y: size.height))
                    waveFill.closeSubpath()

                    let gradient = Gradient(stops: [
                        .init(color: .accentColor.opacity(0.34), location: 0.0),
                        .init(color: .accentColor.opacity(0.12), location: 0.65),
                        .init(color: .accentColor.opacity(0.02), location: 1.0)
                    ])
                    ctx.fill(
                        waveFill,
                        with: .linearGradient(
                            gradient,
                            startPoint: CGPoint(x: 0, y: 0),
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                    ctx.stroke(waveStroke, with: .color(.accentColor.opacity(0.5)), lineWidth: 1.1)
                }

                // EQ frequency response curve on top
                var eqPath = Path()
                for i in 0...200 {
                    let f = fmin * pow(fmax / fmin, Double(i) / 200)
                    let p = CGPoint(x: x(f), y: y(max(-range, min(range, model.response(at: f)))))
                    i == 0 ? eqPath.move(to: p) : eqPath.addLine(to: p)
                }
                ctx.stroke(eqPath, with: .color(.accentColor), lineWidth: 2.2)
            }
        }
        .frame(height: 90)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.4)))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onChange(of: model.running) { _, running in
            if !running && analyzer.hasEnergy { isDecaying = true }
        }
        .task(id: isDecaying) {
            guard isDecaying else { return }
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            if !model.running { analyzer.clear() }
            isDecaying = false
        }
    }
}
