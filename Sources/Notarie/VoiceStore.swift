//
// The voiceprints and the people they belong to (VoiceData), in one
// encrypted file in Application Support: AES-GCM with a random key kept in
// the Keychain, readable by this user only, left out of backups. Only the
// app uses it, under its single-instance lock; the command-line harnesses
// never do (two writers would lose each other's changes, and a bare binary
// can't read the Keychain without a prompt).
//
// Fails closed: a file that can't be decrypted (its key is gone, or it is
// damaged) is an error, never an empty store that the next write would
// replace it with. "Forget All Voices" deletes file and key.
//

import CryptoKit
import Foundation
import Synchronization

enum VoiceStoreError: Error, CustomStringConvertible, LocalizedError {
    case keyMissing
    case unreadable

    var description: String {
        switch self {
        case .keyMissing: return "The stored voices can't be opened: their key is missing from the Keychain. Forget All Voices starts over."
        case .unreadable: return "The stored voices can't be opened: the file is damaged or was made with another key. Forget All Voices starts over."
        }
    }
    var errorDescription: String? { description }
}

/// Where the key is kept; replaced in tests.
struct VoiceKey: Sendable {
    var get: @Sendable () throws -> String?
    var set: @Sendable (String) throws -> Void
    var delete: @Sendable () throws -> Void

    static let account = "VOICES_KEY"
    static let keychain = VoiceKey(
        get: { try KeychainStore.get(account) },
        set: { try KeychainStore.set(account, $0) },
        delete: { try KeychainStore.delete(account) })
}

final class VoiceStore: Sendable {
    static let shared = VoiceStore(
        url: Outbox.rootURL.deletingLastPathComponent().appendingPathComponent("voices.enc"), key: .keychain)

    private let url: URL
    private let key: VoiceKey
    private struct Cache {
        var data: VoiceData?
        var questions: [VoiceQuestion]?
        /// How often everything was forgotten since launch.
        var wipes = 0
    }

    /// What a job that will store voices starts with. Forgetting anyone
    /// makes it outdated, so a job that was running can't bring them back.
    struct Consent: Sendable, Equatable {
        let wipes: Int
        let forgets: Int
    }

    private let cache = Mutex(Cache())

    init(url: URL, key: VoiceKey) {
        self.url = url
        self.key = key
    }

    /// Whether anything is stored. Doesn't read the key.
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    func read() throws -> VoiceData { try cache.withLock { try load(&$0) } }

    func questions() throws -> [VoiceQuestion] {
        try cache.withLock { c in
            if let known = c.questions { return known }
            let made = try load(&c).questions()
            c.questions = made
            return made
        }
    }

    /// nil when the store can't be opened: nothing could be stored anyway.
    func consent() -> Consent? {
        cache.withLock { c in (try? load(&c)).map { Consent(wipes: c.wipes, forgets: $0.forgets) } }
    }

    /// A recording was transcribed (VoiceData.transcribed); `new` is left
    /// out unless `consent` still holds.
    func transcribed(slug: String, results: SlotResults, new: [VoiceSample], consent: Consent?) throws {
        try cache.withLock { c in
            let before = try load(&c)
            var after = before
            let allowed = consent == Consent(wipes: c.wipes, forgets: before.forgets)
            after.transcribed(slug: slug, generation: results.generation, previous: results.previousGeneration,
                              carried: results.carried ?? [:], new: allowed ? new : [])
            try replace(before, with: after, in: &c)
        }
    }

    /// Changes the stored data; returns it as it was and as it is now.
    /// When saving fails, nothing has changed.
    @discardableResult
    func update(_ body: @Sendable (inout VoiceData) -> Void) throws -> (before: VoiceData, after: VoiceData) {
        try cache.withLock { c in
            let before = try load(&c)
            var after = before
            body(&after)
            try replace(before, with: after, in: &c)
            return (before, after)
        }
    }

    func forgetAll() throws {
        try cache.withLock { c in
            if exists { try FileManager.default.removeItem(at: url) }
            c = Cache(wipes: c.wipes + 1)
            try key.delete()
        }
    }

    private func replace(_ before: VoiceData, with after: VoiceData, in c: inout Cache) throws {
        guard after != before else { return }
        try save(after)
        c.data = after
        c.questions = nil
    }

    private func load(_ c: inout Cache) throws -> VoiceData {
        if let data = c.data { return data }
        var data = VoiceData()
        if exists {
            guard let secret = try symmetricKey() else { throw VoiceStoreError.keyMissing }
            let sealed = try Data(contentsOf: url)
            do {
                let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: secret)
                data = try JSONDecoder().decode(VoiceData.self, from: plain)
            } catch {
                throw VoiceStoreError.unreadable
            }
        }
        c.data = data
        return data
    }

    private func save(_ data: VoiceData) throws {
        var secret = try symmetricKey()
        if secret == nil {
            // Never a new key over a file the old one encrypted.
            guard !exists else { throw VoiceStoreError.keyMissing }
            let made = SymmetricKey(size: .bits256)
            try key.set(made.withUnsafeBytes { Data($0).base64EncodedString() })
            secret = made
        }
        guard let secret, let sealed = try AES.GCM.seal(JSONEncoder().encode(data), using: secret).combined else {
            throw VoiceStoreError.unreadable
        }
        try PrivateFile.write(sealed, to: url, excludeFromBackup: true)
    }

    private func symmetricKey() throws -> SymmetricKey? {
        guard let text = try key.get() else { return nil }
        guard let raw = Data(base64Encoded: text), raw.count == 32 else { throw VoiceStoreError.keyMissing }
        return SymmetricKey(data: raw)
    }
}
