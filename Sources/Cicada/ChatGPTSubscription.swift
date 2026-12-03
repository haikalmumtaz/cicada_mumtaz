import AppKit
import CryptoKit
import Darwin
import Foundation
import Network
import Security

struct ChatGPTAccount: Codable, Equatable, Identifiable {
    var clientID: String
    var subject: String
    var email: String?
    var name: String?
    var idToken: String?
    var accessToken: String?
    var refreshToken: String?
    var expiresAt: Date?
    var scopes: [String]

    var id: String { subject }
    var authorized: Bool { scopes.contains("chatgpt.tokens.use.direct") && accessToken != nil }
    var label: String { email ?? name ?? L("ChatGPT 账户") }
}

struct ChatGPTCredentialState: Codable {
    var hostID: String
    var accounts: [ChatGPTAccount]
    var activeClientID: String?
    var activeSubject: String? = nil

    static func fresh() -> ChatGPTCredentialState {
        ChatGPTCredentialState(hostID: "urn:uuid:\(UUID().uuidString.lowercased())", accounts: [],
                               activeClientID: nil, activeSubject: nil)
    }
}

enum ChatGPTCredentialStore {
    static var folderOverride: URL?

    private static var folder: URL {
        folderOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(DevBuild.supportFolder)
    }
    private static var file: URL { folder.appendingPathComponent("chatgpt-subscription.json") }

    static func load() throws -> ChatGPTCredentialState {
        guard FileManager.default.fileExists(atPath: file.path) else {
            let state = ChatGPTCredentialState.fresh()
            try save(state)
            return state
        }
        do {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            throw ChatGPTOAuthError.storage
        }
        let data = try Data(contentsOf: file)
        return try JSONDecoder().decode(ChatGPTCredentialState.self, from: data)
    }

    static func save(_ state: ChatGPTCredentialState) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let data = try JSONEncoder().encode(state)
        let temporary = folder.appendingPathComponent(".chatgpt-\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temporary.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw ChatGPTOAuthError.storage
        }
        do {
            try data.write(to: temporary)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
            let moved = temporary.path.withCString { source in
                file.path.withCString { destination in rename(source, destination) == 0 }
            }
            guard moved else { throw ChatGPTOAuthError.storage }
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
        } catch {
            try? fm.removeItem(at: temporary)
            throw error
        }
    }
}

enum ChatGPTOAuthError: Error, Equatable, LocalizedError {
    case cancelled
    case callback
    case timeout
    case permission
    case reauthorize
    case storage
    case network
    case http(Int, String?)
    case invalidResponse
    case identity
    case accountMismatch
    case server(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: L("登录已取消")
        case .callback: L("无法验证 ChatGPT 登录回调")
        case .timeout: L("ChatGPT 登录超时，请重试")
        case .permission: L("这个 ChatGPT 账户尚未授权 Cicada 使用订阅额度")
        case .reauthorize: L("ChatGPT 登录已过期，请重新登录")
        case .storage: L("无法安全保存 ChatGPT 登录信息")
        case .network: L("暂时无法连接 ChatGPT 登录服务")
        case .http(let code, let detail): detail.map { L("ChatGPT 请求失败（HTTP \(code)）：\($0)") } ?? L("ChatGPT 请求失败（HTTP \(code)）")
        case .invalidResponse: L("ChatGPT 返回了无法识别的登录结果")
        case .identity: L("无法验证 ChatGPT 账户身份")
        case .accountMismatch: L("登录的 ChatGPT 账户和所选账户不一致")
        case .server(let code): L("ChatGPT：\(code)")
        }
    }
}

