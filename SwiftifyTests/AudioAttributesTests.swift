//
//  AudioAttributesTests.swift
//  SwiftifyTests
//
//  Tempo, Camelot key and key colour from extended-metadata extension 222, and the service
//  that remembers them per track.
//

import Foundation
@testable import Swiftify
import Testing

@MainActor
struct AudioAttributesTests {
    // MARK: - Fixtures

    /// Spotify's audio attributes value, matching rustify's canonical fixture: BPM in fixed64
    /// field 1, and an optional key whose Camelot wheel is field 2 → field 3.
    private static func attributes(bpm: Double, key: (value: String, color: String)? = nil) -> Data {
        ProtobufWriter.message { out in
            out.double(field: 1, bpm)
            if let key {
                out.message(field: 2) { envelope in
                    envelope.string(field: 1, "D#")
                    envelope.varint(field: 2, 1)
                    envelope.message(field: 3) { wheel in
                        wheel.string(field: 1, key.value)
                        wheel.string(field: 2, key.color)
                    }
                }
            }
        }
    }

    /// A batched `extended-metadata` response: `raw[2]` array, `[3]` entries, `[2]` URI and
    /// `[3][2]` the extension value, the same path rustify's `entries` reads.
    private static func response(_ entries: [(uri: String, value: Data)]) -> Data {
        let array = ProtobufWriter.message { array in
            array.varint(field: 2, 222)
            for (uri, value) in entries {
                array.message(field: 3) { data in
                    data.string(field: 2, uri)
                    data.message(field: 3) { any in
                        any.string(field: 1, "type.googleapis.com/x")
                        any.bytes(field: 2, value)
                    }
                }
            }
        }
        return ProtobufWriter.message { $0.bytes(field: 2, array) }
    }

    // MARK: - Parsing

    @Test func `tempo, key and color are read from the canonical fixture per track`() throws {
        let raw = Self.response([
            ("spotify:track:a", Self.attributes(bpm: 138.7, key: ("2A", "#5CEFA2"))),
            ("spotify:track:b", Self.attributes(bpm: 90)),
            ("spotify:track:c", Self.attributes(bpm: 0)),
        ])

        let a = try #require(TrackAudioAttributes.parse(raw, matching: "spotify:track:a"))
        #expect(a.bpm == 138.7)
        #expect(a.key == "2A")
        #expect(a.keyColor == 0x5CEFA2)
        #expect(a.displayText == "BPM 139 · 2A")

        let b = try #require(TrackAudioAttributes.parse(raw, matching: "spotify:track:b"))
        #expect(b.bpm == 90)
        #expect(b.key == "")
        #expect(b.keyColor == nil)
        #expect(b.displayText == "90 BPM")

        #expect(TrackAudioAttributes.parse(raw, matching: "spotify:track:c") == nil, "0 BPM means it is not known")
        #expect(TrackAudioAttributes.parse(raw, matching: "spotify:track:missing") == nil)
    }

