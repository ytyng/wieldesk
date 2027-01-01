import Foundation

/// The pasteboard as Apple's Screen Sharing sends it: items, each with its
/// flavors, each with a name, tags and data. Every number is a big-endian UInt32.
enum PasteboardArchive {
    static let textFlavor = "public.utf8-plain-text"

    /// Password managers mark what should not be passed around
    /// (http://nspasteboard.org).
    private static let privateFlavors: Set = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]

    struct Malformed: Error {}

    /// One item with the text, or for an empty text one without flavors, which
    /// clears the pasteboard.
    static func make(text: String) -> Data {
        guard !text.isEmpty else { return Data(bigEndian(0)) }
        let name = Array(textFlavor.utf8)
        let content = Array(text.utf8)
        var archive = Data(bigEndian(1))
        archive += bigEndian(UInt32(name.count)) + name
        archive += bigEndian(0) // reserved
        archive += bigEndian(0) // tags
        archive += bigEndian(UInt32(content.count)) + content
        return archive
    }

    static func bigEndian(_ number: UInt32) -> [UInt8] {
        withUnsafeBytes(of: number.bigEndian) { Array($0) }
    }

    /// Takes an archive in pieces and keeps nothing but the text, so that the
    /// picture beside a short text costs no memory. No length it reads is
    /// trusted: they are counted down, never reserved.
    struct Reader {
        /// In a promise the flavor has no data.
        private(set) var hasText = false
        private(set) var isPrivate = false
        private(set) var isTooLarge = false
        /// The texts of all items, one below the other.
        private(set) var text = Data()

        private enum Field {
            case flavorCount, nameLength, name, reserved, tagCount, tagLength, tag, dataLength, data
        }

        private static let maximumCount = 1024
        private static let maximumNameLength = 256

        private let maximumTextLength: Int
        private var field = Field.flavorCount
        private var number: UInt32 = 0
        private var numberLength = 0
        /// Of a name, a tag or data.
        private var bytesLeft = 0
        private var itemCount = 0
        private var flavorsLeft = 0
        private var tagStringsLeft = 0
        private var name: [UInt8] = []
        private var isText = false

        init(maximumTextLength: Int) {
            self.maximumTextLength = maximumTextLength
        }

        /// Whether the archive may end here.
        var isComplete: Bool { field == .flavorCount && numberLength == 0 }

        mutating func read(_ bytes: ArraySlice<UInt8>) throws {
            var rest = bytes
            while !rest.isEmpty {
                switch field {
                case .name, .tag, .data:
                    let part = rest.prefix(bytesLeft)
                    rest = rest.dropFirst(part.count)
                    bytesLeft -= part.count
                    if field == .name { name += part }
                    if field == .data, isText { text += part }
                    if bytesLeft == 0 { finishBytes() }
                default:
                    number = number << 8 | UInt32(rest.removeFirst())
                    numberLength += 1
                    guard numberLength == 4 else { continue }
                    let value = Int(number)
                    number = 0
                    numberLength = 0
                    try take(value)
                }
            }
        }

        private mutating func take(_ value: Int) throws {
            switch field {
            case .flavorCount:
                itemCount += 1
                guard value <= Self.maximumCount, itemCount <= Self.maximumCount else { throw Malformed() }
                flavorsLeft = value
                field = value == 0 ? .flavorCount : .nameLength
            case .nameLength:
                guard value <= Self.maximumNameLength else { throw Malformed() }
                name = []
                start(.name, value)
            case .reserved:
                field = .tagCount
            case .tagCount:
                guard value <= Self.maximumCount else { throw Malformed() }
                // A key and a value each.
                tagStringsLeft = value * 2
                field = value == 0 ? .dataLength : .tagLength
            case .tagLength:
                start(.tag, value)
            case .dataLength:
                if isText { prepareText(value) }
                start(.data, value)
            case .name, .tag, .data:
                break
            }
        }

        private mutating func start(_ field: Field, _ length: Int) {
            self.field = field
            bytesLeft = length
            if length == 0 { finishBytes() }
        }

        private mutating func prepareText(_ length: Int) {
            guard length > 0 else { return }
            let separator = text.isEmpty ? 0 : 1
            guard text.count + separator + length <= maximumTextLength else {
                isTooLarge = true
                isText = false
                return
            }
            if separator == 1 { text.append(0x0A) }
        }

        private mutating func finishBytes() {
            switch field {
            case .name:
                let name = String(decoding: name, as: UTF8.self)
                isText = name == textFlavor
                hasText = hasText || isText
                isPrivate = isPrivate || privateFlavors.contains(name)
                field = .reserved
            case .tag:
                tagStringsLeft -= 1
                field = tagStringsLeft == 0 ? .dataLength : .tagLength
            default:
                flavorsLeft -= 1
                field = flavorsLeft == 0 ? .flavorCount : .nameLength
            }
        }
    }
}
