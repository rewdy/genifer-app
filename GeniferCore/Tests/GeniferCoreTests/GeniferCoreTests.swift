import Foundation
import Testing
@testable import GeniferCore

private func makeTinyPNG(width: Int = 1, height: Int = 1) -> Data {
    // Valid 1x1 PNG encoded directly; width/height parameters only for 1x1 default.
    _ = (width, height)
    let base64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+X2ZkAAAAASUVORK5CYII="
    return Data(base64Encoded: base64)!
}

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    return URLSession(configuration: config)
}

private func readBody(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

@Suite("Core Models & Filtering")
struct ModelsTests {
    @Test func codableRoundTripAndDefaults() throws {
        let model = ModelInfo(
            id: "local:flux2-klein-4b:q4",
            name: "Flux Dev",
            source: .local,
            availability: .notDownloaded(bytes: 4_200_000_000),
            capabilities: Capabilities(
                acceptsReferenceImages: true,
                referenceMin: 0,
                referenceMax: 4,
                outputFormats: ["png", "svg"],
                aspectRatios: ["1:1", "16:9"],
                supportsSeed: true
            )
        )
        let data = try JSONEncoder().encode(model)
        let decoded = try JSONDecoder().decode(ModelInfo.self, from: data)
        #expect(decoded == model)
        #expect(!decoded.capabilities.supportsSVG)
        #expect(!decoded.capabilities.acceptsReferenceImages)
        #expect(!decoded.capabilities.supportsAnimatedGIF)
        #expect(!decoded.capabilities.supportsTransparentBackground)
        let legacy = try JSONDecoder().decode(ModelInfo.self, from: Data(#"{"id":"cloud/a","name":"A"}"#.utf8))
        #expect(legacy.source == .cloud)
        #expect(legacy.availability == .ready)
        #expect(GenerationRequest(modelID: "cloud/a", prompt: "test").source == .cloud)
        #expect(!decoded.availability.isReady)
    }

    @Test func filterCompositionAndFavoritesOrder() {
        let m1 = ModelInfo(id: "a", name: "Alpha", capabilities: Capabilities(supportsSeed: true))
        let m2 = ModelInfo(id: "b", name: "Beta", capabilities: Capabilities(acceptsReferenceImages: true, supportsSeed: true))
        let m3 = ModelInfo(id: "c", name: "Gamma", capabilities: Capabilities(acceptsReferenceImages: true, supportsSeed: true, supportsAnimatedGIF: true))

        var filters = PickerFilters()
        filters.references = true
        filters.seed = true

        let visible = PickerFilters.visibleModels(
            from: [m1, m2, m3],
            favorites: ["c", "missing-id"],
            filters: filters,
            searchText: ""
        )
        #expect(visible.map(\.id) == ["c", "b"])

        let searched = PickerFilters.visibleModels(
            from: [m1, m2, m3],
            favorites: ["c"],
            filters: PickerFilters(),
            searchText: "beta"
        )
        #expect(searched.map(\.id) == ["b"])
    }

    @Test func pricingBadgeFormatting() {
        #expect(ModelPrice.unknown.badgeText == nil)
        #expect(ModelPrice.free.badgeText == "free")
        #expect(ModelPrice.perToken.badgeText == "per token")
        #expect(ModelPrice.perImage(usd: 0.02).badgeText == "$0.02/img")
        #expect(ModelPrice.perImage(usd: 0.004).badgeText == "$0.004/img")
        #expect(ModelPrice.perImageTiered(minUSD: 0.03).badgeText == "from $0.03/img")
    }
}

@Suite("Reference Validator")
struct ReferenceValidatorTests {
    @Test func inspectsValidPNG() throws {
        let info = try ReferenceValidator.inspect(makeTinyPNG())
        #expect(info.mediaType == "image/png")
        #expect(info.width == 1)
        #expect(info.height == 1)
    }

    @Test func rejectsOversizedAndCorruptBytes() {
        let big = Data(repeating: 0, count: ReferenceValidator.maxReferenceBytes + 1)
        #expect(throws: GenerationError.self) {
            try ReferenceValidator.inspect(big)
        }
        #expect(throws: GenerationError.self) {
            try ReferenceValidator.inspect(Data("not an image".utf8))
        }
    }

    @Test func enforcesMinMaxAndDimensions() {
        let ref = ReferenceImage(data: makeTinyPNG(), mediaType: "image/png")
        let caps = Capabilities(
            acceptsReferenceImages: true,
            referenceMin: 1,
            referenceMax: 1,
            referenceMediaTypes: ["image/png"],
            referenceMinWidth: 256,
            referenceMinHeight: 256
        )
        // Min skipped when attaching
        #expect(throws: Never.self) {
            try ReferenceValidator.validate(capabilities: caps, references: [], requireMinimum: false)
        }
        // Min enforced on submit
        #expect(throws: GenerationError.self) {
            try ReferenceValidator.validate(capabilities: caps, references: [], requireMinimum: true)
        }
        // Max enforced immediately
        #expect(throws: GenerationError.self) {
            try ReferenceValidator.validate(capabilities: caps, references: [ref, ref], requireMinimum: false)
        }
        // Min dimension enforced
        #expect(throws: GenerationError.self) {
            try ReferenceValidator.validate(capabilities: caps, references: [ref], requireMinimum: true)
        }
    }
}

