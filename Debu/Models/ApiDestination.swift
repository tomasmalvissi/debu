import Foundation

/// Un destino con nombre ("API local", "API dev") para un proyecto: un conjunto de claves de configuración
/// que Debu escribe en los user-secrets del proyecto al elegirlo.
/// La opción "appsettings" no es un destino guardado: equivale a borrar de los secretos todas las claves
/// que usan los destinos del proyecto, para que vuelva a valer lo que dice `appsettings.json`.
nonisolated struct ApiDestination: Identifiable, Hashable, Codable, Sendable {
    var id = UUID()
    var name: String
    var overrides: [Override]

    /// Una clave y su valor (`ApiSettings:BaseUrl` → `https://localhost:5001/`).
    struct Override: Identifiable, Hashable, Codable, Sendable {
        var id = UUID()
        var key: String
        var value: Value
    }

    enum Value: Hashable, Codable, Sendable {
        /// Texto fijo.
        case fixed(String)
        /// URL de otro proyecto en esta máquina: la de su instancia en ejecución o, si no corre, la de su perfil.
        /// `path` se agrega al final (por ejemplo "/" o "/api/").
        case localProject(csprojPath: String, path: String)
    }
}

/// Destino que está aplicado según el contenido real de `secrets.json`.
nonisolated enum ActiveDestination: Hashable, Sendable {
    /// Ninguna clave de los destinos está en los secretos: vale `appsettings.json`.
    case appsettings
    case destination(UUID)
    /// Hay claves en los secretos que no coinciden con ningún destino.
    case custom
}
