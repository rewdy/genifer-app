import Foundation

/// OpenRouter implementation of `ImageProvider` targeting `/images/models`,
/// `/images/models/{id}/endpoints`, `/images`, and `/chat/completions`.
public actor OpenRouterClient: ImageProvider {
    public nonisolated let providerID = "openrouter"

    public static let defaultBaseURL = URL(string: "https://openrouter.ai/api/v1")!
    public static let modelCacheTTL: TimeInterval = 5 * 60

    private let baseURL: URL
    private let session: URLSession
    private let apiKeyProvider: @Sendable () async -> String?
    private let referer: String?
    private let title: String?
    private let now: @Sendable () -> Date

    private var cachedModels: [ModelInfo]?
    private var modelCacheDate: Date?

    public init(
        baseURL: URL = OpenRouterClient.defaultBaseURL,
        session: URLSession = OpenRouterClient.defaultSession(),
        apiKeyProvider: @escaping @Sendable () -> String?,
        referer: String? = nil,
        title: String? = "Genifer",
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let trimmed = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        self.baseURL = URL(string: trimmed) ?? baseURL
        self.session = session
        self.apiKeyProvider = apiKeyProvider
        self.referer = referer
        self.title = title
        self.now = now
    }

    public static func defaultSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 180
        return URLSession(configuration: config)
    }

    public func invalidateModelCache() {
        cachedModels = nil
        modelCacheDate = nil
    }

    // MARK: - Model discovery

    public func models() async throws -> [ModelInfo] {
        if let cachedModels, let modelCacheDate, now().timeIntervalSince(modelCacheDate) < Self.modelCacheTTL {
            return cachedModels
        }

        let url = baseURL.appendingPathComponent("images/models")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        try await applyAuth(&req)

        let data = try await perform(req)
        let decoded: ImageModelsResponse
        do {
            decoded = try JSONDecoder().decode(ImageModelsResponse.self, from: data)
        } catch {
            throw GenerationError(.other, "Failed to decode models response: \(error.localizedDescription)")
        }

        let models = decoded.data.map { raw in
            ModelInfo(
                id: raw.id,
                name: (raw.name?.isEmpty == false) ? raw.name! : raw.id,
                source: .cloud,
                availability: .ready,
                capabilities: Self.modelCapabilities(for: raw)
            )
        }
        cachedModels = models
        modelCacheDate = now()
        return models
    }

    // MARK: - Pricing

    public func pricing(for modelID: String) async throws -> ModelPrice {
        let urlString = baseURL.absoluteString + "/images/models/" + modelID + "/endpoints"
        guard let url = URL(string: urlString) else {
            return .unknown
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        try await applyAuth(&req)

        let data = try await perform(req)
        let decoded: EndpointsResponse
        do {
            decoded = try JSONDecoder().decode(EndpointsResponse.self, from: data)
        } catch {
            throw GenerationError(.other, "Failed to decode endpoints response: \(error.localizedDescription)")
        }
        return Self.classifyPricing(decoded)
    }

    // MARK: - Generation

    public nonisolated func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(.status("Generating..."))
                    let result = try await self.executeGenerate(request)
                    continuation.yield(.completed(result))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func executeGenerate(_ request: GenerationRequest) async throws -> GenerationResult {
        try Task.checkCancellation()
        let caps = try await capabilities(for: request.modelID)
        try ReferenceValidator.validate(capabilities: caps, references: request.referenceImages, requireMinimum: true)

        var background = request.background
        var outputFormat = request.outputFormat

        // Guard: never send unsupported GIF output or transparent background.
        if outputFormat == "gif" && !caps.supportsAnimatedGIF {
            outputFormat = ""
        }
        if background == "transparent" && !caps.supportsTransparentBackground {
            background = ""
            outputFormat = ""
        } else if background == "transparent" && outputFormat == "gif" {
            background = ""
        }

        let refs: [InputReferencePayload]? = request.referenceImages.isEmpty
            ? nil
            : try request.referenceImages.map { ref in
                let mt: String
                if ref.mediaType.isEmpty {
                    mt = try ReferenceValidator.inspect(ref.data).mediaType
                } else {
                    mt = ref.mediaType
                }
                let dataURL = "data:\(mt);base64,\(ref.data.base64EncodedString())"
                return InputReferencePayload(type: "image_url", imageURL: .init(url: dataURL))
            }

        let payload = GeneratePayload(
            model: request.modelID,
            prompt: request.prompt,
            n: 1,
            aspectRatio: request.aspectRatio.isEmpty ? nil : request.aspectRatio,
            background: background.isEmpty ? nil : background,
            outputFormat: outputFormat.isEmpty ? nil : outputFormat,
            seed: request.seed,
            inputReferences: refs
        )

        let url = baseURL.appendingPathComponent("images")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)
        try await applyAuth(&req)

        let data = try await perform(req)
        let parsed: GenerateResponse
        do {
            parsed = try JSONDecoder().decode(GenerateResponse.self, from: data)
        } catch {
            throw GenerationError(.other, "Failed to decode generation response: \(error.localizedDescription)")
        }

        guard let first = parsed.data.first, !first.b64JSON.isEmpty else {
            throw GenerationError(.generationFailed, "empty response")
        }
        guard let imageBytes = Data(base64Encoded: first.b64JSON) else {
            throw GenerationError(.other, "Failed to decode base64 image bytes.")
        }

        return GenerationResult(
            data: imageBytes,
            mediaType: first.mediaType,
            costUSD: parsed.usage?.cost ?? 0,
            seed: first.seed ?? parsed.seed
        )
    }

    // MARK: - Text completion

    public func generateText(_ request: TextRequest) async throws -> String {
        let payload = ChatCompletionPayload(
            model: request.modelID,
            messages: [
                .init(
                    role: "system",
                    content: "You name image files. Reply with one short, descriptive, filesystem-safe file name with no extension, using letters, numbers, spaces, and hyphens only."
                ),
                .init(role: "user", content: request.prompt)
            ]
        )

        let url = baseURL.appendingPathComponent("chat/completions")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)
        try await applyAuth(&req)

        let data = try await perform(req)
        let parsed: ChatCompletionResponse
        do {
            parsed = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        } catch {
            throw GenerationError(.other, "Failed to decode chat response: \(error.localizedDescription)")
        }
        guard let content = parsed.choices.first?.message.content else {
            throw GenerationError(.other, "Empty chat response.")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    private func capabilities(for modelID: String) async throws -> Capabilities {
        let list = try await models()
        guard let match = list.first(where: { $0.id == modelID }) else {
            throw GenerationError(.other, "Unknown model \"\(modelID)\"")
        }
        return match.capabilities
    }

    private func applyAuth(_ request: inout URLRequest) async throws {
        guard let rawKey = await apiKeyProvider() else {
            throw GenerationError(.noAPIKey)
        }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw GenerationError(.noAPIKey)
        }
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        if let referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "HTTP-Referer")
        }
        if let title, !title.isEmpty {
            request.setValue(title, forHTTPHeaderField: "X-Title")
        }
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw GenerationError(.cancelled)
        } catch is CancellationError {
            throw GenerationError(.cancelled)
        } catch {
            throw GenerationError(.other, "Request failed: \(error.localizedDescription)")
        }

        guard let http = response as? HTTPURLResponse else {
            throw GenerationError(.other, "Invalid HTTP response.")
        }
        guard http.statusCode == 200 else {
            throw Self.mapHTTPError(status: http.statusCode, body: data)
        }
        return data
    }

    // MARK: - Pure parsing & classification helpers (unit-testable)

    static func capabilitiesFrom(params: [String: SupportedParameter]) -> Capabilities {
        var caps = Capabilities()
        if let p = params["input_references"] {
            caps.acceptsReferenceImages = true
            if p.type == "range" {
                caps.referenceMin = countBound(p.min)
                caps.referenceMax = countBound(p.max)
            }
        }
        if let p = params["output_format"], let values = p.values {
            caps.outputFormats = values
            caps.supportsAnimatedGIF = values.contains("gif")
        }
        if let p = params["aspect_ratio"], let values = p.values {
            caps.aspectRatios = values
        }
        if params["seed"] != nil {
            caps.supportsSeed = true
        }
        if let p = params["background"], let values = p.values {
            caps.supportsTransparentBackground = values.contains("transparent")
        }
        return caps
    }

    /// Mirrors `../genifer` supplement for Recraft v4 Styles models whose API metadata
    /// omits documented input constraints (PNG/JPEG/WebP, shortest edge >= 256).
    static func modelCapabilities(for raw: RawImageModel) -> Capabilities {
        var caps = capabilitiesFrom(params: raw.supportedParameters ?? [:])
        switch raw.id {
        case "recraft/recraft-v4-styles",
             "recraft/recraft-v4-styles-pro",
             "recraft/recraft-v4-styles-vector",
             "recraft/recraft-v4-styles-pro-vector":
            caps.referenceMediaTypes = ["image/png", "image/jpeg", "image/webp"]
            caps.referenceMinWidth = 256
            caps.referenceMinHeight = 256
        default:
            break
        }
        return caps
    }

    static func countBound(_ value: Double?) -> Int? {
        guard let value, value >= 0, value < Double(Int.max), value.rounded(.towardZero) == value else {
            return nil
        }
        return Int(value)
    }

    static func classifyPricing(_ response: EndpointsResponse) -> ModelPrice {
        var haveImageLine = false
        var tiered = false
        var haveToken = false
        var minUSD: Double?

        for endpoint in response.endpoints ?? [] {
            for line in endpoint.pricing ?? [] where line.billable == "output_image" {
                switch line.unit {
                case "image", "megapixel":
                    haveImageLine = true
                    if let variant = line.variant, !variant.isEmpty {
                        tiered = true
                    }
                    if let current = minUSD {
                        minUSD = min(current, line.costUSD)
                    } else {
                        minUSD = line.costUSD
                    }
                case "token":
                    haveToken = true
                default:
                    break
                }
            }
        }

        if haveImageLine, let minUSD {
            if minUSD == 0 { return .free }
            return tiered ? .perImageTiered(minUSD: minUSD) : .perImage(usd: minUSD)
        }
        if haveToken { return .perToken }
        return .unknown
    }

    static func mapHTTPError(status: Int, body: Data) -> GenerationError {
        if let detail = extractJSONErrorMessage(from: body) {
            switch status {
            case 401, 403:
                return GenerationError(.auth, detail)
            case 402:
                return GenerationError(.insufficientCredit, detail)
            case 502:
                return GenerationError(.generationFailed, detail)
            default:
                return GenerationError(.other, "Unexpected status \(status): \(detail)")
            }
        }
        if looksLikeHTML(body) {
            return GenerationError(.other, "HTTP \(status): OpenRouter returned a web page instead of an API response. A network proxy or firewall may be blocking access.")
        }
        let detail = rawBodySnippet(body)
        switch status {
        case 401, 403:
            return GenerationError(.auth, detail)
        case 402:
            return GenerationError(.insufficientCredit, detail)
        case 502:
            return GenerationError(.generationFailed, detail)
        default:
            return GenerationError(.other, "Unexpected status \(status): \(detail)")
        }
    }

    static func extractErrorMessage(from body: Data) -> String {
        if let detail = extractJSONErrorMessage(from: body) {
            return detail
        }
        if looksLikeHTML(body) {
            return "OpenRouter returned a web page instead of an API response. A network proxy or firewall may be blocking access."
        }
        return rawBodySnippet(body)
    }

    private static func extractJSONErrorMessage(from body: Data) -> String? {
        guard let env = try? JSONDecoder().decode(ErrorEnvelope.self, from: body),
              let msg = env.error?.message, !msg.isEmpty else {
            return nil
        }
        return msg
    }

    private static func looksLikeHTML(_ body: Data) -> Bool {
        let prefix = String(data: body.prefix(256), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        return prefix.hasPrefix("<!doctype html") || prefix.hasPrefix("<html") || prefix.hasPrefix("<head") || prefix.hasPrefix("<body") || prefix.hasPrefix("<!--")
    }

    private static func rawBodySnippet(_ body: Data) -> String {
        let raw = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { return "(no detail)" }
        let collapsed = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.count > 200 ? String(collapsed.prefix(200)) + "..." : collapsed
    }

    // MARK: - Wire DTOs

    struct ImageModelsResponse: Decodable {
        let data: [RawImageModel]
    }

    struct RawImageModel: Decodable {
        let id: String
        let name: String?
        let supportedParameters: [String: SupportedParameter]?

        enum CodingKeys: String, CodingKey {
            case id, name
            case supportedParameters = "supported_parameters"
        }
    }

    struct SupportedParameter: Decodable {
        let type: String?
        let values: [String]?
        let min: Double?
        let max: Double?
    }

    struct EndpointsResponse: Decodable {
        let endpoints: [Endpoint]?

        struct Endpoint: Decodable {
            let pricing: [PricingLine]?
        }

        struct PricingLine: Decodable {
            let billable: String?
            let unit: String?
            let costUSD: Double
            let variant: String?

            enum CodingKeys: String, CodingKey {
                case billable, unit, variant
                case costUSD = "cost_usd"
            }
        }
    }

    struct GeneratePayload: Encodable {
        let model: String
        let prompt: String
        let n: Int
        let aspectRatio: String?
        let background: String?
        let outputFormat: String?
        let seed: Int64?
        let inputReferences: [InputReferencePayload]?

        enum CodingKeys: String, CodingKey {
            case model, prompt, n, background, seed
            case aspectRatio = "aspect_ratio"
            case outputFormat = "output_format"
            case inputReferences = "input_references"
        }
    }

    struct InputReferencePayload: Encodable {
        let type: String
        let imageURL: ImageURLPayload

        enum CodingKeys: String, CodingKey {
            case type
            case imageURL = "image_url"
        }

        struct ImageURLPayload: Encodable {
            let url: String
        }
    }

    struct GenerateResponse: Decodable {
        let data: [ImageItem]
        let seed: Int64?
        let usage: Usage?

        struct ImageItem: Decodable {
            let b64JSON: String
            let mediaType: String
            let seed: Int64?

            enum CodingKeys: String, CodingKey {
                case b64JSON = "b64_json"
                case mediaType = "media_type"
                case seed
            }
        }

        struct Usage: Decodable {
            let cost: Double?
        }
    }

    struct ChatCompletionPayload: Encodable {
        let model: String
        let messages: [Message]

        struct Message: Encodable {
            let role: String
            let content: String
        }
    }

    struct ChatCompletionResponse: Decodable {
        let choices: [Choice]

        struct Choice: Decodable {
            let message: Message
        }

        struct Message: Decodable {
            let content: String
        }
    }

    struct ErrorEnvelope: Decodable {
        let error: Inner?
        struct Inner: Decodable {
            let message: String?
        }
    }
}
