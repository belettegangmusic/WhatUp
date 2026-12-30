
import Foundation
import Combine
import UIKit
import PhotosUI
import UserNotifications

struct AuthSession: Codable {
    let accessToken: String
    let refreshToken: String?
    let user: AuthUser
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case user
    }
}

struct AuthUser: Codable, Identifiable {
    let id: String
    let email: String?
}

struct ProfileDTO: Codable, Identifiable {
    let id: String
    let displayName: String
    let username: String
    let avatarURL: String?
    enum CodingKeys: String, CodingKey {
        case id, displayName = "display_name", username
        case avatarURL = "avatar_url"
    }
}

struct ConversationDTO: Codable, Identifiable {
    let id: String
    let title: String
    let avatar: String
    let memberCount: Int
    let lastMessage: String?
    let lastMessageAt: String?
    let unread: Bool
    let isGroup: Bool
    let avatarURL: String?
    let isAdmin: Bool?
    enum CodingKeys: String, CodingKey {
        case id, title, avatar
        case memberCount = "member_count"
        case lastMessage = "last_message"
        case lastMessageAt = "last_message_at"
        case unread
        case isGroup = "is_group"
        case avatarURL = "avatar_url"
        case isAdmin = "is_admin"
    }
}

struct MemberDTO: Codable, Identifiable {
    let id: String
    let displayName: String
    let username: String
    let avatarURL: String?
    let isAdmin: Bool
    enum CodingKeys: String, CodingKey {
        case id, displayName = "display_name", username
        case avatarURL = "avatar_url"
        case isAdmin = "is_admin"
    }
}

struct MessageDTO: Codable, Identifiable {
    let id: String
    let conversationID: String
    let senderID: String
    let senderName: String
    let body: String
    let createdAt: String
    let isMine: Bool
    let kind: String
    let attachmentURL: String?
    let latitude: Double?
    let longitude: Double?
    enum CodingKeys: String, CodingKey {
        case id
        case conversationID = "conversation_id"
        case senderID = "sender_id"
        case senderName = "sender_name"
        case body
        case createdAt = "created_at"
        case isMine = "is_mine"
        case kind
        case attachmentURL = "attachment_url"
        case latitude, longitude
    }
}

struct ContactDTO: Codable, Identifiable {
    let id: String
    let displayName: String
    let username: String
    let avatarURL: String?
    enum CodingKeys: String, CodingKey {
        case id, displayName = "display_name", username
        case avatarURL = "avatar_url"
    }
}

private struct IDRow: Decodable { let id: String }

enum APIError: LocalizedError {
    case notConfigured
    case server(String)
    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "WhatUp n'est pas encore connecté à Supabase. Renseigne SupabaseConfig.swift."
        case .server(let message):
            return message
        }
    }
}

@MainActor
final class SupabaseClient: ObservableObject {
    static let shared = SupabaseClient()

    @Published private(set) var session: AuthSession?
    @Published private(set) var currentUser: AuthUser?
    @Published private(set) var profile: ProfileDTO?

    private let sessionKey = "whatup.supabase.session"

    private init() { restoreSession() }

    var isConfigured: Bool {
        !SupabaseConfig.url.contains("YOUR-PROJECT")
        && !SupabaseConfig.anonKey.contains("YOUR_SUPABASE")
    }

    private func restoreSession() {
        guard
            let data = UserDefaults.standard.data(forKey: sessionKey),
            let saved = try? JSONDecoder().decode(AuthSession.self, from: data)
        else { return }
        session = saved
        currentUser = saved.user
    }

