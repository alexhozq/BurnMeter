import Foundation
import Testing
@testable import BurnMeter

struct BalanceTransportTests {
    @Test func testRedirectCannotReplayBalanceRequest() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let origin = try #require(URL(string: "https://provider.invalid/balance"))
        let task = session.dataTask(with: origin)
        defer { task.cancel() }
        for location in ["https://other.invalid/", "http://localhost/", "https://provider.invalid/other"] {
            let target = try #require(URL(string: location))
            let response = try #require(HTTPURLResponse(url: origin, statusCode: 307,
                                                         httpVersion: nil, headerFields: ["Location": location]))
            let next: URLRequest? = await withCheckedContinuation { continuation in
                BalanceTransport.shared.urlSession(session, task: task,
                    willPerformHTTPRedirection: response, newRequest: URLRequest(url: target)) {
                        continuation.resume(returning: $0)
                    }
            }
            #expect(next == nil)
        }
    }
}
