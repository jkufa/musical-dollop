import Foundation
import MailCore
import PrivateReading
import Synchronization
import Testing

@testable import PrivacyLab
@testable import PrivacyParties

struct ConfigurationTests {
    @MainActor
    @Test(.timeLimit(.minutes(1))) func configuredRelayHasNoDirectPathAndRefusesRedirects() async throws {
        let paths = Mutex<[String]>([])
        let server = try await LoopbackServer.start(
            .relay, address: "::1", observe: { item in paths.withLock { $0.append(item.target) } },
            respond: { _ in Reply(status: 302, location: "/followed") })
        do {
            let file = [
                "relay": "http://[::1]:\(server.port)/relay",
                "keyConfiguration": GatewayIdentity().key.configuration.base64EncodedString(),
            ]
            let configuration = try RelayConfiguration(data: JSONEncoder().encode(file))
            let services = PreviewServices(executable: URL(filePath: "/no-local-process"), configuration: configuration)
            let images = services.images(schedule: PreviewModel.schedule)
            #expect(images.direct == nil)
            await #expect(throws: ImageRelayError.unsent) { try await images.relay.request(nil, at: .now) }
            try await services.start()
            await #expect(throws: RelayError.refused) { try await images.relay.request(nil, at: .now) }
            #expect(await services.relay.problem?.contains("Redirects") == true)
            await services.shutdown()
            await #expect(throws: ImageRelayError.unsent) { try await images.relay.request(nil, at: .now) }
            #expect(await DirectLoad.fetch("https://images.example/direct", port: server.port) == nil)
            #expect(paths.withLock(\.self) == ["/relay", "/direct"])
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
    }

    @Test func neverSilentlySelectsLocalServices() throws {
        let preview = ["PrivacyLab", "preview"]
        #expect(try RelayConfiguration.selected(arguments: preview, bundled: nil) == nil)
        for options in [["--relay"], ["--relay", "/missing-config"], ["--relay=unknown"]] {
            #expect(throws: RelayConfiguration.Invalid.self) {
                try RelayConfiguration.selected(arguments: preview + options, bundled: nil)
            }
        }
        #expect(throws: RelayConfiguration.Invalid.self) {
            try RelayConfiguration.selected(arguments: ["PrivacyLab"], bundled: "/missing-config")
        }
    }

    @Test func validatesRelayBeforeStarting() throws {
        let key = GatewayIdentity().key
        func parse(_ relay: String, keyConfiguration: String = key.configuration.base64EncodedString()) throws
            -> RelayConfiguration
        {
            let data = try JSONEncoder().encode(["relay": relay, "keyConfiguration": keyConfiguration])
            return try RelayConfiguration(data: data)
        }
        for url in [
            "https://relay.example/path", "http://[::1]:8080/relay", "http://127.0.0.1/relay",
            "https://relay.example", "https://relay.example?key=1", "https://relay.example/a&b",
            "https://relay.example/a%20b/%C3%A9%2F%5B?key=%23%25&b=c;d/?:@", "https://relay.example/%ff?%ff",
            "HTTPS://relay.example/", "HtTp://127.0.0.1:8080/?a=b", "https://127.0.0.1:8443/",
            "https://[::1]/relay", "https://[2001:db8::1]:8443/relay", "https://[::ffff:192.0.2.1]/",
            "https://relay.example:/", "https://[::1]:/", "https://relay.example:1/", "https://relay.example:65535/",
            "http://[::1]:1/", "http://127.0.0.1:65535/",
        ] {
            let configuration = try parse(url)
            #expect(configuration.url.absoluteString == url)
            #expect(configuration.key == key)
        }
        let incomplete = [
            "", "relay.example", "/relay", "//relay.example/", "https:relay.example", "https://", "https:///no-host",
            "https://:443/", "file:///etc", "ws://127.0.0.1/",
        ]
        let remoteHTTP = [
            "http://relay.example/", "http://localhost/", "http://127.1/", "http://2130706433/", "http://0x7f.0.0.1/",
            "http://127.0.0.1./", "http://127.0.0.1.example/", "http://127.0.0.1@relay.example", "http://[::2]/",
            "http://[0:0:0:0:0:0:0:1]/", "http://[::ffff:127.0.0.1]/",
        ]
        let credentials = [
            "https://username:pass@relay.example", "https://username@relay.example/", "https://:pass@relay.example/",
            "https://@relay.example/", "https://:@relay.example/", "https://%ff@relay.example/",
            "https://username:%ff@relay.example/", "http://%ff@127.0.0.1/",
        ]
        let fragments = [
            "https://relay.example#", "https://relay.example/#", "https://relay.example/#fragment",
            "https://relay.example/?a#", "https://relay.example/#%ff", "http://[::1]/#%ff",
        ]
        let hosts = [
            "https://relay%2Eexample/", "https://%72elay.example/", "https://relay%25.example/", "https://%ff/",
            "https://[zz]/", "https://[relay]/", "https://[]/", "https://[v1.a]/", "https://[192.0.2.1]/",
            "https://[::12345]/", "https://[1::2::3]/", "https://[1:2:3:4:5:6:7:8:9]/", "https://[::1%25en0]/",
            "http://[::1%25lo0]/", "https://[::1/", "https://::1/", "https://relay]/", "https://[::1]relay/",
        ]
        let ports = [
            "0", "65536", "99999", "4294967297", "18446744073709551617", "99999999999999999999", "-1", "+1", "port",
        ].flatMap { port in
            ["https://relay.example", "https://[2001:db8::1]", "http://127.0.0.1", "http://[::1]"]
                .flatMap { ["\($0):\(port)", "\($0):\(port)/relay"] }
        }
        let unencoded = [
            " https://relay.example/", "https://relay.example/ ", "https://relay.example/a b",
            "https://relay.example/\n", "https://relay.example/\0", "https://relay.example/é", "https://é.example/",
            "https://relay.example/\\", "https://relay.example\\@other.example/", "https://relay.example/%",
            "https://relay.example/%zz", "https://relay.example/?a=%2x", "https://relay.example/[a]",
            "https://relay.example/?[a]",
        ]
        for url in incomplete + remoteHTTP + credentials + fragments + hosts + ports + unencoded {
            #expect(throws: RelayConfiguration.Invalid.self, "\(url)") { try parse(url) }
        }
        for encoded in ["", "!", "AA==", key.configuration.dropLast(4).base64EncodedString()] {
            #expect(throws: RelayConfiguration.Invalid.self) {
                try parse("https://relay.example/", keyConfiguration: encoded)
            }
        }
    }
}