@Suite("OpenRouter Client & Model Registry", .serialized)
struct OpenRouterClientTests {
    @Test func discoveryParsesCapabilitiesAndRecraftSupplement() async throws {
        let session = makeMockSession()
        MockURLProtocol.handler = { req in
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
            let json = """
            {
              "data": [
                {
                  "id": "recraft/recraft-v4-styles-vector",
                  "name": "Recraft Vector",
                  "supported_parameters": {
                    "input_references": { "type": "range", "min": 1, "max": 5 },
                    "output_format": { "type": "enum", "values": ["svg"] },
                    "aspect_ratio": { "type": "enum", "values": ["1:1", "16:9"] },
                    "seed": { "type": "boolean" }
                  }
                },
                {
                  "id": "vendor/anim-model",
                  "name": "Anim Model",
                  "supported_parameters": {
                    "output_format": { "type": "enum", "values": ["png", "gif"] },
                    "background": { "type": "enum", "values": ["transparent", "opaque"] }
                  }
                }
              ]
            }
            """
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(json.utf8))
        }

        let client = OpenRouterClient(session: session, apiKeyProvider: { "test-key" })
        let models = try await client.models()
        #expect(models.count == 2)
        let recraft = models[0]
        #expect(recraft.source == .cloud)
        #expect(recraft.availability == .ready)
        #expect(recraft.capabilities.referenceMin == 1)
        #expect(recraft.capabilities.referenceMax == 5)
        #expect(recraft.capabilities.referenceMinWidth == 256)
        #expect(recraft.capabilities.referenceMediaTypes == ["image/png", "image/jpeg", "image/webp"])
        #expect(recraft.capabilities.supportsSVG)

