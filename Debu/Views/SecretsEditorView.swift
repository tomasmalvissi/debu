import SwiftUI
import AppKit

/// Hoja para ver y editar los user-secrets de un proyecto (`secrets.json`), con las claves aplanadas.
struct SecretsEditorView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let project: DotnetProject

    private struct Row: Identifiable, Equatable {
        let id = UUID()
        var key: String
        var value: String
        var revealed = false
    }

    @State private var rows: [Row] = []
    @State private var original: [String: String] = [:]
    @State private var filter = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
            }
            table
            footer
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 420)
        .onAppear(perform: load)
    }

    // MARK: - Partes

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Secretos de \(project.name)").font(.title3.weight(.semibold))
                Text(fileURL.map { ($0.path as NSString).abbreviatingWithTildeInPath } ?? "")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            TextField("Filtrar", text: $filter)
                .textFieldStyle(.roundedBorder)
                .frame(width: 180)
        }
    }

    private var table: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach($rows) { $row in
                    if matchesFilter(row) {
                        rowView($row)
                    }
                }
                if rows.isEmpty {
                    Text("Sin secretos. Agregá uno con «+».")
                        .foregroundStyle(.secondary)
                        .padding(.top, 30)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: .infinity)
    }

    private func rowView(_ row: Binding<Row>) -> some View {
        let duplicated = isDuplicated(row.wrappedValue.key)
        return HStack(spacing: 8) {
            TextField("Clave (ej. ApiSettings:BaseUrl)", text: row.key)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .frame(width: 260)
                .overlay(alignment: .trailing) {
                    if duplicated {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .padding(.trailing, 6)
                            .help("Clave repetida (las claves no distinguen mayúsculas)")
                    }
                }
            Group {
                if row.wrappedValue.revealed {
                    TextField("Valor", text: row.value)
                } else {
                    SecureField("Valor", text: row.value)
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(.callout.monospaced())

            Button {
                row.wrappedValue.revealed.toggle()
            } label: {
                Image(systemName: row.wrappedValue.revealed ? "eye.slash" : "eye")
            }
            .buttonStyle(.borderless)
            .help(row.wrappedValue.revealed ? "Ocultar" : "Mostrar")

            Button {
                SecureClipboard.copy(row.wrappedValue.value)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copiar valor (se borra del portapapeles en 60 segundos)")

            Button {
                rows.removeAll { $0.id == row.wrappedValue.id }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.red)
            .help("Borrar")
        }
    }

    private var footer: some View {
        HStack {
            Button {
                rows.append(Row(key: "", value: "", revealed: true))
            } label: {
                Label("Agregar", systemImage: "plus")
            }
            Button("Mostrar en Finder") {
                guard let fileURL else { return }
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                } else {
                    NSWorkspace.shared.open(fileURL.deletingLastPathComponent().deletingLastPathComponent())
                }
            }
            Spacer()
            Button("Cancelar", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button("Guardar", action: save)
                .keyboardShortcut(.defaultAction)
                .disabled(!hasChanges || hasDuplicates)
        }
    }

    // MARK: - Lógica

    private var fileURL: URL? {
        project.userSecretsId.map(UserSecretsStore.fileURL(for:))
    }

    private var edited: [String: String] {
        var result: [String: String] = [:]
        for row in rows {
            let key = row.key.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { result[key] = row.value }
        }
        return result
    }

    private var hasChanges: Bool { edited != original }

    private func isDuplicated(_ key: String) -> Bool {
        let normalized = key.trimmingCharacters(in: .whitespaces).lowercased()
        guard !normalized.isEmpty else { return false }
        return rows.filter { $0.key.trimmingCharacters(in: .whitespaces).lowercased() == normalized }.count > 1
    }

    private var hasDuplicates: Bool { rows.contains { isDuplicated($0.key) } }

    private func matchesFilter(_ row: Row) -> Bool {
        filter.isEmpty || row.key.localizedCaseInsensitiveContains(filter)
    }

    private func load() {
        guard let id = project.userSecretsId else { return }
        do {
            original = try UserSecretsStore.load(secretsId: id)
            rows = original.keys
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                .map { Row(key: $0, value: original[$0] ?? "") }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save() {
        do {
            try appState.saveSecrets(edited, for: project)
            dismiss()
        } catch {
            self.error = "No se pudo guardar: \(error.localizedDescription)"
        }
    }
}
