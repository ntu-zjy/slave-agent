import Foundation

enum AgentWorkerError: LocalizedError {
    case apiKeyMissing
    case managedServiceMissing
    case requestFailed(String)
    case invalidResponse(String)
    case unsupportedProvider(String)

    var errorDescription: String? {
        switch self {
        case .apiKeyMissing:
            return "请先在设置里填写 LLM API Key。"
        case .managedServiceMissing:
            return "默认额度服务还没有配置。请切换到“自带 API Key”，或在打包时配置 NIUMA_MANAGED_AI_BASE_URL。"
        case .requestFailed(let message):
            return message
        case .invalidResponse(let message):
            return message
        case .unsupportedProvider(let provider):
            return "暂不支持 Provider：\(provider)。请使用 openai、openrouter、anthropic，或填写 OpenAI-compatible Base URL。"
        }
    }
}

enum DigestGenerationMilestone {
    case loadedEvents(Int)
    case startedDrafting
    case receivedDraft
    case normalizedDraft
    case savedDraft
}

final class AgentWorkerService {
    private let maxEvents = 180

    func generateDigest(
        date: String,
        inputURL: URL,
        outputURL: URL,
        settings: AppSettings,
        apiKey: String,
        progress: (@MainActor (DigestGenerationMilestone) -> Void)? = nil
    ) async throws -> DailyDigest {
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let events = try loadEvents(inputURL, sensitiveWords: settings.sensitiveWords)
        await progress?(.loadedEvents(events.count))
        let payload = DigestPromptPayload(date: date, eventCount: events.count, events: events)
        let responseText: String
        await progress?(.startedDrafting)
        switch settings.credentialMode {
        case .managed:
            let managedBaseURL = ManagedAIConfiguration.baseURL
            guard !managedBaseURL.isEmpty else {
                throw AgentWorkerError.managedServiceMissing
            }

            responseText = try await requestCompletion(
                provider: settings.provider,
                model: settings.model,
                baseURL: managedBaseURL,
                apiKey: nil,
                payload: payload
            )
        case .custom:
            let trimmedAPIKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedAPIKey.isEmpty else {
                throw AgentWorkerError.apiKeyMissing
            }

            responseText = try await requestCompletion(
                provider: settings.provider,
                model: settings.model,
                baseURL: settings.baseURL,
                apiKey: trimmedAPIKey,
                payload: payload
            )
        }
        await progress?(.receivedDraft)

        try Data(responseText.utf8).write(to: outputURL.withSuffix(".raw.txt"), options: [.atomic])

        let json = try extractJSONObject(from: responseText)
        let digest = try normalizeDigest(json, date: date, eventIDs: events.compactMap { UUID(uuidString: $0.id) })
        await progress?(.normalizedDraft)
        let data = try DateSupport.jsonEncoder.encode(digest)
        try data.write(to: outputURL, options: [.atomic])
        await progress?(.savedDraft)
        return digest
    }

