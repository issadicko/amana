import XCTest
@testable import AmanaCore

final class RuleTests: XCTestCase {
    func testSiteMatcher() {
        let yes = [("https://example.com", "https://example.com/login"), ("example.com", "https://accounts.example.com"), ("https://www.example.com", "https://example.com"),
                   ("http://localhost:3000", "http://localhost:3000/x"), ("http://intranet.test", "https://intranet.test"), ("https://10.0.0.1:8443", "https://10.0.0.1:8443"),
                   ("https://EXAMPLE.com:443", "https://example.com.")]
        for (saved, page) in yes { XCTAssertTrue(SiteMatcher.matches(saved: saved, page: page), "\(saved) \(page)") }
        let no = [("https://example.com", "http://example.com"), ("https://example.com", "https://example.com.evil.net"), ("https://example.com", "https://notexample.com"),
                  ("https://accounts.example.com", "https://example.com"), ("http://localhost:3000", "http://localhost:4000"), ("http://localhost", "http://evil.localhost"),
                  ("https://0.0.1", "https://10.0.0.1"), ("https://example.com", "https://example.com@evil.net"), ("https://example.com", "file:///example.com"),
                  ("com", "https://example.com"), ("", "https://example.com")]
        for (saved, page) in no { XCTAssertFalse(SiteMatcher.matches(saved: saved, page: page), "\(saved) \(page)") }
        XCTAssertEqual(SiteMatcher.origin("https://a.test:8443/x?token=1"), "https://a.test:8443")
    }

    func testAutomaticItem() {
        var item = Item(title: "Outil", username: "awa", password: "p", urls: ["https://exemple.com", "http://intranet.test", "http://localhost:3000"])
        XCTAssertNil(SiteMatcher.automaticItem(for: "https://exemple.com", in: [item]), "L'option est désactivée par défaut")
        item.autoFills = true
        for page in ["https://exemple.com", "https://www.exemple.com/login", "http://localhost:3000"] {
            XCTAssertEqual(SiteMatcher.automaticItem(for: page, in: [item])?.id, item.id, page)
        }
        for page in ["https://rh.exemple.com", "http://exemple.com", "http://intranet.test", "https://exemple.com:8443", "http://localhost:4000", "https://exemple.com.pirate.net", "null"] {
            XCTAssertNil(SiteMatcher.automaticItem(for: page, in: [item]), page)
        }
        var second = item; second.id = UUID()
        XCTAssertNil(SiteMatcher.automaticItem(for: "https://exemple.com", in: [item, second]), "Deux comptes : l'utilisateur choisit")
        second.deletedAt = Date()
        XCTAssertNotNil(SiteMatcher.automaticItem(for: "https://exemple.com", in: [item, second]))
    }

    func testDomain() {
        for (url, domain) in [("https://rh.example.com", "example.com"), ("https://a.b.example.com:8443", "example.com"), ("https://example.com", "example.com"),
                              ("https://rh.ministere.gov.bf", "ministere.gov.bf"), ("https://mail.orange.bf", "orange.bf")] {
            XCTAssertEqual(SiteMatcher.domain(url), domain, url)
        }
        for url in ["http://localhost:3000", "https://10.0.0.1", "https://gov.bf", ""] { XCTAssertNil(SiteMatcher.domain(url), url) }
        XCTAssertEqual(SiteMatcher.wholeDomain("https://rh.example.com/x"), "https://example.com")
        XCTAssertNil(SiteMatcher.wholeDomain("https://rh.example.com:8443"))
    }

    func testDuplicates() {
        let item = Item(title: "RH", username: "awa", password: "ad-1", urls: ["https://rh.example.com"])
        let same = Item(title: "Mail", username: "AWA", password: "ad-1", urls: ["https://mail.example.com"])
        let others = [Item(username: "awa", password: "autre", urls: ["https://crm.example.com"]), Item(username: "koffi", password: "ad-1", urls: ["https://crm.example.com"]),
                      Item(username: "awa", password: "ad-1", urls: ["https://example.net"])]
        XCTAssertEqual(SiteMatcher.duplicates(of: item, in: [item, same] + others), [same])
    }

