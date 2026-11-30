import SwiftUI

/// The Mac's live wallpaper fills the screen; controls and the library float
/// over it.
struct LibraryView: View {
    @EnvironmentObject private var client: RemoteClient
    @State private var filter: Filter = .all
    @State private var selected: ContentItem?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Tout", favorites = "Favoris", fluid = "Fluides", gradients = "Dégradés",
             videos = "Vidéos", images = "Images"
        var id: String { rawValue }

        func matches(_ item: ContentItem, favorite: Bool) -> Bool {
            switch self {
            case .all: return true
            case .favorites: return favorite
            case .fluid: return item.type == .shaderGradient
            case .gradients: return item.type == .gradient
            case .videos: return item.type == .video
            case .images: return item.type == .image || item.type == .animatedImage
            }
        }
    }

    var body: some View {
        if let state = client.state {
            GeometryReader { geo in
                ZStack(alignment: .top) {
                    background(state)
                    ScrollView {
                        VStack(spacing: 0) {
                            header(state)
                                .frame(height: max(geo.size.height * 0.62, 360), alignment: .bottom)
                            library(state)
                        }
                    }
                    .scrollIndicators(.hidden)
                    // The scroll frame starts under the top bar, so elements fade there; content still draws above it.
                    .scrollClipDisabled()
                    .padding(.top, 52)
                    topBar(state)
                }
            }
            .fullScreenCover(item: $selected) { item in
                DetailView(itemID: item.id)
            }
            .sensoryFeedback(.selection, trigger: state.currentID)
        }
    }

    // MARK: Background

    private func background(_ state: RemoteState) -> some View {
        ZStack {
            Color.black
            if let current = state.current {
                LiveWallpaperView(item: current, paused: state.paused)
                    .id(current.id)
                    .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.6), value: state.currentID)
        .ignoresSafeArea()
    }

    // MARK: Header

    private func topBar(_ state: RemoteState) -> some View {
        HStack {
            HStack(spacing: 8) {
                Circle()
                    .fill(client.phase == .connected ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(state.macName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glass(in: Capsule())
            Spacer()
            Menu {
                Button("Actualiser", systemImage: "arrow.clockwise") { Task { await client.refresh() } }
                Button("Changer de Mac", systemImage: "laptopcomputer", role: .destructive) {
                    client.disconnect()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 40, height: 40)
            }
            .interactiveGlass(in: Circle())
        }
        .padding(.horizontal, 16)
    }

    private func header(_ state: RemoteState) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if case .offline(let message) = client.phase {
                Label(message, systemImage: "wifi.exclamationmark")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glass(in: Capsule())
                    .fadeAtEdges()
            }
            if let current = state.current {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.paused ? "En pause sur le Mac" : "Sur le Mac")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(current.name)
                        .font(.system(size: 38, weight: .semibold))
                        .lineLimit(2)
                        .contentTransition(.opacity)
                }
                .shadow(color: .black.opacity(0.3), radius: 12)
                .fadeAtEdges()
                controls(state, current: current)
                    .fadeAtEdges()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.bottom, 22)
    }

    private func controls(_ state: RemoteState, current: ContentItem) -> some View {
        HStack(spacing: 10) {
            Button { client.togglePause() } label: {
                Image(systemName: state.paused ? "play.fill" : "pause.fill")
                    .font(.title3)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 54, height: 54)
            }
            .interactiveGlass(in: Circle())
            .sensoryFeedback(.impact(weight: .light), trigger: state.paused)

            if let range = RemoteClient.speedRange(of: current) {
                HStack(spacing: 12) {
                    Image(systemName: "tortoise.fill").font(.footnote).opacity(0.7)
                    Slider(value: Binding(get: { state.speed }, set: { client.setSpeed($0) }), in: range)
                    Image(systemName: "hare.fill").font(.footnote).opacity(0.7)
                }
                .padding(.horizontal, 18)
                .frame(height: 54)
                .glass(in: Capsule())
            }
        }
    }

    // MARK: Library

    private func library(_ state: RemoteState) -> some View {
        let favorites = Set(state.favoriteIDs)
        let available = Filter.allCases.filter { filter in
            filter == .all || state.items.contains { filter.matches($0, favorite: favorites.contains($0.id.uuidString)) }
        }
        let items = state.items.filter { filter.matches($0, favorite: favorites.contains($0.id.uuidString)) }

        return VStack(alignment: .leading, spacing: 18) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(available) { option in
                        Button { withAnimation(.snappy) { filter = option } } label: {
                            Text(option.rawValue)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundStyle(filter == option ? .black : .white)
                                .background(filter == option ? Color.white : Color.white.opacity(0.08),
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .fadeAtEdges()

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)],
                      spacing: 18) {
                ForEach(items) { item in
                    Tile(item: item, isCurrent: item.id == state.currentID,
                         isFavorite: favorites.contains(item.id.uuidString))
                        .fadeAtEdges()
                        .onTapGesture { client.apply(item) }
                        .contextMenu {
                            Button("Plein écran", systemImage: "arrow.up.left.and.arrow.down.right") { selected = item }
                        } preview: {
                            LiveWallpaperView(item: item)
                                .frame(width: 340, height: 212)
                                .environmentObject(client)
                        }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.top, 22)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, minHeight: 500, alignment: .top)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
                        .fill(Color.black.opacity(0.45)))
                // Runs far past the content so the bottom and overscroll stay covered.
                .padding(.bottom, -2000)
        )
    }
}

private struct Tile: View {
    let item: ContentItem
    let isCurrent: Bool
    let isFavorite: Bool
    @EnvironmentObject private var client: RemoteClient
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.white.opacity(0.06)
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isCurrent ? Color.white : Color.white.opacity(0.08),
                                      lineWidth: isCurrent ? 2.5 : 1))
                .overlay(alignment: .topTrailing) {
                    if !item.type.isGradient || item.type == .shaderGradient {
                        Image(systemName: item.type.symbol)
                            .font(.caption2.weight(.semibold))
                            .padding(6)
                            .background(.black.opacity(0.35), in: Circle())
                            .padding(7)
                    }
                }
            HStack(spacing: 6) {
                if isFavorite {
                    Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.white.opacity(0.6))
                }
                Text(item.name)
                    .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(isCurrent ? .white : .white.opacity(0.8))
            }
        }
        .contentShape(Rectangle())
        .task(id: item.id) {
            let loaded = await client.preview(for: item)
            withAnimation(.easeOut(duration: 0.25)) { image = loaded }
        }
    }
}

extension View {
    /// Fades and slides 12 pt as it leaves the scroll frame, like Florin's editorial pages.
    func fadeAtEdges() -> some View { modifier(FadeAtEdges()) }
}

private struct FadeAtEdges: ViewModifier {
    /// Armed after the first layout: before it, every view reads as off-screen and jumps in.
    @State private var armed = false

    func body(content: Content) -> some View {
        content
            .scrollTransition(axis: .vertical) { [isArmed = armed] view, phase in
                view
                    .opacity(!isArmed || phase.isIdentity ? 1 : 0)
                    .offset(y: !isArmed || phase.isIdentity ? 0 : 12)
            }
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                armed = true
            }
    }
}