    private func loadEvents(_ url: URL, sensitiveWords: [String]) throws -> [DigestEventPayload] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return []
        }

        let contents = try String(contentsOf: url, encoding: .utf8)
        let events = contents
            .split(separator: "\n")
            .compactMap { line -> DigestEventPayload? in
                guard let data = String(line).data(using: .utf8),
                      let event = try? DateSupport.jsonDecoder.decode(WorkEvent.self, from: data),
                      !event.excluded else {
                    return nil
                }

                let text = event.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    return nil
                }

                let redacted = PrivacyFilter.redact(text, sensitiveWords: sensitiveWords)
                return DigestEventPayload(
                    id: event.id.uuidString,
                    time: DateSupport.timeFormatter.string(from: event.timestamp),
                    type: event.type.rawValue,
                    source: event.source,
                    text: Self.truncate(redacted.text, limit: 500),
                    sensitivity: redacted.touched ? SensitivityLevel.redacted.rawValue : event.sensitivity.rawValue,
                    metadata: Self.compactMetadata(event.metadata)
                )
            }

        return Array(events.suffix(maxEvents))
    }

    private func requestCompletion(
        provider: String,
        model: String,
        baseURL: String,
        apiKey: String?,
        payload: DigestPromptPayload
    ) async throws -> String {
        let normalizedProvider = provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalizedProvider == "anthropic", baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let apiKey else {
                throw AgentWorkerError.managedServiceMissing
            }
            return try await requestAnthropicCompletion(model: model, apiKey: apiKey, payload: payload)
        }

        return try await requestOpenAICompatibleCompletion(
            provider: normalizedProvider.isEmpty ? "openai" : normalizedProvider,
            model: model,
            baseURL: baseURL,
            apiKey: apiKey,
            payload: payload
        )
    }

    private func requestOpenAICompatibleCompletion(
        provider: String,
        model: String,
        baseURL: String,
        apiKey: String?,
        payload: DigestPromptPayload
    ) async throws -> String {
        let endpoint = try endpointURL(provider: provider, baseURL: baseURL, path: "chat/completions")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        let body = OpenAIChatRequest(
            model: normalizedModel(provider: provider, model: model),
            messages: [
                .init(role: "system", content: Self.systemPrompt),
                .init(role: "user", content: userPrompt(for: payload))
            ],
            temperature: 0.2,
            responseFormat: .init(type: "json_object")
        )

        request.httpBody = try JSONEncoder().encode(body)
        let data = try await send(request)
        let response = try JSONDecoder().decode(OpenAIChatResponse.self, from: data)
        guard let content = response.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw AgentWorkerError.invalidResponse("模型没有返回文本。")
        }
        return content
    }

    private func requestAnthropicCompletion(
        model: String,
        apiKey: String,
        payload: DigestPromptPayload
    ) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body = AnthropicRequest(
            model: normalizedModel(provider: "anthropic", model: model),
            maxTokens: 4_000,
            system: Self.systemPrompt,
            messages: [.init(role: "user", content: userPrompt(for: payload))]
        )

        request.httpBody = try JSONEncoder().encode(body)
        let data = try await send(request)
        let response = try JSONDecoder().decode(AnthropicResponse.self, from: data)
        let content = response.content
            .filter { $0.type == "text" }
            .compactMap(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else {
            throw AgentWorkerError.invalidResponse("模型没有返回文本。")
        }
        return content
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AgentWorkerError.invalidResponse("模型服务没有返回 HTTP 响应。")
        }

        guard 200..<300 ~= httpResponse.statusCode else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AgentWorkerError.requestFailed("模型请求失败（HTTP \(httpResponse.statusCode)）：\(Self.truncate(body, limit: 800))")
        }

        return data
    }

    private func endpointURL(provider: String, baseURL: String, path: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let root: String
        if !trimmed.isEmpty {
            root = trimmed
        } else {
            switch provider {
            case "", "openai":
                root = "https://api.openai.com/v1"
            case "openrouter":
                root = "https://openrouter.ai/api/v1"
            default:
                throw AgentWorkerError.unsupportedProvider(provider)
            }
        }

        guard let base = URL(string: root) else {
            throw AgentWorkerError.invalidResponse("Base URL 不合法：\(root)")
        }

        return path.split(separator: "/").reduce(base) { url, component in
            url.appendingPathComponent(String(component))
        }
    }

    private func userPrompt(for payload: DigestPromptPayload) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(payload)) ?? Data()
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return """
        请为下面这一天的工作事件生成 digest JSON。

        输入：
        \(json)
        """
    }

    private func extractJSONObject(from text: String) throws -> [String: Any] {
        var stripped = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.hasPrefix("```") {
            stripped = stripped.replacingOccurrences(
                of: #"^```(?:json)?"#,
                with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            stripped = stripped.replacingOccurrences(
                of: #"```$"#,
                with: "",
                options: .regularExpression
            )
            stripped = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let objectText: String
        if stripped.first == "{" {
            objectText = stripped
        } else if let start = stripped.firstIndex(of: "{"),
                  let end = stripped.lastIndex(of: "}"),
                  start <= end {
            objectText = String(stripped[start...end])
        } else {
            throw AgentWorkerError.invalidResponse("模型输出不是可用的 digest JSON。")
        }

        guard let data = objectText.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgentWorkerError.invalidResponse("模型输出不是可用的 digest JSON。")
        }
        return object
    }

    func normalizeDigest(_ value: [String: Any], date: String, eventIDs: [UUID]) throws -> DailyDigest {
        let allowedEventIDs = Set(eventIDs)
        let materials = value["materials"] as? [String: Any] ?? [:]
        let reports = value["reports"] as? [String: Any] ?? [:]
        let standup = value["standup"] as? [String: Any] ?? [:]

        var sourceEventIDs = uuidList(value["sourceEventIDs"], allowed: allowedEventIDs)
        if sourceEventIDs.isEmpty {
            sourceEventIDs = eventIDs.sorted { $0.uuidString < $1.uuidString }
        }

        return DailyDigest(
            date: (value["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? date,
            materials: DigestMaterials(
                completed: itemList(materials["completed"], allowedEventIDs: allowedEventIDs),
                communications: itemList(materials["communications"], allowedEventIDs: allowedEventIDs),
                investigations: itemList(materials["investigations"], allowedEventIDs: allowedEventIDs),
                risks: itemList(materials["risks"], allowedEventIDs: allowedEventIDs),
                tomorrow: itemList(materials["tomorrow"], allowedEventIDs: allowedEventIDs)
            ),
            reports: ReportDrafts(
                concise: string(reports["concise"]),
                normal: string(reports["normal"]),
                leadership: string(reports["leadership"]),
                technical: string(reports["technical"])
            ),
            standup: StandupDraft(
                yesterday: stringList(standup["yesterday"]),
                today: stringList(standup["today"]),
                blockers: stringList(standup["blockers"])
            ),
            followups: itemList(value["followups"], allowedEventIDs: allowedEventIDs),
            excludedSensitiveItems: itemList(value["excludedSensitiveItems"], allowedEventIDs: allowedEventIDs),
            sourceEventIDs: sourceEventIDs
        )
    }

    private func itemList(_ raw: Any?, allowedEventIDs: Set<UUID>) -> [DigestItem] {
        guard let values = raw as? [Any] else {
            return []
        }

        return values.compactMap { value in
            let object = value as? [String: Any]
            let title = string(object?["title"] ?? value)
            guard !title.isEmpty else {
                return nil
            }
            let rawID = string(object?["id"])
            return DigestItem(
                id: UUID(uuidString: rawID) ?? UUID(),
                title: title,
                detail: string(object?["detail"]),
                sourceEventIDs: uuidList(object?["sourceEventIDs"], allowed: allowedEventIDs)
            )
        }
    }

    private func uuidList(_ raw: Any?, allowed: Set<UUID>) -> [UUID] {
        guard let values = raw as? [Any] else {
            return []
        }

        return values.compactMap { value in
            guard let uuid = UUID(uuidString: string(value)), allowed.contains(uuid) else {
                return nil
            }
            return uuid
        }
    }

    private func stringList(_ raw: Any?) -> [String] {
        guard let values = raw as? [Any] else {
            return []
        }
        return values
            .map { string($0) }
            .filter { !$0.isEmpty }
    }

    private func string(_ raw: Any?) -> String {
        guard let raw else {
            return ""
        }
        return String(describing: raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizedModel(provider: String, model: String) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == "openai", trimmed.hasPrefix("openai/") {
            return String(trimmed.dropFirst("openai/".count))
        }
        if provider == "anthropic", trimmed.hasPrefix("anthropic/") {
            return String(trimmed.dropFirst("anthropic/".count))
        }
        return trimmed.isEmpty ? AppSettings.defaultModel : trimmed
    }

    private static func compactMetadata(_ metadata: [String: String]) -> [String: String] {
        let keys = ["bundle_id", "window_title", "repo_path", "commit", "shortstat", "locale"]
        return keys.reduce(into: [:]) { result, key in
            guard let value = metadata[key], !value.isEmpty else {
                return
            }
            result[key] = truncate(value, limit: 220)
        }
    }

    private static func truncate(_ text: String, limit: Int) -> String {
        guard text.count > limit else {
            return text
        }
        return String(text.prefix(limit - 1)) + "..."
    }

    private static let systemPrompt = """
    你是“牛马 Agent”的日报整理 Agent。

    你的任务是把用户当天的本地工作事件整理成日报素材池、日报草稿、站会稿和待跟进事项。

    硬性要求：
    1. 只基于输入事件总结，不要编造事实、数字、项目名或人名。
    2. 输出必须是合法 JSON，不要 Markdown，不要代码块，不要解释。
    3. 每个 DigestItem 都必须包含 id、title、detail、sourceEventIDs。
    4. sourceEventIDs 只能引用输入事件里的 id；如果无法确定来源，使用空数组。
    5. 语气克制，适合互联网打工人的日报：专业、具体、不夸张。
    6. “给领导看的版”可以更重视结果、协作和风险控制，但不能虚构影响。
    7. 疑似敏感内容只放入 excludedSensitiveItems，不要写入日报正文。

    JSON 结构：
    {
      "date": "YYYY-MM-DD",
      "materials": {
        "completed": [DigestItem],
        "communications": [DigestItem],
        "investigations": [DigestItem],
        "risks": [DigestItem],
        "tomorrow": [DigestItem]
      },
      "reports": {
        "concise": "string",
        "normal": "string",
        "leadership": "string",
        "technical": "string"
      },
      "standup": {
        "yesterday": ["string"],
        "today": ["string"],
        "blockers": ["string"]
      },
      "followups": [DigestItem],
      "excludedSensitiveItems": [DigestItem],
      "sourceEventIDs": ["event-uuid"]
    }
    """
}

private struct DigestPromptPayload: Encodable {
    var date: String
    var eventCount: Int
    var events: [DigestEventPayload]
}

private struct DigestEventPayload: Encodable {
    var id: String
    var time: String
    var type: String
    var source: String
    var text: String
    var sensitivity: String
    var metadata: [String: String]

    enum CodingKeys: String, CodingKey {
        case id
        case time
        case type
        case source
        case text
        case sensitivity
        case metadata
    }
}

private struct OpenAIChatRequest: Encodable {
    var model: String
    var messages: [OpenAIMessage]
    var temperature: Double
    var responseFormat: OpenAIResponseFormat

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case temperature
        case responseFormat = "response_format"
    }
}

private struct OpenAIResponseFormat: Encodable {
    var type: String
}

private struct OpenAIMessage: Codable {
    var role: String
    var content: String?
}

private struct OpenAIChatResponse: Decodable {
    var choices: [Choice]

    struct Choice: Decodable {
        var message: OpenAIMessage
    }
}

private struct AnthropicRequest: Encodable {
    var model: String
    var maxTokens: Int
    var system: String
    var messages: [OpenAIMessage]

    enum CodingKeys: String, CodingKey {
        case model
        case maxTokens = "max_tokens"
        case system
        case messages
    }
}

private struct AnthropicResponse: Decodable {
    var content: [Content]

    struct Content: Decodable {
        var type: String
        var text: String?
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

private extension URL {
    func withSuffix(_ suffix: String) -> URL {
        deletingPathExtension().appendingPathExtension(String(suffix.dropFirst()))
    }
}
