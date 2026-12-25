//
//  PathfinderCredits.swift
//  Swiftify
//
//  The credits modal of a track, as the desktop client groups its contributors.
//

import Foundation

nonisolated struct TrackCreditPerson: Decodable, Sendable, Equatable, Identifiable {
    let name: String
    let role: String
    let uri: String?

    var id: String {
        name + "\u{1f}" + role + "\u{1f}" + (uri ?? "")
    }
}

nonisolated struct TrackCreditGroup: Decodable, Sendable, Equatable, Identifiable {
    let name: String
    let people: [TrackCreditPerson]

    var id: String { name }
}

nonisolated struct TrackCredits: Decodable, Sendable, Equatable {
    let groups: [TrackCreditGroup]
    let sources: [String]

    static let empty = TrackCredits(groups: [], sources: [])
}

private nonisolated struct CreditsEnvelope: Decodable, Sendable {
    struct DataField: Decodable, Sendable {
        let trackUnion: TrackUnion?
    }

    struct TrackUnion: Decodable, Sendable {
        let creditsTrait: CreditsTrait?
    }

    struct CreditsTrait: Decodable, Sendable {
        struct Contributors: Decodable, Sendable {
            let items: [Item]?
        }

        struct Sources: Decodable, Sendable {
            let items: [Source]?
        }

        struct Item: Decodable, Sendable {
            let name: String?
            let role: String?
            let uri: String?
            let roleGroup: RoleGroup?
        }

        struct RoleGroup: Decodable, Sendable {
            let name: String?
        }

        struct Source: Decodable, Sendable {
            let name: String?
        }

        let contributors: Contributors?
        let sources: Sources?
    }

    let data: DataField?
}

extension TrackCredits {
    static func parse(_ data: Data) throws -> TrackCredits {
        let envelope = try JSONDecoder().decode(CreditsEnvelope.self, from: data)
        guard let trait = envelope.data?.trackUnion?.creditsTrait else { return .empty }

        var groups: [TrackCreditGroup] = []
        for item in trait.contributors?.items ?? [] {
            guard let name = item.name, !name.isEmpty else { continue }
            let groupName = item.roleGroup?.name.flatMap { $0.isEmpty ? nil : $0 } ?? "Credits"
            let person = TrackCreditPerson(
                name: name,
                role: item.role ?? "",
                uri: item.uri.flatMap { $0.isEmpty ? nil : $0 },
            )
            if let index = groups.firstIndex(where: { $0.name == groupName }) {
                groups[index] = TrackCreditGroup(name: groupName, people: groups[index].people + [person])
            } else {
                groups.append(TrackCreditGroup(name: groupName, people: [person]))
            }
        }
        let sources = (trait.sources?.items ?? []).compactMap { item in
            item.name.flatMap { $0.isEmpty ? nil : $0 }
        }
        return TrackCredits(groups: groups, sources: sources)
    }
}

nonisolated struct TrackCreditsVariables: Encodable, Sendable {
    let trackUri: String
}

extension PartnerAPI {
    /// The grouped performer/songwriter/production credits for a Spotify track.
    func trackCredits(trackURI: String) async throws -> TrackCredits {
        let response: CreditsEnvelope = try await query(
            .trackCredits,
            variables: TrackCreditsVariables(trackUri: trackURI),
        )
        guard let trait = response.data?.trackUnion?.creditsTrait else { return .empty }

        var groups: [TrackCreditGroup] = []
        for item in trait.contributors?.items ?? [] {
            guard let name = item.name, !name.isEmpty else { continue }
            let groupName = item.roleGroup?.name.flatMap { $0.isEmpty ? nil : $0 } ?? "Credits"
            let person = TrackCreditPerson(
                name: name,
                role: item.role ?? "",
                uri: item.uri.flatMap { $0.isEmpty ? nil : $0 },
            )
            if let index = groups.firstIndex(where: { $0.name == groupName }) {
                groups[index] = TrackCreditGroup(name: groupName, people: groups[index].people + [person])
            } else {
                groups.append(TrackCreditGroup(name: groupName, people: [person]))
            }
        }
        let sources = (trait.sources?.items ?? []).compactMap { item in
            item.name.flatMap { $0.isEmpty ? nil : $0 }
        }
        return TrackCredits(groups: groups, sources: sources)
    }
}
