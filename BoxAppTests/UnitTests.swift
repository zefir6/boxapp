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
        #expect(settings.needsAIConsent && settings.recognizer == nil) // nothing is sent before the user agrees
        settings.allowAI()
        #expect(settings.recognizer is ChatCompletionsRecognizer)
        settings.aiProvider = .openAI
        #expect(settings.aiKey.isEmpty && settings.aiModel == "gpt-6.2-sol")

        let reloaded = AppSettings(defaults: UserDefaults(suiteName: name)!, usesKeychain: false)
        #expect(reloaded.aiProvider == .openAI)
        reloaded.aiProvider = .privatemode
        #expect(reloaded.aiModel == "deepseek-flash-latest")
        #expect(!reloaded.needsAIConsent)
        reloaded.aiProvider = .claude
        reloaded.aiKey = "c"
        #expect(reloaded.needsAIConsent) // each company is asked about separately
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

    /// Homebox clears whatever an update leaves out, so compare the whole record.
    @Test func editsKeepEverythingElse() async throws {
        func call(_ method: String, _ id: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: backend.baseURL.appending(path: "api/v1/entities/" + id))
            request.httpMethod = method
            request.setValue("Bearer " + backend.token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try body.map { try JSONSerialization.data(withJSONObject: $0) }
            return try #require(try JSONSerialization.jsonObject(with: await HTTP.send(request)) as? [String: Any])
        }
        let garage = try #require(try await backend.places().first)
        let box = try await backend.createPlace(name: "Before", parentID: garage.id)
        let tag = try await backend.createTag(name: "Tag " + UUID().uuidString.prefix(6))
        let type = try #require((try await call("GET", box.id)["entityType"] as? [String: Any])?["id"])
        _ = try await call("PUT", box.id, [
            "id": box.id, "name": "Before", "parentId": garage.id, "entityTypeId": type, "tagIds": [tag.id], "assetId": "000-777",
            "description": "Blue", "notes": "Fragile", "insured": true, "quantity": 2.5, "purchaseDate": "2024-02-03", "purchasePrice": 12.34,
            "warrantyExpires": "2030-01-02", "serialNumber": "S1", "fields": [["type": "text", "name": "Colour", "textValue": "Red"]],
        ])
        let child = try await backend.createPlace(name: "Inner", parentID: box.id)
        try await backend.uploadPhoto(await testPhoto(), name: "box.jpg", itemID: box.id, primary: true)

        func comparable(_ entity: [String: Any]) -> NSDictionary {
            var entity = entity
            for key in ["name", "updatedAt", "parent", "location"] { entity[key] = nil }
            entity["fields"] = (entity["fields"] as? [[String: Any]])?.map { "\($0["name"] ?? "") \($0["textValue"] ?? "")" }
            // Homebox adds a thumbnail to the photo a little later.
            entity["attachments"] = (entity["attachments"] as? [[String: Any]])?.map { "\($0["id"] ?? "") \($0["title"] ?? "") \($0["primary"] ?? "")" }
            return entity as NSDictionary
        }
        let before = try await call("GET", box.id)
        #expect(before["notes"] as? String == "Fragile" && (before["fields"] as? [Any])?.count == 1 && (before["attachments"] as? [Any])?.count == 1)
        try await backend.renamePlace(id: box.id, name: "Po ł")
        let after = try await call("GET", box.id)
        #expect(after["name"] as? String == "Po ł")
        #expect(comparable(after) == comparable(before))
        let places = try await backend.places()
        #expect(places.contains(Place(id: box.id, name: "Po ł", parentID: garage.id)) && places.contains(child))

        try await backend.movePlace(id: box.id, parentID: nil)
        #expect(try await backend.places().contains(Place(id: box.id, name: "Po ł", parentID: nil)))
        // Homebox itself would accept these and lose sight of the containers.
        await #expect(throws: AppError.self) { try await backend.movePlace(id: box.id, parentID: child.id) }
        await #expect(throws: AppError.self) { try await backend.movePlace(id: box.id, parentID: box.id) }
        try await backend.movePlace(id: box.id, parentID: garage.id)
        let moved = try await backend.places()
        #expect(moved.contains(Place(id: box.id, name: "Po ł", parentID: garage.id)) && moved.contains(child))
        #expect(comparable(try await call("GET", box.id)) == comparable(before))
        await #expect(throws: HTTPError.self) { try await backend.movePlace(id: box.id, parentID: UUID().uuidString) }
        await #expect(throws: HTTPError.self) { try await backend.renamePlace(id: UUID().uuidString, name: "x") }
    }

    @Test func badKeyIsReported() async {
        await #expect(throws: HTTPError.self) { try await HomeboxBackend(baseURL: backend.baseURL, token: "hb_wrong").verify() }
    }
}
