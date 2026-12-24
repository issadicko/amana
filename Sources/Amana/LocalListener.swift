import Foundation
import AmanaCore

/// Écoute sur un socket local, réservé à l'utilisateur. Chaque connexion a son propre fil : l'agent SSH peut attendre une réponse longtemps.
final class LocalListener {
    private let path: String
    private let descriptor: Int32
    private let source: DispatchSourceRead

    init(path: String, onClient: @escaping (Int32) -> Void) throws {
        signal(SIGPIPE, SIG_IGN)
        try FileManager.default.createDirectory(at: Product.dataFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw VaultError("Socket refusé (erreur \(errno)).") }
        unlink(path)
        guard Frame.withSocketAddress(path, { bind(descriptor, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(descriptor, 16) == 0 else {
            close(descriptor)
            throw VaultError("Socket indisponible (erreur \(errno)).")
        }
        self.path = path
        self.descriptor = descriptor
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: DispatchQueue(label: "listener"))
        source.setEventHandler {
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            Thread.detachNewThread { onClient(client); close(client) }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    func stop() {
        source.cancel()
        unlink(path)
    }
}
