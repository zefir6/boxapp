import Foundation
import Testing
@testable import BoxApp

struct UnitTests {
    @Test(arguments: [
        ("box.example.com", "https://box.example.com"),
        (" https://box.example.com/ ", "https://box.example.com"),
        ("http://192.168.1.5:7745/api/v1/", "http://192.168.1.5:7745"),
        ("https://example.com/homebox/api", "https://example.com/homebox"),
    ])
    func normalizesURL(input: String, expected: String) {
        #expect(AppSettings.normalize(input)?.absoluteString == expected)
    }

    @Test func rejectsBadURL() {
        #expect(AppSettings.normalize("") == nil)
        #expect(AppSettings.normalize("ftp://x") == nil)
    }

    @Test func parsesEnv() {
        let env = AppSettings.parseEnv("# c\nA=1\nexport B=\"x=y\"\n\nC = 'z'\n")
        #expect(env == ["A": "1", "B": "x=y", "C": "z"])
    }

    @Test func clipsByUnicodeScalars() {
        #expect("żółć".clipped(2) == "żó")
        #expect("ab".clipped(5) == "ab")
    }

    @Test(arguments: AIProvider.claude.models)
    func claudeRequestShape(model: AIModel) throws {
        let request = try ClaudeRecognizer(apiKey: "k", model: model.id, baseURL: URL(string: "https://ai")!)
            .makeRequest(jpegs: [Data([1, 2])], context: RecognitionContext(existingTags: [], multiple: true))
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        let fallback = !model.id.contains("haiku")
        #expect(body["model"] as? String == model.id)
        #expect((body["fallbacks"] != nil) == fallback)
        #expect((request.value(forHTTPHeaderField: "anthropic-beta") != nil) == fallback)
    }

    @MainActor @Test func eachProviderRemembersItsOwnModel() {
        let name = UUID().uuidString
        let settings = AppSettings(defaults: UserDefaults(suiteName: name)!, usesKeychain: false)
        settings.aiProvider = .privatemode
        #expect(settings.recognizer == nil) // no key yet
        settings.aiKey = "p"
        settings.aiModel = "deepseek-flash-latest"
        #expect(settings.recognizer is ChatCompletionsRecognizer)
        settings.aiProvider = .openAI
        #expect(settings.aiKey.isEmpty && settings.aiModel == "gpt-6.2-sol")

        let reloaded = AppSettings(defaults: UserDefaults(suiteName: name)!, usesKeychain: false)
        #expect(reloaded.aiProvider == .openAI)
        reloaded.aiProvider = .privatemode
        #expect(reloaded.aiModel == "deepseek-flash-latest")
    }

    /// Full HTTP round trip against scripts/fake_ai.py, which validates each provider's request format.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_AI_URL"] != nil), arguments: [AIProvider.claude, .openAI])
    func recognizesThroughHTTP(provider: AIProvider) async throws {
        let url = try #require(URL(string: ProcessInfo.processInfo.environment["TEST_AI_URL"]!))
        let context = RecognitionContext(existingTags: ["Appliances"], multiple: false)
        let result = try await provider.make(apiKey: "k", model: provider.models[0].id, baseURL: url)
            .recognize(jpegs: [await testPhoto()], context: context)
        #expect(result.map(\.name) == ["Test hammer"] && result[0].newTag == "Tools")

        await #expect(throws: AppError.self) {
            try await provider.make(apiKey: "refuse", model: provider.models[0].id, baseURL: url)
                .recognize(jpegs: [await testPhoto()], context: context)
        }
        try await provider.checkKey("k", baseURL: url)
        await #expect(throws: HTTPError.self) { try await provider.checkKey("bad", baseURL: url) }
    }
}

/// Runs against a disposable Homebox; see scripts/test.sh.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["TEST_HOMEBOX_URL"] != nil))
struct HomeboxIntegrationTests {
    let backend = HomeboxBackend(baseURL: URL(string: ProcessInfo.processInfo.environment["TEST_HOMEBOX_URL"] ?? "http://x")!,
                                 token: ProcessInfo.processInfo.environment["TEST_HOMEBOX_API"] ?? "")

    @Test func roundTrip() async throws {
        #expect(try await backend.verify().hasPrefix("Homebox v"))
        let name = "Pudło ł " + UUID().uuidString
        let garage = try #require(try await backend.places().first)
        let box = try await backend.createPlace(name: name, parentID: garage.id)
        #expect(try await backend.places().contains(box))

        let tag = try await backend.createTag(name: "Tag " + UUID().uuidString.prefix(6))
        #expect(try await backend.tags().contains(tag))

        let before = Date().addingTimeInterval(-60)
        let id = try await backend.createItem(NewItem(name: "Wiertarka", description: "Niebieska", quantity: 3, placeID: box.id,
                                                      tagIDs: [tag.id], manufacturer: "Bosch", modelNumber: "GSR 12V"))
        #expect(try await backend.findItem(name: "Wiertarka", placeID: box.id, createdAfter: before, excluding: []) == id)
        #expect(try await backend.findItem(name: "Wiertarka", placeID: box.id, createdAfter: before, excluding: [id]) == nil)
        #expect(try await backend.findItem(name: "Wiertarka", placeID: box.id, createdAfter: Date().addingTimeInterval(600), excluding: []) == nil)

        let jpeg = await testPhoto()
        try await backend.uploadPhoto(jpeg, name: "b.jpg", itemID: id, primary: false)
        try await backend.uploadPhoto(jpeg, name: "a.jpg", itemID: id, primary: true)
        #expect(try await backend.photoNames(itemID: id) == ["a.jpg", "b.jpg"])

        let detail = try await backend.itemDetail(id: id)
        #expect(detail.item.quantity == 3 && detail.manufacturer == "Bosch" && detail.modelNumber == "GSR 12V")
        #expect(detail.item.tagNames == [tag.name] && detail.item.placeName == name && detail.item.description == "Niebieska")
        #expect(detail.photoIDs.count == 2)
        #expect(try await backend.photo(itemID: id, photoID: detail.photoIDs[0]) == jpeg)

        let inBox = try await backend.items(ItemFilter(placeID: box.id), page: 1)
        #expect(inBox.items.map(\.id) == [id] && inBox.total == 1)
        #expect(try await backend.items(ItemFilter(query: "Wiertarka"), page: 1).items.contains { $0.id == id })

        try await Task.sleep(for: .seconds(1.1)) // so the creation times differ
        let second = try await backend.createItem(NewItem(name: "Zszywacz", description: "", quantity: 1, placeID: box.id,
                                                          tagIDs: [], manufacturer: "", modelNumber: ""))
        let newest = try await backend.items(ItemFilter(placeID: box.id, order: .newest), page: 1)
        #expect(newest.items.map(\.id) == [second, id])
        let byName = try await backend.items(ItemFilter(placeID: box.id, order: .name), page: 1)
        #expect(byName.items.map(\.id) == [id, second])
        let tagged = try await backend.items(ItemFilter(tagID: tag.id), page: 1)
        #expect(tagged.items.map(\.id) == [id] && tagged.total == 1)
    }

    @Test func badKeyIsReported() async {
        await #expect(throws: HTTPError.self) { try await HomeboxBackend(baseURL: backend.baseURL, token: "hb_wrong").verify() }
    }
}
