import AVFoundation
import ImageIO
import SwiftUI
import UIKit

/// The real wallpaper, running: Haze's own Metal renderers for gradients, the
/// actual file (fetched from the Mac) for videos, GIFs and stills.
/// Give it `.id(item.id)` so a new item builds a fresh renderer.
struct LiveWallpaperView: View {
    let item: ContentItem
    var paused = false

    var body: some View {
        switch item.type {
        case .gradient, .shaderGradient:
            MetalWallpaper(item: item, paused: paused)
        case .video, .animatedImage, .image:
            MediaWallpaper(item: item, paused: paused)
        }
    }
}

// MARK: Gradients

private struct MetalWallpaper: UIViewRepresentable {
    let item: ContentItem
    let paused: Bool

    final class Coordinator { var renderer: WallpaperRenderer? }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        let renderer: WallpaperRenderer? = item.gradient.flatMap { GradientRenderer(config: $0) }
            ?? item.shaderGradient.flatMap { ShaderGradientRenderer(config: $0) }
        if let renderer {
            renderer.view.frame = container.bounds
            renderer.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.addSubview(renderer.view)
            renderer.start()
            if paused { renderer.pause() }
        }
        context.coordinator.renderer = renderer
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let renderer = context.coordinator.renderer else { return }
        renderer.liveUpdate(item)
        paused ? renderer.pause() : renderer.resume()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.renderer?.stop()
    }
}

// MARK: Media

private struct MediaWallpaper: View {
    let item: ContentItem
    let paused: Bool
    @EnvironmentObject private var client: RemoteClient
    @State private var poster: UIImage?
    @State private var file: URL?
    @State private var failed = false

    var body: some View {
        Color.black
            .overlay {
                if let poster {
                    Image(uiImage: poster).resizable().scaledToFill()
                }
            }
            .overlay {
                if let file {
                    switch item.type {
                    case .video: LoopingVideo(url: file, speed: item.settings.speed, paused: paused)
                    case .animatedImage: AnimatedImage(url: file)
                    default: StillImage(url: file)
                    }
                } else if failed {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    ProgressView().tint(.white)
                }
            }
            .clipped()
            .task(id: item.id) {
                poster = await client.preview(for: item)
                do { file = try await client.mediaFile(for: item) } catch { failed = true }
            }
    }
}

private final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

private struct LoopingVideo: UIViewRepresentable {
    let url: URL
    let speed: Double
    let paused: Bool

    final class Coordinator {
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerView {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        context.coordinator.looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        context.coordinator.player = player
        let view = PlayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        guard let player = context.coordinator.player else { return }
        player.defaultRate = Float(speed)
        if paused { player.pause() } else { player.rate = Float(speed) }
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: Coordinator) {
        coordinator.player?.pause()
        coordinator.looper?.disableLooping()
    }
}

/// UIImageView that fills its frame instead of sizing SwiftUI to the image.
private final class FillImageView: UIImageView {
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
}

private struct AnimatedImage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> FillImageView {
        let view = FillImageView()
        view.contentMode = .scaleAspectFill
        view.clipsToBounds = true
        Task.detached(priority: .userInitiated) {
            let image = Self.decode(url)
            await MainActor.run { view.image = image; view.startAnimating() }
        }
        return view
    }

    func updateUIView(_ view: FillImageView, context: Context) {}

    // ponytail: decodes every frame up front; fine for wallpaper-sized GIFs,
    // stream frames with CGAnimateImageAtURLWithBlock if huge ones show up.
    nonisolated private static func decode(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var frames: [UIImage] = []
        var duration = 0.0
        for index in 0..<CGImageSourceGetCount(source) {
            guard let frame = CGImageSourceCreateImageAtIndex(source, index, nil) else { continue }
            frames.append(UIImage(cgImage: frame))
            let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let png = props?[kCGImagePropertyPNGDictionary] as? [CFString: Any]
            let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] ?? gif?[kCGImagePropertyGIFDelayTime]
                ?? png?[kCGImagePropertyAPNGUnclampedDelayTime] ?? png?[kCGImagePropertyAPNGDelayTime]) as? Double
            duration += max(delay ?? 0.1, 0.02)
        }
        return frames.count > 1 ? UIImage.animatedImage(with: frames, duration: duration) : frames.first
    }
}

private struct StillImage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .task(id: url) {
                image = await Task.detached { UIImage(contentsOfFile: url.path) }.value
            }
    }
}
