//
//  IntegrationTests.swift
//  SwiftifyTests
//
//  Deterministic checks for the system integrations: proxy settings and session configuration,
//  Discord IPC framing and payloads, and the global hotkey table. No socket, no network.
//

import Carbon
import Foundation
@testable import Swiftify
import Testing

struct IntegrationTests {
    @Test func `system and no-proxy need no address`() {
        #expect(ProxySettings(mode: .system).validationError() == nil)
        #expect(ProxySettings(mode: .none, host: "", port: 0).validationError() == nil)
    }

    @Test func `manual modes require a host and a valid port`() {
        #expect(ProxySettings(mode: .http, host: "", port: 8080).validationError() == .missingHost)
        #expect(ProxySettings(mode: .socks5, host: "  ", port: 1080).validationError() == .missingHost)
        #expect(ProxySettings(mode: .http, host: "proxy.example.com", port: 0).validationError() == .invalidPort)
        #expect(ProxySettings(mode: .socks5, host: "proxy.example.com", port: 65536).validationError() == .invalidPort)
        #expect(ProxySettings(mode: .http, host: "bad host", port: 8080).validationError() == .invalidHost)
        #expect(ProxySettings(mode: .http, host: "http://proxy.example.com", port: 8080).validationError() == .invalidHost)
        #expect(ProxySettings(mode: .http, host: "proxy.example.com", port: 1).validationError() == nil)
        #expect(ProxySettings(mode: .socks5, host: "127.0.0.1", port: 65535).validationError() == nil)
        #expect(ProxySettings(mode: .socks5, host: "[::1]", port: 1080).validationError() == nil)
    }

