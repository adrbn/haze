import AVFoundation
import SwiftUI

@main
struct HazeRemoteApp: App {
    @StateObject private var client = RemoteClient()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Muted previews must never stop the user's music.
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(client)
                .preferredColorScheme(.dark)
                .tint(.white)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            phase == .active ? client.resume() : client.suspend()
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var client: RemoteClient

    var body: some View {
        Group {
            if client.host != nil, client.state != nil {
                LibraryView()
            } else {
                ConnectView()
            }
        }
        .animation(.smooth(duration: 0.5), value: client.state == nil)
    }
}

extension View {
    /// Liquid Glass where available, a material elsewhere.
    @ViewBuilder
    func glass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }

    @ViewBuilder
    func interactiveGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

extension ContentType {
    var label: String {
        switch self {
        case .gradient: return "Dégradé"
        case .shaderGradient: return "Fluide"
        case .video: return "Vidéo"
        case .animatedImage: return "Animé"
        case .image: return "Image"
        }
    }

    var symbol: String {
        switch self {
        case .video: return "film"
        case .animatedImage: return "square.stack.3d.forward.dottedline"
        case .gradient: return "circle.hexagongrid"
        case .shaderGradient: return "cube"
        case .image: return "photo"
        }
    }
}