private struct ChatGPTTokenResponse {
    let accessToken: String
    let refreshToken: String?
    let idToken: String?
    let expiresIn: TimeInterval
    let scopes: [String]?
}

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class ChatGPTSubscription {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    private static let authorizeURL = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    private static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    private static let discoveryURL = URL(string: "https://auth.openai.com/.well-known/openid-configuration")!
    private static let jwksURL = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    private static let requestedScopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    private static let dynamicClientID = "dynamic_agent_client"

    var session: URLSession = URLSession(configuration: .ephemeral, delegate: NoRedirectDelegate(), delegateQueue: nil)
    private var refreshTasks: [String: (id: UUID, task: Task<ChatGPTAccount, Error>)] = [:]
    private var signingOutSubjects: Set<String> = []

    var accounts: [ChatGPTAccount] { (try? ChatGPTCredentialStore.load().accounts) ?? [] }
    var activeAccount: ChatGPTAccount? {
        guard let state = try? ChatGPTCredentialStore.load() else { return nil }
        if let subject = state.activeSubject {
            return state.accounts.first { $0.subject == subject }
        }
        guard let clientID = state.activeClientID else { return nil }
        return state.accounts.first { $0.clientID == clientID }
    }
    var activeAccessToken: String? { activeAccount?.authorized == true ? activeAccount?.accessToken : nil }

    func select(_ accountID: String) throws {
        var state = try ChatGPTCredentialStore.load()
        guard let account = state.accounts.first(where: { $0.subject == accountID })
                ?? state.accounts.first(where: { $0.clientID == accountID }) else {
            throw ChatGPTOAuthError.invalidResponse
        }
        state.activeSubject = account.subject
        state.activeClientID = account.clientID
        try ChatGPTCredentialStore.save(state)
    }

    func signIn(accountID: String? = nil, requestConsent: Bool = false) async throws {
        let state = try ChatGPTCredentialStore.load()
        let saved = accountID.flatMap { id in
            state.accounts.first { $0.subject == id } ?? state.accounts.first { $0.clientID == id }
        }
        let transaction = try OAuthTransaction.make()
        let callbackServer = try LoopbackOAuthCallbackServer()
        let redirect = try await callbackServer.start()
        defer { callbackServer.stop() }

        let clientID = saved?.clientID ?? Self.dynamicClientID
        let authorization = Self.authorizationURL(clientID: clientID, isNew: saved == nil,
                                                   hostID: state.hostID, redirect: redirect,
                                                   transaction: transaction, account: saved,
                                                   requestConsent: requestConsent)
        let callbackTask = Task { try await callbackServer.waitForCallback(state: transaction.state) }
        guard NSWorkspace.shared.open(authorization) else { throw ChatGPTOAuthError.network }
        let callback = try await callbackTask.value
        let parameters = try Self.callbackParameters(callback, expectedRedirect: redirect,
                                                     expectedState: transaction.state,
                                                     expectedClientID: saved?.clientID)
        guard let code = parameters["code"], !code.isEmpty,
              let callbackClientID = parameters["client_id"], !callbackClientID.isEmpty,
              callbackClientID != Self.dynamicClientID else { throw ChatGPTOAuthError.invalidResponse }

        let tokens = try await exchangeCode(code, clientID: callbackClientID,
                                            verifier: transaction.verifier, redirect: redirect)
        guard let idToken = tokens.idToken,
              let refreshToken = tokens.refreshToken, !refreshToken.isEmpty else {
            throw ChatGPTOAuthError.invalidResponse
        }
        let identity = try await verifyIdentity(idToken, clientID: callbackClientID, nonce: transaction.nonce)
        if let saved, saved.subject != identity.subject { throw ChatGPTOAuthError.accountMismatch }
        let account = ChatGPTAccount(clientID: callbackClientID, subject: identity.subject,
                                     email: identity.email, name: identity.name, idToken: idToken,
                                     accessToken: tokens.accessToken, refreshToken: refreshToken,
                                     expiresAt: Date().addingTimeInterval(tokens.expiresIn),
                                     scopes: tokens.scopes ?? [])
        var updated = try ChatGPTCredentialStore.load()
        if let index = updated.accounts.firstIndex(where: { $0.subject == identity.subject }) {
            updated.accounts[index] = account
        } else {
            updated.accounts.append(account)
        }
        updated.activeSubject = identity.subject
        updated.activeClientID = callbackClientID
        try ChatGPTCredentialStore.save(updated)
    }

    func accessToken() async throws -> String {
        guard let account = activeAccount else { throw ChatGPTOAuthError.reauthorize }
        guard account.scopes.contains("chatgpt.tokens.use.direct") else { throw ChatGPTOAuthError.permission }
        guard !signingOutSubjects.contains(account.subject) else { throw ChatGPTOAuthError.reauthorize }
        if let token = account.accessToken, let expiry = account.expiresAt,
           expiry.timeIntervalSinceNow > 60 { return token }
        if let entry = refreshTasks[account.subject] {
            let refreshed = try await entry.task.value
            guard let token = refreshed.accessToken else { throw ChatGPTOAuthError.invalidResponse }
            return token
        }
        let refreshID = UUID()
        let task = Task { try await self.refresh(account) }
        refreshTasks[account.subject] = (refreshID, task)
        do {
            let refreshed = try await task.value
            if refreshTasks[account.subject]?.id == refreshID { refreshTasks[account.subject] = nil }
            guard let token = refreshed.accessToken else { throw ChatGPTOAuthError.invalidResponse }
            return token
        } catch {
            if refreshTasks[account.subject]?.id == refreshID { refreshTasks[account.subject] = nil }
            throw error
        }
    }

    func signOut(_ accountID: String) async throws -> Bool {
        var state: ChatGPTCredentialState
        do { state = try ChatGPTCredentialStore.load() }
        catch { throw ChatGPTOAuthError.storage }
        guard let initial = state.accounts.first(where: { $0.subject == accountID })
                ?? state.accounts.first(where: { $0.clientID == accountID }) else { return true }
        let subject = initial.subject
        signingOutSubjects.insert(subject)
        defer { signingOutSubjects.remove(subject) }
        if let entry = refreshTasks[subject] {
            entry.task.cancel()
            _ = try? await entry.task.value
            if refreshTasks[subject]?.id == entry.id { refreshTasks[subject] = nil }
        }
        do { state = try ChatGPTCredentialStore.load() }
        catch { throw ChatGPTOAuthError.storage }
        guard let account = state.accounts.first(where: { $0.subject == subject }) else { return true }
        let revoked: Bool
        if let refreshToken = account.refreshToken {
            revoked = (try? await revoke(refreshToken, clientID: account.clientID)) == true
        } else {
            revoked = account.accessToken == nil
        }
        do { state = try ChatGPTCredentialStore.load() }
        catch { throw ChatGPTOAuthError.storage }
        guard let index = state.accounts.firstIndex(where: { $0.subject == subject }),
              state.accounts[index].refreshToken == account.refreshToken,
              state.accounts[index].accessToken == account.accessToken else { return revoked }
        state.accounts[index].idToken = nil
        state.accounts[index].accessToken = nil
        state.accounts[index].refreshToken = nil
        state.accounts[index].expiresAt = nil
        state.accounts[index].scopes = []
        if state.activeSubject == subject,
           let other = state.accounts.first(where: { $0.subject != subject && $0.authorized }) {
            state.activeSubject = other.subject
            state.activeClientID = other.clientID
        }
        do { try ChatGPTCredentialStore.save(state) }
        catch { throw ChatGPTOAuthError.storage }
        return revoked
    }

    static func models(fromCatalog data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["models"] as? [[String: Any]] else { return [] }
        return list.compactMap { model in
            guard model["visibility"] as? String == "list",
                  let slug = model["slug"] as? String, !slug.isEmpty else { return nil }
            return slug
        }
    }

    static func authorizationURL(clientID: String, isNew: Bool, hostID: String, redirect: URL,
                                 transaction: OAuthTransaction, account: ChatGPTAccount?,
                                 requestConsent: Bool = false) -> URL {
        var components = URLComponents(url: authorizeURL, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirect.absoluteString),
            URLQueryItem(name: "scope", value: requestedScopes),
            URLQueryItem(name: "resource", value: resource),
            URLQueryItem(name: "state", value: transaction.state),
            URLQueryItem(name: "nonce", value: transaction.nonce),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: transaction.challenge),
            URLQueryItem(name: "ext_agent_host_id", value: hostID),
        ]
        if isNew { items.append(URLQueryItem(name: "agent_name_hint", value: "Cicada")) }
        if let idToken = account?.idToken { items.append(URLQueryItem(name: "id_token_hint", value: idToken)) }
        if let email = account?.email { items.append(URLQueryItem(name: "login_hint", value: email)) }
        if requestConsent { items.append(URLQueryItem(name: "prompt", value: "consent")) }
        components.queryItems = items
        return components.url!
    }

    static func callbackParameters(_ callback: URL, expectedRedirect: URL, expectedState: String,
                                   expectedClientID: String?) throws -> [String: String] {
        guard callback.scheme == expectedRedirect.scheme, callback.host == expectedRedirect.host,
              callback.port == expectedRedirect.port, callback.path == expectedRedirect.path,
              callback.user == nil, callback.password == nil, callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems else {
            throw ChatGPTOAuthError.callback
        }
        var values: [String: String] = [:]
        for item in items {
            guard values[item.name] == nil, let value = item.value else { throw ChatGPTOAuthError.callback }
            values[item.name] = value
        }
        guard let state = values["state"], Self.constantTimeEqual(state, expectedState) else {
            throw ChatGPTOAuthError.callback
        }
        if let error = values["error"] {
            throw error == "access_denied" ? ChatGPTOAuthError.cancelled : ChatGPTOAuthError.server(error)
        }
        if let expectedClientID, let returned = values["client_id"], returned != expectedClientID {
            throw ChatGPTOAuthError.callback
        }
        if expectedClientID != nil, values["client_id"] == nil { values["client_id"] = expectedClientID }
        guard values["code"]?.isEmpty == false else { throw ChatGPTOAuthError.callback }
        return values
    }

    private func refresh(_ account: ChatGPTAccount) async throws -> ChatGPTAccount {
        guard let refreshToken = account.refreshToken else { throw ChatGPTOAuthError.reauthorize }
        let data: Data
        do {
            data = try await postForm(Self.tokenURL, values: [
                "grant_type": "refresh_token", "client_id": account.clientID,
                "refresh_token": refreshToken, "resource": Self.resource,
            ])
        } catch ChatGPTOAuthError.http(_, let code) where Self.invalidRefreshCodes.contains(code ?? "") {
            try clearTokens(account.subject)
            throw ChatGPTOAuthError.reauthorize
        }
        let response = try Self.parseTokenResponse(data)
        let scopes = response.scopes ?? account.scopes
        guard let rotated = response.refreshToken, !rotated.isEmpty else { throw ChatGPTOAuthError.invalidResponse }
        var state = try ChatGPTCredentialStore.load()
        guard let index = state.accounts.firstIndex(where: { $0.subject == account.subject }) else {
            throw ChatGPTOAuthError.reauthorize
        }
        state.accounts[index].accessToken = response.accessToken
        state.accounts[index].refreshToken = rotated
        state.accounts[index].expiresAt = Date().addingTimeInterval(response.expiresIn)
        state.accounts[index].scopes = scopes
        try ChatGPTCredentialStore.save(state)
        guard scopes.contains("chatgpt.tokens.use.direct") else { throw ChatGPTOAuthError.permission }
        return state.accounts[index]
    }

    private static let invalidRefreshCodes: Set<String> = [
        "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
        "refresh_token_invalidated", "refresh_token_reused",
    ]

    private func clearTokens(_ subject: String) throws {
        var state = try ChatGPTCredentialStore.load()
        guard let index = state.accounts.firstIndex(where: { $0.subject == subject }) else { return }
        state.accounts[index].accessToken = nil
        state.accounts[index].refreshToken = nil
        state.accounts[index].expiresAt = nil
        do { try ChatGPTCredentialStore.save(state) }
        catch { throw ChatGPTOAuthError.storage }
    }

    private func exchangeCode(_ code: String, clientID: String, verifier: String, redirect: URL) async throws -> ChatGPTTokenResponse {
        let data = try await postForm(Self.tokenURL, values: [
            "grant_type": "authorization_code", "client_id": clientID,
            "code": code, "code_verifier": verifier,
            "redirect_uri": redirect.absoluteString, "resource": Self.resource,
        ])
        return try Self.parseTokenResponse(data)
    }

    private func postForm(_ url: URL, values: [String: String]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var components = URLComponents()
        components.queryItems = values.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        return try await responseData(for: request)
    }

    private func responseData(for request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw ChatGPTOAuthError.network }
        guard let http = response as? HTTPURLResponse, http.url?.host == request.url?.host else {
            throw ChatGPTOAuthError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ChatGPTOAuthError.http(http.statusCode, Self.errorCode(data))
        }
        return data
    }

    private func revoke(_ refreshToken: String, clientID: String) async throws -> Bool {
        var discoveryRequest = URLRequest(url: Self.discoveryURL)
        discoveryRequest.timeoutInterval = 10
        let discoveryData = try await responseData(for: discoveryRequest)
        guard let root = try? JSONSerialization.jsonObject(with: discoveryData) as? [String: Any],
              let raw = root["revocation_endpoint"] as? String, let endpoint = URL(string: raw),
              endpoint.scheme == "https", endpoint.host == Self.discoveryURL.host else {
            throw ChatGPTOAuthError.invalidResponse
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "token", value: refreshToken),
                                 URLQueryItem(name: "token_type_hint", value: "refresh_token"),
                                 URLQueryItem(name: "client_id", value: clientID)]
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)
        _ = try await responseData(for: request)
        return true
    }

    private func verifyIdentity(_ token: String, clientID: String, nonce: String) async throws -> (subject: String, email: String?, name: String?) {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count < 4096, parts[1].count < 32768,
              let headerData = Self.base64URLData(String(parts[0])),
              let claimsData = Self.base64URLData(String(parts[1])),
              let signature = Self.base64URLData(String(parts[2])),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              header["alg"] as? String == "RS256",
              let kid = header["kid"] as? String, !kid.isEmpty,
              let claims = try? JSONSerialization.jsonObject(with: claimsData) as? [String: Any] else {
            throw ChatGPTOAuthError.identity
        }
        let jwksData = try await responseData(for: URLRequest(url: Self.jwksURL))
        guard let root = try? JSONSerialization.jsonObject(with: jwksData) as? [String: Any],
              let keys = root["keys"] as? [[String: Any]],
              let jwk = keys.first(where: { $0["kid"] as? String == kid }),
              jwk["kty"] as? String == "RSA",
              (jwk["alg"] as? String == nil || jwk["alg"] as? String == "RS256"),
              (jwk["use"] as? String == nil || jwk["use"] as? String == "sig"),
              (jwk["key_ops"] as? [String] == nil || (jwk["key_ops"] as? [String])?.contains("verify") == true),
              let modulus = (jwk["n"] as? String).flatMap(Self.base64URLData),
              let exponent = (jwk["e"] as? String).flatMap(Self.base64URLData),
              Self.bitLength(modulus) >= 2048,
              let publicKey = Self.rsaPublicKey(modulus: modulus, exponent: exponent) else {
            throw ChatGPTOAuthError.identity
        }
        let signingInput = Data("\(parts[0]).\(parts[1])".utf8)
        guard SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    signingInput as CFData, signature as CFData, nil),
              claims["iss"] as? String == Self.issuer,
              Self.audience(claims["aud"], authorizedParty: claims["azp"] as? String, clientID: clientID),
              let expiry = Self.number(claims["exp"]), expiry > Date().timeIntervalSince1970 - 5,
              let issued = Self.number(claims["iat"]), issued <= Date().timeIntervalSince1970 + 5,
              (claims["nbf"].flatMap(Self.number).map { $0 <= Date().timeIntervalSince1970 + 5 } ?? true),
              let subject = claims["sub"] as? String, !subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let tokenNonce = claims["nonce"] as? String, Self.constantTimeEqual(tokenNonce, nonce) else {
            throw ChatGPTOAuthError.identity
        }
        return (subject, claims["email"] as? String, claims["name"] as? String)
    }

    private static func parseTokenResponse(_ data: Data) throws -> ChatGPTTokenResponse {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = root["access_token"] as? String, !access.isEmpty,
              let expiry = number(root["expires_in"]), expiry > 0 else { throw ChatGPTOAuthError.invalidResponse }
        let scopes = (root["scope"] as? String)?.split(whereSeparator: \.isWhitespace).map(String.init)
        return ChatGPTTokenResponse(accessToken: access, refreshToken: root["refresh_token"] as? String,
                                    idToken: root["id_token"] as? String, expiresIn: expiry, scopes: scopes)
    }

    private static func errorCode(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = root["error"] as? String { return error }
        if let nested = root["error"] as? [String: Any], let code = nested["code"] as? String { return code }
        return nil
    }

    private static func audience(_ value: Any?, authorizedParty: String?, clientID: String) -> Bool {
        if let single = value as? String { return single == clientID && (authorizedParty == nil || authorizedParty == clientID) }
        if let list = value as? [String] {
            return list.contains(clientID) && (list.count == 1 ? (authorizedParty == nil || authorizedParty == clientID) : authorizedParty == clientID)
        }
        return false
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }

    private static func base64URLData(_ raw: String) -> Data? {
        var value = raw.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        return Data(base64Encoded: value)
    }

    private static func bitLength(_ data: Data) -> Int {
        guard let first = data.first else { return 0 }
        return (data.count - 1) * 8 + (8 - first.leadingZeroBitCount)
    }

    private static func rsaPublicKey(modulus: Data, exponent: Data) -> SecKey? {
        let der = sequence(integer(modulus) + integer(exponent))
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                         kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
                                         kSecAttrKeySizeInBits as String: bitLength(modulus)]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }

    private static func integer(_ data: Data) -> Data {
        var bytes = Array(data.drop(while: { $0 == 0 }))
        if bytes.first.map({ $0 & 0x80 != 0 }) == true { bytes.insert(0, at: 0) }
        return tlv(0x02, Data(bytes))
    }

    private static func sequence(_ data: Data) -> Data { tlv(0x30, data) }

    private static func tlv(_ tag: UInt8, _ data: Data) -> Data {
        var result = Data([tag])
        if data.count < 128 {
            result.append(UInt8(data.count))
        } else {
            var length = data.count
            var encoded: [UInt8] = []
            while length > 0 { encoded.insert(UInt8(length & 0xff), at: 0); length >>= 8 }
            result.append(0x80 | UInt8(encoded.count))
            result.append(contentsOf: encoded)
        }
        result.append(data)
        return result
    }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Data(lhs.utf8), b = Data(rhs.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

struct OAuthTransaction {
    let state: String
    let nonce: String
    let verifier: String
    let challenge: String

    static func make() throws -> OAuthTransaction {
        func random() throws -> String {
            var bytes = Data(count: 32)
            let status = bytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
            guard status == errSecSuccess else { throw ChatGPTOAuthError.network }
            return bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let verifier = try random()
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = Data(digest).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return OAuthTransaction(state: try random(), nonce: try random(), verifier: verifier, challenge: challenge)
    }
}

@MainActor
private final class LoopbackOAuthCallbackServer {
    private var listener: NWListener?
    private var portContinuation: CheckedContinuation<URL, Error>?
    private var callbackContinuation: CheckedContinuation<URL, Error>?
    private var callbackResult: Result<URL, Error>?
    private var expectedRedirect: URL?
    private var expectedState: String?
    private var timeoutTask: Task<Void, Never>?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> URL {
        guard let listener else { throw ChatGPTOAuthError.network }
        return try await withCheckedThrowingContinuation { continuation in
            portContinuation = continuation
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in self?.listenerChanged(state) }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.start(queue: DispatchQueue(label: "cicada.chatgpt.oauth-loopback"))
        }
    }

    func waitForCallback(state: String) async throws -> URL {
        expectedState = state
        if let callbackResult { return try callbackResult.get() }
        return try await withCheckedThrowingContinuation { continuation in
            callbackContinuation = continuation
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(600))
                guard !Task.isCancelled else { return }
                self?.finish(.failure(ChatGPTOAuthError.timeout))
            }
        }
    }

    func stop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        listener?.cancel()
        listener = nil
        if let continuation = portContinuation {
            portContinuation = nil
            continuation.resume(throwing: ChatGPTOAuthError.cancelled)
        }
        if let continuation = callbackContinuation {
            callbackContinuation = nil
            continuation.resume(throwing: ChatGPTOAuthError.cancelled)
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let port = listener?.port, let url = URL(string: "http://127.0.0.1:\(port.rawValue)/auth/callback") else {
                finishPort(.failure(ChatGPTOAuthError.network)); return
            }
            expectedRedirect = url
            finishPort(.success(url))
        case .failed:
            finishPort(.failure(ChatGPTOAuthError.network))
            finish(.failure(ChatGPTOAuthError.network))
        case .cancelled:
            break
        default:
            break
        }
    }

    private func finishPort(_ result: Result<URL, Error>) {
        guard let continuation = portContinuation else { return }
        portContinuation = nil
        continuation.resume(with: result)
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue.global(qos: .userInitiated))
        read(connection, accumulated: Data())
    }

    private func read(_ connection: NWConnection, accumulated: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            let received = accumulated + (data ?? Data())
            if error != nil || (complete && !received.contains(Data("\r\n\r\n".utf8))) {
                connection.cancel()
                return
            }
            guard received.range(of: Data("\r\n\r\n".utf8)) != nil else {
                Task { @MainActor in self?.read(connection, accumulated: received) }
                return
            }
            Task { @MainActor in self?.process(received, connection: connection) }
        }
    }

    private func process(_ data: Data, connection: NWConnection) {
        let request = String(decoding: data, as: UTF8.self)
        let firstLine = request.components(separatedBy: "\r\n").first ?? ""
        let fields = firstLine.split(separator: " ")
        guard fields.count == 3, fields[0] == "GET", let expectedRedirect,
              let callback = URL(string: "http://127.0.0.1:\(expectedRedirect.port ?? 0)\(fields[1])"),
              callback.path == expectedRedirect.path, callback.host == expectedRedirect.host,
              callback.port == expectedRedirect.port, callback.user == nil, callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems else {
            respond(connection, status: 400, message: "Invalid sign-in callback.")
            return
        }
        var states: [String] = []
        var names: Set<String> = []
        for item in items {
            guard names.insert(item.name).inserted, let value = item.value else {
                respond(connection, status: 400, message: "Invalid sign-in callback.")
                return
            }
            if item.name == "state" { states.append(value) }
        }
        guard let state = states.first, let expectedState, Self.secureEqual(state, expectedState) else {
            respond(connection, status: 400, message: "This sign-in callback could not be verified.")
            return
        }
        respond(connection, status: 200, message: "Sign-in complete. You can return to Cicada.")
        finish(.success(callback))
    }

    private func respond(_ connection: NWConnection, status: Int, message: String) {
        let body = "<!doctype html><meta charset=\"utf-8\"><title>Cicada</title><p>\(message)</p>"
        let bytes = Data(body.utf8)
        let header = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Bad Request")\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: \(bytes.count)\r\n\r\n"
        connection.send(content: Data(header.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func finish(_ result: Result<URL, Error>) {
        guard callbackResult == nil else { return }
        callbackResult = result
        timeoutTask?.cancel()
        timeoutTask = nil
        listener?.cancel()
        listener = nil
        if let continuation = callbackContinuation {
            callbackContinuation = nil
            continuation.resume(with: result)
        }
    }

    private static func secureEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Data(lhs.utf8), b = Data(rhs.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
