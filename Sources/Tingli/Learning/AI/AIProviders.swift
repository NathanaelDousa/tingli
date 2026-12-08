import Foundation
import Security
import FoundationModels

/// The AI services the teacher can use. "On this Mac" is Apple's on-device
/// model: free, private, no key. The others use the learner's own API key.
enum AIProviderKind: String, CaseIterable, Identifiable, Codable {
    case apple, claude, openai, gemini, deepseek

    var id: String { rawValue }

    var name: String {
        switch self {
        case .apple: return "On this Mac"
        case .claude: return "Claude"
        case .openai: return "ChatGPT"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        }
    }

    var company: String {
        switch self {
        case .apple: return "Apple Intelligence"
        case .claude: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google"
        case .deepseek: return "DeepSeek"
        }
    }

    var needsKey: Bool { self != .apple }

    /// Where to create an API key.
    var keyPage: URL? {
        switch self {
        case .apple: return nil
        case .claude: return URL(string: "https://console.anthropic.com/settings/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .apple: return ""
        case .claude: return "sk-ant-…"
        case .openai: return "sk-…"
        case .gemini: return "AIza…"
        case .deepseek: return "sk-…"
        }
    }

    /// Used until the provider's own model list has been fetched.
    var fallbackModel: String {
        switch self {
        case .apple: return "system"
        case .claude: return "claude-opus-5-5"
        case .openai: return "chat-latest"
        case .gemini: return "gemini-3.8-flash"
        case .deepseek: return "deepseek-flash"
        }
    }

    /// Picks a good default from the provider's live model list.
    func preferredModel(from models: [String]) -> String? {
        let sorted = models.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
        func first(_ match: (String) -> Bool) -> String? { sorted.first(where: match) }
        switch self {
        case .apple: return "system"
        case .claude:
            return models.contains("claude-opus-5-5") ? "claude-opus-5-5" : first { $0.contains("opus") } ?? sorted.first
        case .openai:
            let excluded = ["audio", "realtime", "image", "tts", "transcribe", "embedding", "search", "moderation",
                            "codex", "instruct", "dall", "whisper", "davinci", "babbage", "preview"]
            if models.contains("chat-latest") { return "chat-latest" }
            return first { $0.hasPrefix("gpt-") && !excluded.contains(where: $0.contains) && !$0.contains("nano") }
        case .gemini:
            let excluded = ["lite", "live", "image", "tts", "audio", "embedding", "preview", "exp", "thinking"]
            return first { $0.hasPrefix("gemini-") && $0.contains("flash") && !excluded.contains(where: $0.contains) }
                ?? first { $0.hasPrefix("gemini-") }
        case .deepseek:
            return models.contains("deepseek-flash") ? "deepseek-flash" : first { $0.contains("flash") } ?? sorted.first
        }
    }
}

struct AIMessage: Codable, Hashable {
    enum Role: String, Codable { case user, assistant }
    var role: Role
    var text: String
}

/// A tiny schema description that becomes a JSON Schema for the cloud
/// providers and a generation schema for Apple's on-device model.
indirect enum AIField {
    case string(String, description: String? = nil)
    case object(String, [AIField])
    case array(String, of: AIField)

    var name: String {
        switch self {
        case .string(let n, _), .object(let n, _), .array(let n, _): return n
        }
    }

    var jsonSchema: [String: Any] {
        switch self {
        case .string(_, let description):
            var s: [String: Any] = ["type": "string"]
            if let description { s["description"] = description }
            return s
        case .object(_, let fields):
            var properties: [String: Any] = [:]
            for f in fields { properties[f.name] = f.jsonSchema }
            return ["type": "object", "additionalProperties": false,
                    "required": fields.map(\.name), "properties": properties]
        case .array(_, let item):
            return ["type": "array", "items": item.jsonSchema]
        }
    }

    var dynamicSchema: DynamicGenerationSchema {
        switch self {
        case .string:
            return DynamicGenerationSchema(type: String.self)
        case .object(let n, let fields):
            return DynamicGenerationSchema(name: n, properties: fields.map {
                DynamicGenerationSchema.Property(name: $0.name, schema: $0.dynamicSchema)
            })
        case .array(_, let item):
            return DynamicGenerationSchema(arrayOf: item.dynamicSchema)
        }
    }
}

struct AIRequest {
    var system: String
    var messages: [AIMessage]
    /// Ask for JSON matching this schema (the root must be an object).
    var schema: AIField?
}

enum AIError: LocalizedError {
    case noKey(AIProviderKind)
    /// A key is saved, but macOS didn't let the app read it (Deny, or the prompt was dismissed).
    case keyBlocked(AIProviderKind)
    case http(AIProviderKind, Int, String)
    case refused(AIProviderKind)
    case empty(AIProviderKind)
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .noKey(let p): return "Add your \(p.name) API key in Settings (⌘,) › Teacher."
        case .keyBlocked(let p):
            return "Your \(p.name) key is saved, but macOS didn't let Tingli read it. Open Settings (⌘,) › Permissions, click Allow access now and choose Always Allow. If you just updated Tingli while it was open, quit and reopen it first."
        case .http(let p, let code, let message):
            if code == 401 || code == 403 { return "\(p.name) didn't accept the API key (\(code)). Check it in Settings › Teacher." }
            if code == 429 { return "\(p.name) says you've hit a rate or spending limit (429). \(message)" }
            return "\(p.name) couldn't answer (\(code)): \(message)"
        case .refused(let p): return "\(p.name) declined to answer this."
        case .empty(let p): return "\(p.name) sent back an empty answer. Try again."
        case .unavailable(let why): return why
        }
    }
}

