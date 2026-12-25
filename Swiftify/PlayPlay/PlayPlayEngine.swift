import Foundation

/// PlayPlay audio decryption engine: license response -> key -> stream cipher.
///
/// The key schedule and cipher context routines run the clean-room P-code
/// runtime from the bundled semantic resources. See `data/NOTICE.md`.
nonisolated final class PlayPlayEngine {
    static let playPlayVersion: Int32 = 5
    static let playPlayToken: [UInt8] = [
        0x02, 0x9e, 0x6d, 0x79, 0xcf, 0xb7, 0x82, 0x0c,
        0xa6, 0xc3, 0x59, 0x72, 0xd3, 0x3c, 0x44, 0x2a,
    ]

    let runtime: PlayPlayPcodeRuntime
    let tables: PlayPlayTables
    private var cipher: PlayPlayCipher?

    convenience init() throws {
        try self.init(bundle: .main)
    }

    convenience init(bundle: Bundle) throws {
        guard let programURL = Self.resourceURL(in: bundle, name: "program.bin", extension: "gz"),
              let memoryURL = Self.resourceURL(in: bundle, name: "initial-memory.bin", extension: "gz"),
              let importsURL = Self.resourceURL(in: bundle, name: "imports", extension: "inc")
                  ?? Self.resourceURL(in: bundle, name: "imports", extension: "txt"),
              let tablesURL = Self.resourceURL(in: bundle, name: "tables", extension: "bin") else {
            throw PlayPlayError("PlayPlay resources are missing from the bundle")
        }
        let programData = try Data(contentsOf: programURL)
        let memoryData = try Data(contentsOf: memoryURL)
        let tablesData = try Data(contentsOf: tablesURL)
        guard let importsText = String(data: try Data(contentsOf: importsURL), encoding: .utf8) else {
            throw PlayPlayError("imports.inc is not UTF-8")
        }
        try self.init(
            programData: programData,
            memoryData: memoryData,
            importsText: importsText,
            tablesData: tablesData
        )
    }

    convenience init(directory: URL) throws {
        let programURL = directory.appendingPathComponent("program.bin.gz")
        let memoryURL = directory.appendingPathComponent("initial-memory.bin.gz")
        let importsURL = directory.appendingPathComponent("imports.inc")
        let tablesURL = directory.appendingPathComponent("tables.bin")
        let programData = try Data(contentsOf: programURL)
        let memoryData = try Data(contentsOf: memoryURL)
        let tablesData = try Data(contentsOf: tablesURL)
        guard let importsText = String(data: try Data(contentsOf: importsURL), encoding: .utf8) else {
            throw PlayPlayError("imports.inc is not UTF-8")
        }
        try self.init(
            programData: programData,
            memoryData: memoryData,
            importsText: importsText,
            tablesData: tablesData
        )
    }

    init(programData: Data, memoryData: Data, importsText: String, tablesData: Data) throws {
        let tables = try PlayPlayTables(data: tablesData)
        let program = try PlayPlayProgramCache.shared.program(for: programData)
        let runtime = try PlayPlayPcodeRuntime(
            program: program,
            memoryData: memoryData,
            importsText: importsText
        )
        self.tables = tables
        self.runtime = runtime
    }

    private static func resourceURL(in bundle: Bundle, name: String, extension ext: String) -> URL? {
        bundle.url(forResource: name, withExtension: ext)
            ?? bundle.url(forResource: "\(name).\(ext)", withExtension: nil)
    }

    /// Starts parsing the operation tables in the background before a fetch needs them.
    static func preload() {
        guard let url = resourceURL(in: .main, name: "program.bin", extension: "gz") else { return }
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? Data(contentsOf: url) else { return }
            _ = try? PlayPlayProgramCache.shared.program(for: data)
        }
    }

    /// Derives the 28-byte PlayPlay key record from the 24-byte license response.
    func derive(_ response: [UInt8]) throws -> [UInt8] {
        try runtime.derive(response: response)
    }

    /// Initializes the stream cipher from the 28-byte key record.
    func initCipher(_ key: [UInt8]) throws {
        try runtime.initCipher(key: key)
        let context = try runtime.cipherState()
        cipher = PlayPlayCipher(context: context, tables: tables)
    }

    /// Decrypts `data` in place as the piece starting at `offset` in the stream.
    func decrypt(offset: UInt64, data: inout [UInt8]) throws {
        guard let cipher else {
            throw PlayPlayError("cipher is not initialized")
        }
        try cipher.decrypt(runtime: runtime, offset: offset, data: &data)
    }
}