        let anim = models[1]
        #expect(anim.capabilities.supportsAnimatedGIF)
        #expect(anim.capabilities.supportsTransparentBackground)
    }

    @Test func pricingClassification() {
        let tiered = OpenRouterClient.EndpointsResponse(endpoints: [
            .init(pricing: [
                .init(billable: "output_image", unit: "image", costUSD: 0.08, variant: "2k"),
                .init(billable: "output_image", unit: "image", costUSD: 0.03, variant: "1k")
            ])
        ])
        #expect(OpenRouterClient.classifyPricing(tiered) == .perImageTiered(minUSD: 0.03))

        let free = OpenRouterClient.EndpointsResponse(endpoints: [
            .init(pricing: [.init(billable: "output_image", unit: "image", costUSD: 0, variant: nil)])
        ])
        #expect(OpenRouterClient.classifyPricing(free) == .free)

        let token = OpenRouterClient.EndpointsResponse(endpoints: [
            .init(pricing: [.init(billable: "output_image", unit: "token", costUSD: 0.001, variant: nil)])
        ])
        #expect(OpenRouterClient.classifyPricing(token) == .perToken)
    }

    @Test func generateGuardsUnsupportedParamsAndPreservesSVG() async throws {
        let session = makeMockSession()
        let svgBytes = Data("<svg xmlns=\"http://www.w3.org/2000/svg\"></svg>".utf8)
        var capturedPayload: [String: Any]?

        MockURLProtocol.handler = { req in
            let url = req.url!.path
            if url.hasSuffix("/images/models") {
                let json = """
                {
                  "data": [
                    {
                      "id": "simple/svg",
                      "name": "Simple SVG",
                      "supported_parameters": {
                        "output_format": { "type": "enum", "values": ["svg"] }
                      }
                    }
                  ]
                }
                """
                return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
            }
            let body = readBody(req)
            capturedPayload = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            let b64 = svgBytes.base64EncodedString()
            let json = """
            {
              "data": [{ "b64_json": "\(b64)", "media_type": "image/svg+xml" }],
              "seed": 77,
              "usage": { "cost": 0.025 }
            }
            """
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
        }

        let client = OpenRouterClient(session: session, apiKeyProvider: { "test-key" })
        var events: [GenerationEvent] = []
        let request = GenerationRequest(
            modelID: "simple/svg",
            prompt: "a vector star",
            background: "transparent",
            outputFormat: "gif"
        )
        for try await ev in client.generate(request) {
            events.append(ev)
        }
        #expect(capturedPayload?["background"] == nil)
        #expect(capturedPayload?["output_format"] == nil)
        #expect(capturedPayload?["n"] as? Int == 1)
        if case .completed(let result) = events.last {
            #expect(result.mediaType == "image/svg+xml")
            #expect(result.data == svgBytes)
            #expect(result.costUSD == 0.025)
            #expect(result.seed == 77)
        } else {
            Issue.record("Expected completed event")
        }
    }

    @Test func httpErrorMapping() {
        #expect(OpenRouterClient.mapHTTPError(status: 401, body: Data(#"{"error":{"message":"bad key"}}"#.utf8)).kind == .auth)
        #expect(OpenRouterClient.mapHTTPError(status: 402, body: Data(#"{"error":{"message":"low balance"}}"#.utf8)).kind == .insufficientCredit)
        #expect(OpenRouterClient.mapHTTPError(status: 502, body: Data(#"{"error":{"message":"upstream"}}"#.utf8)).kind == .generationFailed)

        let html = Data("<!DOCTYPE html><html><body>Blocked by proxy</body></html>".utf8)
        let blocked = OpenRouterClient.mapHTTPError(status: 403, body: html)
        #expect(blocked.kind == .other)
        #expect(blocked.detail.contains("proxy or firewall"))
        #expect(blocked.detail.count < 500)
    }

    @Test func registryCombinesCloudAndLocalProviders() async throws {
        struct MockLocalProvider: ImageProvider {
            let providerID = "local"
            let source: ModelSource = .local
            func models() async throws -> [ModelInfo] {
                [ModelInfo(id: "local:sdxl:q4", name: "SDXL", source: .local, availability: .notDownloaded(bytes: 6_000_000_000))]
            }
            func pricing(for modelID: String) async throws -> ModelPrice { .free }
            func generate(_ request: GenerationRequest) -> AsyncThrowingStream<GenerationEvent, Error> {
                AsyncThrowingStream { $0.finish() }
            }
            func generateText(_ request: TextRequest) async throws -> String { "" }
        }

        let session = makeMockSession()
        MockURLProtocol.handler = { req in
            let json = #"{"data":[{"id":"cloud/a","name":"Cloud A","supported_parameters":{}}]}"#
            return (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(json.utf8))
        }
        let cloud = OpenRouterClient(session: session, apiKeyProvider: { "key" })
        let registry = ModelRegistry(providers: [cloud, MockLocalProvider()])
        let all = try await registry.models()
        #expect(all.count == 2)
        #expect(all.contains { $0.source == .cloud && $0.availability == .ready })
        #expect(all.contains { $0.source == .local && !$0.availability.isReady })
    }
}
