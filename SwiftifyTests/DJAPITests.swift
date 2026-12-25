//
//  DJAPITests.swift
//  SwiftifyTests
//
//  Offline tests for the DJ network layer: payload encoding, page URL
//  sanitization, ordering, TTS request bytes, and the stubbed request flow.
//

import Foundation
@testable import Swiftify
import Testing

private typealias Reply = (status: Int, body: Data, headers: [String: String]?)

private func reply(_ status: Int, _ body: Data = Data(), headers: [String: String]? = nil) -> Reply {
    (status, body, headers)
}

private func json(_ string: String) -> Data {
    Data(string.utf8)
}

private func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func scripted(
    _ replies: [Reply],
    sent: Recorder<URLRequest>,
) -> SpotifyCredentials.Transport {
    { request in
        sent.record(request)
        let reply = replies[min(sent.values.count - 1, replies.count - 1)]
        return (reply.body, httpResponse(reply.status, url: request.url!, headers: reply.headers))
    }
}

private func credentials(
    _ replies: [Reply],
    sent: Recorder<URLRequest>,
    rejected: Recorder<String> = Recorder(),
) -> SpotifyCredentials {
    spotifyCredentials(
        invalidateClientToken: { rejected.record($0) },
        transport: scripted(replies, sent: sent),
    )
}

/// `options` is the auxiliary_media blob's protobuf, encoded as the
/// formatAttributes value. Each slot is a separate field of the outer message.
private func auxiliaryValue(_ slots: [(slot: Int, ssml: String, voice: String, provider: String)]) -> String {
    var data = Data()
    for option in slots {
        let tts = ProtobufWriter.message { writer in
            writer.string(field: 2, option.ssml)
            writer.string(field: 3, option.voice)
            writer.string(field: 4, option.provider)
        }
        let wrapped = ProtobufWriter.message { writer in
            writer.bytes(field: 1, tts)
        }
        let itemBody = ProtobufWriter.message { writer in
            writer.bytes(field: 2, wrapped)
        }
        let item = ProtobufWriter.message { writer in
            writer.bytes(field: 1, itemBody)
        }
        data.append(ProtobufWriter.message { writer in
            writer.bytes(field: option.slot, item)
        })
    }
    return data.base64EncodedString()
}

/// Decodes the double-base64 prompt payload back to its inner protobuf.
private func payloadProtobuf(_ encoded: String) throws -> Data {
    let outer = try #require(Data(base64Encoded: encoded))
    let innerBase64 = try #require(String(data: outer, encoding: .utf8))
    return try #require(Data(base64Encoded: innerBase64))
}

struct DJPayloadTests {
    @Test func `a request payload is double base64 protobuf with the trimmed text`() throws {
        let encoded = try DJWire.textPayload("  джаз ")
        let inner = try payloadProtobuf(encoded)

        #expect(ProtobufReader.firstString(field: 1, in: inner) == "джаз")
        #expect(ProtobufReader.firstVarint(field: 2, in: inner) == 2)
        // Base64 over base64, not the protobuf bytes directly.
        #expect(Data(base64Encoded: encoded) != inner)
    }

    @Test func `blank, overlong and control-bearing requests are refused`() {
        #expect(throws: DJError.invalidRequest) { try DJWire.textPayload(" ") }
        #expect(throws: DJError.invalidRequest) { try DJWire.textPayload("") }
        #expect(throws: DJError.invalidRequest) { try DJWire.textPayload(String(repeating: "é", count: 501)) }
        #expect(throws: DJError.invalidRequest) { try DJWire.textPayload("a\u{0007}b") }
        #expect(throws: DJError.invalidRequest) { try DJWire.textPayload("a\nb") }
    }

    @Test func `the limit is five hundred characters after trimming`() throws {
        let fiveHundred = String(repeating: "é", count: 500)
        let inner = try payloadProtobuf(try DJWire.textPayload("  \(fiveHundred)  "))

        #expect(ProtobufReader.firstString(field: 1, in: inner) == fiveHundred)
        // Trailing whitespace around a valid request is trimmed, not refused.
        let trimmed = try payloadProtobuf(try DJWire.textPayload(" hello\t"))
        #expect(ProtobufReader.firstString(field: 1, in: trimmed) == "hello")
    }
}

