import SwiftUI

struct RunFilterMenu: View {
    let repo: String
    let store: RunStore

    var body: some View {
        let filter = store.filter(for: repo)
        let runs = store.states[repo]?.runs ?? []
        let branches = options(runs.compactMap(\.headBranch), selected: filter.branch)
        let authors = options(runs.compactMap { $0.actor?.login.lowercased() }, selected: filter.author)
        let workflows = workflowNames(in: runs, selected: filter.workflowID)

        Menu {
            Picker("Branch", selection: binding(\.branch)) {
                Text("All branches").tag(nil as String?)
                ForEach(branches, id: \.self) { Text($0).tag(Optional($0)) }
            }
            Picker("Workflow", selection: binding(\.workflowID)) {
                Text("All workflows").tag(nil as Int?)
                ForEach(workflows, id: \.key) { id, name in Text(name).tag(Optional(id)) }
            }
            Picker("Author", selection: binding(\.author)) {
                Text("All authors").tag(nil as String?)
                ForEach(authors, id: \.self) { Text($0).tag(Optional($0)) }
            }
            Toggle("My work (my runs and pull requests)", isOn: binding(\.myWork))
            if !filter.isEmpty {
                Divider()
                Button("Clear filters") { store.setFilter(RunFilter(), for: repo) }
            }
        } label: {
            Image(systemName: filter.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(filter.isEmpty ? Color.secondary : Color.accentColor)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(filter.isEmpty ? "Filter runs" : "Filters applied")
        .accessibilityLabel("Filters for \(repo)")
        .accessibilityValue(filter.isEmpty ? "None applied" : "Applied")
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<RunFilter, Value>) -> Binding<Value> {
        Binding {
            store.filter(for: repo)[keyPath: keyPath]
        } set: { value in
            var filter = store.filter(for: repo)
            filter[keyPath: keyPath] = value
            store.setFilter(filter, for: repo)
        }
    }

    private func options(_ values: [String], selected: String?) -> [String] {
        Set(values + [selected].compactMap(\.self)).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    private func workflowNames(in runs: [WorkflowRun], selected: Int?) -> [(key: Int, value: String)] {
        var names = Dictionary(runs.map { ($0.workflowId, $0.workflowName) }, uniquingKeysWith: { first, _ in first })
        if let selected, names[selected] == nil { names[selected] = "Workflow #\(selected)" }
        return names.sorted { lhs, rhs in
            let order = lhs.value.localizedStandardCompare(rhs.value)
            return order == .orderedSame ? lhs.key < rhs.key : order == .orderedAscending
        }
    }
}
