import AppKit
import Network
import SystemConfiguration
import HazeKit

/// Small HTTP server the Haze Remote iPhone app talks to. Advertised over
/// Bonjour on the LAN; also reachable on a fixed port at any address the Mac
/// has (e.g. its Tailscale name), so a typed address works off-LAN.
///
/// Every route but `POST /pair` needs `Authorization: Bearer <token>`. A token
/// is only handed out after the user clicks Allow in an alert on this Mac.
@MainActor
final class RemoteServer {
    private unowned let model: AppModel
    private var listener: NWListener?
    private var pairingInFlight = false

    init(model: AppModel) { self.model = model }

    func setEnabled(_ on: Bool) { on ? start() : stop() }

    private func start() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: RemoteProtocol.port) else { return }
        do {
            let listener = try NWListener(using: .tcp, on: port)
            var txt = NWTXTRecord()
            if let host = Self.localHostName { txt[RemoteProtocol.hostKey] = host }
            listener.service = NWListener.Service(name: Self.macName, type: RemoteProtocol.serviceType,
                                                  domain: nil, txtRecord: txt)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { state in
                Log.app.info("Remote server state: \(String(describing: state), privacy: .public)")
            }
            listener.serviceRegistrationUpdateHandler = { change in
                Log.app.info("Remote Bonjour: \(String(describing: change), privacy: .public)")
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            Log.app.error("Remote server could not start: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
    }

    static var macName: String { Host.current().localizedName ?? "Mac" }

    /// Bonjour host name ("Adriens-MacBook-Pro.local"), resolvable by iOS.
    private static var localHostName: String? {
        (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0).local" }
    }

    // MARK: Connection

    private func accept(_ connection: NWConnection) {
        connection.start(queue: .main)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { connection.cancel(); return }
                var buffer = buffer
                if let data { buffer.append(data) }
                do {
                    if let request = try HTTPRequest.parse(buffer) {
                        self.handle(request, on: connection)
                    } else if done || error != nil {
                        connection.cancel()
                    } else {
                        self.receive(on: connection, buffer: buffer)
                    }
                } catch {
                    self.respond(connection, status: 400, json: ["error": "bad request"])
                }
            }
        }
    }

    // MARK: Routing

    private func handle(_ request: HTTPRequest, on connection: NWConnection) {
        if request.method == "POST", request.path == ["pair"] {
            pair(request, on: connection)
            return
        }
        guard let token = model.settings.remoteToken,
              request.headers["authorization"] == "Bearer \(token)" else {
            respond(connection, status: 401, json: ["error": "not paired"])
            return
        }

        let item = request.path.count == 2
            ? UUID(uuidString: request.path[1]).flatMap { id in model.items.first { $0.id == id } }
            : nil

        switch (request.method, request.path.first, request.path.count) {
        case ("GET", "state", 1):
            sendState(connection)
        case ("GET", "thumb", 2):
            sendFile(item?.thumbnailURL, on: connection)
        case ("GET", "media", 2):
            sendFile(item?.fileURL, on: connection)
        case ("POST", "apply", 2):
            guard let item else { return respond(connection, status: 404, json: ["error": "no such item"]) }
            model.setWallpaper(item)
            sendState(connection)
        case ("POST", "pause", 1):
            model.togglePause()
            sendState(connection)
        case ("POST", "speed", 1):
            guard model.currentSupportsSpeed,
                  let body = try? JSONDecoder().decode(RemoteSpeedRequest.self, from: request.body),
                  body.value.isFinite else {
                return respond(connection, status: 400, json: ["error": "bad speed"])
            }
            let range = model.currentSpeedRange
            model.setCurrentSpeed(min(max(body.value, range.lowerBound), range.upperBound))
            sendState(connection)
        default:
            respond(connection, status: 404, json: ["error": "not found"])
        }
    }

    private func sendState(_ connection: NWConnection) {
        let state = RemoteState(
            macName: Self.macName,
            items: model.items,
            currentID: model.settings.wallpaperItemID,
            paused: model.isPaused,
            speed: model.currentWallpaperSpeed,
            favoriteIDs: model.settings.favoriteItemIDs)
        respond(connection, status: 200, body: (try? JSONEncoder().encode(state)) ?? Data())
    }

    // MARK: Pairing

    /// Ask the user on the Mac. The request stays open until they answer.
    private func pair(_ request: HTTPRequest, on connection: NWConnection) {
        guard !pairingInFlight else {
            return respond(connection, status: 409, json: ["error": "another pairing is pending"])
        }
        let device = (try? JSONDecoder().decode(RemotePairRequest.self, from: request.body))?.device
            .prefix(60) ?? "An iPhone"
        pairingInFlight = true

        // Leave the receive callback before running a modal alert.
        DispatchQueue.main.async { [self] in
            let alert = NSAlert()
            alert.messageText = "Allow “\(device)” to control Haze?"
            alert.informativeText = "It will be able to see your wallpapers and change the one on this Mac."
            alert.addButton(withTitle: "Allow")
            alert.addButton(withTitle: "Don’t Allow")
            NSApp.activate(ignoringOtherApps: true)
            let allowed = alert.runModal() == .alertFirstButtonReturn
            pairingInFlight = false

            guard allowed else {
                return respond(connection, status: 403, json: ["error": "denied on the Mac"])
            }
            let token = model.settings.remoteToken ?? Self.newToken()
            if model.settings.remoteToken == nil {
                var updated = model.settings
                updated.remoteToken = token
                model.updateSettings(updated)
            }
            respond(connection, status: 200,
                    body: (try? JSONEncoder().encode(RemotePairResponse(token: token))) ?? Data())
        }
    }

    private static func newToken() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    // MARK: Responses

    private func sendFile(_ url: URL?, on connection: NWConnection) {
        guard let url, let data = try? Data(contentsOf: url, options: .alwaysMapped) else {
            return respond(connection, status: 404, json: ["error": "no file"])
        }
        respond(connection, status: 200, type: Self.mimeType(url.pathExtension), body: data)
    }

    private func respond(_ connection: NWConnection, status: Int, json: [String: String]) {
        respond(connection, status: status, body: (try? JSONEncoder().encode(json)) ?? Data())
    }

    private func respond(_ connection: NWConnection, status: Int,
                         type: String = "application/json", body: Data) {
        let head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n"
            + "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8), isComplete: false, completion: .idempotent)
        connection.send(content: body, completion: .contentProcessed { _ in connection.cancel() })
    }

    private static func mimeType(_ ext: String) -> String {
        switch ext.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        default: return "application/octet-stream"
        }
    }
}
