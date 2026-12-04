import Foundation

/// Lectura y escritura de los user-secrets de un proyecto: `~/.microsoft/usersecrets/<UserSecretsId>/secrets.json`.
///
/// Las claves se manejan aplanadas con `:`, igual que IConfiguration en .NET (`ApiSettings:BaseUrl`).
/// El archivo puede tener las claves planas (como las escribe `dotnet user-secrets set`) o anidadas
/// (`{"ApiSettings": {"BaseUrl": …}}`), o una mezcla: al leer se aplanan todas, y al escribir una clave se borran
/// todas sus formas antes de guardarla plana. Como en .NET, las claves no distinguen mayúsculas.
nonisolated enum UserSecretsStore {

    enum StoreError: LocalizedError {
        case invalidJSON(String)

        var errorDescription: String? {
            switch self {
            case .invalidJSON(let path):
                "El archivo de secretos no es un JSON válido: \(path)"
            }
        }
    }

    /// Ruta del `secrets.json`. En macOS .NET usa `~/.microsoft/usersecrets` (salvo que exista `APPDATA`,
    /// que Debu solo define para iniciar "sin secretos").
    static func fileURL(for secretsId: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".microsoft/usersecrets", isDirectory: true)
            .appendingPathComponent(secretsId, isDirectory: true)
            .appendingPathComponent("secrets.json")
    }

    // MARK: - Lectura

    /// Secretos aplanados (clave → valor como texto). Vacío si el archivo no existe.
    static func load(secretsId: String) throws -> [String: String] {
        flatten(try readRoot(secretsId: secretsId))
    }

    /// Valor de una clave, sin distinguir mayúsculas. Si aparece más de una vez, gana la última en orden alfabético
    /// (no es exacto respecto a .NET, pero el caso de claves duplicadas es un error del archivo).
    static func value(for key: String, secretsId: String) throws -> String? {
        let all = try load(secretsId: secretsId)
        return all.keys.sorted().last { $0.caseInsensitiveCompare(key) == .orderedSame }.flatMap { all[$0] }
    }

    // MARK: - Escritura

    /// Guarda o reemplaza una clave. La deja plana (`"A:B": "valor"`), como `dotnet user-secrets set`.
    static func set(_ value: String, for key: String, secretsId: String) throws {
        try modify(secretsId: secretsId) { root in
            remove(key, from: &root)
            root[key] = value
        }
    }

    /// Borra una clave en todas sus formas (plana o anidada). No hace nada si no existe.
    static func remove(_ key: String, secretsId: String) throws {
        try modify(secretsId: secretsId) { root in
            remove(key, from: &root)
        }
    }

    /// Reemplaza todo el contenido por los pares dados (lo usa el editor al guardar).
    /// Mantiene tal cual las entradas que no se pueden representar como texto, como las listas.
    static func replaceAll(with values: [String: String], secretsId: String) throws {
        try modify(secretsId: secretsId) { root in
            for key in flatten(root).keys where !values.keys.contains(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
                remove(key, from: &root)
            }
            for (key, value) in values {
                if flatten(root).first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame })?.value == value {
                    continue  // sin cambios: no se toca su forma (anidada o plana)
                }
                remove(key, from: &root)
                root[key] = value
            }
        }
    }

    // MARK: - Implementación

    private static func readRoot(secretsId: String) throws -> [String: Any] {
        let url = fileURL(for: secretsId)
        guard let data = FileManager.default.contents(atPath: url.path) else { return [:] }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        // .json5Allowed tolera comentarios y comas finales, como hace .NET.
        guard let root = try? JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any] else {
            throw StoreError.invalidJSON(url.path)
        }
        return root
    }

    private static func modify(secretsId: String, _ change: (inout [String: Any]) -> Void) throws {
        var root = try readRoot(secretsId: secretsId)
        change(&root)

        let url = fileURL(for: secretsId)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])

        // Copia de seguridad del contenido anterior: al reescribir se pierden comentarios y orden.
        if fileManager.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("bak")
            try? fileManager.removeItem(at: backup)
            try fileManager.copyItem(at: url, to: backup)
            try restrictToOwner(backup)
        }

        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
        // La escritura atómica crea un archivo nuevo con los permisos por defecto (0644, legible por otros usuarios
        // de la Mac). Los secretos quedan solo para el dueño, como los deja `dotnet user-secrets`.
        try restrictToOwner(url)
    }

    /// Permisos 0600: solo el usuario actual puede leer y escribir.
    static func restrictToOwner(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Aplana un objeto JSON a claves con `:`. Las listas usan el índice (`Roles:0`), como .NET.
    static func flatten(_ object: Any, prefix: String = "") -> [String: String] {
        var result: [String: String] = [:]
        func join(_ key: String) -> String { prefix.isEmpty ? key : prefix + ":" + key }

        if let dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                result.merge(flatten(value, prefix: join(key))) { _, new in new }
            }
        } else if let array = object as? [Any] {
            for (index, value) in array.enumerated() {
                result.merge(flatten(value, prefix: join(String(index)))) { _, new in new }
            }
        } else if !prefix.isEmpty {
            result[prefix] = scalarText(object)
        }
        return result
    }

    private static func scalarText(_ value: Any) -> String {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        if value is NSNull { return "" }
        return value as? String ?? String(describing: value)
    }

    /// Borra `key` del diccionario en cualquier forma: entrada plana, anidada o parcialmente anidada
    /// (`{"A:B": {"C": …}}` para `A:B:C`). Los objetos que quedan vacíos se eliminan.
    private static func remove(_ key: String, from dictionary: inout [String: Any]) {
        for existing in Array(dictionary.keys) {
            if existing.caseInsensitiveCompare(key) == .orderedSame {
                dictionary.removeValue(forKey: existing)
                continue
            }
            let prefix = existing + ":"
            guard key.count > prefix.count,
                  key.lowercased().hasPrefix(prefix.lowercased()),
                  var child = dictionary[existing] as? [String: Any] else { continue }
            remove(String(key.dropFirst(prefix.count)), from: &child)
            dictionary[existing] = child.isEmpty ? nil : child
        }
    }
}
