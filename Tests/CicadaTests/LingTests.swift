import CryptoKit
import Foundation
import Testing
@testable import Cicada

final class LingStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var reply: (Int, String) = (200, "")
    nonisolated(unsafe) static var seen: [(at: Date, body: [String: Any])] = []
    nonisolated(unsafe) static var bodies: [Data] = []
    nonisolated(unsafe) static var sent: [(host: String, auth: String?, path: String, session: String?, userAgent: String?)] = []
    nonisolated(unsafe) static var respond: (([String: Any]) -> (Int, String))?
    private static let lock = NSLock()

    static func reset(_ status: Int = 200, _ body: String) {
        lock.withLock { reply = (status, body); seen = []; bodies = []; sent = []; respond = nil }
    }

    static func chatReply(_ text: String, finish: String? = "stop") -> String {
        var choice: [String: Any] = ["message": ["content": text]]
        if let finish { choice["finish_reason"] = finish }
        return String(data: try! JSONSerialization.data(withJSONObject: ["choices": [choice]]), encoding: .utf8)!
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
            stream.close()
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let (status, text) = Self.lock.withLock {
            Self.seen.append((Date(), body))
            Self.bodies.append(data)
            Self.sent.append((request.url?.host ?? "", request.value(forHTTPHeaderField: "Authorization"), request.url?.path ?? "",
                              request.value(forHTTPHeaderField: "x-opencode-session"), request.value(forHTTPHeaderField: "User-Agent")))
            return Self.respond?(body) ?? Self.reply
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized) struct LingTests {
    let folder: URL

    init() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("cicada-key-\(UUID().uuidString)")
        AIKey.folderOverride = folder
        ChatGPTCredentialStore.folderOverride = folder
    }

    private func client() -> LingClient {
        AIKey.save("sk-test-0000000000")
        let ling = LingClient()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LingStub.self]
        ling.session = URLSession(configuration: config)
        return ling
    }

    // MARK: Custom service

    private func customClient() -> LingClient {
        let ling = client()
        ling.config = { AIConfig(provider: .custom, base: URL(string: "http://localhost:9/v1/"), textModel: "m") }
        return ling
    }

    private func omlxClient() -> LingClient {
        let ling = client()
        ling.config = { AIConfig(provider: .omlx, base: AIProvider.omlx.base, textModel: "mlx-community/Qwen3-4B-4bit") }
        return ling
    }

    @Test func omlxKeyEditingIsExplicitAndSharedWithoutRequests() throws {
        let ling = client()
        ling.config = { AIConfig(provider: .openai, base: AIProvider.openai.base, textModel: "gpt-test") }
        LingStub.reset(200, "{}")
        #expect(OmlxKeyEdit.save("  local-key  ", original: nil) == .saved)
        #expect(AIKey.read("omlx") == "local-key")
        #expect(ling.key == nil)
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("ai-key-omlx").path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        #expect(OmlxKeyEdit.save("  ", original: "local-key") == .empty)
        #expect(OmlxKeyEdit.save("replacement", original: nil) == .changed)
        #expect(AIKey.read("omlx") == "local-key")
        #expect(OmlxKeyEdit.save("replacement", original: "local-key") == .saved)
        #expect(AIKey.read("omlx") == "replacement")
        #expect(AIKey.remove("omlx"))
        #expect(AIKey.read("omlx") == nil)
        #expect(LingStub.sent.isEmpty)
    }

    @Test func omlxASRCheckUsesOnlyLocalCatalogAndValidatesType() async {
        let ling = client()
        LingStub.reset(200, #"{"data":[{"id":"whisper","model_type":"audio_stt"}]}"#)
        #expect(await ling.checkOmlxASR(model: "whisper", key: "local-key", session: ling.session) == .verified)
        #expect(LingStub.sent.count == 1)
        #expect(LingStub.sent.first?.host == "localhost")
        #expect(LingStub.sent.first?.path == "/v1/models")
        #expect(LingStub.sent.first?.auth == "Bearer local-key")
        #expect(LingStub.bodies.first?.isEmpty == true)

        LingStub.reset(200, #"{"data":[{"id":"whisper"}]}"#)
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .unknownType)
        #expect(LingStub.sent.first?.auth == nil)
        LingStub.reset(200, #"{"data":[{"id":"whisper","model_type":"llm"}]}"#)
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .wrongType)
        LingStub.reset(200, #"{"data":[]}"#)
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .missingModel)
        LingStub.reset(200, "invalid")
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .invalidResponse)
        LingStub.reset(401, "{}")
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .unauthorized)
        LingStub.reset(503, "{}")
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .http(503))
        LingStub.reset(200, "{}")
        #expect(await ling.checkOmlxASR(model: " ", key: "", session: ling.session) == .emptyModel)
        #expect(LingStub.sent.isEmpty)
    }

    @Test func omlxASRCheckMatchesOnlyServerSupportedPrefixAndPrefersExactID() async {
        let ling = client()
        LingStub.reset(200, #"{"data":[{"id":"whisper-large-v3-turbo-asr-8bit","model_type":"audio_stt"}]}"#)
        #expect(await ling.checkOmlxASR(model: "mlx-community/whisper-large-v3-turbo-asr-8bit", key: "", session: ling.session) == .verified)
        #expect(await ling.checkOmlxASR(model: "other/extra/whisper-large-v3-turbo-asr-8bit", key: "", session: ling.session) == .missingModel)
        LingStub.reset(200, #"{"data":[{"id":"speech-alias","model_type":"audio_stt"}]}"#)
        #expect(await ling.checkOmlxASR(model: "mlx-community/speech-alias", key: "", session: ling.session) == .verified)
        #expect(await ling.checkOmlxASR(model: "mlx-community/whisper-large-v3-turbo-asr-8bit", key: "", session: ling.session) == .missingModel)
        LingStub.reset(200, #"{"data":[{"id":"whisper","model_type":"audio_stt"},{"id":"vendor/whisper","model_type":"llm"}]}"#)
        #expect(await ling.checkOmlxASR(model: "vendor/whisper", key: "", session: ling.session) == .wrongType)
        LingStub.reset(200, #"{"data":[{"id":"whisper"}]}"#)
        #expect(await ling.checkOmlxASR(model: "vendor/whisper", key: "", session: ling.session) == .unknownType)
        LingStub.reset(200, #"{"data":[{"model_type":"audio_stt"}]}"#)
        #expect(await ling.checkOmlxASR(model: "whisper", key: "", session: ling.session) == .missingModel)
    }

    @Test func omlxTranscriptionIsIndependentOfTheTranslationProviderAndAllowsNoKey() async throws {
        LingStub.reset(200, #"{"text":"Halo, apa kabar?","language":"indonesian"}"#)
        let ling = client()
        ling.config = { AIConfig(provider: .openai, base: AIProvider.openai.base, textModel: "gpt-test") }
        ling.audioTranscriptionConfig = {
            AudioTranscriptionConfig(provider: .omlx, base: AIProvider.omlx.base!,
                                     model: "mlx-community/whisper-large-v3-turbo-asr-8bit", key: "")
        }

        #expect(ling.transcribes)
        #expect(ling.hearingServiceName == "oMLX")
        LingStub.reset(200, #"{"data":[{"id":"whisper-large-v3-turbo-asr-8bit","model_type":"audio_stt"}]}"#)
        #expect(await ling.checkOmlxASR(model: "mlx-community/whisper-large-v3-turbo-asr-8bit", key: "", session: ling.session) == .verified)
        LingStub.reset(200, #"{"text":"Halo, apa kabar?","language":"indonesian"}"#)
        let heard = try await ling.transcribe(Data("wav".utf8), language: "id")

        #expect(heard.text == "Halo, apa kabar?")
        #expect(heard.language == "indonesian")
        #expect(LingStub.sent.last?.host == "localhost")
        #expect(LingStub.sent.last?.path == "/v1/audio/transcriptions")
        #expect(LingStub.sent.last?.auth == nil)
        let body = String(data: LingStub.bodies.last ?? Data(), encoding: .utf8) ?? ""
        #expect(body.contains("mlx-community/whisper-large-v3-turbo-asr-8bit"))
        #expect(body.contains("name=\"language\""))
        #expect(body.contains("\r\n\r\nid\r\n"))
    }

    @Test func omlxTranscriptionSendsItsSavedOptionalKey() async throws {
        LingStub.reset(200, #"{"text":"Halo","language":"id"}"#)
        let ling = client()
        ling.config = { AIConfig(provider: .chatgptSubscription, base: AIProvider.chatgptSubscription.base, textModel: "gpt-test") }
        ling.audioTranscriptionConfig = {
            AudioTranscriptionConfig(provider: .omlx, base: AIProvider.omlx.base!, model: "whisper", key: "local-key")
        }
        _ = try await ling.transcribe(Data("wav".utf8), language: nil)
        #expect(LingStub.sent.last?.auth == "Bearer local-key")
    }

    private func chatGPTClient() throws -> LingClient {
        let account = ChatGPTAccount(clientID: "test-client", subject: "test-subject", email: "test@example.com",
                                     name: nil, idToken: nil, accessToken: "test-access-token",
                                     refreshToken: "test-refresh-token", expiresAt: Date().addingTimeInterval(3600),
                                     scopes: ["chatgpt.tokens.use.direct"])
        let state = ChatGPTCredentialState(hostID: "urn:uuid:test-host", accounts: [account],
                                           activeClientID: account.clientID, activeSubject: account.subject)
        try ChatGPTCredentialStore.save(state)
        let ling = LingClient()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LingStub.self]
        ling.session = URLSession(configuration: configuration)
        ling.config = { AIConfig(provider: .chatgptSubscription, base: AIProvider.chatgptSubscription.base, textModel: "gpt-test") }
        return ling
    }

    @Test func aServerThatRefusesTemplateKwargsIsAskedWithoutThem() async throws {
        LingStub.reset(200, "")
        LingStub.respond = { body in body["chat_template_kwargs"] != nil ? (400, "{}") : (200, LingStub.chatReply("好")) }
        let ling = customClient()
        #expect(try await ling.chat(content: "x", instruction: "Translate.", priority: .translate) == "好")
        _ = try await ling.chat(content: "y", instruction: "Translate.", priority: .translate)
        let bodies = LingStub.seen.map(\.body)
        #expect(bodies.count == 3 && bodies[0]["chat_template_kwargs"] != nil && bodies[1]["chat_template_kwargs"] == nil)
        #expect(bodies[2]["chat_template_kwargs"] == nil)
    }

    @Test func aRefusalForSomethingElseKeepsThinkingOff() async throws {
        LingStub.reset(200, "")
        LingStub.respond = { body in body["response_format"] != nil ? (400, "{}") : (200, LingStub.chatReply("好")) }
        let ling = customClient()
        #expect(try await ling.chat(content: "x", instruction: "Notes.", priority: .translate, json: true) == "好")
        #expect(LingStub.seen.last?.body["response_format"] == nil && LingStub.seen.last?.body["chat_template_kwargs"] != nil)
        _ = try await ling.chat(content: "y", instruction: "Translate.", priority: .translate)
        #expect(LingStub.seen.last?.body["chat_template_kwargs"] != nil)
    }

    // MARK: Notes apart

    private func notesClient(own: Bool) -> LingClient {
        let ling = client()
        AIKey.save("sk-main-1111111111", "custom")
        ling.config = { AIConfig(provider: .custom, base: URL(string: "https://main.example/v1/"), textModel: "mt",
                                 notesModel: "big", notesBase: own ? URL(string: "https://notes.example/v1/") : nil,
                                 notesOwnService: own) }
        return ling
    }

    @Test func notesGoToTheirModelAndServerTranslationStays() async throws {
        LingStub.reset(200, LingStub.chatReply("{}"))
        let ling = notesClient(own: true)
        AIKey.save("sk-notes-222222222", LingClient.notesKeyName)
        _ = try await ling.chat(content: "x", instruction: "Notes.", priority: .notes, json: true)
        _ = try await ling.chat(content: "y", instruction: "Translate.", priority: .translate)
        #expect(LingStub.seen.map { $0.body["model"] as? String } == ["big", "mt"])
        #expect(LingStub.sent.map(\.host) == ["notes.example", "main.example"])
        #expect(LingStub.sent.map(\.auth) == ["Bearer sk-notes-222222222", "Bearer sk-main-1111111111"])
    }

    @Test func notesWithoutTheirOwnKeyUseTheTranslationKey() async throws {
        LingStub.reset(200, LingStub.chatReply("{}"))
        let ling = notesClient(own: true)
        _ = try await ling.chat(content: "x", instruction: "Notes.", priority: .notes)
        #expect(LingStub.sent.first?.auth == "Bearer sk-main-1111111111")
        let same = notesClient(own: false)
        AIKey.save("sk-notes-222222222", LingClient.notesKeyName)
        _ = try await same.chat(content: "x", instruction: "Notes.", priority: .notes)
        #expect(LingStub.sent.last?.host == "main.example" && LingStub.sent.last?.auth == "Bearer sk-main-1111111111")
        #expect(LingStub.seen.last?.body["model"] as? String == "big")
    }

    @Test func aRefusedNotesKeyLeavesTranslationWorking() async throws {
        LingStub.reset(200, "")
        LingStub.respond = { body in body["model"] as? String == "big" ? (401, "{}") : (200, LingStub.chatReply("好")) }
        let ling = notesClient(own: true)
        await #expect(throws: LingClient.Failure.invalidKey) {
            try await ling.chat(content: "x", instruction: "Notes.", priority: .notes)
        }
        #expect(ling.keyState != .invalid)
        #expect(try await ling.chat(content: "y", instruction: "Translate.", priority: .translate) == "好")
    }

    @Test func notesAtAnUnusableAddressSendNothing() async throws {
        LingStub.reset(200, LingStub.chatReply("{}"))
        let ling = client()
        AIKey.save("sk-main-1111111111", "custom")
        AIKey.save("sk-notes-222222222", LingClient.notesKeyName)
        ling.config = { AIConfig(provider: .custom, base: URL(string: "https://main.example/v1/"), textModel: "mt",
                                 notesOwnService: true, notesBadAddress: true) }
        await #expect(throws: LingClient.Failure.noKey) {
            try await ling.chat(content: "x", instruction: "Notes.", priority: .notes)
        }
        #expect(LingStub.sent.isEmpty)
    }

    @Test func notesFallBackToTranslationUntilSet() {
        let base = URL(string: "https://main.example/v1/")
        let plain = AIConfig(provider: .custom, base: base, textModel: "mt")
        #expect(!plain.notesApart && plain.forNotes == plain)
        let model = AIConfig(provider: .custom, base: base, textModel: "mt", notesModel: "big")
        #expect(model.notesApart && model.forNotes.textModel == "big" && model.forNotes.base == base)
        let ling = AIConfig(provider: .ling, base: AIProvider.ling.base, textModel: "x", notesModel: "big")
        #expect(!ling.notesApart && ling.forNotes.textModel == "x")
    }

    // MARK: Retries

    @Test func finalNotesKeepRetryingForAboutAMinute() {
        #expect(LingClient.retryWaits(.translate).isEmpty)
        #expect(LingClient.retryWaits(.speak, patient: true).isEmpty)
        #expect(LingClient.retryWaits(.notes) == [1, 2, 4])
        let patient = LingClient.retryWaits(.notes, patient: true)
        #expect(patient.count == 6)
        #expect((50...70).contains(patient.reduce(0, +)))
    }

    @Test func heardAudioRetriesAndTextFailsFast() {
        #expect(LingClient.retryWaits(.translate, audio: true) == [1, 2, 4, 8])
        #expect(LingClient.retryWaits(.speak, audio: true) == [1])
        #expect(LingClient.retryWaits(.translate, audio: false).isEmpty)
    }

    @Test func retryAfterIsSecondsOrADate() {
        #expect(LingClient.retryAfterSeconds("5") == 5)
        #expect(LingClient.retryAfterSeconds(nil) == nil)
        #expect(LingClient.retryAfterSeconds("soon") == nil)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(LingClient.retryAfterSeconds("Tue, 14 Nov 2023 22:13:30 GMT", now: now) == 10)
    }

    @Test func heardAudioOutlastsA429AndTextFallsBackMeanwhile() async throws {
        LingStub.reset(200, "")
        var first = true
        LingStub.respond = { _ in
            if first { first = false; return (429, "{}") }
            return (200, LingStub.chatReply("ORIGINAL: hi\nTRANSLATION: 你好"))
        }
        let ling = client()
        async let heard = ling.chat(content: "x", instruction: "Hear.", priority: .translate, audio: Data([0, 1]))
        try await Task.sleep(for: .milliseconds(300))
        await #expect(throws: LingClient.Failure.rateLimited) {
            try await ling.chat(content: "y", instruction: "Translate.", priority: .translate)
        }
        let reply = try await heard
        #expect(reply.hasPrefix("ORIGINAL"))
        #expect(LingStub.seen.count == 2)
        let gap = LingStub.seen[1].at.timeIntervalSince(LingStub.seen[0].at)
        #expect(gap >= 1 && gap < 2)
        #expect(ling.rateLimitedAt == nil)
    }

    // MARK: Key file

    @Test func keyFileIsOnlyForThisUser() throws {
        #expect(AIKey.save("sk-abc1234567890"))
        let file = folder.appendingPathComponent("ling-api-key")
        let fm = FileManager.default
        #expect(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try fm.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == "sk-abc1234567890")
    }

    @Test func keyIsNotInUserDefaults() {
        let key = "sk-not-in-defaults-\(UUID().uuidString)"
        AIKey.save(key)
        let values = UserDefaults.standard.dictionaryRepresentation().values.map { "\($0)" }
        #expect(!values.contains(where: { $0.contains(key) }))
    }

    @Test func keyReadsTrimmedAndRemoves() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "  sk-spaced-key \n".write(to: folder.appendingPathComponent("ling-api-key"), atomically: true, encoding: .utf8)
        AIKey.folderOverride = folder
        #expect(AIKey.read() == "sk-spaced-key")
        AIKey.remove()
        #expect(AIKey.read() == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("ling-api-key").path))
    }

    @Test func emptyKeyFileIsNoKey() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try " \n".write(to: folder.appendingPathComponent("ling-api-key"), atomically: true, encoding: .utf8)
        AIKey.folderOverride = folder
        #expect(AIKey.read() == nil)
    }

    @Test func eachServiceHasItsOwnKeyFile() throws {
        #expect(AIKey.save("sk-ling-111", "ling"))
        #expect(AIKey.save("sk-go-333", "opencodeGo"))
        #expect(AIKey.save("sk-zen-222", "zenmux"))
        let file = folder.appendingPathComponent("ai-key-zenmux")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        let goFile = folder.appendingPathComponent("ai-key-opencodeGo")
        #expect(try FileManager.default.attributesOfItem(atPath: goFile.path)[.posixPermissions] as? Int == 0o600)
        #expect(AIKey.read("ling") == "sk-ling-111" && AIKey.read("zenmux") == "sk-zen-222")
        #expect(AIKey.read("opencodeGo") == "sk-go-333" && AIKey.read("openai") == nil)
        AIKey.remove("zenmux")
        #expect(AIKey.read("zenmux") == nil && AIKey.read() == "sk-ling-111" && AIKey.read("opencodeGo") == "sk-go-333")
    }

    @Test func maskedShowsOnlyTheEnds() {
        #expect(AIKey.masked("sk-abcdefghij3f9a") == "sk-" + String(repeating: "•", count: 12) + "3f9a")
        #expect(AIKey.masked("short") == "sk-…")
    }

    // MARK: Client

    @Test func openCodeGoUsesItsOwnKeyEndpointAndMeetingSessionHeader() async throws {
        let ling = client()
        #expect(AIKey.save("go-secret-key", "opencodeGo"))
        ling.config = { AIConfig(provider: .opencodeGo, base: AIProvider.opencodeGo.base, textModel: "qwen3.8-flash") }
        ling.goConversationID = "meeting-20261203-001"
        LingStub.reset(200, LingStub.chatReply("Hello."))

        let out = try await ling.chat(content: "Translate this.", instruction: "hello", priority: .translate)

        #expect(out == "Hello.")
        #expect(LingStub.sent.count == 1)
        #expect(LingStub.sent[0].host == "opencode.ai")
        #expect(LingStub.sent[0].path == "/inference/go/openai/v1/chat/completions")
        #expect(LingStub.sent[0].auth == "Bearer go-secret-key")
        #expect(LingStub.sent[0].session == "meeting-20261203-001")
        #expect(LingStub.sent[0].userAgent?.hasPrefix("Cicada/") == true)
        #expect(AIKey.read("ling") == "sk-test-0000000000")
    }

    @Test func openCodeGoCatalogLoadsFromTheModelsEndpoint() async throws {
        let ling = client()
        #expect(AIKey.save("go-secret-key", "opencodeGo"))
        ling.config = { AIConfig(provider: .opencodeGo, base: AIProvider.opencodeGo.base, textModel: "qwen3.8-flash") }
        let json = #"{"data":[{"id":"qwen3.8-flash","type":"chat","modalities":{"output":["text"]}},{"id":"embedding","type":"embedding","modalities":{"output":["embedding"]}}]}"#
        LingStub.reset(200, json)

        await ling.fetchCatalog()

        #expect(ling.catalog == ["qwen3.8-flash"])
        #expect(LingStub.sent.first?.path == "/inference/go/v1/models")
        #expect(LingStub.sent.first?.auth == "Bearer go-secret-key")
        #expect(LingStub.sent.first?.userAgent?.hasPrefix("Cicada/") == true)
    }

    @Test func openCodeGoDoesNotPassWhenOnlyTheCatalogWorks() async {
        let ling = client()
        #expect(AIKey.save("go-secret-key", "opencodeGo"))
        ling.config = { AIConfig(provider: .opencodeGo, base: AIProvider.opencodeGo.base, textModel: "qwen3.8-flash") }
        LingStub.reset(200, #"{"data":[{"id":"qwen3.8-flash"}]}"#)
        LingStub.respond = { body in body["model"] == nil ? LingStub.reply : (403, "{}") }

        await ling.check()

        #expect(LingStub.sent.contains { $0.path == "/inference/go/openai/v1/chat/completions" })
        #expect(!ling.aiCheck.passed)
    }

    @Test func omlxLoadsCatalogAndTranslatesWithoutAnApiKey() async throws {
        let ling = omlxClient()
        LingStub.reset(200, "")
        LingStub.respond = { body in
            body.isEmpty ? (200, #"{"data":[{"id":"mlx-community/Qwen3-4B-4bit"}]}"#)
                : (200, LingStub.chatReply("Hello."))
        }

        await ling.fetchCatalog()
        let out = try await ling.chat(content: "Translate.", instruction: "你好", priority: .translate)

        #expect(ling.key == "")
        #expect(ling.catalog == ["mlx-community/Qwen3-4B-4bit"])
        #expect(out == "Hello.")
        #expect(LingStub.sent.map(\.path) == ["/v1/models", "/v1/chat/completions"])
        #expect(LingStub.sent.allSatisfy { $0.host == "localhost" && $0.auth == nil })
    }

    @Test func omlxSendsBearerKeyWhenLocalAuthenticationIsConfigured() async {
        let ling = omlxClient()
        #expect(AIKey.save("omlx-secret-key", "omlx"))
        LingStub.reset(200, #"{"data":[{"id":"mlx-community/Qwen3-4B-4bit"}]}"#)

        await ling.fetchCatalog()

        #expect(ling.catalog == ["mlx-community/Qwen3-4B-4bit"])
        #expect(LingStub.sent.first?.path == "/v1/models")
        #expect(LingStub.sent.first?.auth == "Bearer omlx-secret-key")
    }

    @Test func openCodeGoForbiddenEntitlementDoesNotMarkTheKeyInvalid() async {
        let ling = client()
        #expect(AIKey.save("go-secret-key", "opencodeGo"))
        ling.config = { AIConfig(provider: .opencodeGo, base: AIProvider.opencodeGo.base, textModel: "qwen3.8-flash") }
        LingStub.reset(403, #"{"type":"error","error":{"type":"EntitlementError","message":"OpenCode Go subscription required."}}"#)

        await ling.check()

        #expect(ling.keyState != .invalid)
        #expect(ling.aiCheck.failure?.reason == .serverError)
        #expect(ling.aiCheck.failure?.code == 403)
        let message = ling.aiCheck.message(service: "OpenCode Go", host: "opencode.ai", model: "qwen3.8-flash") ?? ""
        #expect(message.contains("OpenCode Go") && message.contains("API key"))
    }

    @Test func contentGoesInTheSystemMessageAndThinkingIsOff() async throws {
        let ling = client()
        LingStub.reset(200, LingStub.chatReply(" Hello. "))
        let out = try await ling.chat(content: "你好。", instruction: "Translate the system message.", priority: .translate)
        #expect(out == "Hello.")
        let body = try #require(LingStub.seen.first?.body)
        #expect((body["thinking"] as? [String: String])?["type"] == "disabled")
        #expect(body["stream"] as? Bool == false)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect(messages[0]["content"] as? String == "你好。")
        #expect(messages[1]["role"] as? String == "user")
        #expect(messages[1]["content"] as? String == "Translate the system message.")
    }

    @Test func eachRequestIsReportedWithServiceModelAndUse() async throws {
        let ling = client()
        var calls: [AICall] = []
        ling.onCall = { calls.append($0) }
        LingStub.reset(200, LingStub.chatReply("ok"))
        _ = try await ling.chat(content: "x", instruction: "y", priority: .translate)
        _ = try await ling.chat(content: "x", instruction: "y", priority: .notes)
        _ = try await ling.chat(content: "x", instruction: "y", priority: .notes, model: "Ling-3.0-tiny", role: "speakers")
        #expect(calls.map(\.provider) == ["ling", "ling", "ling"])
        #expect(calls.map(\.role) == ["translate", "notes", "speakers"])
        #expect(calls.map(\.model) == ["Ling-3.1-flash", "Ling-3.1-flash", "Ling-3.0-tiny"])
        #expect(calls.allSatisfy { $0.outcome == "ok" })
    }

    @Test func voiceRequestsAreReportedWithFirstAudio() async throws {
        let ling = client()
        var calls: [AICall] = []
        ling.onCall = { calls.append($0) }
        LingStub.reset(200, "0123456789")
        var chunks = 0
        for try await _ in ling.speech("你好世界") { chunks += 1 }
        #expect(chunks == 1)
        let c = try #require(calls.first)
        #expect(c.role == "voice" && c.provider == "ling" && c.model == "Ming-3.0-tts-0.5B")
        #expect(c.outcome == "ok" && c.chars == 4 && c.firstAudio != nil && c.promptTokens == 0)
    }

    @Test func aJSONObjectInPlainTextCountsAsJSON() {
        func reply(_ t: String) -> [String: Any] { ["choices": [["message": ["content": t]]]] }
        #expect(LingClient.answersJSON(reply("{\"ok\": true}")))
        #expect(LingClient.answersJSON(reply("```json\n{\"ok\": true}\n```")))
        #expect(!LingClient.answersJSON(reply("ok")))
        #expect(!LingClient.answersJSON(nil))
    }

    @Test func rejectedKeyIsMarkedInvalid() async {
        let ling = client()
        LingStub.reset(401, "{}")
        await #expect(throws: LingClient.Failure.invalidKey) {
            try await ling.chat(content: "x", instruction: "y", priority: .translate)
        }
        #expect(ling.keyState == .invalid)
        #expect(!ling.usable)
    }

    @Test func searchStyleRepliesAreDropped() async {
        let ling = client()
        LingStub.reset(200, LingStub.chatReply("根据现有检索证据，……"))
        await #expect(throws: LingClient.Failure.hijacked) {
            try await ling.chat(content: "x", instruction: "y", priority: .translate)
        }
        LingStub.reset(200, LingStub.chatReply("Hello.", finish: nil))
        await #expect(throws: LingClient.Failure.hijacked) {
            try await ling.chat(content: "x", instruction: "y", priority: .translate)
        }
    }

    @Test func noKeyMeansNoRequest() async {
        let ling = client()
        AIKey.remove()
        LingStub.reset(200, LingStub.chatReply("Hello."))
        await #expect(throws: LingClient.Failure.noKey) {
            try await ling.chat(content: "x", instruction: "y", priority: .translate)
        }
        #expect(LingStub.seen.isEmpty)
    }

    @Test func startsAreSpacedAndGoInPriorityOrder() async throws {
        let ling = client()
        LingStub.reset(200, LingStub.chatReply("ok"))
        _ = try await ling.chat(content: "first", instruction: "i", priority: .notes)
        async let notes = ling.chat(content: "notes", instruction: "i", priority: .notes)
        async let translate = ling.chat(content: "translate", instruction: "i", priority: .translate)
        async let speak = ling.chat(content: "speak", instruction: "i", priority: .speak)
        _ = try await (notes, translate, speak)
        let order = LingStub.seen.map { (($0.body["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? "" }
        #expect(order == ["first", "speak", "translate", "notes"])
        let times = LingStub.seen.map(\.at)
        for (a, b) in zip(times, times.dropFirst()) {
            #expect(b.timeIntervalSince(a) >= 0.55)
        }
    }

    @Test func oauthTransactionUsesS256AndFreshStateAndNonce() throws {
        let transaction = try OAuthTransaction.make()
        let digest = SHA256.hash(data: Data(transaction.verifier.utf8))
        let expected = Data(digest).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(transaction.verifier.count == 43)
        #expect(transaction.challenge == expected)
        #expect(transaction.state.count == 43 && transaction.nonce.count == 43)
        #expect(transaction.state != transaction.nonce)
    }

    @Test func authorizationRequestsDirectSubscriptionPermissionAndPKCE() throws {
        let transaction = try OAuthTransaction.make()
        let redirect = URL(string: "http://127.0.0.1:54321/auth/callback")!
        let url = ChatGPTSubscription.authorizationURL(clientID: "dynamic_agent_client", isNew: true,
                                                       hostID: "urn:uuid:stable-host", redirect: redirect,
                                                       transaction: transaction, account: nil, requestConsent: true)
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: query.compactMap { item in item.value.map { (item.name, $0) } })
        let scopes = Set((values["scope"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        #expect(values["client_id"] == "dynamic_agent_client")
        #expect(values["ext_agent_host_id"] == "urn:uuid:stable-host")
        #expect(values["redirect_uri"] == redirect.absoluteString)
        #expect(values["code_challenge_method"] == "S256" && values["code_challenge"] == transaction.challenge)
        #expect(values["state"] == transaction.state && values["nonce"] == transaction.nonce)
        #expect(values["prompt"] == "consent")
        #expect(values["resource"] == ChatGPTSubscription.resource)
        #expect(scopes.contains("chatgpt.tokens.use.direct") && scopes.contains("offline_access") && scopes.contains("resource.invoke"))
    }

    @Test func callbackRejectsWrongStateAndRedirect() throws {
        let redirect = URL(string: "http://127.0.0.1:54321/auth/callback")!
        let callback = URL(string: "http://127.0.0.1:54321/auth/callback?code=auth-code&client_id=issued-client&state=expected")!
        let values = try ChatGPTSubscription.callbackParameters(callback, expectedRedirect: redirect,
                                                                expectedState: "expected", expectedClientID: nil)
        #expect(values["code"] == "auth-code" && values["client_id"] == "issued-client")
        let wrongState = URL(string: "http://127.0.0.1:54321/auth/callback?code=auth-code&client_id=issued-client&state=other")!
        #expect(throws: ChatGPTOAuthError.callback) {
            try ChatGPTSubscription.callbackParameters(wrongState, expectedRedirect: redirect,
                                                       expectedState: "expected", expectedClientID: nil)
        }
        let wrongPort = URL(string: "http://127.0.0.1:54322/auth/callback?code=auth-code&client_id=issued-client&state=expected")!
        #expect(throws: ChatGPTOAuthError.callback) {
            try ChatGPTSubscription.callbackParameters(wrongPort, expectedRedirect: redirect,
                                                       expectedState: "expected", expectedClientID: nil)
        }
    }

    @Test func credentialStoreWritesPrivateFileAndDoesNotUseDefaults() throws {
        let secret = "refresh-\(UUID().uuidString)"
        let account = ChatGPTAccount(clientID: "client", subject: "subject", email: nil, name: nil,
                                     idToken: nil, accessToken: "access-\(secret)", refreshToken: secret,
                                     expiresAt: Date().addingTimeInterval(3600),
                                     scopes: ["chatgpt.tokens.use.direct"])
        let state = ChatGPTCredentialState(hostID: "urn:uuid:host", accounts: [account], activeClientID: account.clientID)
        try ChatGPTCredentialStore.save(state)
        let file = folder.appendingPathComponent("chatgpt-subscription.json")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        let defaults = UserDefaults.standard.dictionaryRepresentation().values.map { String(describing: $0) }
        #expect(!defaults.contains(where: { $0.contains(secret) }))
        #expect(try ChatGPTCredentialStore.load().accounts.first?.refreshToken == secret)
    }

    @Test func accountRequiresDirectSubscriptionScope() {
        let base = ChatGPTAccount(clientID: "client", subject: "subject", email: nil, name: nil,
                                  idToken: nil, accessToken: "access", refreshToken: "refresh",
                                  expiresAt: Date().addingTimeInterval(3600), scopes: ["openid"])
        #expect(!base.authorized)
        var authorized = base
        authorized.scopes.append("chatgpt.tokens.use.direct")
        #expect(authorized.authorized)
    }

    @Test func refreshRotatesTokensAndPersistsTheNewPair() async throws {
        let account = ChatGPTAccount(clientID: "refresh-client", subject: "subject", email: nil, name: nil,
                                     idToken: nil, accessToken: "old-access", refreshToken: "old-refresh",
                                     expiresAt: Date().addingTimeInterval(-10),
                                     scopes: ["chatgpt.tokens.use.direct"])
        let other = ChatGPTAccount(clientID: account.clientID, subject: "other-subject", email: nil, name: nil,
                                   idToken: nil, accessToken: "other-access", refreshToken: "other-refresh",
                                   expiresAt: Date().addingTimeInterval(3600), scopes: ["chatgpt.tokens.use.direct"])
        try ChatGPTCredentialStore.save(ChatGPTCredentialState(hostID: "urn:uuid:host", accounts: [other, account],
                                                               activeClientID: account.clientID, activeSubject: account.subject))
        LingStub.reset(200, #"{"access_token":"new-access","refresh_token":"new-refresh","expires_in":3600,"scope":"openid chatgpt.tokens.use.direct"}"#)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LingStub.self]
        let subscription = ChatGPTSubscription()
        subscription.session = URLSession(configuration: configuration)
        #expect(try await subscription.accessToken() == "new-access")
        let refreshed = try ChatGPTCredentialStore.load().accounts
        let active = try #require(refreshed.first { $0.subject == account.subject })
        let untouched = try #require(refreshed.first { $0.subject == other.subject })
        #expect(active.refreshToken == "new-refresh" && active.accessToken == "new-access")
        #expect(untouched.refreshToken == "other-refresh" && untouched.accessToken == "other-access")
    }

    @Test func invalidGrantClearsTokensAndRequiresLoginAgain() async throws {
        let account = ChatGPTAccount(clientID: "expired-client", subject: "subject", email: nil, name: nil,
                                     idToken: nil, accessToken: "old-access", refreshToken: "expired-refresh",
                                     expiresAt: Date().addingTimeInterval(-10),
                                     scopes: ["chatgpt.tokens.use.direct"])
        try ChatGPTCredentialStore.save(ChatGPTCredentialState(hostID: "urn:uuid:host", accounts: [account],
                                                               activeClientID: account.clientID, activeSubject: account.subject))
        LingStub.reset(400, #"{"error":"invalid_grant"}"#)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LingStub.self]
        let subscription = ChatGPTSubscription()
        subscription.session = URLSession(configuration: configuration)
        await #expect(throws: ChatGPTOAuthError.reauthorize) { try await subscription.accessToken() }
        let expired = try #require(ChatGPTCredentialStore.load().accounts.first)
        #expect(expired.accessToken == nil && expired.refreshToken == nil && expired.expiresAt == nil)
    }

    @Test func accountsWithTheSameIssuedClientCanBeSelectedIndependently() throws {
        func account(_ subject: String) -> ChatGPTAccount {
            ChatGPTAccount(clientID: "same-issued-client", subject: subject, email: nil, name: subject,
                           idToken: nil, accessToken: "access-\(subject)", refreshToken: "refresh-\(subject)",
                           expiresAt: Date().addingTimeInterval(3600), scopes: ["chatgpt.tokens.use.direct"])
        }
        let first = account("subject-a"), second = account("subject-b")
        try ChatGPTCredentialStore.save(ChatGPTCredentialState(hostID: "urn:uuid:host", accounts: [first, second],
                                                               activeClientID: first.clientID, activeSubject: first.subject))
        let subscription = ChatGPTSubscription()
        #expect(subscription.accounts.map(\.id) == [first.subject, second.subject])
        #expect(subscription.activeAccount?.subject == first.subject)
        try subscription.select(second.subject)
        #expect(subscription.activeAccount?.subject == second.subject)
    }

    @Test func signOutKeepsAccountButClearsLocalTokensWhenOnlineRevocationFails() async throws {
        let account = ChatGPTAccount(clientID: "client", subject: "subject", email: nil, name: nil,
                                     idToken: "identity", accessToken: "access", refreshToken: "refresh",
                                     expiresAt: Date().addingTimeInterval(3600),
                                     scopes: ["chatgpt.tokens.use.direct"])
        try ChatGPTCredentialStore.save(ChatGPTCredentialState(hostID: "urn:uuid:host", accounts: [account],
                                                               activeClientID: account.clientID, activeSubject: account.subject))
        var requestCount = 0
        LingStub.reset(200, "")
        LingStub.respond = { _ in
            requestCount += 1
            return requestCount == 1
                ? (200, #"{"revocation_endpoint":"https://auth.openai.com/api/accounts/oauth/revoke"}"#)
                : (503, "{}")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LingStub.self]
        let subscription = ChatGPTSubscription()
        subscription.session = URLSession(configuration: configuration)
        let revoked = try await subscription.signOut(account.subject)
        let stored = try ChatGPTCredentialStore.load()
        let remaining = try #require(stored.accounts.first)
        #expect(!revoked && stored.accounts.count == 1)
        #expect(remaining.idToken == nil && remaining.accessToken == nil && remaining.refreshToken == nil)
    }

    @Test func responsesPayloadIsStreamingAndNeverStored() throws {
        let body = LingClient.responsesRequestBody(model: "gpt-test", instructions: "Translate this subtitle.", input: "Translate.")
        #expect(body["model"] as? String == "gpt-test")
        #expect(body["instructions"] as? String == "Translate this subtitle.")
        #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
        let input = try #require(body["input"] as? [[String: Any]])
        #expect(input.count == 1 && input[0]["role"] as? String == "user")
        #expect(input[0]["content"] as? String == "Translate.")
        #expect(body["messages"] == nil && body["max_output_tokens"] == nil && body["temperature"] == nil)
    }

    @Test func responseStreamParserWaitsForCompletedEvent() throws {
        var parser = ChatGPTStreamParser()
        try parser.consume("event: response.output_text.delta")
        try parser.consume("data: {\"type\":\"response.output_text.delta\",\"delta\":\"Hello \"}")
        try parser.consume("")
        try parser.consume("event: response.output_text.delta")
        try parser.consume("data: {\"type\":\"response.output_text.delta\",\"delta\":\"world.\"}")
        try parser.consume("")
        try parser.consume("event: response.completed")
        try parser.consume("data: {\"type\":\"response.completed\",\"response\":{\"output\":[]}}")
        try parser.consume("")
        #expect(try parser.finish() == "Hello world.")

        var incomplete = ChatGPTStreamParser()
        try incomplete.consume("event: response.output_text.delta")
        try incomplete.consume("data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}")
        try incomplete.consume("")
        #expect(throws: ChatGPTStreamParser.ParseError.notCompleted) { try incomplete.finish() }
    }

    @Test func responseStreamFailureSurfacesServerCode() {
        var parser = ChatGPTStreamParser()
        #expect(throws: ChatGPTStreamParser.ParseError.failed("subscription_sharing_usage_limit_exceeded")) {
            try parser.consume("event: response.failed")
            try parser.consume("data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"code\":\"subscription_sharing_usage_limit_exceeded\"}}}")
            try parser.consume("")
        }
    }

    @Test func omlxOnlyUsesGoogleForDraftTranslations() async {
        let ling = omlxClient()
        ling.simulate = .rateLimited
        let translator = TranslationService(ling: ling)
        var googleCalls = 0
        translator.googleTranslate = { _, _, _ in googleCalls += 1; return "Draft translation" }
        translator.appleTranslate = { _, _, _ in nil }

        for kind in [TranslationService.Kind.sentence, .file, .speak] {
            let result = await translator.translate("Halo.", source: "id", target: "en", kind: kind)
            #expect(result == nil)
        }
        #expect(googleCalls == 0)
        _ = await translator.translate("Halo.", source: "id", target: "en", kind: .draft)
        #expect(googleCalls == 1)
    }

    @Test func chatGPTQuotaFailureDoesNotSendTextToGoogle() async throws {
        let ling = try chatGPTClient()
        ling.simulate = .rateLimited
        let translator = TranslationService(ling: ling)
        var googleCalls = 0
        translator.googleTranslate = { _, _, _ in googleCalls += 1; return "This must not be used." }
        translator.appleTranslate = { _, _, _ in nil }
        _ = await translator.translate("Halo.", source: "id", target: "en-US", kind: .sentence)
        #expect(googleCalls == 0)
    }

    @Test func speakTranslationStreamsFromSelectedChatGPTWithoutLingKey() async throws {
        let ling = try chatGPTClient()
        #expect(AIKey.read("ling") == nil)
        let events = [
            #"event: response.output_text.delta"#,
            #"data: {"type":"response.output_text.delta","delta":"Hel"}"#,
            "",
            #"event: response.output_text.delta"#,
            #"data: {"type":"response.output_text.delta","delta":"lo."}"#,
            "",
            #"event: response.completed"#,
            #"data: {"type":"response.completed","response":{"output":[]}}"#,
            "", "",
        ]
        LingStub.reset(200, events.joined(separator: "\r\n"))
        let translator = TranslationService(ling: ling)
        translator.googleTranslate = { _, _, _ in Issue.record("Unexpected Google fallback"); return "" }
        translator.appleTranslate = { _, _, _ in Issue.record("Unexpected Apple fallback"); return nil }
        let trace = TranslateTrace()

        #expect(await translator.translate("Halo.", source: "id", target: "en", kind: .speak, trace: trace) == "Hello.")
        #expect(trace.via == "chatgptSubscription")
        #expect(LingStub.sent.count == 1)
        #expect(LingStub.sent.first?.host == "api.openai.com")
        #expect(LingStub.sent.first?.path == "/v1/responses")
        #expect(LingStub.sent.first?.auth == "Bearer test-access-token")
    }

    @Test func signedOutChatGPTDoesNotFallBackToLingOrGoogle() async {
        let ling = client()
        ling.config = { AIConfig(provider: .chatgptSubscription, base: AIProvider.chatgptSubscription.base, textModel: "gpt-test") }
        LingStub.reset(200, "")
        let translator = TranslationService(ling: ling)
        translator.googleTranslate = { _, _, _ in Issue.record("Unexpected Google fallback"); return "" }
        translator.appleTranslate = { _, _, _ in nil }
        let trace = TranslateTrace()

        #expect(await translator.translate("Halo.", source: "id", target: "en", kind: .speak, trace: trace) == nil)
        #expect(trace.fallbacks == ["chatgptSubscription:signInRequired", "apple:unavailable"])
        #expect(LingStub.sent.isEmpty)
    }

    @Test func importedTranslationUsesTextModelAndNotesUseSeparateCredential() async throws {
        let ling = client()
        let textBase = URL(string: "https://text.example/v1/")!
        let notesBase = URL(string: "https://notes.example/v1/")!
        ling.config = { AIConfig(provider: .custom, base: textBase, textModel: "text-model", notesModel: "notes-model",
                                 notesBase: notesBase, notesOwnService: true) }
        #expect(AIKey.save("notes-test-key", LingClient.notesKeyName))
        #expect(!ling.hasKey && ling.hasNotesKey && ling.notesUsable)
        LingStub.reset(200, LingStub.chatReply("Hello."))
        _ = try await ling.chat(content: "Test notes.", instruction: "Summarize.", priority: .notes)
        #expect(AIKey.save("text-test-key", "custom"))
        let translator = TranslationService(ling: ling)
        #expect(await translator.translate("Halo.", source: "id", target: "en", kind: .file) == "Hello.")
        #expect(LingStub.sent.map(\.host) == ["notes.example", "text.example"])
        #expect(LingStub.sent.map(\.auth) == ["Bearer notes-test-key", "Bearer text-test-key"])
        #expect(LingStub.seen.compactMap { $0.body["model"] as? String } == ["notes-model", "text-model"])
    }
}
