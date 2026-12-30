import Foundation

/// Homebox 0.27+, whose unified "entities" API covers both items and locations.
struct HomeboxBackend: InventoryBackend {
    let baseURL: URL
    let token: String

    // MARK: Wire types

    private struct Status: Decodable {
        struct Build: Decodable { var version: String }
        var build: Build
    }
    private struct EntityType: Decodable { var id: String; var name: String; var isLocation: Bool }
    private struct TreeNode: Decodable { var id: String; var name: String; var type: String; var children: [TreeNode]? }
    private struct Ref: Decodable { var id: String; var name: String }
    private struct Attachment: Decodable { var id: String; var type: String; var title: String?; var primary: Bool? }
    private struct Entity: Decodable {
        var id: String
        var name: String
        var description: String?
        var quantity: Double?
        var createdAt: String?
        var parent: Ref?
        var tags: [Ref]?
        var imageId: String?
        var thumbnailId: String?
        var manufacturer: String?
        var modelNumber: String?
        var attachments: [Attachment]?

        var remoteItem: RemoteItem {
            RemoteItem(id: id, name: name, description: description ?? "", quantity: Int(quantity ?? 1),
                       placeName: parent?.name, tagNames: tags?.map(\.name) ?? [], imageID: thumbnailId ?? imageId)
        }
    }
    private struct EntityList: Decodable { var items: [Entity]?; var total: Int }
    private struct EntityCreate: Encodable {
        var name: String
        var description = ""
        var quantity = 1
        var entityTypeId: String
        var parentId: String?
        var tagIds: [String] = []
        var manufacturer: String?
        var modelNumber: String?
    }
    private struct TagCreate: Encodable { var name: String; var description = ""; var color = "" }

    // MARK: Requests