/// Talks to each provider over its documented HTTP API (or Apple's
/// FoundationModels framework on device).
enum AIClient {
    static func send(_ request: AIRequest, provider: AIProviderKind, model: String) async throws -> String {
        switch provider {
        case .apple: return try await apple(request)
        case .claude: return try await claude(request, model: model)
        case .openai: return try await openAICompatible(request, provider: provider, model: model,
                                                        base: "https://api.openai.com/v1")
        case .deepseek: return try await openAICompatible(request, provider: provider, model: model,
                                                          base: "https://api.deepseek.com")
        case .gemini: return try await gemini(request, model: model)
        }
    }

    /// The models this key can use, from the provider itself.
    static func models(for provider: AIProviderKind) async throws -> [String] {
        switch provider {
        case .apple:
            return ["system"]
        case .claude:
            let json = try await get("https://api.anthropic.com/v1/models?limit=100", provider: provider, headers: [
                "x-api-key": try key(provider), "anthropic-version": "2026-10-21"])
            return (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        case .openai, .deepseek:
            let base = provider == .openai ? "https://api.openai.com/v1" : "https://api.deepseek.com"
            let json = try await get("\(base)/models", provider: provider,
                                     headers: ["Authorization": "Bearer \(try key(provider))"])
            return (json["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        case .gemini:
            let json = try await get("https://generativelanguage.googleapis.com/v1beta/models?pageSize=200",
                                     provider: provider, headers: ["x-goog-api-key": try key(provider)])
            return (json["models"] as? [[String: Any]] ?? []).compactMap { model in
                guard let methods = model["supportedGenerationMethods"] as? [String],
                      methods.contains("generateContent"),
                      let name = model["name"] as? String else { return nil }
                return name.replacingOccurrences(of: "models/", with: "")
            }
        }
    }

    // MARK: Apple (on device)

    static var appleStatus: String? {
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This Mac can't run Apple's on-device model. Choose a cloud teacher in Settings."
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to use the on-device teacher, or choose a cloud teacher in Settings."
        case .unavailable(.modelNotReady): return "Apple's on-device model is still downloading. Try again in a few minutes."
        case .unavailable: return "Apple's on-device model isn't available right now."
        }
    }

    private static func apple(_ request: AIRequest) async throws -> String {
        if let why = appleStatus { throw AIError.unavailable(why) }
        // The on-device model has a small context: keep the latest turns.
        var history = ""
        for message in request.messages.dropLast().suffix(6) {
            history += (message.role == .user ? "Learner: " : "Teacher: ") + message.text + "\n\n"
        }
        let last = request.messages.last?.text ?? ""
        let prompt = history.isEmpty ? last : "Conversation so far:\n\(history)Learner: \(last)"
        let session = LanguageModelSession(instructions: request.system)
        do {
            if let schema = request.schema {
                let generation = try GenerationSchema(root: schema.dynamicSchema, dependencies: [])
                let response = try await session.respond(to: prompt, schema: generation)
                return response.content.jsonString
            }
            return try await session.respond(to: prompt).content
        } catch let error as LanguageModelSession.GenerationError {
            if case .guardrailViolation = error { throw AIError.refused(.apple) }
            if case .exceededContextWindowSize = error {
                throw AIError.unavailable("That was too long for the on-device model. Start a new chat, or use a cloud teacher.")
            }
            throw AIError.unavailable("The on-device model couldn't answer: \(error.localizedDescription)")
        }
    }

    // MARK: Claude (Anthropic Messages API)

    private static func claude(_ request: AIRequest, model: String) async throws -> String {
        var outputConfig: [String: Any] = ["effort": "low"]
        if let schema = request.schema {
            outputConfig["format"] = ["type": "json_schema", "schema": schema.jsonSchema]
        }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 8000,
            "system": request.system,
            "output_config": outputConfig,
            "messages": request.messages.map { ["role": $0.role.rawValue, "content": $0.text] },
        ]
        var headers = ["x-api-key": try key(.claude), "anthropic-version": "2026-10-21"]
        // On models that support it, a declined request is retried server-side
        // on Anthropic's recommended fallback model.
        if model.hasPrefix("claude-opus-5") || model.hasPrefix("claude-fable") || model.hasPrefix("claude-sonnet-5-5") {
            body["fallbacks"] = "default"
            headers["anthropic-beta"] = "server-side-fallback-2026-07-01"
        }
        let json = try await post("https://api.anthropic.com/v1/messages", provider: .claude, headers: headers, body: body)
        if json["stop_reason"] as? String == "refusal" { throw AIError.refused(.claude) }
        let text = (json["content"] as? [[String: Any]] ?? [])
            .filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard !text.isEmpty else { throw AIError.empty(.claude) }
        return text
    }

    // MARK: ChatGPT and DeepSeek (Chat Completions)

    private static func openAICompatible(_ request: AIRequest, provider: AIProviderKind, model: String,
                                         base: String) async throws -> String {
        var system = request.system
        var body: [String: Any] = ["model": model]
        if let schema = request.schema {
            if provider == .openai {
                body["response_format"] = ["type": "json_schema",
                                           "json_schema": ["name": "answer", "strict": true, "schema": schema.jsonSchema]]
            } else {
                // DeepSeek's JSON mode takes no schema: describe it instead.
                body["response_format"] = ["type": "json_object"]
                system += "\n\nReply with JSON only, matching this JSON Schema:\n" + schemaText(schema)
            }
        }
        body["messages"] = [["role": "system", "content": system]]
            + request.messages.map { ["role": $0.role.rawValue, "content": $0.text] }
        let json = try await post("\(base)/chat/completions", provider: provider,
                                  headers: ["Authorization": "Bearer \(try key(provider))"], body: body)
        let message = ((json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])
        if let refusal = message?["refusal"] as? String, !refusal.isEmpty { throw AIError.refused(provider) }
        guard let text = message?["content"] as? String, !text.isEmpty else { throw AIError.empty(provider) }
        return text
    }

    // MARK: Gemini (generateContent)

    private static func gemini(_ request: AIRequest, model: String) async throws -> String {
        var system = request.system
        var config: [String: Any] = [:]
        if let schema = request.schema {
            config["responseMimeType"] = "application/json"
            system += "\n\nReply with JSON only, matching this JSON Schema:\n" + schemaText(schema)
        }
        var body: [String: Any] = [
            "systemInstruction": ["parts": [["text": system]]],
            "contents": request.messages.map {
                ["role": $0.role == .user ? "user" : "model", "parts": [["text": $0.text]]]
            },
        ]
        if !config.isEmpty { body["generationConfig"] = config }
        let name = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let json = try await post("https://generativelanguage.googleapis.com/v1beta/models/\(name):generateContent",
                                  provider: .gemini, headers: ["x-goog-api-key": try key(.gemini)], body: body)
        let candidate = (json["candidates"] as? [[String: Any]])?.first
        if candidate?["finishReason"] as? String == "SAFETY" { throw AIError.refused(.gemini) }
        let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let text = parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else {
            if (json["promptFeedback"] as? [String: Any])?["blockReason"] != nil { throw AIError.refused(.gemini) }
            throw AIError.empty(.gemini)
        }
        return text
    }

    // MARK: HTTP

    private static func key(_ provider: AIProviderKind) throws -> String {
        guard let key = AIKeyStore.key(for: provider), !key.isEmpty else {
            throw AIKeyStore.hasKey(provider) ? AIError.keyBlocked(provider) : AIError.noKey(provider)
        }
        return key
    }

    private static func schemaText(_ schema: AIField) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: schema.jsonSchema, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func post(_ url: String, provider: AIProviderKind, headers: [String: String],
                             body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await perform(request, provider: provider, headers: headers)
    }

    private static func get(_ url: String, provider: AIProviderKind, headers: [String: String]) async throws -> [String: Any] {
        try await perform(URLRequest(url: URL(string: url)!), provider: provider, headers: headers)
    }

    private static func perform(_ request: URLRequest, provider: AIProviderKind,
                                headers: [String: String]) async throws -> [String: Any] {
        var request = request
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(status), let json else {
            let error = json?["error"]
            let message = (error as? [String: Any])?["message"] as? String
                ?? (error as? String)
                ?? String(decoding: data.prefix(300), as: UTF8.self)
            throw AIError.http(provider, status, message)
        }
        return json
    }
}

/// API keys, one per provider, in the login Keychain.
/// API keys live in the macOS Keychain. Reading a key's secret can make macOS
/// ask for permission, so the app only does that when it actually calls the
/// AI, and keeps the key in memory afterwards. Checking whether a key exists
/// only looks at the item's name, which never asks.
enum AIKeyStore {
    private static func service(_ provider: AIProviderKind) -> String { "app.tingli.ai-key.\(provider.rawValue)" }
    /// Where keys were kept when the app was called Translator.
    private static func legacyService(_ provider: AIProviderKind) -> String { "local.translator.app.ai-key.\(provider.rawValue)" }

