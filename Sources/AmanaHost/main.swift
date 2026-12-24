// Relais entre Chrome et l'app. Chrome lance ce programme à chaque message et lui parle par l'entrée et la sortie standard.
// Le relais ne lit pas le coffre et ne garde rien.
import Foundation
import AmanaCore

signal(SIGPIPE, SIG_IGN)

func reply(_ response: BridgeResponse) { Frame.write(try! JSONEncoder().encode(response), to: STDOUT_FILENO) }

func forward(_ message: Data) -> Data? {
    let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
    guard descriptor >= 0 else { return nil }
    defer { close(descriptor) }
    var timeout = timeval(tv_sec: 10, tv_usec: 0)
    setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    guard Frame.withSocketAddress(Product.socketPath, { connect(descriptor, $0, $1) }) == 0, Frame.write(message, to: descriptor) else { return nil }
    return Frame.read(descriptor)
}

/// Ouvre l'app qui contient ce relais : …/Amana.app/Contents/MacOS/AmanaHost.
func launchApp() {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return }
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard app.pathExtension == "app" else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = [app.path]
    try? process.run()
    process.waitUntilExit()
}

guard CommandLine.arguments.dropFirst().first == "chrome-extension://\(Product.extensionID)/" else {
    FileHandle.standardError.write(Data("Ce programme est lancé par l'extension \(Product.name).\n".utf8))
    exit(1)
}

while let message = Frame.read(STDIN_FILENO) {
    if let request = try? JSONDecoder().decode(BridgeRequest.self, from: message), request.type == "launch" {
        launchApp()
        reply(BridgeResponse())
    } else if let answer = forward(message) {
        Frame.write(answer, to: STDOUT_FILENO)
    } else {
        reply(.failure("not_running", "\(Product.name) n'est pas ouvert."))
    }
}