    @Test func `invalid BPM, empty extension and no extension read as no attributes`() {
        for bpm in [0, -120, Double.nan, Double.infinity, -Double.infinity] {
            #expect(TrackAudioAttributes(extensionValue: Self.attributes(bpm: bpm)) == nil, "\(bpm)")
            let raw = Self.response([("spotify:track:x", Self.attributes(bpm: bpm))])
            #expect(TrackAudioAttributes.parse(raw, matching: "spotify:track:x") == nil, "\(bpm)")
        }

        // No BPM field at all, an empty value, and a response with no extension entry.
        #expect(TrackAudioAttributes(extensionValue: Data()) == nil)
        #expect(TrackAudioAttributes(extensionValue: Self.attributes(bpm: 128, key: ("8A", "#FFFFFF"))
            .dropFirstBPMField()) == nil)
        #expect(TrackAudioAttributes.parse(Data(), matching: "spotify:track:x") == nil)
        #expect(TrackAudioAttributes.parse(Self.response([]), matching: "spotify:track:x") == nil)

        // A wrongly typed BPM (float wire 5 instead of fixed64) is not a tempo.
        let wrongWire = ProtobufWriter.message { $0.float(field: 1, 128) }
        #expect(TrackAudioAttributes(extensionValue: wrongWire) == nil)

        // Color strings Spotify does not send in #RRGGBB form are dropped, key kept.
        let badColor = TrackAudioAttributes(extensionValue: Self.attributes(bpm: 120, key: ("8A", "green")))
        #expect(badColor?.key == "8A")
        #expect(badColor?.keyColor == nil)
        let noHash = TrackAudioAttributes(extensionValue: Self.attributes(bpm: 120, key: ("8A", "5CEFA2")))
        #expect(noHash?.keyColor == nil)
    }

    @Test func `the label rounds BPM and omits the key separator when there is none`() {
        let withKey = TrackAudioAttributes(extensionValue: Self.attributes(bpm: 128.4, key: ("8A", "#000000")))
        #expect(withKey?.displayText == "BPM 128 · 8A")
        let withoutKey = TrackAudioAttributes(extensionValue: Self.attributes(bpm: 128.6))
        #expect(withoutKey?.displayText == "129 BPM")
    }

    // MARK: - Request and service

    @Test func `the request carries the track URI and extension 222, and the answer is cached`() async throws {
        let sent = Recorder<URLRequest>()
        let body = Self.response([("spotify:track:abc", Self.attributes(bpm: 128, key: ("8A", "#5CEFA2")))])
        let client = SpclientAPI(credentials: spotifyCredentials { request in
            sent.record(request)
            return (body, httpResponse(200, url: try #require(request.url)))
        })
        let service = TrackAttributesService(spclient: client)
        let trackId = "abc"

        let first = await service.load(trackId: trackId)
        #expect(first?.bpm == 128)
        #expect(first?.key == "8A")
        #expect(first?.keyColor == 0x5CEFA2)
        #expect(service.attributes(for: trackId)?.displayText == "BPM 128 · 8A")

        // The second look is remembered, not asked again.
        let second = await service.load(trackId: trackId)
        #expect(second == first)
        #expect(sent.values.count == 1)

        let request = try #require(sent.values.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == "/extended-metadata/v0/extended-metadata")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/protobuf")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/protobuf")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer at")
        #expect(request.value(forHTTPHeaderField: "Client-Token") == "ct")
        let requestBody = try #require(request.httpBody)
        #expect(requestBody.contains(Data("spotify:track:abc".utf8)))
        #expect(requestBody.contains(ProtobufWriter.message { $0.varint(field: 1, 222) }))
    }

    @Test func `a refusal is remembered as no attributes`() async throws {
        for status in [401, 403, 404] {
            let sent = Recorder<URLRequest>()
            let rejected = Recorder<String>()
            let client = SpclientAPI(credentials: spotifyCredentials(
                invalidateClientToken: { rejected.record($0) },
                transport: { request in
                    sent.record(request)
                    return (Data(), httpResponse(status, url: try #require(request.url)))
                },
            ))
            let service = TrackAttributesService(spclient: client)

            let first = await service.load(trackId: "abc")
            #expect(first == nil, "HTTP \(status)")
            let requestsAfterFirst = sent.values.count
            let second = await service.load(trackId: "abc")
            #expect(second == nil, "HTTP \(status)")
            #expect(service.attributes(for: "abc") == nil)
            #expect(sent.values.count == requestsAfterFirst, "HTTP \(status) is cached as none")
        }
    }

    @Test func `a missing extension is remembered as no attributes`() async {
        let sent = Recorder<URLRequest>()
        // A 200 whose extension carries no BPM: analyzed keys absent rather than a refusal.
        let raw = Self.response([("spotify:track:abc", Data())])
        let client = SpclientAPI(credentials: spotifyCredentials { request in
            sent.record(request)
            return (raw, httpResponse(200, url: request.url!))
        })
        let service = TrackAttributesService(spclient: client)

        #expect(await service.load(trackId: "abc") == nil)
        #expect(await service.load(trackId: "abc") == nil)
        #expect(sent.values.count == 1)
    }
}

private extension Data {
    /// The first field of a message, dropping it: a value with no BPM field left.
    func dropFirstBPMField() -> Data {
        let fields = ProtobufReader.fields(in: self)
        guard let first = fields.first, first.number == 1 else { return self }
        let bpmLength = 1 + 8 // tag plus fixed64 payload
        return Data(dropFirst(bpmLength))
    }
}
