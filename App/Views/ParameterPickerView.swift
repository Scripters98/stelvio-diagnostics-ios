import SwiftUI
import StelvioDiagCore

struct ParameterPickerView: View {
    @ObservedObject var viewModel: AppViewModel
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var matches: [ParameterDefinition] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (viewModel.catalog?.parameters ?? []).filter { p in
            term.isEmpty || [p.nameIt, p.categoryIt, p.ecu, p.didOrPidHex].contains { $0.localizedStandardContains(term) }
        }
    }

    var body: some View {
        let rows = matches
        let readable = rows.filter { $0.verificationLevel.isSelectableByDefault }
        let ids = Set(readable.map(\.id))
        let groups = Dictionary(grouping: readable, by: \.categoryIt)
        let other = rows.filter { !$0.verificationLevel.isSelectableByDefault }
        NavigationStack {
            List {
                Section {
                    Button(query.isEmpty ? "Seleziona tutti (\(ids.count))" : "Seleziona risultati (\(ids.count))") {
                        viewModel.setParameterSelection(viewModel.selectedParameterIds.union(ids))
                    }.disabled(ids.isSubset(of: viewModel.selectedParameterIds))
                    Button(query.isEmpty ? "Deseleziona tutti" : "Deseleziona risultati") {
                        viewModel.setParameterSelection(viewModel.selectedParameterIds.subtracting(ids))
                    }.disabled(ids.isDisjoint(with: viewModel.selectedParameterIds))
                    Menu("Usa un gruppo predefinito") {
                        ForEach(TelemetryPreset.allCases) { preset in
                            Button(preset.rawValue) { viewModel.applyPreset(preset) }
                        }
                    }
                }
                ForEach(groups.keys.sorted(), id: \.self) { category in
                    Section(category) {
                        ForEach(groups[category] ?? []) { p in
                            let checked = viewModel.selectedParameterIds.contains(p.id)
                            Button {
                                var selection = viewModel.selectedParameterIds
                                if checked { selection.remove(p.id) } else { selection.insert(p.id) }
                                viewModel.setParameterSelection(selection)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(checked ? Color.accentColor : Color.secondary)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.nameIt).foregroundStyle(.primary)
                                        Text("\(p.ecu) · \(p.unit)").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.frame(minHeight: 44).contentShape(Rectangle())
                            }
                            .accessibilityAddTraits(checked ? .isSelected : [])
                        }
                    }
                }
                if !other.isEmpty {
                    DisclosureGroup("Fuori acquisizione (\(other.count))") {
                        ForEach(other) { p in
                            VStack(alignment: .leading) {
                                Text(p.nameIt)
                                Text(p.verificationLevel.labelIt).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if rows.isEmpty { Text("Nessun parametro corrispondente.").foregroundStyle(.secondary) }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Nome, centralina o codice")
            .navigationTitle("Parametri")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fine") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Text("\(viewModel.selectedParameterIds.count) selezionati").font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity).padding(.vertical, 10).background(.bar)
            }
        }
    }
}
