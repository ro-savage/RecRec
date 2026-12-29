import XCTest
@testable import RecRec

final class DriveAPITests: XCTestCase {
    private let folder = #"{"id":"dest","name":"Demos","mimeType":"application/vnd.google-apps.folder","trashed":false,"capabilities":{"canAddChildren":true}}"#
    private let movie = #"{"id":"movie","mimeType":"video/mp4","trashed":false,"parents":["dest"],"webViewLink":"https://drive.google.com/file/d/movie/view?resourcekey=foo"}"#
    private let anyone = #"{"permissions":[{"type":"anyone","role":"reader","allowFileDiscovery":false}]}"#
    private let none = #"{"permissions":[]}"#

    private func reply(_ request: URLRequest, _ body: String, _ status: Int = 200) -> (Data, HTTPURLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func testFolderMustBeWritableAndCannotBePubliclyEditableOrDiscoverable() async throws {
        let api = DriveAPI { [self] request in
            XCTAssertEqual(request.httpMethod, "GET")
            return reply(request, request.url?.lastPathComponent == "permissions" ? none : folder)
        }
        let name = try await api.folderName("dest")
        XCTAssertEqual(name, "Demos")
        for (metadata, permissions) in [
            (folder.replacingOccurrences(of: "true", with: "false"), none),
            (folder.replacingOccurrences(of: "false", with: "true"), none),
            (folder.replacingOccurrences(of: "folder", with: "document"), none),
            (folder, anyone.replacingOccurrences(of: "reader", with: "writer")),
            (folder, anyone.replacingOccurrences(of: "false", with: "true"))
        ] {
            let invalid = DriveAPI { [self] request in
                XCTAssertEqual(request.httpMethod, "GET")
                return reply(request, request.url?.lastPathComponent == "permissions" ? permissions : metadata)
            }
            do { _ = try await invalid.folderName("dest"); XCTFail("Unsafe folder") } catch {}
        }
    }

    func testOnlyNewMovieGetsViewerPermissionAndReturnedLinkPreservesKey() async throws {
        var posted = false, verified = false
        let api = DriveAPI { [self] request in
            let url = try XCTUnwrap(request.url)
            XCTAssertTrue(url.query?.contains("supportsAllDrives=true") == true)
            if url.path == "/drive/v3/files/movie" {
                XCTAssertEqual(request.httpMethod, "GET")
                return reply(request, movie)
            }
            XCTAssertEqual(url.path, "/drive/v3/files/movie/permissions")
            if request.httpMethod == "POST" {
                XCTAssertFalse(posted)
                XCTAssertFalse(url.query?.contains("sendNotificationEmail") == true)
                let values = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? NSDictionary
                XCTAssertEqual(values, ["type":"anyone", "role":"reader", "allowFileDiscovery":false] as NSDictionary)
                posted = true
                return reply(request, #"{"id":"anyoneWithLink"}"#)
            }
            if posted { verified = true }
            return reply(request, posted ? anyone : none)
        }
        let url = try await api.share(movieID: "movie", folderID: "dest")
        XCTAssertTrue(posted && verified)
        XCTAssertEqual(url.absoluteString, "https://drive.google.com/file/d/movie/view?resourcekey=foo")
    }

    func testRetryWhenLinkAlreadyExistsIsReadOnlyAcrossPages() async throws {
        let api = DriveAPI { [self] request in
            XCTAssertEqual(request.httpMethod, "GET")
            if request.url?.lastPathComponent == "movie" { return reply(request, movie) }
            if request.url?.query?.contains("pageToken=next") == true { return reply(request, anyone) }
            return reply(request, #"{"permissions":[],"nextPageToken":"next"}"#)
        }
        _ = try await api.share(movieID: "movie", folderID: "dest")
    }

    func testNeverShareFolderOrMovedFileOrReportUnconfirmedLink() async throws {
        for id in ["dest", "../other", "movie"] {
            let api = DriveAPI { [self] request in
                XCTAssertEqual(id, "movie")
                XCTAssertEqual(request.httpMethod, "GET")
                return reply(request, movie.replacingOccurrences(of: "dest", with: "different"))
            }
            do { _ = try await api.share(movieID: id, folderID: "dest"); XCTFail("Shared wrong file") } catch {}
        }
        for status in [200, 403] {
            let api = DriveAPI { [self] request in
                if request.url?.lastPathComponent == "movie" { return reply(request, movie) }
                return reply(request, none, request.httpMethod == "POST" ? status : 200)
            }
            do { _ = try await api.share(movieID: "movie", folderID: "dest"); XCTFail("Unverified link") } catch {}
        }
    }
}
