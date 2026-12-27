import Foundation
@_spi(Pacing) import MailCore

public struct ObliviousRelay: ImageRelay {
    public typealias Transport = @Sendable (Data) async throws -> Data

    private let key: GatewayKey
    private let transport: Transport

    public init(key: GatewayKey, transport: @escaping Transport) {
        self.key = key
        self.transport = transport
    }

    public func carries(_ image: RemoteImage) -> Bool {
        SealedRequest.fits(path: image.path, authority: image.authority)
    }

    public func request(_ image: RemoteImage?, at date: Date) async throws -> RelayReply {
        let sealed = try SealedRequest(
            path: image?.path ?? Cover.path, authority: image?.authority ?? Cover.authority, date: date, key: key)
        try Task.checkCancellation()
        let response = try await sealed.open(transport(sealed.body))
        return response.status == 200 ? .image(response.body) : .refused
    }
}

extension PrivateImages {
    public convenience init(
        recipient: String, key: GatewayKey, protection: Protection = .background,
        schedule: FetchSchedule = FetchSchedule(), limits: CacheLimits = CacheLimits(),
        transport: @escaping ObliviousRelay.Transport
    ) {
        self.init(
            recipients: [recipient], relay: ObliviousRelay(key: key, transport: transport), protection: protection,
            schedule: schedule, limits: limits)
    }
}
