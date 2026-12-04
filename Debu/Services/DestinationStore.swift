import Foundation

/// Guarda los destinos de cada proyecto en `~/Library/Application Support/Debu/destinos.json`
/// (no en UserDefaults: pueden tener URLs internas o tokens). Clave: ruta del `.csproj`.
nonisolated enum DestinationStore {

    static func fileURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("Debu/destinos.json")
    }

    static func load() -> [String: [ApiDestination]] {
        guard let url = try? fileURL(),
              let data = FileManager.default.contents(atPath: url.path),
              let decoded = try? JSONDecoder().decode([String: [ApiDestination]].self, from: data) else { return [:] }
        return decoded
    }

    static func save(_ destinations: [String: [ApiDestination]]) throws {
        let url = try fileURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(destinations.filter { !$0.value.isEmpty }).write(to: url, options: .atomic)
        try UserSecretsStore.restrictToOwner(url)  // puede tener URLs internas o tokens
    }
}

/// Claves de configuración conocidas de un proyecto: `appsettings*.json` y sus user-secrets.
/// Sirve para sugerir claves en el editor de destinos y avisar si una no existe (probable error de tipeo).
nonisolated enum ProjectConfiguration {

    /// Claves aplanadas de `appsettings.json` y `appsettings.<Entorno>.json`.
    static func appsettingsKeys(of project: DotnetProject) -> Set<String> {
        let fileManager = FileManager.default
        guard let names = try? fileManager.contentsOfDirectory(atPath: project.directory) else { return [] }
        var keys: Set<String> = []
        for name in names where name.hasPrefix("appsettings") && name.hasSuffix(".json") {
            guard let data = fileManager.contents(atPath: project.directory + "/" + name),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) else { continue }
            keys.formUnion(UserSecretsStore.flatten(object).keys)
        }
        return keys
    }

    /// Todas las claves conocidas, ordenadas sin distinguir mayúsculas y sin repetir.
    static func knownKeys(of project: DotnetProject, secrets: [String: String]) -> [String] {
        var seen: Set<String> = []
        return (appsettingsKeys(of: project).union(secrets.keys))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .filter { seen.insert($0.lowercased()).inserted }
    }
}
