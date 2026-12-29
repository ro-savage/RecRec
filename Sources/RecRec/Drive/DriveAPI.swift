import Foundation
import RecCore

struct DriveConnection: Codable, Equatable {
    let client: DriveClient
    let refreshToken: String
    let account: String
    let folderID: String
    let folderName: String

    var folderURL: URL {
        URL(string: "https://drive.google.com/drive/folders/")!.appendingPathComponent(folderID)
    }

    static func connect(_ client: DriveClient) async throws -> Self {
        let oauth = try DriveOAuth()
        let selection = try await DriveBrowser.authorize(state: oauth.state) {
            oauth.url(client: client, redirect: $0)
        }
        try Task.checkCancellation()
        let token = try await oauth.exchange(client: client, code: selection.code, redirect: selection.redirect)
        guard let refreshToken = token.refresh_token else { throw RecError("Reconnect your Google account.") }
        let session = DriveSession(client: client, refreshToken: refreshToken, initial: token)
        let api = DriveAPI(send: session.send)
        let name = try await api.folderName(selection.folderID)
        let account = try await api.account()
        return Self(client: client, refreshToken: refreshToken, account: account,
                    folderID: selection.folderID, folderName: name)
    }
}

struct DriveAPI {
    let send: DriveHTTP.Send

    private func request(_ path: String, fields: String, page: String? = nil, share: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        var url = URLComponents(string: "https://www.googleapis.com/drive/v3/" + path)!
        var items = [URLQueryItem(name: "fields", value: fields)]
        if path != "about" { items.append(URLQueryItem(name: "supportsAllDrives", value: "true")) }
        if let page { items.append(URLQueryItem(name: "pageToken", value: page)) }
        url.queryItems = items
        var request = URLRequest(url: url.url!)
        if share {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"type":"anyone","role":"reader","allowFileDiscovery":false}"#.utf8)
        }
        let (data, response) = try await send(request)
        try DriveHTTP.validate(response, data: data)
        return data
    }

    func account() async throws -> String {
        struct About: Decodable {
            struct User: Decodable { let emailAddress: String }
            let user: User
        }
        let data = try await request("about", fields: "user(emailAddress)")
        return try JSONDecoder().decode(About.self, from: data).user.emailAddress
    }

    func folderName(_ id: String) async throws -> String {
        struct Folder: Decodable {
            struct Capabilities: Decodable { let canAddChildren: Bool? }
            let id: String, name: String, mimeType: String
            let trashed: Bool
            let capabilities: Capabilities?
        }
        guard DriveHTTP.validID(id) else { throw RecError("Choose a Google Drive folder.") }
        let data = try await request("files/\(id)", fields: "id,name,mimeType,trashed,capabilities(canAddChildren)")
        guard let folder = try? JSONDecoder().decode(Folder.self, from: data),
              folder.id == id, folder.mimeType == "application/vnd.google-apps.folder",
              !folder.trashed, folder.capabilities?.canAddChildren == true else {
            throw RecError("Choose a Drive folder where you can add videos.")
        }
        _ = try await hasViewerLink(id)
        return folder.name
    }

    // Inspect all pages. A broader inherited permission cannot be reduced on a child.
    private func hasViewerLink(_ id: String) async throws -> Bool {
        struct Page: Decodable {
            struct Permission: Decodable {
                let type: String, role: String
                let allowFileDiscovery: Bool?
                let view: String?
            }
            let permissions: [Permission]
            let nextPageToken: String?
        }
        var next: String?
        var seen = Set<String>()
        var found = false
        repeat {
            let data = try await request("files/\(id)/permissions",
                                         fields: "nextPageToken,permissions(type,role,allowFileDiscovery,view)", page: next)
            let page = try JSONDecoder().decode(Page.self, from: data)
            for permission in page.permissions where permission.type == "anyone" {
                guard permission.role == "reader", permission.allowFileDiscovery == false else {
                    throw RecError("Anyone already has broader access here. Choose a folder without public search, comment or edit access.")
                }
                if permission.view == nil { found = true }
            }
            next = page.nextPageToken
            if let next, !seen.insert(next).inserted { throw RecError("Could not check all Drive permissions.") }
        } while next != nil
        return found
    }

    private func movie(_ id: String, in folder: String) async throws -> URL? {
        struct Movie: Decodable {
            let id: String, mimeType: String
            let parents: [String]
            let trashed: Bool
            let webViewLink: URL?
        }
        let data = try await request("files/\(id)", fields: "id,mimeType,parents,trashed,webViewLink")
        let file = try JSONDecoder().decode(Movie.self, from: data)
        guard !file.trashed, file.id == id, file.mimeType == "video/mp4", file.parents == [folder] else {
            throw RecError("The uploaded movie is no longer in the selected folder. Check Google Drive.")
        }
        return file.webViewLink
    }

    func share(movieID: String, folderID: String) async throws -> URL {
        guard DriveHTTP.validID(movieID), DriveHTTP.validID(folderID), movieID != folderID else {
            throw RecError("Could not verify the uploaded movie.")
        }
        _ = try await movie(movieID, in: folderID)
        if try await !hasViewerLink(movieID) {
            _ = try await request("files/\(movieID)/permissions", fields: "id", share: true)
            guard try await hasViewerLink(movieID) else {
                throw RecError("Google Drive did not confirm viewer access for anyone with the link.")
            }
        }
        // Drive may append a resource key after link sharing is enabled.
        guard let link = try await movie(movieID, in: folderID),
              link.scheme == "https", link.host == "drive.google.com",
              link.port == nil, link.user == nil, link.password == nil else {
            throw RecError("Google Drive did not return a viewing link. Try sharing again.")
        }
        return link
    }
}