    private func save(_ value: AuthSession) {
        session = value
        currentUser = value.user
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: sessionKey)
        }
    }

    private var refreshTask: Task<Void, Error>?

    func refreshIfNeeded() async throws {
        guard let current = session, let refresh = current.refreshToken,
              Self.expiresSoon(current.accessToken) else { return }
        if let refreshTask { return try await refreshTask.value }
        let task = Task { @MainActor in
            let data = try await self.request(path: "/auth/v1/token?grant_type=refresh_token", method: "POST",
                                              body: ["refresh_token": refresh], authenticated: false)
            let renewed = try JSONDecoder().decode(AuthSession.self, from: data)
            // Ne pas reconnecter un utilisateur qui s'est déconnecté entre-temps.
            if self.session?.refreshToken == refresh { self.save(renewed) }
        }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    private static func expiresSoon(_ jwt: String) -> Bool {
        let parts = jwt.split(separator: ".")
        guard parts.count == 3 else { return false }
        var b64 = parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let data = Data(base64Encoded: b64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let exp = json["exp"] as? Double else { return false }
        return Date().timeIntervalSince1970 > exp - 60
    }

    func signOut() {
        session = nil
        currentUser = nil
        profile = nil
        UserDefaults.standard.removeObject(forKey: sessionKey)
    }

    func signUp(email: String, password: String, displayName: String) async throws {
        let body: [String: Any] = [
            "email": email,
            "password": password,
            "data": ["display_name": displayName]
        ]
        let data = try await request(path: "/auth/v1/signup", method: "POST", body: body, authenticated: false)
        guard let created = try? JSONDecoder().decode(AuthSession.self, from: data) else {
            throw APIError.server("Compte créé. Confirme ton e-mail, puis connecte-toi.")
        }
        save(created)
        try? await loadProfile()
    }

    func signIn(email: String, password: String) async throws {
        let body: [String: Any] = ["email": email, "password": password]
        let data = try await request(path: "/auth/v1/token?grant_type=password", method: "POST", body: body, authenticated: false)
        save(try JSONDecoder().decode(AuthSession.self, from: data))
        try? await loadProfile()
    }

    func loadProfile() async throws {
        let data = try await request(
            path: "/rest/v1/profiles?id=eq.\(currentUser?.id ?? "")&select=id,display_name,username,avatar_url",
            method: "GET"
        )
        profile = try JSONDecoder().decode([ProfileDTO].self, from: data).first
    }

    func updateProfile(displayName: String, username: String) async throws {
        let body: [String: Any] = ["display_name": displayName, "username": username]
        _ = try await request(
            path: "/rest/v1/profiles?id=eq.\(currentUser?.id ?? "")",
            method: "PATCH",
            body: body
        )
        try await loadProfile()
    }

    func updateAvatar(data: Data) async throws -> String {
        guard let uid = currentUser?.id else { throw APIError.server("Utilisateur introuvable.") }
        let path = "avatars/\(uid).jpg"
        let url = try storageURL(path)
        try await refreshIfNeeded()
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(session?.accessToken ?? "")", forHTTPHeaderField: "Authorization")
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = data
        let (body, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.server(String(data: body, encoding: .utf8) ?? "Impossible d'envoyer la photo.")
        }
        let publicURL = SupabaseConfig.url + "/storage/v1/object/public/whatup-media/\(path)"
        _ = try await request(
            path: "/rest/v1/profiles?id=eq.\(uid)",
            method: "PATCH",
            body: ["avatar_url": publicURL]
        )
        try await loadProfile()
        return publicURL
    }

    func conversations() async throws -> [ConversationDTO] {
        try await rpc("get_my_conversations", body: [:])
    }

    func messages(conversationID: String) async throws -> [MessageDTO] {
        try await rpc("get_messages", body: ["p_conversation_id": conversationID])
    }

    func markRead(conversationID: String) async throws {
        _ = try await request(path: "/rest/v1/rpc/mark_read", method: "POST", body: ["p_conversation_id": conversationID])
    }

    func sendMessage(conversationID: String, body: String) async throws -> MessageDTO {
        try await rpcOne("send_message", body: [
            "p_conversation_id": conversationID,
            "p_body": body,
            "p_kind": "text",
            "p_attachment_url": NSNull(),
            "p_latitude": NSNull(),
            "p_longitude": NSNull()
        ])
    }

    func sendLocation(conversationID: String, latitude: Double, longitude: Double) async throws -> MessageDTO {
        try await rpcOne("send_message", body: [
            "p_conversation_id": conversationID,
            "p_body": "📍 Position partagée",
            "p_kind": "location",
            "p_attachment_url": NSNull(),
            "p_latitude": latitude,
            "p_longitude": longitude
        ])
    }

    func uploadMessagePhoto(data: Data, conversationID: String) async throws -> MessageDTO {
        let name = UUID().uuidString + ".jpg"
        let path = "messages/\(conversationID)/\(name)"
        let url = try storageURL(path)
        try await refreshIfNeeded()
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(session?.accessToken ?? "")", forHTTPHeaderField: "Authorization")
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue("true", forHTTPHeaderField: "x-upsert")
        req.httpBody = data
        let (body, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.server(String(data: body, encoding: .utf8) ?? "Impossible d'envoyer la photo.")
        }
        let publicURL = SupabaseConfig.url + "/storage/v1/object/public/whatup-media/\(path)"
        return try await rpcOne("send_message", body: [
            "p_conversation_id": conversationID,
            "p_body": "📷 Photo",
            "p_kind": "image",
            "p_attachment_url": publicURL,
            "p_latitude": NSNull(),
            "p_longitude": NSNull()
        ])
    }

    func searchContacts(query: String) async throws -> [ContactDTO] {
        try await rpc("search_profiles", body: ["p_query": query])
    }

    func startConversation(with userID: String) async throws -> String {
        let result: [IDRow] = try await rpc("get_or_create_direct_conversation", body: ["p_other_user_id": userID])
        return result.first?.id ?? ""
    }

    func createGroup(name: String, memberIDs: [String]) async throws -> String {
        let result: [IDRow] = try await rpc("create_group_conversation", body: [
            "p_name": name,
            "p_member_ids": memberIDs
        ])
        return result.first?.id ?? ""
    }

    func groupMembers(conversationID: String) async throws -> [MemberDTO] {
        try await rpc("group_members", body: ["p_conversation_id": conversationID])
    }

    func updateGroup(conversationID: String, name: String? = nil, avatarURL: String? = nil) async throws {
        var body: [String: Any] = ["p_conversation_id": conversationID]
        if let name { body["p_name"] = name }
        if let avatarURL { body["p_avatar_url"] = avatarURL }
        _ = try await request(path: "/rest/v1/rpc/update_group", method: "POST", body: body)
    }

    func updateGroupPhoto(data: Data, conversationID: String) async throws -> String {
        // Un nom différent à chaque fois, pour ne pas réafficher l'ancienne photo en cache.
        let path = "groups/\(conversationID)/\(UUID().uuidString).jpg"
        let url = try storageURL(path)
        try await refreshIfNeeded()
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(session?.accessToken ?? "")", forHTTPHeaderField: "Authorization")
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.httpBody = data
        let (body, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.server(String(data: body, encoding: .utf8) ?? "Impossible d'envoyer la photo.")
        }
        let publicURL = SupabaseConfig.url + "/storage/v1/object/public/whatup-media/\(path)"
        try await updateGroup(conversationID: conversationID, avatarURL: publicURL)
        return publicURL
    }

    func addMembers(conversationID: String, userIDs: [String]) async throws {
        _ = try await request(path: "/rest/v1/rpc/add_group_members", method: "POST",
                              body: ["p_conversation_id": conversationID, "p_member_ids": userIDs])
    }

    func removeMember(conversationID: String, userID: String) async throws {
        _ = try await request(path: "/rest/v1/rpc/remove_group_member", method: "POST",
                              body: ["p_conversation_id": conversationID, "p_user_id": userID])
    }

    func deleteGroup(conversationID: String) async throws {
        _ = try await request(path: "/rest/v1/rpc/delete_group", method: "POST", body: ["p_conversation_id": conversationID])
    }

    func deleteConversation(conversationID: String) async throws {
        _ = try await request(path: "/rest/v1/rpc/delete_conversation", method: "POST", body: ["p_conversation_id": conversationID])
    }

    func addDeviceToken(_ token: String) async throws {
        _ = try await request(path: "/rest/v1/rpc/register_device_token", method: "POST", body: ["p_token": token])
    }

    private func storageURL(_ path: String) throws -> URL {
        guard let url = URL(string: "\(SupabaseConfig.url)/storage/v1/object/whatup-media/\(path)") else {
            throw APIError.server("URL Storage invalide.")
        }
        return url
    }

    fileprivate func request(
        path: String,
        method: String,
        body: [String: Any]? = nil,
        authenticated: Bool = true
    ) async throws -> Data {
        guard isConfigured else { throw APIError.notConfigured }
        guard let url = URL(string: SupabaseConfig.url + path) else {
            throw APIError.server("URL Supabase invalide.")
        }

        if authenticated { try await refreshIfNeeded() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authenticated, let token = session?.accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.server("Réponse réseau invalide.")
        }
        guard (200...299).contains(http.statusCode) else {
            throw APIError.server(Self.readableError(data))
        }
        return data
    }

    private static func readableError(_ data: Data) -> String {
        let raw = String(data: data, encoding: .utf8) ?? "Erreur serveur."
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let message = (json["message"] ?? json["msg"] ?? json["error_description"]) as? String
        else { return raw }
        if message.contains("profiles_username") { return "Ce pseudo est déjà pris." }
        return message
    }

    private func rpc<T: Decodable>(_ name: String, body: [String: Any]) async throws -> [T] {
        let data = try await request(path: "/rest/v1/rpc/\(name)", method: "POST", body: body)
        do { return try JSONDecoder().decode([T].self, from: data) }
        catch { throw APIError.server(String(data: data, encoding: .utf8) ?? "Réponse Supabase invalide.") }
    }

    private func rpcOne<T: Decodable>(_ name: String, body: [String: Any]) async throws -> T {
        let data = try await request(path: "/rest/v1/rpc/\(name)", method: "POST", body: body)
        do {
            if let first = try? JSONDecoder().decode([T].self, from: data).first { return first }
            return try JSONDecoder().decode(T.self, from: data)
        }
        catch { throw APIError.server(String(data: data, encoding: .utf8) ?? "Réponse Supabase invalide.") }
    }
}

@MainActor
final class WhatUpRealtime: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    static let shared = WhatUpRealtime()
    @Published private(set) var messageRevision = 0
    @Published private(set) var readRevision = 0

    func refresh() { messageRevision += 1 }
    func didMarkRead() { readRevision += 1 }

    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var ref = 0
    private var currentToken = ""
    private var currentProject = ""
    private var heartbeat: Task<Void, Never>?

    func connect() {
        guard let token = SupabaseClient.shared.session?.accessToken,
              !SupabaseConfig.url.contains("YOUR-PROJECT") else { return }
        disconnect()
        currentToken = token
        currentProject = SupabaseConfig.url
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
        guard let url = URL(string: "wss://\(currentProject)/realtime/v1/websocket?apikey=\(SupabaseConfig.anonKey)&vsn=1.0.0") else { return }
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        socket = session?.webSocketTask(with: url)
        socket?.resume()
        receive()
        // Sans heartbeat, le serveur coupe la connexion au bout d'environ une minute.
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard !Task.isCancelled, let self else { return }
                try? await SupabaseClient.shared.refreshIfNeeded()
                guard !Task.isCancelled else { return }
                if self.socket == nil || self.socket?.state != .running
                    || self.currentToken != SupabaseClient.shared.session?.accessToken {
                    self.connect()
                    self.messageRevision += 1
                    return
                }
                self.send(["topic": "phoenix", "event": "heartbeat", "payload": [String: Any](), "ref": "hb"])
            }
        }
    }

    func disconnect() {
        heartbeat?.cancel()
        heartbeat = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
    }

    private func join() {
        ref += 1
        let payload: [String: Any] = [
            "topic": "realtime:public:messages",
            "event": "phx_join",
            "payload": [
                "config": [
                    "broadcast": ["ack": false, "self": false],
                    "presence": ["key": ""],
                    "postgres_changes": [[
                        "event": "INSERT", "schema": "public", "table": "messages"
                    ]],
                    "private": false
                ],
                "access_token": currentToken
            ],
            "ref": "\(ref)"
        ]
        send(payload)
    }

    private func send(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return }
        socket?.send(.string(text)) { _ in }
    }

    private func receive() {
        let task = socket
        task?.receive { [weak self] result in
            Task { @MainActor in
                guard let self, self.socket === task else { return }
                if case .failure = result { return } // le heartbeat reconnectera
                if case .success(.string(let text)) = result {
                    if text.contains("\"event\":\"phx_join\"") || text.contains("\"event\":\"system\"") {
                        // no-op; the first successful connection is followed by the join below
                    }
                    if text.contains("\"event\":\"postgres_changes\"") {
                        self.messageRevision += 1
                        // Jamais de notification pour mes propres messages.
                        if let record = Self.record(in: text),
                           let sender = record["sender_id"] as? String,
                           let mine = SupabaseClient.shared.currentUser?.id,
                           sender.lowercased() != mine.lowercased() {
                            NotificationManager.shared.incomingMessage(record)
                        }
                    }
                }
                self.receive()
            }
        }
    }

    private static func record(in text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["payload"] as? [String: Any],
              let change = payload["data"] as? [String: Any] else { return nil }
        return change["record"] as? [String: Any]
    }

    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        Task { @MainActor in self.join() }
    }

    nonisolated func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        Task { @MainActor in
            if self.socket === webSocketTask { self.socket = nil }
        }
    }
}

final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func incomingMessage(_ record: [String: Any]?) {
        let conversationID = record?["conversation_id"] as? String
        let text = record?["body"] as? String ?? "Nouveau message"
        Task { @MainActor in
            let list = (try? await SupabaseClient.shared.conversations()) ?? []
            let content = UNMutableNotificationContent()
            content.title = list.first { $0.id == conversationID }?.title ?? "WhatUp!"
            content.body = text
            content.sound = .default
            if let conversationID { content.threadIdentifier = conversationID }
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }
}
