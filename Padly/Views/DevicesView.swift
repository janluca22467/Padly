import SwiftUI

struct DevicesView: View {
    let model: AppModel
    @State private var deviceToRemove: PairedDevice?

    var body: some View {
        VStack(alignment: .leading) {
            if let error = model.registry.lastError {
                Text(error).foregroundStyle(Color.warning)
            }
            if model.registry.devices.isEmpty {
                Text("Noch kein Gerät gekoppelt. Öffne die Adresse aus dem Menüleistenfenster und gib dort den Code ein.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(model.registry.devices) {
                    TableColumn("Gerät", value: \.name)
                    TableColumn("Gekoppelt") { Text($0.createdAt, format: .dateTime.day().month().year()) }
                    TableColumn("Status") { device in
                        if model.connectedDevices.contains(device.id) {
                            Text("Verbunden")
                        } else {
                            Text(device.lastSeen, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                        }
                    }
                    TableColumn("") { device in
                        Button("Entfernen…") { deviceToRemove = device }
                    }
                }
            }
        }
        .padding(8)
        .confirmationDialog("„\(deviceToRemove?.name ?? "")“ entfernen?", isPresented: Binding(get: { deviceToRemove != nil }, set: { if !$0 { deviceToRemove = nil } }), presenting: deviceToRemove) { device in
            Button("Entfernen", role: .destructive) { model.revoke(device) }
        } message: { _ in
            Text("Das Token wird ungültig. Das Gerät muss neu gekoppelt werden.")
        }
    }
}
