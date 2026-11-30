import SwiftUI

/// Full-screen live preview of one wallpaper, with the button that puts it on
/// the Mac.
struct DetailView: View {
    let itemID: UUID
    @EnvironmentObject private var client: RemoteClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let item = client.state?.items.first(where: { $0.id == itemID }) {
            let isCurrent = client.state?.currentID == item.id
            ZStack {
                LiveWallpaperView(item: item)
                    .id(item.id)
                    .ignoresSafeArea()
                LinearGradient(colors: [.black.opacity(0.3), .clear, .clear, .black.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.semibold))
                                .frame(width: 44, height: 44)
                        }
                        .interactiveGlass(in: Circle())
                    }
                    Spacer()
                    Label(item.type.label, systemImage: item.type.symbol)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(item.name)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .lineLimit(2)
                        .padding(.bottom, 22)
                    Button {
                        client.apply(item)
                        dismiss()
                    } label: {
                        Label(isCurrent ? "Déjà sur le Mac" : "Mettre sur le Mac",
                              systemImage: isCurrent ? "checkmark" : "desktopcomputer")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 58)
                            .foregroundStyle(isCurrent ? .white : .black)
                            .background(isCurrent ? Color.white.opacity(0.15) : Color.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isCurrent)
                }
                .padding(20)
                .shadow(color: .black.opacity(0.25), radius: 10)
            }
            .statusBarHidden()
        } else {
            Color.black.onAppear { dismiss() }
        }
    }
}
