import StenoCore
import SwiftUI

/// The tag the model pickers use for "Custom…".
let customModelTag = "custom"

/// Provider and model ID fields for a model that isn't in the catalog.
struct ModelSelectionFields: View {
    let providers: [Provider]
    @Binding var providerID: String
    @Binding var model: String
    let save: () -> Void
    @FocusState private var editingModel: Bool

    var body: some View {
        Picker("Provider", selection: $providerID) {
            if !providers.contains(where: { $0.id == providerID }) {
                Text("Missing provider (\(providerID))").tag(providerID)
            }
            ForEach(providers) { Text($0.name).tag($0.id) }
        }
        LabeledContent("Model ID") {
            TextField("Model ID", text: $model)
                .labelsHidden().textFieldStyle(.roundedBorder)
                .focused($editingModel).onSubmit(save)
                .onChange(of: editingModel) { _, editing in if !editing { save() } }
        }
    }
}
