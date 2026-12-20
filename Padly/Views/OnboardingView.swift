import SwiftUI

struct OnboardingView: View {
    let model: AppModel
    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Dein Handy als Tastenfeld")
                .font(.title.weight(.semibold))
            Text("Padly läuft in der Menüleiste. Öffne dort die Adresse oder den QR-Code auf einem Gerät im selben WLAN und gib den sechsstelligen Code ein.")
            Divider()
            Text("Bedienungshilfen")
                .font(.headline)
            Text("Damit eine Taste auf dem Handy Kurzbefehle tippen, die Lautstärke ändern, Musik steuern oder den Mac sperren kann, muss macOS Padly erlauben, Tastendrücke zu erzeugen. Padly liest dabei keine Eingaben mit. Apps starten und Skripte funktionieren auch ohne diese Erlaubnis.")
            HStack {
                if model.hasAccessibility {
                    Label("Erteilt", systemImage: "checkmark")
                } else {
                    Button("Berechtigung erteilen") { model.requestAccessibility() }
                    Text("Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Die Verbindung im WLAN ist nicht verschlüsselt. Nutze Padly nur in Netzen, denen du vertraust.")
                .foregroundStyle(Color.warning)
            Spacer()
            HStack {
                Spacer()
                Button("Fertig", action: onFinish)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(28)
        .frame(width: 520)
        .tint(Color.accentMark)
    }
}