    private func request(_ method: String, _ path: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = baseURL.appending(path: "api/v1/" + path)
        if !query.isEmpty { url.append(queryItems: query) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        try decode(await HTTP.send(request("GET", path, query: query)))
    }

    private func post<T: Decodable>(_ path: String, _ body: some Encodable) async throws -> T {
        var req = request("POST", path)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(body)
        return try decode(await HTTP.send(req))
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppError("Unexpected response. Is this a Homebox 0.27 or newer server?")
        }
        return object
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            throw AppError("Unexpected response. Is this a Homebox 0.27 or newer server?")
        }
    }

    private func entityTypeID(location: Bool) async throws -> String {
        let types: [EntityType] = try await get("entity-types")
        let matching = types.filter { $0.isLocation == location }
        let preferred = location ? "Location" : "Item"
        guard let type = matching.first(where: { $0.name == preferred }) ?? matching.first else {
            throw AppError("Homebox has no \(preferred.lowercased()) type configured")
        }
        return type.id
    }

    // MARK: InventoryBackend

    func verify() async throws -> String {
        let status: Status = try await get("status")
        let _: [EntityType] = try await get("entity-types") // status is public; this proves the key works
        return "Homebox \(status.build.version)"
    }

    func places() async throws -> [Place] {
        let roots: [TreeNode] = try await get("entities/tree", query: [.init(name: "withItems", value: "false")])
        var result: [Place] = []
        func walk(_ nodes: [TreeNode], parent: String?) {
            for node in nodes where node.type == "location" {
                result.append(Place(id: node.id, name: node.name, parentID: parent))
                walk(node.children ?? [], parent: node.id)
            }
        }
        walk(roots, parent: nil)
        return result
    }

    func createPlace(name: String, parentID: String?) async throws -> Place {
        let type = try await entityTypeID(location: true)
        let entity: Entity = try await post("entities", EntityCreate(name: name.clipped(255), entityTypeId: type, parentId: parentID))
        return Place(id: entity.id, name: entity.name, parentID: parentID)
    }

    func renamePlace(id: String, name: String) async throws {
        try await editEntity(id) { $0["name"] = name.clipped(255) }
    }

    func movePlace(id: String, parentID: String?) async throws {
        // Homebox accepts a loop, after which everything in it is missing from its tree. So look at the latest state first.
        let parents = Dictionary(try await places().map { ($0.id, $0.parentID) }) { first, _ in first }
        var seen: Set<String> = [], next = parentID
        while let current = next, seen.insert(current).inserted {
            if current == id { throw AppError("A container cannot be inside itself") }
            next = parents[current] ?? nil
        }
        try await editEntity(id) { $0["parentId"] = parentID ?? NSNull(); $0["locationId"] = nil }
    }

    /// Homebox can only replace a whole entity and clears whatever is missing (PATCH ignores the name), so send back all it has.
    private func editEntity(_ id: String, _ change: (inout [String: Any]) -> Void) async throws {
        var entity = try jsonObject(await HTTP.send(request("GET", "entities/\(id)")))
        func reference(_ key: String) -> String? { (entity[key] as? [String: Any])?["id"] as? String }
        let parent = reference("parent"), location = reference("location")
        entity["entityTypeId"] = reference("entityType")
        entity["parentId"] = parent
        if location != parent { entity["locationId"] = location }
        entity["tagIds"] = (entity["tags"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        for key in ["parent", "location", "entityType", "tags", "attachments"] { entity[key] = nil }
        change(&entity)
        var req = request("PUT", "entities/\(id)")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: entity)
        _ = try await HTTP.send(req)
    }

    func tags() async throws -> [Tag] {
        let refs: [Ref] = try await get("tags")
        return refs.map { Tag(id: $0.id, name: $0.name) }
    }

    func createTag(name: String) async throws -> Tag {
        let ref: Ref = try await post("tags", TagCreate(name: name.clipped(255)))
        return Tag(id: ref.id, name: ref.name)
    }

    func createItem(_ item: NewItem) async throws -> String {
        let type = try await entityTypeID(location: false)
        let entity: Entity = try await post("entities", EntityCreate(
            name: item.name.clipped(255), description: item.description.clipped(1000), quantity: item.quantity,
            entityTypeId: type, parentId: item.placeID, tagIds: item.tagIDs,
            manufacturer: item.manufacturer.isEmpty ? nil : item.manufacturer.clipped(255),
            modelNumber: item.modelNumber.isEmpty ? nil : item.modelNumber.clipped(255)))
        return entity.id
    }

    func findItem(name: String, placeID: String, createdAfter: Date, excluding: Set<String>) async throws -> String? {
        let list: EntityList = try await get("entities", query: [
            .init(name: "parentIds", value: placeID), .init(name: "page", value: "1"),
            .init(name: "pageSize", value: "50"),
            .init(name: "orderBy", value: "createdAt"), .init(name: "orderDirection", value: "desc"),
        ])
        return list.items?.first {
            $0.name == name.clipped(255) && !excluding.contains($0.id)
                && (Self.date($0.createdAt) ?? .distantPast) > createdAfter
        }?.id
    }

    func photoNames(itemID: String) async throws -> Set<String> {
        let entity: Entity = try await get("entities/\(itemID)")
        return Set(entity.attachments?.compactMap(\.title) ?? [])
    }

    func uploadPhoto(_ jpeg: Data, name: String, itemID: String, primary: Bool) async throws {
        let boundary = "boxapp-" + UUID().uuidString
        var body = Data()
        for (key, value) in [("name", name), ("type", "photo"), ("primary", primary ? "true" : "false")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
        body.append(jpeg)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var req = request("POST", "entities/\(itemID)/attachments")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 120
        req.httpBody = body
        _ = try await HTTP.send(req)
    }

    func items(_ filter: ItemFilter, page: Int) async throws -> ItemPage {
        var params: [URLQueryItem] = [
            .init(name: "page", value: "\(page)"), .init(name: "pageSize", value: "50"),
            .init(name: "orderBy", value: filter.order == .newest ? "createdAt" : "name"),
            .init(name: "orderDirection", value: filter.order == .newest ? "desc" : "asc"),
        ]
        if !filter.query.isEmpty { params.append(.init(name: "q", value: filter.query)) }
        if let tagID = filter.tagID { params.append(.init(name: "tags", value: tagID)) }
        if let placeID = filter.placeID { params.append(.init(name: "parentIds", value: placeID)) }
        let list: EntityList = try await get("entities", query: params)
        return ItemPage(items: list.items?.map(\.remoteItem) ?? [], total: list.total)
    }

    func itemDetail(id: String) async throws -> RemoteItemDetail {
        let entity: Entity = try await get("entities/\(id)")
        let photos = (entity.attachments ?? []).filter { $0.type == "photo" }
        let ordered = photos.filter { $0.primary == true } + photos.filter { $0.primary != true }
        return RemoteItemDetail(item: entity.remoteItem, manufacturer: entity.manufacturer ?? "",
                                modelNumber: entity.modelNumber ?? "", photoIDs: ordered.map(\.id))
    }

    func photo(itemID: String, photoID: String) async throws -> Data {
        try await HTTP.send(request("GET", "entities/\(itemID)/attachments/\(photoID)"))
    }

    func webURL(itemID: String) -> URL? { baseURL.appending(path: "item/\(itemID)") }
    func webURL(placeID: String) -> URL? { baseURL.appending(path: "location/\(placeID)") }

    /// Go emits up to nanosecond precision, which ISO8601 formatters reject; seconds are enough here.
    private static func date(_ text: String?) -> Date? {
        guard let text, text.count >= 19 else { return nil }
        return try? Date(String(text.prefix(19)) + "Z", strategy: .iso8601)
    }
}
