import Foundation

/// User-secrets y destinos de API. Los datos viven en AppState; aquí está la lógica.
///
/// Los destinos se aplican escribiendo en `secrets.json`, así que la elección vale también si el proyecto
/// se corre desde VS Code, Rider o Aspire. El destino activo siempre se calcula leyendo el archivo.
extension AppState {

    // MARK: - Lectura y vigilancia de secrets.json

    func secrets(of project: DotnetProject) -> [String: String] {
        secretsByProject[project.id] ?? [:]
    }

    /// Vuelve a leer los secretos de todos los proyectos que los usan.
    func reloadSecrets() {
        var values: [String: [String: String]] = [:]
        var errors: [String: String] = [:]
        for project in projects {
            guard let id = project.userSecretsId else { continue }
            do {
                values[project.id] = try UserSecretsStore.load(secretsId: id)
            } catch {
                errors[project.id] = error.localizedDescription
            }
        }
        // Solo se asigna si cambió: así las vistas no se redibujan de más.
        if values != secretsByProject { secretsByProject = values }
        if errors != secretsErrors { secretsErrors = errors }
    }

    /// Vigila `~/.microsoft/usersecrets` para ver al instante cambios hechos a mano o con `dotnet user-secrets`.
    func startWatchingSecrets() {
        let directory = UserSecretsStore.fileURL(for: "x").deletingLastPathComponent().deletingLastPathComponent().path
        guard FileManager.default.fileExists(atPath: directory) else { return }  // se reintenta después de escribir
        if secretsWatcher == nil {
            secretsWatcher = FolderWatcher { [self] _ in
                Task { @MainActor in self.scheduleSecretsReload() }
            }
            secretsWatcher?.watch([directory])
        }
    }