struct DJPageURLTests {
    @Test func `a session next page at an hm url becomes an spclient url`() throws {
        let url = try #require(DJWire.pageURL("hm://\(DJWire.sessionPath)/abc?page=1"))

        #expect(url.absoluteString == "https://spclient.wg.spotify.com/\(DJWire.sessionPath)/abc?page=1")
    }

    @Test func `untrusted or traversing page urls are refused`() {
        #expect(DJWire.pageURL("https://other.invalid") == nil)
        #expect(DJWire.pageURL("hm://other-service/v1/page?count=1") == nil)
        #expect(DJWire.pageURL("hm://\(DJWire.sessionPath)/abc/../def") == nil)
        #expect(DJWire.pageURL("hm://\(DJWire.sessionPath)") == nil)
        #expect(DJWire.pageURL("hm://\(DJWire.sessionPath)/") == nil)
        #expect(DJWire.pageURL("hm://\(DJWire.sessionPath)/..") == nil)
        #expect(DJWire.pageURL(nil) == nil)
    }
}

struct DJOrderingTests {
    private let welcome = DJNarration(ssml: "<speak>Welcome</speak>", provider: "CLOUD_TTS", voice: "VOICE1")
    private let intro = DJNarration(ssml: "<speak>Intro</speak>", provider: "CLOUD_TTS", voice: "VOICE2")
    private let outro = DJNarration(ssml: "<speak>Outro</speak>", provider: "OPENAI", voice: "VOICE3")

    @Test func `songs and narrations are interleaved at rustify's slots`() throws {
        let page = try DJWire.assemble(
            uris: ["spotify:track:first", "spotify:track:second"],
            narrations: [(0, welcome), (1, intro), (3, outro)],
            next: nil,
        )

        #expect(page.items == [
            .narration(welcome),
            .narration(intro),
            .track(uri: "spotify:track:first"),
            .narration(outro),
            .track(uri: "spotify:track:second"),
        ])
    }

    @Test func `a page without songs is refused`() {
        #expect(throws: DJError.noSongs) {
            try DJWire.assemble(uris: [], narrations: [(0, welcome)], next: nil)
        }
    }

    @Test func `at most twelve narrations are kept`() throws {
        let lines: [(position: Int, line: DJNarration)] = (0 ..< 14).map { (position: $0, line: welcome) }
        let page = try DJWire.assemble(uris: ["spotify:track:first"], narrations: lines, next: nil)

        #expect(page.items.filter { if case .narration = $0 { true } else { false } }.count == 12)
    }
}

struct DJSSMLTests {
    @Test func `SSML tags, nbsp and entities are stripped to plain text`() throws {
        #expect(
            DJWire.stripHTML("<speak>Hello &amp; <break time=\"1s\"/>world&nbsp;</speak>")
                == "Hello & world"
        )
        #expect(DJWire.stripHTML("1 &lt; 2 &gt; 0") == "1 < 2 > 0")
        #expect(DJWire.stripHTML("Rock &#x27;n&#39; roll") == "Rock 'n' roll")
    }

    @Test func `a narration computes its plain text from the SSML`() {
        let narration = DJNarration(ssml: "<speak>Hi there</speak>")
        #expect(narration.text == "Hi there")
        #expect(narration.title == "DJ is speaking")
    }
}

struct DJTTSRequestTests {
    @Test func `the fulfill body has rustify's fields exactly`() throws {
        let narration = DJNarration(ssml: "Hi", provider: "OPENAI", voice: "VOICE7")
        let body = DJWire.ttsBody(for: narration)
        let fields = ProtobufReader.fields(in: body)

        #expect(fields.last(2)?.string == "Hi")
        #expect(fields.last(3)?.value == 5)
        #expect(fields.last(5)?.value == 7)
        #expect(fields.last(6)?.value == 7)
        #expect(fields.last(7)?.value == 44100)
        // Recorded byte layout: field 2, 3, 5, 6, then 7 (44100 = c4 d8 02).
        #expect(body.hexString == "1202486918052807300738c4d802")
    }

