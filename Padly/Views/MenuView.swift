import CoreImage.CIFilterBuiltins
import SwiftUI

struct MenuView: View {
    let model: AppModel
    let windows: WindowPresenter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            connection
            if let release = model.updates.appRelease {
                Button("Auf Padly \(release.version) aktualisieren…") { Task { await model.updates.offer(release) } }
                    .disabled(model.updates.installing)
            }
            if !model.updates.offers.isEmpty {
                Button("Plugin-Updates prüfen…") {
                    model.selectedTab = "plugins"
                    windows.showMain()
                }
            }
            Toggle("Status anzeigen", isOn: Binding(get: { model.store.config.showStatus == true }, set: { value in
                model.edit { $0.showStatus = value }
            }))
            .toggleStyle(.switch)
            .help("Zeigt nach dem Drücken kurz den Statustext der Taste an.")
            Divider()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                if model.gate.isOpen(at: context.date) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Kopplungscode").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text("noch \(Int(model.gate.openUntil.timeIntervalSince(context.date).rounded(.up))) s")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        HStack {
                            Text(spaced(model.gate.code))
                                .font(.system(size: 30, weight: .semibold).monospacedDigit())
                                .textSelection(.enabled)
                            Spacer()
                            Button("Schließen") { model.gate.close() }
                        }
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Kopplung geschlossen").font(.callout.weight(.medium))
                            Text("Öffne sie nur, wenn du ein Gerät hinzufügst.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Gerät koppeln") { model.gate.open() }
                    }
                }
            }
            if !model.hasAccessibility {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Bedienungshilfen fehlen. Kurzbefehle und Medientasten sind aus.")
                        .foregroundStyle(Color.warning)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Berechtigung erteilen") { model.requestAccessibility() }
                }
            }
            Divider()
            HStack {
                Button("Tasten und Einstellungen") { windows.showMain() }
                    .keyboardShortcut(",")
                Spacer()
                Button("Beenden") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 300)
        .onAppear { model.refreshEnvironment() }
    }

    @ViewBuilder
    private var connection: some View {
        switch model.serverStatus {
        case .running:
            if let url = model.url {
                HStack(alignment: .top, spacing: 12) {
                    if let code = qrImage(url) {
                        Image(nsImage: code)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 108, height: 108)
                            .accessibilityLabel("QR-Code mit der Adresse")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Im Browser öffnen").font(.caption).foregroundStyle(.secondary)
                        Text(url).font(.callout.weight(.medium)).textSelection(.enabled)
                        Text("\(model.connectedDevices.count) verbunden").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Kein lokales Netzwerk gefunden. Verbinde den Mac mit dem WLAN.")
            }
        case .starting:
            ProgressView("Server startet")
        case .stopped:
            Text("Server ist aus.")
        case .failed(let reason):
            Text(reason).foregroundStyle(Color.warning).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func spaced(_ code: String) -> String {
        "\(code.prefix(3)) \(code.suffix(3))"
    }

    private func qrImage(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let padded = output.composited(over: CIImage(color: .white).cropped(to: output.extent.insetBy(dx: -16, dy: -16)))
        guard let image = CIContext().createCGImage(padded, from: padded.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: 108, height: 108))
    }
}
