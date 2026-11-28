import StenoCore
import SwiftUI

struct ModelSelectionFields: View {
    let providers: [Provider]
    @Binding var providerID: String
    @Binding var model: String
    let knownModels: [String]
    let save: () -> Void
    @FocusState private var editingModel: Bool

    var body: some View {
        Picker("Provider", selection: $providerID) {
            if !providers.contains(where: { $0.id == providerID }) {
                Text("Missing provider (\(providerID))").tag(providerID)
            }
            ForEach(providers) { Text($0.name).tag($0.id) }
        }
        LabeledContent("Model") {
            HStack {
                TextField("Model ID", text: $model)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .focused($editingModel).onSubmit(save)
                    .onChange(of: editingModel) { _, editing in if !editing { save() } }
                if providerID == Provider.deepInfra.id {
                    Menu {
                        ForEach(knownModels, id: \.self) { known in
                            Button(known) { model = known; save() }
                        }
                    } label: { Image(systemName: "chevron.down") }
                    .accessibilityLabel("Choose model")
                    .menuIndicator(.hidden).fixedSize()
                }
            }
        }
    }
}
