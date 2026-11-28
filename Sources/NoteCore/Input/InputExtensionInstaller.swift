/// Keeps a surface host's input extensions installed (N-INPUT-1): installs the ones
/// newly given to the note, uninstalls the ones no longer given, and all of them when
/// the host goes away.
@MainActor
final class InputExtensionInstaller {
    let host: NoteInputHost
    private var installed: [ObjectIdentifier: any NoteInputExtension] = [:]

    init(host: NoteInputHost) {
        self.host = host
    }

    func update(_ extensions: [any NoteInputExtension]) {
        let next = Dictionary(extensions.map { (ObjectIdentifier($0), $0) }, uniquingKeysWith: { first, _ in first })
        for (id, ext) in installed where next[id] == nil {
            ext.uninstall(from: host)
            installed[id] = nil
        }
        for ext in extensions where installed[ObjectIdentifier(ext)] == nil {
            installed[ObjectIdentifier(ext)] = ext
            ext.install(in: host)
        }
        if installed.isEmpty { host.releaseAll() }
    }

    func uninstallAll() {
        for ext in installed.values { ext.uninstall(from: host) }
        installed = [:]
        host.releaseAll()
    }
}
