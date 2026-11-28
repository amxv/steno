import Foundation
import StenoCore
import Testing

private let sample = Data("only-send-this-audio".utf8)
private let unauthorized = ProviderError.unauthorized("Key rejected")

private actor Stub {
    struct Response {
        let delay: Duration
        let status: Int
        init(_ status: Int = 200, after delay: Duration = .zero) {
            self.delay = delay
            self.status = status
        }
    }

    let primary: Response
    let fallback: Response
    private(set) var starts: [String: ContinuousClock.Instant] = [:]
    private(set) var cancelled: Set<String> = []

    init(primary: Response, fallback: Response = .init()) {
        self.primary = primary
        self.fallback = fallback
    }

    func respond(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        #expect(body.contains(String(decoding: sample, as: UTF8.self)))
        let model = body.contains("name=\"model\"\r\n\r\nprimary\r\n") ? "primary" : "fallback"
        #expect(starts.updateValue(.now, forKey: model) == nil)
        let reply = model == "primary" ? primary : fallback
        do { try await Task.sleep(for: reply.delay) }
        catch { cancelled.insert(model); throw error }
        let json = reply.status == 200 ? #"{"text":"ok"}"# : #"{"detail":"Key rejected"}"#
        return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: reply.status,
                                                httpVersion: nil, headerFields: nil)!)
    }

    nonisolated func run(probe: ProbeOutcome = .answered, delay: Double = 10, fallback: Bool = true,
                         timeout: Duration = .seconds(2)) async throws -> TranscriptionReply {
        var settings = TranscriptionSettings()
        settings.model = "primary"
        settings.fallback = fallback ? .init(providerID: "deepinfra", model: "fallback") : nil
        settings.hedgeDelaySeconds = delay
        let client = TranscriptionClient(transport: respond)
        let race = Transcriber(timeout: timeout) { model, bytes in
            try await client.transcribe(audio: bytes, provider: .deepInfra, apiKey: "stub",
                                        model: model.model, language: "en")
        }
        return try await race.transcribe(sample, settings: settings, probe: probe)
    }
}

@Test func healthyPrimaryOnlyUploadsOnce() async throws {
    let stub = Stub(primary: .init())
    #expect(try await stub.run().model.model == "primary")
    #expect(await stub.starts.count == 1)
}

@Test func answeredOrYoungProbeWaitsForHedgeDelay() async throws {
    for outcome in [ProbeOutcome.answered, .pending(.milliseconds(1999))] {
        let stub = Stub(primary: .init(after: .seconds(30)))
        let reply = try await stub.run(probe: outcome, delay: 0.1)
        #expect(reply.model.model == "fallback")
        let starts = await stub.starts
        #expect(try #require(starts["primary"]).duration(to: #require(starts["fallback"])) >= .milliseconds(80))
        #expect(await stub.cancelled == ["primary"])
    }
}

@Test func stalledOrFailedProbeLaunchesBothWithoutDelay() async throws {
    for outcome in [ProbeOutcome.pending(.seconds(2)), .failed(ProviderError.networkFailure)] {
        let stub = Stub(primary: .init(after: .seconds(30)), fallback: .init(after: .milliseconds(10)))
        #expect(try await stub.run(probe: outcome).model.model == "fallback")
        #expect(await stub.starts.count == 2)
        #expect(await stub.cancelled == ["primary"])
    }
}

@Test func primaryFailureStartsFallbackImmediately() async throws {
    let stub = Stub(primary: .init(404))
    #expect(try await stub.run().model.model == "fallback")
    #expect(await stub.starts.count == 2)
}

@Test func unauthorizedPrimaryOrProbeSuppressesFallback() async {
    let stub = Stub(primary: .init(401))
    await #expect(throws: unauthorized) { try await stub.run(probe: .failed(unauthorized)) }
    #expect(await stub.starts.isEmpty)
    await #expect(throws: unauthorized) { try await stub.run() }
    #expect(await stub.starts.count == 1)
}

@Test func primaryErrorWinsInEitherFailureOrder() async {
    for pause in [true, false] {
        let stub = Stub(primary: .init(404, after: pause ? .milliseconds(50) : .zero),
                        fallback: .init(500, after: pause ? .zero : .milliseconds(50)))
        await #expect(throws: ProviderError.modelNotFound("Key rejected")) {
            try await stub.run(probe: .failed(ProviderError.timeout))
        }
        #expect(await stub.starts.count == 2)
    }
}

@Test func noFallbackEvenWhenProbeFailedAndPrimaryFails() async {
    let stub = Stub(primary: .init(404))
    await #expect(throws: ProviderError.modelNotFound("Key rejected")) {
        try await stub.run(probe: .failed(ProviderError.timeout), delay: 0, fallback: false)
    }
    #expect(await stub.starts.count == 1)
}

@Test func cancellationStopsBothUploads() async throws {
    let stub = Stub(primary: .init(after: .seconds(30)), fallback: .init(after: .seconds(30)))
    let task = Task { try await stub.run(probe: .pending(.seconds(3))) }
    let deadline = ContinuousClock.now + .seconds(1)
    while await stub.starts.count < 2 && ContinuousClock.now < deadline { await Task.yield() }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(await stub.cancelled == ["primary", "fallback"])
}

@Test func overallTimeoutCancelsBothUploads() async {
    let stub = Stub(primary: .init(after: .seconds(30)), fallback: .init(after: .seconds(30)))
    await #expect(throws: ProviderError.timeout) {
        try await stub.run(probe: .pending(.seconds(3)), timeout: .milliseconds(80))
    }
    #expect(await stub.cancelled == ["primary", "fallback"])
}
