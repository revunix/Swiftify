//
//  CreditsView.swift
//  Swiftify
//
//  The playable contributors of a track, grouped as Spotify's Credits modal shows them.
//

import SwiftUI

struct CreditsView: View {
    let track: Track

    @Environment(NavigationCoordinator.self) private var navigationCoordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var credits: TrackCredits?
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()
            content
        }
        .padding(24)
        .frame(width: 520, height: 480)
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                LinearGradient(
                    colors: [Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.02), .clear],
                    startPoint: .top,
                    endPoint: .bottom,
                )
            }
        }
        .task(id: track.uri) { await load() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Artwork(
                images: track.images,
                size: 64,
                shape: AnyShape(.rect(cornerRadius: 10)),
                symbol: "music.note",
                symbolFont: .system(size: 22),
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("credits.title")
                    .font(.title3.weight(.semibold))
                Text(track.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(track.artistName)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(7)
            }
            .buttonStyle(.plain)
            .background(.regularMaterial, in: .circle)
            .help("action.cancel")
            .accessibilityLabel("action.cancel")
        }
    }

    @ViewBuilder
    private var content: some View {
        if !track.uri.hasPrefix("spotify:track:") && !track.uri.hasPrefix("spotify:episode:") {
            ContentUnavailableView("credits.unavailable_type", systemImage: "person.2")
        } else if isLoading {
            VStack(spacing: 12) {
                ProgressView()
                Text("credits.loading")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                Text("credits.unavailable")
                    .font(.headline)
                Text(verbatim: errorMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Button("credits.retry") {
                    Task { await load() }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let credits, !credits.groups.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(credits.groups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: group.name)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.tint)
                                .textCase(.uppercase)

                            VStack(spacing: 0) {
                                ForEach(group.people) { person in
                                    personRow(person)
                                    if person.id != group.people.last?.id {
                                        Divider()
                                            .padding(.leading, 12)
                                    }
                                }
                            }
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    if !credits.sources.isEmpty {
                        (Text("credits.sources") + Text(verbatim: ": \(credits.sources.joined(separator: " · "))"))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 2)
                    }
                }
                .padding(.bottom, 8)
            }
        } else {
            ContentUnavailableView("credits.empty", systemImage: "person.2.slash")
        }
    }

    @ViewBuilder
    private func personRow(_ person: TrackCreditPerson) -> some View {
        let artistId = person.uri.flatMap { SpotifyURI.id(from: $0, kind: "artist") }
        Button {
            guard let artistId else { return }
            dismiss()
            navigationCoordinator.navigateToArtistSection(artistId: artistId)
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: person.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(artistId == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                    .lineLimit(1)
                Spacer(minLength: 12)
                if !person.role.isEmpty {
                    Text(verbatim: person.role)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if artistId != nil {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(artistId == nil)
    }

    private func load() async {
        guard track.uri.hasPrefix("spotify:track:") || track.uri.hasPrefix("spotify:episode:") else {
            isLoading = false
            credits = .empty
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            credits = try await PartnerAPI().trackCredits(trackURI: track.uri)
        } catch {
            errorMessage = error.localizedDescription
            credits = nil
        }
        isLoading = false
    }
}