    @Test func `voice and provider fall back the way rustify does`() {
        let fallback = DJWire.ttsBody(for: DJNarration(ssml: "Hi", provider: "UNKNOWN", voice: "VOICE"))
        #expect(ProtobufReader.firstVarint(field: 5, in: fallback) == 1)
        #expect(ProtobufReader.firstVarint(field: 6, in: fallback) == 6)

        let eleven = DJWire.ttsBody(for: DJNarration(ssml: "Hi", provider: "ELEVEN_LABS", voice: "VOICEVOICE12"))
        #expect(ProtobufReader.firstVarint(field: 5, in: eleven) == 12)
        #expect(ProtobufReader.firstVarint(field: 6, in: eleven) == 9)
    }

    @Test func `fulfill posts protobuf and follows 303 without credentials`() async throws {
        let audio = Data("MP3 bytes".utf8)
        let sent = Recorder<URLRequest>()
        let creds = credentials([
            reply(303, headers: ["Location": "https://cdn.audio.invalid/dj/1.mp3"]),
            reply(200, audio),
        ], sent: sent)
        let narration = DJNarration(ssml: "Hi", provider: "OPENAI", voice: "VOICE7")

        let result = await narration.mp3(using: creds)

        #expect(result == audio)
        #expect(sent.values.count == 2)

        let post = sent.values[0]
        #expect(post.httpMethod == "POST")
        #expect(post.url?.absoluteString == "https://spclient.wg.spotify.com/client-tts/v1/fulfill")
        #expect(post.value(forHTTPHeaderField: "Content-Type") == "application/x-protobuf")
        #expect(post.value(forHTTPHeaderField: "Authorization") == "Bearer at")
        #expect(post.value(forHTTPHeaderField: "Client-Token") == "ct")
        #expect(post.httpBody?.hexString == "1202486918052807300738c4d802")

        let follow = sent.values[1]
        #expect(follow.httpMethod == "GET")
        #expect(follow.url?.absoluteString == "https://cdn.audio.invalid/dj/1.mp3")
        #expect(follow.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(follow.value(forHTTPHeaderField: "Client-Token") == nil)
    }

    @Test func `a redirect already followed by the transport returns its body`() async {
        let audio = Data("MP3 bytes".utf8)
        let sent = Recorder<URLRequest>()
        let creds = credentials([reply(200, audio)], sent: sent)
        let narration = DJNarration(ssml: "Hi")

        let result = await narration.mp3(using: creds)

        #expect(result == audio)
        #expect(sent.values.count == 1)
    }

    @Test func `a refused client token is refreshed once`() async {
        let audio = Data("MP3 bytes".utf8)
        let sent = Recorder<URLRequest>()
        let rejected = Recorder<String>()
        let creds = credentials([reply(401), reply(200, audio)], sent: sent, rejected: rejected)
        let narration = DJNarration(ssml: "Hi")

        let result = await narration.mp3(using: creds)

        #expect(result == audio)
        #expect(rejected.values == ["ct"])
        #expect(sent.values.count == 2)
    }

    @Test func `empty and oversized audio are rejected`() async {
        let narration = DJNarration(ssml: "Hi")

        let empty = await narration.mp3(using: credentials([reply(200)], sent: Recorder()))
        #expect(empty == nil)

        let oversized = await narration.mp3(
            using: credentials([reply(200, Data(repeating: 0, count: 8_000_001))], sent: Recorder())
        )
        #expect(oversized == nil)
    }
}