    private static func exists(_ service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
            kSecReturnAttributes as String: true,
        ]
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }

    private static func read(_ service: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else { return nil }
        return value
    }
    nonisolated(unsafe) private static var cache: [AIProviderKind: String] = [:]
    nonisolated(unsafe) private static var present: [AIProviderKind: Bool] = [:]
    private static let lock = NSLock()

    static func key(for provider: AIProviderKind) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let cached = cache[provider] { return cached }
        migrateOldClaudeKey()
        if let value = read(service(provider)) {
            cache[provider] = value
            return value
        }
        // Saved by the app when it was called Translator: move it over once.
        if let value = read(legacyService(provider)) {
            store(value, service: service(provider))
            store("", service: legacyService(provider))
            cache[provider] = value
            return value
        }
        return nil
    }

    /// Whether a key is saved, without reading it (so macOS never asks).
    static func hasKey(_ provider: AIProviderKind) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if cache[provider] != nil { return true }
        if let known = present[provider] { return known }
        let found = exists(service(provider)) || exists(legacyService(provider))
        present[provider] = found
        return found
    }

    static func save(_ key: String, for provider: AIProviderKind) {
        lock.lock(); defer { lock.unlock() }
        store(key, service: service(provider))
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        cache[provider] = trimmed.isEmpty ? nil : trimmed
        present[provider] = !trimmed.isEmpty
    }

    /// Reads every saved key once, so macOS asks now rather than mid-lesson.
    /// Returns the providers whose key could be read.
    static func unlockAll() -> [AIProviderKind] {
        AIProviderKind.allCases.filter { $0.needsKey && hasKey($0) && key(for: $0) != nil }
    }

    private static func store(_ key: String, service: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "default",
        ]
        SecItemDelete(base as CFDictionary)
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(trimmed.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    /// The first version kept a single Claude key under another name.
    private static var migrated = false
    private static func migrateOldClaudeKey() {
        guard !migrated else { return }
        migrated = true
        let old = "local.translator.app.claude-api-key"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: old,
            kSecAttrAccount as String: "default", kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let value = String(data: data, encoding: .utf8) else { return }
        store(value, service: service(.claude))
        store("", service: old)
    }
}