    func testTOTP() {
        // Vecteurs de la RFC 6238, annexe B.
        let sha1 = "otpauth://totp/x?digits=8&secret=" + Base32.encode(Data("12345678901234567890".utf8))
        XCTAssertEqual(TOTP(sha1)?.code(at: Date(timeIntervalSince1970: 59)), "94287082")
        XCTAssertEqual(TOTP(sha1)?.code(at: Date(timeIntervalSince1970: 1_111_111_109)), "07081804")
        let sha256 = "otpauth://totp/x?digits=8&algorithm=SHA256&secret=" + Base32.encode(Data("12345678901234567890123456789012".utf8))
        XCTAssertEqual(TOTP(sha256)?.code(at: Date(timeIntervalSince1970: 59)), "46119246")
        XCTAssertNil(TOTP("pas valide !"))
        XCTAssertNil(TOTP("otpauth://totp/x?secret=JBSWY3DP&digits=99"))
    }

    func testBase32RoundTrip() {
        for count in 1...40 { let data = VaultCrypto.randomData(count); XCTAssertEqual(Base32.decode(Base32.encode(data)), data) }
    }

    func testGenerator() {
        var rules = PasswordRules()
        for _ in 0..<200 {
            let password = rules.generate()
            XCTAssertEqual(password.count, 20)
            XCTAssertTrue(password.contains(where: \.isUppercase) && password.contains(where: \.isNumber) && password.contains { !$0.isLetter && !$0.isNumber })
            XCTAssertFalse(password.contains { "lI1O0o".contains($0) })
            XCTAssertNotEqual(Strength.level(password), .weak)
        }
        rules.mode = .words
        XCTAssertEqual(rules.generate().split(separator: "-").count, 7)
        XCTAssertGreaterThan(rules.bits, 55)
    }

    func testStrength() {
        for weak in ["", "bonjour2024", "P@ssw0rd!", "azerty123456", "aaaaaaaaaaaaaaa", "abababababab"] { XCTAssertEqual(Strength.level(weak), .weak, weak) }
        XCTAssertEqual(Strength.level("t9#Kq2!vXz7$Lm4&"), .strong)
    }

    func testIssues() {
        let now = Date()
        var a = Item(title: "a", password: "t9#Kq2!vXz7$Lm4&"), b = a, c = Item(title: "c", password: "bonjour1")
        b.id = UUID()
        a.expiresAt = now.addingTimeInterval(-2 * 86_400)
        b.expiresAt = now.addingTimeInterval(3 * 86_400)
        c.passwordChangedAt = now.addingTimeInterval(-400 * 86_400)
        let issues = Issue.find(in: [a, b, c], now: now)
        XCTAssertEqual(issues[a.id], [.expired, .reused(count: 2)])
        XCTAssertEqual(issues[b.id], [.expiresSoon(days: 3), .reused(count: 2)])
        XCTAssertEqual(issues[c.id], [.weak, .old(days: 400)])
    }

    func testCSV() throws {
        let chrome = "name,url,username,password,note\r\nBoutique,https://boutique.test/login?x=1,awa,\"a,\"\"b\"\"\nc\",\r\n"
        let item = try XCTUnwrap(CSV.items(from: chrome).first)
        XCTAssertEqual(item.password, "a,\"b\"\nc")
        XCTAssertEqual(item.urls, ["https://boutique.test"])
        let bitwarden = "folder,favorite,type,name,notes,fields,reprompt,login_uri,login_username,login_password,login_totp\nPerso,,login,Site,n,,0,\"https://a.test,https://b.test\",u,p,JBSWY3DP\n"
        let second = try XCTUnwrap(CSV.items(from: bitwarden).first)
        XCTAssertEqual(second.urls, ["https://a.test", "https://b.test"])
        XCTAssertEqual([second.totp] + second.tags, ["JBSWY3DP", "Perso"])
        XCTAssertThrowsError(try CSV.items(from: "a,b\n1,2"))
        let again = try XCTUnwrap(CSV.items(from: CSV.export([item])).first)
        XCTAssertEqual([again.title, again.username, again.password], [item.title, item.username, item.password])
    }

    func testConnections() {
        var server = Item(kind: .server, username: "deploy"); server.host = "10.0.0.1"
        XCTAssertEqual(server.connection, "ssh deploy@10.0.0.1")
        server.port = "2222"
        XCTAssertEqual(server.connection, "ssh -p 2222 deploy@10.0.0.1")
        var database = Item(kind: .database, username: "app", password: "secret"); database.host = "db"; database.port = "5432"; database.database = "orders"
        XCTAssertEqual(database.connection, "postgresql://app@db:5432/orders")
    }
}