struct DJAPITests {
    @Test func `available distinguishes refusal from transient failure`() async {
        let body = json("""
        {"contents":{"items":[{"uri":"spotify:track:0123456789abcdefghijkl"}]}}
        """)

        let ok = await DJAPI(credentials: credentials([reply(200, body)], sent: Recorder())).available()
        #expect(ok == true)

        for status in [403, 404] {
            let refused = await DJAPI(credentials: credentials([reply(status)], sent: Recorder())).available()
            #expect(refused == false, "\(status)")
        }

        for result in [
            await DJAPI(credentials: credentials([reply(429)], sent: Recorder())).available(),
            await DJAPI(credentials: credentials([reply(500)], sent: Recorder())).available(),
            await DJAPI(credentials: credentials([reply(200, json("not json"))], sent: Recorder())).available(),
        ] {
            #expect(result == nil)
        }
    }

    @Test func `available asks without a country parameter`() async {
        let sent = Recorder<URLRequest>()
        _ = await DJAPI(credentials: credentials([reply(200, json("{\"contents\":{\"items\":[]}}"))], sent: sent)).available()

        #expect(sent.values.first?.url?.absoluteString
            == "https://spclient.wg.spotify.com/playlist/v2/playlist/37i9dQZF1EYkqdzj48dyYq?format=json&product=0")
    }

    @Test func `the desktop client token and headers are used for DJ playlist requests`() async {
        let sent = Recorder<URLRequest>()
        let body = json("""
        {"contents":{"items":[{"uri":"spotify:track:abcdefghijkl0123456789"}]}}
        """)
        let creds = spotifyCredentials(
            desktopClientToken: { "desktop-ct" },
            transport: { request in
                sent.record(request)
                return (body, httpResponse(200, url: request.url!))
            },
        )
        let available = await DJAPI(credentials: creds).available()

        #expect(available == true)
        let request = try? #require(sent.values.first)
        #expect(request?.value(forHTTPHeaderField: "Authorization") == "Bearer at")
        #expect(request?.value(forHTTPHeaderField: "App-Platform") == "Win32")
        #expect(request?.value(forHTTPHeaderField: "Spotify-App-Version") == "1.3.14.3042")
        #expect(request?.value(forHTTPHeaderField: "User-Agent") == "Spotify/1.3.14.3042")
        #expect(request?.value(forHTTPHeaderField: "client-token") == "desktop-ct")
    }

    @Test func `start resolves the interactive session and interleaves welcome, intro and outro`() async throws {
        let sent = Recorder<URLRequest>()
        let session = json("""
        {
          "metadata": {
            "narration.welcome.ssml": "<speak>Welcome</speak>",
            "narration.welcome.voice": "VOICE2",
            "narration.welcome.tts_provider": "CLOUD_TTS",
            "narration.welcome.image": "https://i.scdn.co/image/abc"
          },
          "pages": [{"next_page_url": "hm://\(DJWire.sessionPath)/first?page=1"}]
        }
        """)
        let radio = json("""
        {
          "tracks": [
            {
              "uri": "spotify:track:0123456789abcdefghijkl",
              "metadata": {
                "narration.intro.ssml": "<speak>Intro</speak>",
                "narration.intro.voice": "VOICE1",
                "narration.intro.tts_provider": "CLOUD_TTS",
                "narration.outro.ssml": "<speak>Outro</speak>",
                "narration.outro.voice": "VOICE3",
                "narration.outro.tts_provider": "OPENAI"
              }
            },
            {"uri": "spotify:track:abcdefghijkl0123456789"}
          ],
          "next_page_url": "hm://\(DJWire.sessionPath)/second?page=2"
        }
        """)
        let api = DJAPI(credentials: credentials([reply(200, session), reply(200, radio)], sent: sent))

        let page = try await api.start()

        #expect(sent.values.count == 2)
        #expect(sent.values[0].url?.absoluteString
            == "https://spclient.wg.spotify.com/lexicon-session-provider/context-resolve/v2/session?contextUri=spotify:playlist:37i9dQZF1EYkqdzj48dyYq&reason=interactive")
        #expect(sent.values[0].value(forHTTPHeaderField: "Authorization") == "Bearer at")
        #expect(sent.values[1].url?.absoluteString
            == "https://spclient.wg.spotify.com/lexicon-session-provider/context-resolve/v2/session/first?page=1")

        let welcome = DJNarration(
            ssml: "<speak>Welcome</speak>",
            imageURL: URL(string: "https://i.scdn.co/image/abc"),
            provider: "CLOUD_TTS",
            voice: "VOICE2",
        )
        let intro = DJNarration(ssml: "<speak>Intro</speak>", provider: "CLOUD_TTS", voice: "VOICE1")
        let outro = DJNarration(ssml: "<speak>Outro</speak>", provider: "OPENAI", voice: "VOICE3")
        #expect(page.items == [
            .narration(welcome),
            .narration(intro),
            .track(uri: "spotify:track:0123456789abcdefghijkl"),
            .narration(outro),
            .track(uri: "spotify:track:abcdefghijkl0123456789"),
        ])
        #expect(page.next != nil)
        #expect(page.next == DJCursor(source: .radio(
            url: URL(string: "https://spclient.wg.spotify.com/\(DJWire.sessionPath)/second?page=2")!
        )))
    }

    @Test func `request sends prompt signals and prefers the first song intro over a repeated ack`() async throws {
        let sent = Recorder<URLRequest>()
        let ack = auxiliaryValue([(slot: 1, ssml: "<speak>Ack</speak>", voice: "VOICE1", provider: "CLOUD_TTS")])
        let trackAux = auxiliaryValue([
            (slot: 1, ssml: "<speak>Intro</speak>", voice: "VOICE2", provider: "CLOUD_TTS"),
            (slot: 2, ssml: "<speak>Outro</speak>", voice: "VOICE3", provider: "OPENAI"),
        ])

        let initial = json("""
        {
          "revision": 7,
          "contents": {
            "items": [{
              "attributes": {
                "availableSignals": [{"identifier": "prompt", "version": "v1"}]
              }
            }]
          }
        }
        """)
        let signalsReply = json("""
        {
          "revision": 8,
          "attributes": {
            "formatAttributes": [{"key": "auxiliary_media", "value": "\(ack)"}]
          },
          "contents": {
            "items": [],
            "availableSignals": [{"identifier": "list-next-page", "version": "v1"}]
          }
        }
        """)
        let pageWithItems = json("""
        {
          "revision": 9,
          "contents": {
            "items": [{
              "uri": "spotify:track:0123456789abcdefghijkl",
              "attributes": {
                "itemId": "track-1",
                "formatAttributes": [{"key": "auxiliary_media", "value": "\(trackAux)"}]
              }
            }],
            "availableSignals": [{"identifier": "list-next-page", "version": "v2"}]
          }
        }
        """)
        let nextPage = json("""
        {
          "revision": 10,
          "contents": {
            "items": [
              {"uri": "spotify:track:0123456789abcdefghijkl", "attributes": {"itemId": "track-1"}},
              {"uri": "spotify:track:abcdefghijkl0123456789", "attributes": {"itemId": "track-2"}}
            ]
          }
        }
        """)
        let api = DJAPI(credentials: credentials([
            reply(200, initial),
            reply(200, signalsReply),
            reply(200, pageWithItems),
            reply(200, nextPage),
        ], sent: sent))

        let page = try await api.request("Chill jazz", market: "US")

        let expectedIntro = DJNarration(ssml: "<speak>Intro</speak>", provider: "CLOUD_TTS", voice: "VOICE2")
        let expectedOutro = DJNarration(ssml: "<speak>Outro</speak>", provider: "OPENAI", voice: "VOICE3")
        #expect(page.items == [
            .narration(expectedIntro),
            .track(uri: "spotify:track:0123456789abcdefghijkl"),
            .narration(expectedOutro),
        ])
        #expect(page.next != nil)

        #expect(sent.values.count == 3)

        let list = sent.values[0]
        #expect(list.httpMethod == "GET")
        #expect(list.url?.absoluteString
            == "https://spclient.wg.spotify.com/playlist/v2/playlist/37i9dQZF1EYkqdzj48dyYq?format=json&product=0&country=US")
        for header in [
            "spotify-list-player-enabled", "x-accept-list-items", "Accept", "Content-Type",
        ] {
            #expect(list.value(forHTTPHeaderField: header) != nil, "\(header)")
        }
        #expect(list.value(forHTTPHeaderField: "spotify-list-player-enabled") == "true")
        #expect(list.value(forHTTPHeaderField: "x-accept-list-items") == "audio-track, audio-episode, video-episode, audiobook")
        #expect(list.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(list.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(list.value(forHTTPHeaderField: "Client-Token") == "ct")
        #expect(list.value(forHTTPHeaderField: "Authorization") == "Bearer at")

        let promptSignal = sent.values[1]
        #expect(promptSignal.httpMethod == "POST")
        #expect(promptSignal.url?.absoluteString
            == "https://spclient.wg.spotify.com/playlist/v2/playlist/37i9dQZF1EYkqdzj48dyYq/signals?format=json&product=0&country=US")
        let promptBody = try jsonObject(try #require(promptSignal.httpBody))
        #expect((promptBody["baseRevision"] as? NSNumber)?.intValue == 7)
        let promptSignals = try #require(promptBody["emittedSignals"] as? [[String: Any]])
        #expect(promptSignals.first?["identifier"] as? String == "prompt")
        let clientPayload = try #require(promptSignals.first?["clientPayload"] as? String)
        let decodedPayload = try payloadProtobuf(clientPayload)
        #expect(ProtobufReader.firstString(field: 1, in: decodedPayload) == "Chill jazz")

        let nextSignal = sent.values[2]
        #expect(nextSignal.httpMethod == "POST")
        let nextBody = try jsonObject(try #require(nextSignal.httpBody))
        #expect((nextBody["baseRevision"] as? NSNumber)?.intValue == 8)
        let nextSignals = try #require(nextBody["emittedSignals"] as? [[String: Any]])
        #expect(nextSignals.first?["identifier"] as? String == "list-next-page")

        // Continuing the cursor skips the already-heard track and uses the
        // stored revision and action.
        let morePage = try await api.next(try #require(page.next))
        #expect(morePage.items == [.track(uri: "spotify:track:abcdefghijkl0123456789")])
        #expect(morePage.next == nil)
        #expect(sent.values.count == 4)
        let continued = try jsonObject(try #require(sent.values[3].httpBody))
        #expect((continued["baseRevision"] as? NSNumber)?.intValue == 9)
        let continuedSignals = try #require(continued["emittedSignals"] as? [[String: Any]])
        #expect(continuedSignals.first?["identifier"] as? String == "list-next-page")
    }

    @Test func `a country is sent only for two ASCII letters`() async throws {
        for market in [nil, "", "USA", "U1", "éé"] as [String?] {
            let sent = Recorder<URLRequest>()
            let page = json("""
            {"revision": 1, "contents": {"items": [{"attributes": {"availableSignals": [{"identifier": "prompt"}]}}]}}
            """)
            let refused = json("{\"error\": true}")
            let api = DJAPI(credentials: credentials([reply(200, page), reply(200, refused)], sent: sent))

            _ = try? await api.request("Hello", market: market)

            let url = try #require(sent.values.first?.url?.absoluteString)
            #expect(!url.contains("country="), "\(String(describing: market))")
        }

        let sent = Recorder<URLRequest>()
        let page = json("""
        {"revision": 1, "contents": {"items": [{"attributes": {"availableSignals": [{"identifier": "prompt"}]}}]}}
        """)
        let api = DJAPI(credentials: credentials([reply(200, page), reply(200, json("{}"))], sent: sent))
        _ = try? await api.request("Hello", market: "fr")
        #expect(sent.values.first?.url?.absoluteString.contains("&country=fr") == true)
    }

    @Test func `signals body is baseRevision and emittedSignals json`() throws {
        let body = DJWire.signalsBody(
            revision: Data("7".utf8),
            action: Data("{\"identifier\":\"prompt\"}".utf8),
        )
        let object = try jsonObject(body)

        #expect((object["baseRevision"] as? NSNumber)?.intValue == 7)
        let signals = try #require(object["emittedSignals"] as? [[String: Any]])
        #expect(signals.first?["identifier"] as? String == "prompt")
    }
}