    private func scheduleSecretsReload() {
        pendingSecretsReload?.cancel()
        pendingSecretsReload = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            reloadSecrets()
        }
    }

    // MARK: - Editor de secretos

    /// Guarda el contenido completo del editor. Si el proyecto corre, queda marcado para reiniciar.
    func saveSecrets(_ values: [String: String], for project: DotnetProject) throws {
        guard let id = project.userSecretsId else { return }
        try UserSecretsStore.replaceAll(with: values, secretsId: id)
        secretsChanged(for: project)
    }

    private func secretsChanged(for project: DotnetProject) {
        reloadSecrets()
        startWatchingSecrets()
        // Varios proyectos pueden compartir el mismo UserSecretsId: todos los que corren necesitan reiniciar.
        for other in projects where other.userSecretsId == project.userSecretsId && isRunning(other) {
            pendingRestartProjectIds.insert(other.id)
        }
    }

    /// El proyecto corre con secretos viejos: se muestra el aviso "Reiniciá para aplicar".
    func needsRestartForSecrets(_ project: DotnetProject) -> Bool {
        pendingRestartProjectIds.contains(project.id) && isRunning(project)
    }

    // MARK: - Destinos

    func destinations(of project: DotnetProject) -> [ApiDestination] {
        destinationsByProject[project.id] ?? []
    }

    func setDestinations(_ destinations: [ApiDestination], for project: DotnetProject) {
        destinationsByProject[project.id] = destinations
        do {
            try DestinationStore.save(destinationsByProject)
        } catch {
            actionError = "No se pudieron guardar los destinos: \(error.localizedDescription)"
        }
    }

    /// Claves que maneja algún destino del proyecto.
    private func destinationKeys(of project: DotnetProject) -> [String] {
        var seen: Set<String> = []
        return destinations(of: project)
            .flatMap(\.overrides)
            .map(\.key)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Proyecto al que apunta un valor "proyecto local".
    func project(withCsproj path: String) -> DotnetProject? {
        projects.first { $0.csprojPath == path }
    }

    /// Valor final de una clave: el texto fijo, o la URL del proyecto local (instancia en ejecución o perfil).
    func resolvedValue(_ value: ApiDestination.Value) -> String? {
        switch value {
        case .fixed(let text):
            return text
        case .localProject(let csprojPath, let path):
            guard let target = project(withCsproj: csprojPath), let base = baseURL(of: target) else { return nil }
            return base + path
        }
    }

    /// URL base de un proyecto, sin barra final: la de su instancia más reciente o la del perfil elegido.
    func baseURL(of project: DotnetProject) -> String? {
        if let newest = instances(of: project).first, let url = url(of: newest) {
            return url.absoluteString
        }
        let profile = project.profiles.first { $0.name == selectedProfile(for: project) } ?? project.profiles.first
        let urls = profile?.applicationUrls ?? []
        guard let url = urls.first(where: { $0.scheme == "https" }) ?? urls.first else { return nil }
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// Destino aplicado según lo que hay hoy en `secrets.json`.
    func activeDestination(for project: DotnetProject) -> ActiveDestination {
        let keys = destinationKeys(of: project)
        let current = secrets(of: project)
        func secret(_ key: String) -> String? {
            current.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
        }

        let present = keys.filter { secret($0) != nil }
        if present.isEmpty { return .appsettings }

        for destination in destinations(of: project) {
            let ownKeys = Set(destination.overrides.map { $0.key.lowercased() })
            let othersAbsent = present.allSatisfy { ownKeys.contains($0.lowercased()) }
            let ownMatch = destination.overrides.allSatisfy { item in
                guard let value = secret(item.key) else { return false }
                return matches(value, item.value)
            }
            if othersAbsent && ownMatch && !destination.overrides.isEmpty { return .destination(destination.id) }
        }
        return .custom
    }

    /// ¿El valor guardado corresponde a lo que pide el destino?
    /// Para un proyecto local alcanza con que apunte a localhost en uno de sus puertos (el puerto puede cambiar).
    private func matches(_ stored: String, _ value: ApiDestination.Value) -> Bool {
        if stored == resolvedValue(value) { return true }
        guard case .localProject(let csprojPath, _) = value,
              let target = project(withCsproj: csprojPath),
              let url = URL(string: stored), let port = url.port,
              ["localhost", "127.0.0.1", "[::1]", "::1"].contains(url.host ?? "") else { return false }
        let ports = Set(instances(of: target).flatMap(\.ports))
            .union(target.profiles.flatMap(\.applicationUrls).compactMap(\.port))
        return ports.contains(port)
    }

    /// Escribe en los secretos las claves del destino elegido y borra las de los demás destinos.
    func applyDestination(_ choice: ActiveDestination, to project: DotnetProject) {
        guard let secretsId = project.userSecretsId else { return }
        let chosen: ApiDestination?
        switch choice {
        case .appsettings: chosen = nil
        case .destination(let id): chosen = destinations(of: project).first { $0.id == id }
        case .custom: return
        }

        do {
            // Se resuelve todo antes de escribir: si falta un valor, no se cambia nada.
            var values: [String: String] = [:]
            for item in chosen?.overrides ?? [] where !item.key.isEmpty {
                guard let value = resolvedValue(item.value) else {
                    throw DestinationError.unresolved(item.key)
                }
                values[item.key] = value
            }
            for key in destinationKeys(of: project) {
                if let entry = values.first(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
                    try UserSecretsStore.set(entry.value, for: entry.key, secretsId: secretsId)
                } else {
                    try UserSecretsStore.remove(key, secretsId: secretsId)
                }
            }
        } catch {
            actionError = "No se pudo cambiar el destino de \(project.name): \(error.localizedDescription)"
        }
        secretsChanged(for: project)
    }

    enum DestinationError: LocalizedError {
        case unresolved(String)

        var errorDescription: String? {
            switch self {
            case .unresolved(let key):
                "No se pudo obtener la URL para \(key): el proyecto local no tiene perfil con URL o ya no está en las carpetas."
            }
        }
    }

    /// Texto corto para la barra de menú y el detalle. `nil` si el proyecto no tiene destinos.
    func destinationLabel(for project: DotnetProject) -> String? {
        guard !destinations(of: project).isEmpty else { return nil }
        switch activeDestination(for: project) {
        case .appsettings: return "appsettings"
        case .custom: return "personalizado"
        case .destination(let id): return destinations(of: project).first { $0.id == id }?.name
        }
    }

    /// Proyectos locales que usa el destino activo y que no están corriendo.
    func stoppedLocalDependencies(of project: DotnetProject) -> [DotnetProject] {
        guard case .destination(let id) = activeDestination(for: project),
              let destination = destinations(of: project).first(where: { $0.id == id }) else { return [] }
        var seen: Set<String> = []
        return destination.overrides.compactMap { item -> DotnetProject? in
            guard case .localProject(let path, _) = item.value,
                  let target = self.project(withCsproj: path),
                  !isRunning(target), seen.insert(target.id).inserted else { return nil }
            return target
        }
    }

    /// URLs fijas del destino activo que apuntan a esta máquina (un mock, otra API) en un puerto donde no escucha
    /// nada. Usa el mismo escaneo de puertos que la lista de procesos.
    func unreachableLocalURLs(of project: DotnetProject) -> [String] {
        guard case .destination(let id) = activeDestination(for: project),
              let destination = destinations(of: project).first(where: { $0.id == id }) else { return [] }
        let listening = Set(processes.flatMap(\.ports))
        var seen: Set<String> = []
        return destination.overrides.compactMap { item -> String? in
            guard case .fixed(let text) = item.value,
                  let url = URL(string: text),
                  ["localhost", "127.0.0.1", "::1"].contains(url.host ?? ""),
                  let port = url.port ?? (url.scheme == "https" ? 443 : url.scheme == "http" ? 80 : nil),
                  !listening.contains(port) else { return nil }
            let label = "\(url.host ?? "localhost"):\(port)"
            return seen.insert(label).inserted ? label : nil
        }
    }

    /// "Con secretos" apagado: el destino elegido no se aplica al iniciar desde Debu.
    func destinationIgnoredBySecretsToggle(_ project: DotnetProject) -> Bool {
        !withSecrets(for: project) && activeDestination(for: project) != .appsettings
    }
}
