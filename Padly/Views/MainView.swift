import SwiftUI

struct MainView: View {
    let model: AppModel

    var body: some View {
        TabView {
            LayoutEditorView(model: model)
                .tabItem { Text("Tasten") }
            ScriptsView(model: model)
                .tabItem { Text("Skripte") }
            DevicesView(model: model)
                .tabItem { Text("Geräte") }
            GeneralView(model: model)
                .tabItem { Text("Allgemein") }
        }
        .padding(12)
        .frame(minWidth: 940, minHeight: 600)
        .tint(Color.accentMark)
    }
}
