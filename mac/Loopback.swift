import Foundation
import Network

// Use the same registered origin as the Safari probe. No files beyond the player are served.
final class Loopback {
    static let origin = "http://127.0.0.1:8765"
    private let listener: NWListener
    private let page: Data

    init() throws {
        page = try Data(contentsOf: Bundle.main.url(forResource: "index", withExtension: "html")!)
        let settings = NWParameters.tcp
        settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 8765)
        listener = try NWListener(using: settings)
    }

    func start(ready: @escaping () -> Void, failure: @escaping (String) -> Void) {
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready()
            case .failed(let error): failure(error.localizedDescription)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
            self?.read(connection, Data())
        }
        listener.start(queue: .main)
    }

    private func read(_ connection: NWConnection, _ partial: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] bytes, _, done, error in
            guard let self, let bytes, error == nil else { connection.cancel(); return }
            let data = partial + bytes
            guard data.count <= 32768 else { connection.cancel(); return }
            let request = String(decoding: data, as: UTF8.self)
            guard request.contains("\r\n\r\n") else {
                if done { connection.cancel() } else { self.read(connection, data) }
                return
            }
            let headers = request.components(separatedBy: "\r\n")
            let path = headers[0].split(separator: " ").dropFirst().first?.split(separator: "?").first
            let valid = headers[0].hasPrefix("GET ") && (path == "/" || path == "/callback")
                && headers.contains { $0.lowercased() == "host: 127.0.0.1:8765" }
            let body = valid ? self.page : Data()
            let status = valid ? "200 OK" : "404 Not Found"
            let response = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n"
            connection.send(content: Data(response.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
