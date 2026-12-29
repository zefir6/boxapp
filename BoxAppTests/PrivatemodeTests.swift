import Foundation
import Testing
@testable import BoxApp

@MainActor
struct PrivatemodeTests {
    /// An engine whose SDK is replaced by a stub, to test the bridge around it.
    private func engine(_ stub: String, timeout: Duration = .seconds(20)) throws -> PrivatemodeEngine {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "export class PrivatemodeCore { constructor(o) { this.key = o.apiKey } \(stub) }"
            .write(to: directory.appending(path: "privatemode-ai.js"), atomically: true, encoding: .utf8)
        return PrivatemodeEngine(sdk: directory, timeout: timeout)
    }

    private func error(_ work: () async throws -> Void) async -> (any Error)? {
        do { try await work(); return nil } catch { return error }
    }

    @Test func verifiesOnceThenSends() async throws {
        let engine = try engine("""
        async verify() { window.count = (window.count ?? 0) + 1 }
        async refreshSecret() { this.secret = true }
        async chatCompletions(body) { return { body: { echo: body.text, key: this.key, secret: this.secret, count: window.count } } }
        """)
        let body = Data(#"{"text":"żółć \"q\""}"#.utf8)
        async let first = engine.chatCompletion(apiKey: "k", body: body)
        async let second = engine.chatCompletion(apiKey: "k", body: body)
        for data in try await [first, second] {
            let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["echo"] as? String == "żółć \"q\"" && json["key"] as? String == "k")
            #expect(json["secret"] as? Bool == true && json["count"] as? Int == 1)
        }
    }

    @Test func failedVerificationSendsNothingAndIsRepeated() async throws {
        let engine = try engine("""
        async verify() { window.count = (window.count ?? 0) + 1; if (window.count === 1) throw new Error('measurement mismatch') }
        async refreshSecret() {}
        async chatCompletions() { return { body: { count: window.count } } }
        """)
        let failure = await error { _ = try await engine.chatCompletion(apiKey: "k", body: Data("{}".utf8)) }
        #expect(failure is AppError && failure!.localizedDescription.contains("nothing was sent"))
        #expect(failure!.localizedDescription.contains("measurement mismatch"))
        let retried = try await engine.chatCompletion(apiKey: "k", body: Data("{}".utf8))
        #expect(String(decoding: retried, as: UTF8.self) == #"{"count":2}"#)
    }

    @Test func classifiesErrors() async throws {
        let engine = try engine("""
        async verify() { throw new Error(this.key === 'net' ? 'net/http: fetch() failed: Load failed' : 'Unauthorized (status code: 401)') }
        """)
        #expect(await error { try await engine.verify(apiKey: "net") }?.isConnectivity == true)
        #expect(await error { try await engine.verify(apiKey: "bad") }?.isAccessDenied == true)
    }

    @Test func brokenSDKIsReportedInsteadOfWaitingForever() async throws {
        let engine = PrivatemodeEngine(sdk: URL.temporaryDirectory.appending(path: "missing"), timeout: .seconds(20))
        let failure = await error { try await engine.verify(apiKey: "k") }
        #expect(failure is AppError && failure?.localizedDescription.contains("could not start") == true)
    }

    @Test func hangingPageTimesOut() async throws {
        let engine = try engine("async verify() { await new Promise(() => {}) }", timeout: .seconds(1))
        #expect(await error { try await engine.verify(apiKey: "k") }?.isConnectivity == true)
    }

    /// The real SDK in the real web view against the real service: everything up to the rejected key must work.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_AI_URL"] != nil))
    func realSDKReachesPrivatemode() async throws {
        let failure = await error { try await PrivatemodeEngine.shared.verify(apiKey: "invalid-key") }
        #expect((failure as? HTTPError)?.status == 401, "\(String(describing: failure))")
    }

    /// Real attestation and recognition. Run with PRIVATEMODE_API_KEY=... scripts/test.sh; costs a fraction of a cent.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_PRIVATEMODE_KEY"]?.isEmpty == false), arguments: AIProvider.privatemode.models)
    func realAttestationAndRecognition(model: AIModel) async throws {
        let key = ProcessInfo.processInfo.environment["TEST_PRIVATEMODE_KEY"]!
        let result = try await AIProvider.privatemode.make(apiKey: key, model: model.id)
            .recognize(jpegs: [SamplePhoto.make()], context: RecognitionContext(existingTags: ["Tools"], multiple: false))
        #expect(!result.isEmpty && !result[0].name.isEmpty)
    }
}
