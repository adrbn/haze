import Foundation
import Network
import UIKit

/// A Haze Mac seen over Bonjour.
struct DiscoveredMac: Identifiable, Hashable {
    let name: String
    let host: String
    var id: String { host }
}

/// Talks to Haze on the Mac: Bonjour discovery, pairing, state polling,
/// commands, and fetching thumbnails / media files for live previews.
@MainActor
final class RemoteClient: ObservableObject {
    enum Phase: Equatable {
        case idle               // no Mac chosen yet
        case connecting
        case pairing            // waiting for Allow on the Mac
        case connected
        case offline(String)    // keeps showing the last state, keeps retrying
        case needsPairing(String)
    }

    @Published private(set) var discovered: [DiscoveredMac] = []
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var state: RemoteState?
    @Published private(set) var host: String? = UserDefaults.standard.string(forKey: hostKey)

    private static let hostKey = "host"
    private var browser: NWBrowser?
    private var pollTask: Task<Void, Never>?
    private var speedTask: Task<Void, Never>?
    /// Polls that land right after a local change would undo it on screen.
    private var lastLocalEdit = Date.distantPast
    private let previews = PreviewCache()

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    /// Pairing waits for a human on the Mac; media files can be large.
    private let slowSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 120
        return URLSession(configuration: config)
    }()

    // MARK: Discovery

    func startBrowsing() {
        guard browser == nil else { return }
        let browser = NWBrowser(
            for: .bonjourWithTXTRecord(type: RemoteProtocol.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let macs = results.compactMap { result -> DiscoveredMac? in
                guard case let .service(name, _, _, _) = result.endpoint,
                      case let .bonjour(txt) = result.metadata,
                      let host = txt[RemoteProtocol.hostKey] else { return nil }
                return DiscoveredMac(name: name, host: host)
            }
            MainActor.assumeIsolated {
                self?.discovered = Array(Set(macs)).sorted { $0.name < $1.name }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    // MARK: Connection

    /// Called on launch and when the app comes back to the foreground.
    func resume() {
        startBrowsing()
        guard host != nil else { return }
        if case .needsPairing = phase { return }
        if case .pairing = phase { return }
        if state == nil { phase = .connecting }
        startPolling()
    }

    func suspend() {
        pollTask?.cancel()
        pollTask = nil
    }

    func connect(to rawHost: String) {
        let host = Self.clean(rawHost)
        guard !host.isEmpty else { return }
        if host != self.host { state = nil }
        self.host = host
        UserDefaults.standard.set(host, forKey: Self.hostKey)
        if Keychain.token(for: host) == nil {
            Task { await pair() }
        } else {
            phase = .connecting
            startPolling()
        }
    }

    /// Forget the current Mac (and its token) and go back to the picker.
    func disconnect() {
        suspend()
        if let host { Keychain.delete(for: host) }
        host = nil
        state = nil
        phase = .idle
        UserDefaults.standard.removeObject(forKey: Self.hostKey)
    }

    func pair() async {
        guard let host else { return }
        suspend()
        phase = .pairing
        do {
            let body = try JSONEncoder().encode(RemotePairRequest(device: UIDevice.current.name))
            let (data, status) = try await perform("pair", method: "POST", body: body,
                                                   session: slowSession, authorized: false)
            guard self.host == host, phase == .pairing else { return }   // cancelled meanwhile
            switch status {
            case 200:
                let token = try JSONDecoder().decode(RemotePairResponse.self, from: data).token
                Keychain.set(token, for: host)
                phase = .connecting
                startPolling()
            case 403: phase = .needsPairing("Refusé sur le Mac.")
            case 409: phase = .needsPairing("Une autre demande attend déjà sur le Mac.")
            default: phase = .needsPairing("Le Mac a répondu \(status).")
            }
        } catch {
            guard self.host == host else { return }
            phase = .needsPairing(Self.describe(error))
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func refresh() async { await command("state", method: "GET") }

    // MARK: Commands

    func apply(_ item: ContentItem) {
        guard state?.currentID != item.id else { return }
        edit { $0.currentID = item.id; $0.speed = Self.speed(of: item) }
        Task { await command("apply/\(item.id.uuidString)", method: "POST") }
    }

    func togglePause() {
        edit { $0.paused.toggle() }
        Task { await command("pause", method: "POST") }
    }

    /// Updates the live preview at once; the Mac gets the value once the
    /// finger rests for a moment.
    func setSpeed(_ value: Double) {
        edit { state in
            state.speed = value
            if let index = state.items.firstIndex(where: { $0.id == state.currentID }) {
                state.items[index] = Self.item(state.items[index], speed: value)
            }
        }
        speedTask?.cancel()
        speedTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled,
                  let body = try? JSONEncoder().encode(RemoteSpeedRequest(value: value)) else { return }
            await command("speed", method: "POST", body: body)
        }
    }

    private func edit(_ change: (inout RemoteState) -> Void) {
        guard var next = state else { return }
        change(&next)
        state = next
        lastLocalEdit = Date()
    }

    private func command(_ path: String, method: String, body: Data? = nil) async {
        do {
            let (data, status) = try await perform(path, method: method, body: body)
            switch status {
            case 200:
                let fresh = try JSONDecoder().decode(RemoteState.self, from: data)
                let isPoll = path == "state"
                if !(isPoll && Date().timeIntervalSince(lastLocalEdit) < 1.5), fresh != state {
                    state = fresh
                }
                phase = .connected
            case 401:
                if let host { Keychain.delete(for: host) }
                suspend()
                phase = .needsPairing("Ce Mac ne reconnaît plus cet iPhone.")
            default:
                phase = .offline("Le Mac a répondu \(status).")
            }
        } catch is CancellationError {
        } catch {
            phase = .offline(Self.describe(error))
        }
    }

    // MARK: Files

    /// Still for a grid tile: rendered on-device for gradients (the real shader
    /// at t=0), the Mac's thumbnail for everything else.
    func preview(for item: ContentItem) async -> UIImage? {
        if let cached = previews.image(for: item) { return cached }
        let image: UIImage?
        switch item.type {
        case .gradient, .shaderGradient:
            image = await GradientStills.shared.image(for: item, size: CGSize(width: 480, height: 300))
        default:
            guard item.thumbnailPath != nil,
                  let (data, status) = try? await perform("thumb/\(item.id.uuidString)", method: "GET"),
                  status == 200 else { return nil }
            image = UIImage(data: data)
        }
        if let image { previews.store(image, for: item) }
        return image
    }

    /// The real media file, downloaded once into Caches.
    func mediaFile(for item: ContentItem) async throws -> URL {
        let ext = item.relativePath.map { ($0 as NSString).pathExtension } ?? "bin"
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Media", isDirectory: true)
        let dest = dir.appendingPathComponent("\(item.id.uuidString).\(ext)")
        if FileManager.default.fileExists(atPath: dest.path) { return dest }

        let request = try makeRequest("media/\(item.id.uuidString)", method: "GET", body: nil, authorized: true)
        let (temp, response) = try await slowSession.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: temp, to: dest)
        return dest
    }

    // MARK: HTTP

    private func perform(_ path: String, method: String, body: Data? = nil,
                         session: URLSession? = nil, authorized: Bool = true) async throws -> (Data, Int) {
        let request = try makeRequest(path, method: method, body: body, authorized: authorized)
        let (data, response) = try await (session ?? self.session).data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func makeRequest(_ path: String, method: String, body: Data?, authorized: Bool) throws -> URLRequest {
        guard let host, let url = URL(string: "http://\(host):\(RemoteProtocol.port)/\(path)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if authorized, let token = Keychain.token(for: host) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: Helpers

    /// "http://Mac.local:52627/" → "Mac.local". IPv6 literals get brackets.
    static func clean(_ raw: String) -> String {
        var host = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["http://", "https://"] where host.lowercased().hasPrefix(prefix) {
            host.removeFirst(prefix.count)
        }
        host = String(host.prefix { $0 != "/" })
        if host.filter({ $0 == ":" }).count == 1 { host = String(host.prefix { $0 != ":" }) }
        else if host.contains(":"), !host.hasPrefix("[") { host = "[\(host)]" }
        return host
    }

    static func speed(of item: ContentItem) -> Double {
        item.gradient?.speed ?? item.shaderGradient?.speed ?? item.settings.speed
    }

    static func speedRange(of item: ContentItem) -> ClosedRange<Double>? {
        switch item.type {
        case .gradient, .shaderGradient: return 0...1
        case .video: return 0.25...2
        default: return nil
        }
    }

    static func item(_ item: ContentItem, speed: Double) -> ContentItem {
        var copy = item
        if copy.gradient != nil { copy.gradient?.speed = speed }
        else if copy.shaderGradient != nil { copy.shaderGradient?.speed = speed }
        else { copy.settings.speed = speed }
        return copy
    }

    private static func describe(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .timedOut: return "Le Mac ne répond pas."
        case .cannotFindHost, .dnsLookupFailed: return "Mac introuvable à cette adresse."
        case .cannotConnectToHost: return "Haze n’écoute pas sur ce Mac (réglage iPhone désactivé ?)."
        case .notConnectedToInternet, .networkConnectionLost: return "Pas de réseau."
        default: return error.localizedDescription
        }
    }
}

/// In-memory tile stills, keyed by item and its look (a re-tuned gradient
/// gets a fresh still).
private final class PreviewCache {
    private let cache = NSCache<NSString, UIImage>()

    private func key(_ item: ContentItem) -> NSString {
        "\(item.id)-\(item.gradient?.colors.hashValue ?? 0)-\(item.shaderGradient?.colors.hashValue ?? 0)-\(item.thumbnailPath ?? "")" as NSString
    }

    func image(for item: ContentItem) -> UIImage? { cache.object(forKey: key(item)) }
    func store(_ image: UIImage, for item: ContentItem) { cache.setObject(image, forKey: key(item)) }
}

/// Renders gradient stills one at a time, off the main thread.
actor GradientStills {
    static let shared = GradientStills()

    func image(for item: ContentItem, size: CGSize) -> UIImage? {
        let still: CGImage?
        if let config = item.shaderGradient {
            still = GradientSnapshot.image(config: config, size: size)
        } else if let config = item.gradient {
            still = GradientSnapshot.image(config: config, size: size)
        } else {
            still = nil
        }
        return still.map { UIImage(cgImage: $0) }
    }
}

/// Pairing tokens, one per Mac address.
enum Keychain {
    private static let service = "com.adrbn.haze.remote"

    private static func query(_ host: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: host]
    }

    static func token(for host: String) -> String? {
        var query = query(host)
        query[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ token: String, for host: String) {
        delete(for: host)
        var query = query(host)
        query[kSecValueData as String] = Data(token.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete(for host: String) {
        SecItemDelete(query(host) as CFDictionary)
    }
}
