import Foundation
import MailCore

public nonisolated struct PreviewImages: Sendable {
    public typealias DirectLoad = @Sendable ([String], [String: Data]) async -> [Int: ReaderImage]
    public typealias OpenLink = @MainActor @Sendable (URL) -> Void

    public let relay: any ImageRelay
    public let schedule: FetchSchedule
    public let note: String
    public let secrets: (any ImageCacheSecrets)?
    public let direct: DirectLoad?
    public let openLink: OpenLink?

    public init(
        relay: any ImageRelay, schedule: FetchSchedule, note: String, secrets: (any ImageCacheSecrets)? = nil,
        direct: DirectLoad? = nil, openLink: OpenLink? = nil
    ) {
        self.relay = relay
        self.schedule = schedule
        self.note = note
        self.secrets = secrets
        self.direct = direct
        self.openLink = openLink
    }
}

nonisolated struct ImageSupport: Sendable {
    let secrets: any ImageCacheSecrets
    let relay: (any ImageRelay)?
    let schedule: FetchSchedule
    let note: String?
    let direct: PreviewImages.DirectLoad?
    let isPreview: Bool
    let openLink: PreviewImages.OpenLink?

    var loadsDirectly: Bool { !isPreview || direct != nil }

    init(secrets: any ImageCacheSecrets = ImageCacheVault()) {
        self.secrets = secrets
        relay = nil
        schedule = FetchSchedule()
        note = nil
        direct = nil
        isPreview = false
        openLink = nil
    }

    init(preview: PreviewImages?) {
        secrets = preview?.secrets ?? ImageCacheVault(service: "com.jkufa.Delight.preview.images")
        relay = preview?.relay
        schedule = preview?.schedule ?? FetchSchedule()
        note = preview?.note
        direct = preview?.direct
        isPreview = true
        openLink = preview?.openLink
    }
}
