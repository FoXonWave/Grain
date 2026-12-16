import Foundation

final class MockRelease: URLProtocol {
    static var tag = "v2.1.0"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let json = """
        {"tag_name":"\(Self.tag)","body":"fallback","assets":[{"name":"Grain.dmg"},{"name":"appcast.xml"}]}
        """
        let data = url.host == "api.github.com" ? json : "## [2.1.0]\n\nTest changes\n## [2.0]\nold"
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct Check {
    @MainActor static func main() async throws {
        URLProtocol.registerClass(MockRelease.self)
        UserDefaults.standard.removeObject(forKey: "skippedRelease")
        func check(_ manual: Bool) async throws -> UpdateChecker {
            let checker = UpdateChecker()
            checker.check(manual: manual)
            while checker.checking { try await Task.sleep(for: .milliseconds(5)) }
            return checker
        }
        let first = try await check(false)
        guard case .available(let r, let text) = first.result, text == "Test changes", r.hasInstaller else { fatalError("release") }
        precondition(!r.isNewer(than: "2.1") && r.isNewer(than: "2.0.10"))
        let incomplete = GrainRelease(tag_name: r.tag_name, body: nil, assets: [.init(name: "Grain.dmg")])
        precondition(!incomplete.hasInstaller)
        first.skip(r)
        let second = try await check(false)
        guard case nil = second.result else { fatalError("skip") }
        let third = try await check(true)
        guard case .available = third.result else { fatalError("manual") }
        MockRelease.tag = "v2.2.0"
        let fourth = try await check(false)
        guard case .available(_, "fallback") = fourth.result else { fatalError("new release") }
        print("PASS: changelog, version ordering, skip, manual retry, new release")
    }
}
