import SwiftUI

/// Hoja para configurar los destinos de API de un proyecto ("API local", "API dev"…).
/// Cada destino es una lista de claves con su valor: texto fijo o la URL de otro proyecto en esta máquina.
struct DestinationsEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let project: DotnetProject

    @State private var destinations: [ApiDestination] = []
    @State private var knownKeys: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Destinos de \(project.name)").font(.title3.weight(.semibold))
                Text("Al elegir un destino, Debu escribe sus claves en los user-secrets del proyecto. "
                     + "«appsettings» las borra y vuelve a valer appsettings.json.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach($destinations) { $destination in
                        destinationCard($destination)
                    }
                    if destinations.isEmpty {
                        Text("Sin destinos. Agregá uno o empezá con «API local / API dev».")
                            .foregroundStyle(.secondary)
                            .padding(.top, 20)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: .infinity)

            HStack {
                Button {
                    destinations.append(ApiDestination(name: "Nuevo destino", overrides: [
                        .init(key: suggestedKey, value: .fixed(""))
                    ]))
                } label: {
                    Label("Agregar destino", systemImage: "plus")
                }
                if destinations.isEmpty {
                    Button("API local / API dev", action: addStarterDestinations)
                        .help("Crea «API local» (proyecto en esta máquina) y «API dev» (valor actual de appsettings).")
                }
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Guardar") {
                    appState.setDestinations(cleaned, for: project)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 900, minHeight: 460)
        .onAppear {
            destinations = appState.destinations(of: project)
            knownKeys = ProjectConfiguration.knownKeys(of: project, secrets: appState.secrets(of: project))
        }
    }

    // MARK: - Tarjeta de un destino

    private func destinationCard(_ destination: Binding<ApiDestination>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Nombre", text: destination.name)
                    .textFieldStyle(.roundedBorder)
                    .font(.headline)
                    .frame(maxWidth: 260)
                Spacer()
                Button(role: .destructive) {
                    destinations.removeAll { $0.id == destination.wrappedValue.id }
                } label: {
                    Label("Borrar destino", systemImage: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
            }

            ForEach(destination.overrides) { $item in
                overrideRow($item) {
                    destination.wrappedValue.overrides.removeAll { $0.id == item.id }
                }
            }

            Button {
                destination.wrappedValue.overrides.append(.init(key: "", value: .fixed("")))
            } label: {
                Label("Agregar clave", systemImage: "plus.circle")
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Fila clave / valor

    private func overrideRow(_ item: Binding<ApiDestination.Override>, onDelete: @escaping () -> Void) -> some View {
        let key = item.wrappedValue.key
        let unknown = !key.isEmpty && !knownKeys.contains { $0.caseInsensitiveCompare(key) == .orderedSame }

        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 2) {
                TextField("Clave", text: item.key)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                Menu {
                    ForEach(knownKeys, id: \.self) { known in
                        Button(known) { item.wrappedValue.key = known }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(knownKeys.isEmpty)
                .help("Claves de appsettings y de los secretos")
            }
            .frame(width: 250)
            .overlay(alignment: .trailing) {
                if unknown {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .offset(x: 18)
                        .help("Esta clave no está en appsettings ni en los secretos: revisá que esté bien escrita.")
                }
            }
            .padding(.trailing, 20)

            Picker("", selection: kindBinding(item)) {
                Text("Texto").tag(0)
                Text("Proyecto local").tag(1)
            }
            .labelsHidden()
            .fixedSize()

            valueEditor(item)

            Button(action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func valueEditor(_ item: Binding<ApiDestination.Override>) -> some View {
        switch item.wrappedValue.value {
        case .fixed(let text):
            TextField("Valor", text: Binding(
                get: { text },
                set: { item.wrappedValue.value = .fixed($0) }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.callout.monospaced())

        case .localProject(let csprojPath, let path):
            HStack(spacing: 6) {
                Picker("", selection: Binding(
                    get: { csprojPath },
                    set: { item.wrappedValue.value = .localProject(csprojPath: $0, path: path) }
                )) {
                    ForEach(otherProjects) { other in
                        Text(other.name).tag(other.csprojPath)
                    }
                }
                .labelsHidden()
                .fixedSize()
                TextField("/", text: Binding(
                    get: { path },
                    set: { item.wrappedValue.value = .localProject(csprojPath: csprojPath, path: $0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: 70)
                .help("Se agrega al final de la URL (por ejemplo «/» o «/api/»).")
                Text(appState.resolvedValue(item.wrappedValue.value) ?? "sin URL")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 120, alignment: .leading)
                    .help(appState.resolvedValue(item.wrappedValue.value) ?? "")
            }
        }
    }

    private func kindBinding(_ item: Binding<ApiDestination.Override>) -> Binding<Int> {
        Binding(
            get: {
                if case .localProject = item.wrappedValue.value { return 1 }
                return 0
            },
            set: { kind in
                if kind == 1 {
                    if case .localProject = item.wrappedValue.value { return }
                    item.wrappedValue.value = .localProject(csprojPath: otherProjects.first?.csprojPath ?? "", path: "/")
                } else {
                    item.wrappedValue.value = .fixed(appState.resolvedValue(item.wrappedValue.value) ?? "")
                }
            }
        )
    }

    // MARK: - Ayudas

    /// Los demás proyectos, con las APIs primero (nombre con "api").
    private var otherProjects: [DotnetProject] {
        appState.projects
            .filter { $0.id != project.id }
            .sorted {
                let lhs = $0.name.localizedCaseInsensitiveContains("api"), rhs = $1.name.localizedCaseInsensitiveContains("api")
                if lhs != rhs { return lhs }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    /// Primera clave que parece una URL de API (`ApiSettings:BaseUrl`, `ApiUrl`…), si hay.
    private var suggestedKey: String {
        knownKeys.first { key in
            let lower = key.lowercased()
            return lower.contains("api") && (lower.contains("url") || lower.contains("address"))
        } ?? ""
    }

    /// "API local" apunta al primer proyecto API de esta máquina; "API dev" fija el valor actual de appsettings.
    private func addStarterDestinations() {
        let key = suggestedKey
        let devValue = appsettingsValue(for: key) ?? ""
        destinations = [
            ApiDestination(name: "API local", overrides: [
                .init(key: key, value: .localProject(csprojPath: otherProjects.first?.csprojPath ?? "", path: "/"))
            ]),
            ApiDestination(name: "API dev", overrides: [
                .init(key: key, value: .fixed(devValue))
            ]),
        ]
    }

    private func appsettingsValue(for key: String) -> String? {
        guard !key.isEmpty else { return nil }
        for name in ["appsettings.Development.json", "appsettings.json"] {
            guard let data = FileManager.default.contents(atPath: project.directory + "/" + name),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) else { continue }
            if let value = UserSecretsStore.flatten(object).first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame })?.value {
                return value
            }
        }
        return nil
    }

    /// Sin claves vacías ni destinos sin nombre.
    private var cleaned: [ApiDestination] {
        destinations.map { destination in
            var copy = destination
            copy.name = destination.name.trimmingCharacters(in: .whitespaces)
            if copy.name.isEmpty { copy.name = "Sin nombre" }
            copy.overrides = destination.overrides
                .map { var item = $0; item.key = $0.key.trimmingCharacters(in: .whitespaces); return item }
                .filter { !$0.key.isEmpty }
            return copy
        }
    }
}