    @Test func `encoded settings keep the address and leave the password out`() throws {
        let settings = ProxySettings(
            mode: .socks5,
            host: "proxy.example.com",
            port: 1080,
            username: "listener",
            password: "super-secret",
        )
        let data = try JSONEncoder().encode(settings)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])

        #expect(json["mode"] as? String == "socks5")
        #expect(json["host"] as? String == "proxy.example.com")
        #expect(json["port"] as? Int == 1080)
        #expect(json["username"] as? String == "listener")
        #expect(json["password"] == nil)
        #expect(!String(decoding: data, as: UTF8.self).contains("super-secret"))

        let decoded = try JSONDecoder().decode(ProxySettings.self, from: data)
        #expect(decoded.mode == .socks5)
        #expect(decoded.host == "proxy.example.com")
        #expect(decoded.port == 1080)
        #expect(decoded.username == "listener")
        #expect(decoded.password == "")
    }

    @Test func `decoding missing fields falls back to system defaults`() throws {
        let decoded = try JSONDecoder().decode(ProxySettings.self, from: Data("{}".utf8))
        #expect(decoded == ProxySettings())
    }

    @Test func `proxy dictionary selects the right listener`() throws {
        let http = ProxySettings(mode: .http, host: " proxy.example.com ", port: 3128, username: "u", password: "p")
        let httpDictionary = try #require(ProxySession.connectionProxyDictionary(for: http))
        #expect(httpDictionary[kCFNetworkProxiesHTTPEnable as AnyHashable] as? Int == 1)
        #expect(httpDictionary[kCFNetworkProxiesHTTPProxy as AnyHashable] as? String == "proxy.example.com")
        #expect(httpDictionary[kCFNetworkProxiesHTTPPort as AnyHashable] as? Int == 3128)
        #expect(httpDictionary[kCFNetworkProxiesHTTPSEnable as AnyHashable] as? Int == 1)
        #expect(httpDictionary[kCFNetworkProxiesHTTPSPort as AnyHashable] as? Int == 3128)
        #expect(httpDictionary[kCFNetworkProxiesSOCKSEnable as AnyHashable] as? Int == 0)
        #expect(httpDictionary[kCFProxyUsernameKey as AnyHashable] as? String == "u")
        #expect(httpDictionary[kCFProxyPasswordKey as AnyHashable] as? String == "p")

        let socks = ProxySettings(mode: .socks5, host: "127.0.0.1", port: 1080)
        let socksDictionary = try #require(ProxySession.connectionProxyDictionary(for: socks))
        #expect(socksDictionary[kCFNetworkProxiesSOCKSEnable as AnyHashable] as? Int == 1)
        #expect(socksDictionary[kCFNetworkProxiesSOCKSProxy as AnyHashable] as? String == "127.0.0.1")
        #expect(socksDictionary[kCFNetworkProxiesSOCKSPort as AnyHashable] as? Int == 1080)
        #expect(socksDictionary[kCFNetworkProxiesHTTPEnable as AnyHashable] as? Int == 0)
        #expect(socksDictionary[kCFProxyUsernameKey as AnyHashable] == nil)

        #expect(ProxySession.connectionProxyDictionary(for: ProxySettings(mode: .system)) == nil)
        let off = try #require(ProxySession.connectionProxyDictionary(for: ProxySettings(mode: .none)))
        #expect(off[kCFNetworkProxiesHTTPEnable as AnyHashable] as? Int == 0)
        #expect(off[kCFNetworkProxiesSOCKSEnable as AnyHashable] as? Int == 0)
    }

    @MainActor
    @Test func `a manual mode's session carries the proxy dictionary`() {
        let settings = ProxySettings(mode: .http, host: "proxy.example.com", port: 8080)
        let session = ProxySession.makeSession(for: settings)
        let dictionary = session.configuration.connectionProxyDictionary

        #expect(dictionary?[kCFNetworkProxiesHTTPProxy as AnyHashable] as? String == "proxy.example.com")
        #expect(dictionary?[kCFNetworkProxiesHTTPPort as AnyHashable] as? Int == 8080)
        session.invalidateAndCancel()
    }

    @Test func `a frame round-trips through the header and payload`() {
        let payload = Data("{\"ok\":true}".utf8)
        let framed = DiscordIPC.frame(opcode: DiscordIPC.opcodeFrame, payload: payload)

        #expect(framed.count == 8 + payload.count)
        #expect(Array(framed.prefix(8)) == [1, 0, 0, 0, 11, 0, 0, 0])

        let parsed = DiscordIPC.parseFrames(from: framed)
        #expect(parsed.frames == [DiscordIPC.Frame(opcode: DiscordIPC.opcodeFrame, payload: payload)])
        #expect(parsed.remainder.isEmpty)
    }

    @Test func `frames parse incrementally and keep a partial tail`() {
        let first = DiscordIPC.frame(opcode: DiscordIPC.opcodeFrame, payload: Data("one".utf8))
        let second = DiscordIPC.frame(opcode: DiscordIPC.opcodePing, payload: Data("two".utf8))
        let partial = second.prefix(5)

        var stream = Data()
        stream.append(first.prefix(6))
        let incomplete = DiscordIPC.parseFrames(from: stream)
        #expect(incomplete.frames.isEmpty)
        #expect(incomplete.remainder == first.prefix(6))

        stream.append(first.dropFirst(6))
        stream.append(partial)
        let parsed = DiscordIPC.parseFrames(from: stream)
        #expect(parsed.frames == [DiscordIPC.Frame(opcode: DiscordIPC.opcodeFrame, payload: Data("one".utf8))])
        #expect(parsed.remainder == partial)
    }

    @Test func `an oversized declared length is not buffered`() {
        var header = Data()
        var opcode = UInt32(DiscordIPC.opcodeFrame).littleEndian
        var length = UInt32(4_000_000).littleEndian
        withUnsafeBytes(of: &opcode) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: &length) { header.append(contentsOf: $0) }
        let parsed = DiscordIPC.parseFrames(from: header)
        #expect(parsed.frames.isEmpty)
        #expect(parsed.remainder == header)
    }

    @Test func `client ids are 17 to 20 ascii digits`() {
        #expect(DiscordIPC.validClientID("12345678901234567"))
        #expect(DiscordIPC.validClientID("12345678901234567890"))
        #expect(!DiscordIPC.validClientID(""))
        #expect(!DiscordIPC.validClientID("1234567890123456"))
        #expect(!DiscordIPC.validClientID("123456789012345678901"))
        #expect(!DiscordIPC.validClientID("1234567890123456a"))
        #expect(!DiscordIPC.validClientID("12345678901234567.0"))
    }

    @Test func `handshake names version one and the configured application`() throws {
        let handshake = try #require(DiscordIPC.handshake(clientID: " 12345678901234567 "))
        let parsed = DiscordIPC.parseFrames(from: handshake)
        let frame = try #require(parsed.frames.first)
        #expect(frame.opcode == DiscordIPC.opcodeHandshake)
        let object = try #require(JSONSerialization.jsonObject(with: frame.payload) as? [String: Any])
        #expect(object["v"] as? Int == 1)
        #expect(object["client_id"] as? String == "12345678901234567")
        #expect(DiscordIPC.handshake(clientID: "not-an-id") == nil)
    }

    @Test func `an activity command carries the track, state and timestamps`() throws {
        let activity = DiscordActivity(
            details: "Track Name",
            state: "Artist Name",
            startTimestamp: 1_700_000_000,
            endTimestamp: 1_700_000_200,
            largeImage: "https://i.scdn.co/image/abc123",
        )
        let payload = try #require(DiscordIPC.activityCommand(activity: activity, pid: 42, nonce: "nonce-1"))
        let object = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(object["cmd"] as? String == "SET_ACTIVITY")
        #expect(object["nonce"] as? String == "nonce-1")
        let args = try #require(object["args"] as? [String: Any])
        #expect(args["pid"] as? Int == 42)
        let shown = try #require(args["activity"] as? [String: Any])
        #expect(shown["details"] as? String == "Track Name")
        #expect(shown["state"] as? String == "Artist Name")
        #expect(shown["type"] as? Int == 2)
        let times = try #require(shown["timestamps"] as? [String: Int])
        #expect(times["start"] == 1_700_000_000)
        #expect(times["end"] == 1_700_000_200)
        let assets = try #require(shown["assets"] as? [String: String])
        #expect(assets["large_image"] == "https://i.scdn.co/image/abc123")
    }

    @Test func `a paused activity omits the timer and long fields are truncated`() {
        let longTitle = String(repeating: "a", count: 200)
        let activity = DiscordActivity(details: longTitle, state: "")
        let object = DiscordIPC.activityObject(for: activity)
        #expect((object["details"] as? String)?.count == 128)
        #expect(object["state"] == nil)
        #expect(object["timestamps"] == nil)
        #expect(object["assets"] == nil)
    }

    @Test func `a clear command sends a null activity`() throws {
        let payload = try #require(DiscordIPC.activityCommand(activity: nil, pid: 7, nonce: "clear"))
        let object = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        let args = try #require(object["args"] as? [String: Any])
        #expect(args["activity"] is NSNull)
        #expect(args["pid"] as? Int == 7)
    }

    @Test func `a framed activity is a frame opcode around the command`() throws {
        let frame = try #require(DiscordIPC.activityFrame(
            activity: DiscordActivity(details: "Song", state: "Artist"),
            pid: 9,
            nonce: "n",
        ))
        let parsed = DiscordIPC.parseFrames(from: frame)
        let decoded = try #require(parsed.frames.first)
        #expect(decoded.opcode == DiscordIPC.opcodeFrame)
        let object = try #require(JSONSerialization.jsonObject(with: decoded.payload) as? [String: Any])
        #expect(object["cmd"] as? String == "SET_ACTIVITY")
    }

    @Test func `ready and error dispatches are recognised`() throws {
        let ready = DiscordIPC.frame(
            opcode: DiscordIPC.opcodeFrame,
            payload: Data("{\"evt\":\"READY\"}".utf8),
        )
        let error = DiscordIPC.frame(
            opcode: DiscordIPC.opcodeFrame,
            payload: Data("{\"evt\":\"ERROR\"}".utf8),
        )
        let readyFrame = try #require(DiscordIPC.parseFrames(from: ready).frames.first)
        let errorFrame = try #require(DiscordIPC.parseFrames(from: error).frames.first)
        #expect(DiscordIPC.isReadyFrame(readyFrame))
        #expect(!DiscordIPC.isErrorFrame(readyFrame))
        #expect(DiscordIPC.isErrorFrame(errorFrame))
        #expect(!DiscordIPC.isReadyFrame(errorFrame))
    }

    @Test func `the defaults cover the three transport actions once each`() {
        let hotkeys = GlobalHotkey.all
        #expect(hotkeys.map(\.action) == [.playPause, .next, .previous])
        #expect(Set(hotkeys.map(\.keyCode)).count == 3)
        #expect(hotkeys.map(\.keyCode) == [UInt32(kVK_Space), UInt32(kVK_RightArrow), UInt32(kVK_LeftArrow)])
        #expect(Set(hotkeys.map(\.glyphs)).count == 3)
    }

    @Test func `the defaults share the control option shift modifiers`() {
        let modifiers: HotkeyModifiers = [.control, .option, .shift]
        for hotkey in GlobalHotkey.all {
            #expect(hotkey.modifiers == modifiers)
            #expect(hotkey.glyphs.hasPrefix("⌃⌥⇧"))
        }
        #expect(GlobalHotkey.next.glyphs == "⌃⌥⇧→")
        #expect(GlobalHotkey.previous.glyphs == "⌃⌥⇧←")
    }
}
