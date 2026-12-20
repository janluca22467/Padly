import SwiftUI

struct MainView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            LayoutEditorView(model: model)
                .tabItem { Text("Tasten") }
                .tag("keys")
            ScriptsView(model: model)
                .tabItem { Text("Skripte") }
                .tag("scripts")
            PluginsView(model: model)
                .tabItem { Text("Plugins") }
                .tag("plugins")
            DevicesView(model: model)
                .tabItem { Text("Geräte") }
                .tag("devices")
            GeneralView(model: model)
                .tabItem { Text("Allgemein") }
                .tag("general")
        }
        .padding(12)
        .frame(minWidth: 940, minHeight: 600)
        .tint(Color.accentMark)
    }
}
