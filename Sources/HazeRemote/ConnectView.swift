import SwiftUI

/// Pick a Mac (Bonjour) or type an address (Tailscale), then pair.
struct ConnectView: View {
    @EnvironmentObject private var client: RemoteClient
    @State private var address = ""
    @FocusState private var addressFocused: Bool

    private static let backdrop = ShaderGradientPresets.all.first.map { $0.makeItem() }

    var body: some View {
        ZStack {
            if let backdrop = Self.backdrop {
                LiveWallpaperView(item: backdrop).ignoresSafeArea()
            }
            LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.65)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 28) {
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    Text("Haze")
                        .font(.system(size: 54, weight: .semibold, design: .rounded))
                    Text("Les fonds d’écran de ton Mac, dans ta poche.")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.75))
                }
                content
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onTapGesture { addressFocused = false }
    }

    @ViewBuilder
    private var content: some View {
        switch client.phase {
        case .pairing:
            statusCard(spinner: true,
                       title: "Confirme sur ton Mac",
                       detail: "Clique sur Allow dans l’alerte Haze.")
        case .connecting:
            statusCard(spinner: true, title: "Connexion…", detail: client.host ?? "")
        default:
            picker
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let message = errorMessage {
                Label(message, systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.9))
                if client.host != nil {
                    HStack {
                        Button("Réessayer") { client.connect(to: client.host ?? "") }
                        Spacer()
                        Button("Changer de Mac", role: .destructive) { client.disconnect() }
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }

            VStack(spacing: 0) {
                if client.discovered.isEmpty {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Recherche sur le Wi-Fi…")
                            .foregroundStyle(.white.opacity(0.7))
                        Spacer()
                    }
                    .padding(18)
                } else {
                    ForEach(client.discovered) { mac in
                        Button { client.connect(to: mac.host) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "laptopcomputer")
                                    .font(.title3)
                                    .frame(width: 28)
                                Text(mac.name).font(.body.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                            .padding(18)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if mac != client.discovered.last { Divider().padding(.leading, 60) }
                    }
                }
            }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            HStack(spacing: 10) {
                TextField("Adresse Tailscale du Mac", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($addressFocused)
                    .onSubmit(connectTyped)
                    .padding(.horizontal, 18)
                    .frame(height: 52)
                    .glass(in: Capsule())
                Button(action: connectTyped) {
                    Image(systemName: "arrow.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 52, height: 52)
                }
                .interactiveGlass(in: Circle())
                .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var errorMessage: String? {
        switch client.phase {
        case .offline(let message), .needsPairing(let message): return message
        default: return nil
        }
    }

    private func connectTyped() {
        addressFocused = false
        client.connect(to: address)
    }

    private func statusCard(spinner: Bool, title: String, detail: String) -> some View {
        HStack(spacing: 16) {
            if spinner { ProgressView() }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
            Button("Annuler") { client.disconnect() }
                .font(.subheadline.weight(.semibold))
        }
        .padding(20)
        .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
