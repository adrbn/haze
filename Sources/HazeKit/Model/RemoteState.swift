import Foundation

/// Wire contract between Haze on the Mac and the Haze Remote iPhone app.
/// Both targets compile this file, so the two sides can't drift apart.
public enum RemoteProtocol {
    /// Fixed so an address typed by hand (Tailscale) works without discovery.
    public static let port: UInt16 = 52_627
    /// Bonjour service type advertised on the LAN.
    public static let serviceType = "_haze._tcp"
    /// TXT-record key holding the Mac's `.local` host name.
    public static let hostKey = "host"
}

/// Snapshot returned by `GET /state` and by every command.
public struct RemoteState: Codable, Equatable, Sendable {
    public var macName: String
    public var items: [ContentItem]
    public var currentID: UUID?
    public var paused: Bool
    public var speed: Double
    public var favoriteIDs: [String]

    public init(macName: String, items: [ContentItem], currentID: UUID?,
                paused: Bool, speed: Double, favoriteIDs: [String]) {
        self.macName = macName
        self.items = items
        self.currentID = currentID
        self.paused = paused
        self.speed = speed
        self.favoriteIDs = favoriteIDs
    }

    public var current: ContentItem? { items.first { $0.id == currentID } }
}

/// `POST /pair` body / response.
public struct RemotePairRequest: Codable, Sendable {
    public var device: String
    public init(device: String) { self.device = device }
}

public struct RemotePairResponse: Codable, Sendable {
    public var token: String
    public init(token: String) { self.token = token }
}

/// `POST /speed` body.
public struct RemoteSpeedRequest: Codable, Sendable {
    public var value: Double
    public init(value: Double) { self.value = value }
}
