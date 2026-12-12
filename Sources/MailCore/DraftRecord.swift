import Foundation

struct DraftRecord: Codable {
    struct File: Codable {
        let id: UUID
        let name: String
        let size: Int
    }

    let draft: Draft
    let files: [File]?

    init(_ message: Draft) {
        var text = message
        files = text.attachments?.map { File(id: $0.id, name: $0.name, size: $0.data.count) }
        text.attachments = nil
        draft = text
    }

    private enum CodingKeys: CodingKey { case draft, files }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.draft) {
            draft = try container.decode(Draft.self, forKey: .draft)
            files = try container.decodeIfPresent([File].self, forKey: .files)
        } else {
            draft = try Draft(from: decoder)
            files = nil
        }
    }

    func restored(read: (UUID) throws -> Data) throws -> Draft {
        guard let files else { return draft }
        var message = draft
        message.attachments = try files.map { file in
            let data = try read(file.id)
            guard data.count == file.size else { throw MailStoreError.malformed }
            return Attachment(id: file.id, name: file.name, data: data)
        }
        return message
    }
}
