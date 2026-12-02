import Foundation

/// A value written in a PDF file, as far as rewriting a dictionary needs:
/// strings and names are kept exactly as written, so what is not changed
/// goes back out byte for byte.
indirect enum PDFValue: Equatable, Sendable {
    case dictionary(PDFDictionary)
    case array([PDFValue])
    case reference(number: Int, generation: Int)
    /// A name as written, with its slash: `/OFF`, `/A#20B`.
    case name(String)
    /// A literal or hex string as written, delimiters included.
    case string(String)
    case number(String)
    case boolean(Bool)
    case null

    var dictionary: PDFDictionary? { if case .dictionary(let value) = self { value } else { nil } }
    var array: [PDFValue]? { if case .array(let value) = self { value } else { nil } }
    var reference: Int? { if case .reference(let number, _) = self { number } else { nil } }

    /// The value written back out.
    var text: String {
        switch self {
        case .dictionary(let dictionary): dictionary.text
        case .array(let items): "[" + items.map(\.text).joined(separator: " ") + "]"
        case .reference(let number, let generation): "\(number) \(generation) R"
        case .name(let raw), .string(let raw), .number(let raw): raw
        case .boolean(let value): value ? "true" : "false"
        case .null: "null"
        }
    }
}

/// A PDF dictionary, its entries in the order the file has them.
struct PDFDictionary: Equatable, Sendable {
    var entries: [(key: String, value: PDFValue)] = []

    /// The value under `key`, given without its slash.
    subscript(key: String) -> PDFValue? {
        get { entries.first { $0.key == key }?.value }
        set {
            if let index = entries.firstIndex(where: { $0.key == key }) {
                if let newValue { entries[index].value = newValue } else { entries.remove(at: index) }
            } else if let newValue {
                entries.append((key, newValue))
            }
        }
    }

    var text: String {
        "<<" + entries.map { " /\($0.key) \($0.value.text)" }.joined() + " >>"
    }

    static func == (lhs: PDFDictionary, rhs: PDFDictionary) -> Bool {
        lhs.entries.count == rhs.entries.count
            && zip(lhs.entries, rhs.entries).allSatisfy { $0.key == $1.key && $0.value == $1.value }
    }
}

/// Reads the objects of a PDF file from its bytes: the cross-reference
/// sections, classic tables and streams, newest first through `/Prev`, and
/// objects stored on their own or packed in object streams. Enough to find
/// and rewrite one dictionary in an update appended to the file; drawing
/// and reading text stay with Core Graphics and PDFKit.
///
/// Refuses (nil) what it cannot read whole. An encrypted file is read but
/// says so (`isEncrypted`): its object streams cannot be opened here.
struct PDFObjectFile: Sendable {
    enum Location: Equatable, Sendable {
        case offset(Int, generation: Int)
        case compressed(stream: Int, index: Int)
    }

    let bytes: [UInt8]
    /// The newest trailer: a classic one, or the dictionary of the newest
    /// cross-reference stream.
    let trailer: PDFDictionary
    /// Where the newest cross-reference section starts.
    let lastSection: Int
    /// Whether that section is a stream, so an update must be one too.
    let lastSectionIsStream: Bool
    private(set) var locations: [Int: Location] = [:]

    var isEncrypted: Bool { trailer["Encrypt"] != nil }

    init?(_ data: Data) {
        bytes = [UInt8](data)
        let tail = String(decoding: bytes.suffix(1024), as: UTF8.self)
        guard let marker = tail.range(of: "startxref", options: .backwards),
              let offset = Int(tail[marker.upperBound...].split(whereSeparator: \.isWhitespace).first ?? ""),
              offset >= 0, offset < bytes.count else { return nil }
        lastSection = offset
        var parser = PDFParser(bytes: bytes, at: offset)
        lastSectionIsStream = !parser.peek("xref")
        var newest: PDFDictionary?
        var pending = [offset], visited = Set<Int>(), gone = Set<Int>()
        while let section = pending.popLast() {
            guard section >= 0, section < bytes.count, visited.insert(section).inserted, visited.count < 1000 else {
                if visited.contains(section) { continue }
                return nil
            }
            guard let read = Self.readSection(bytes, at: section) else { return nil }
            for (number, location) in read.entries where locations[number] == nil && !gone.contains(number) {
                if let location { locations[number] = location } else { gone.insert(number) }
            }
            if newest == nil { newest = read.trailer }
            // The older sections, read after this one: a hybrid file's
            // stream of the same update first, then the previous update.
            if let previous = read.trailer["Prev"].flatMap(Self.integer) { pending.append(previous) }
            if let stream = read.trailer["XRefStm"].flatMap(Self.integer) { pending.append(stream) }
        }
        guard let newest, newest["Root"]?.reference != nil else { return nil }
        trailer = newest
    }

    /// The value of object `number`, its dictionary for a stream.
    func object(_ number: Int) -> PDFValue? {
        switch locations[number] {
        case .offset(let offset, _):
            var parser = PDFParser(bytes: bytes, at: offset)
            return parser.indirectObject()?.value
        case .compressed(let stream, let index):
            guard !isEncrypted, let decoded = objectStream(stream) else { return nil }
            guard index < decoded.offsets.count else { return nil }
            var parser = PDFParser(bytes: decoded.data, at: decoded.offsets[index])
            return parser.value()
        case nil:
            return nil
        }
    }

    /// The generation an update must write object `number` under.
    func generation(of number: Int) -> Int {
        if case .offset(_, let generation) = locations[number] { generation } else { 0 }
    }

    /// A value with a reference followed to what it refers to.
    func resolved(_ value: PDFValue?, depth: Int = 0) -> PDFValue? {
        guard let value else { return nil }
        guard let number = value.reference else { return value }
        return depth < 32 ? resolved(object(number), depth: depth + 1) : nil
    }

    // MARK: Sections

    private struct Section {
        /// Nil for an object the section marks free.
        var entries: [(Int, Location?)]
        var trailer: PDFDictionary
    }

    private static func readSection(_ bytes: [UInt8], at offset: Int) -> Section? {
        var parser = PDFParser(bytes: bytes, at: offset)
        if parser.peek("xref") {
            parser.skip(4)
            var entries: [(Int, Location?)] = []
            while true {
                parser.skipWhitespace()
                if parser.peek("trailer") { parser.skip(7); break }
                guard let start = parser.integer(), let count = parser.integer(), start >= 0, count >= 0,
                      count < 10_000_000 else { return nil }
                for number in start..<(start + count) {
                    guard let field = parser.integer(), let generation = parser.integer(),
                          let kind = parser.word() else { return nil }
                    entries.append((number, kind == "n" ? .offset(field, generation: generation) : nil))
                }
            }
            guard let trailer = parser.value()?.dictionary else { return nil }
            return Section(entries: entries, trailer: trailer)
        }
        guard let object = parser.indirectObject(), let dictionary = object.value.dictionary,
              case .name("/XRef") = dictionary["Type"] ?? .null,
              let data = streamData(bytes, dictionary: dictionary, from: object.streamStart, lengthOf: { _ in nil })
        else { return nil }
        let widths = dictionary["W"]?.array?.compactMap(integer) ?? []
        guard widths.count == 3, widths.allSatisfy({ $0 >= 0 && $0 <= 8 }) else { return nil }
        let size = dictionary["Size"].flatMap(integer) ?? 0
        let index = dictionary["Index"]?.array?.compactMap(integer) ?? [0, size]
        guard index.count.isMultiple(of: 2) else { return nil }
        let rowLength = widths.reduce(0, +)
        guard rowLength > 0 else { return nil }
        var entries: [(Int, Location?)] = []
        var row = 0
        for pair in stride(from: 0, to: index.count, by: 2) {
            for number in index[pair]..<(index[pair] + max(0, index[pair + 1])) {
                let start = row * rowLength
                guard start + rowLength <= data.count else { return nil }
                var fields = [0, 0, 0], at = start
                for column in 0..<3 {
                    for _ in 0..<widths[column] { fields[column] = fields[column] << 8 | Int(data[at]); at += 1 }
                }
                let kind = widths[0] == 0 ? 1 : fields[0]
                switch kind {
                case 1: entries.append((number, .offset(fields[1], generation: fields[2])))
                case 2: entries.append((number, .compressed(stream: fields[1], index: fields[2])))
                default: entries.append((number, nil))
                }
                row += 1
            }
        }
        return Section(entries: entries, trailer: dictionary)
    }

    // MARK: Streams

    private func objectStream(_ number: Int) -> (data: [UInt8], offsets: [Int])? {
        guard case .offset(let offset, _) = locations[number] else { return nil }
        var parser = PDFParser(bytes: bytes, at: offset)
        guard let object = parser.indirectObject(), let dictionary = object.value.dictionary,
              let count = dictionary["N"].flatMap(Self.integer), let first = dictionary["First"].flatMap(Self.integer),
              let data = Self.streamData(bytes, dictionary: dictionary, from: object.streamStart,
                                         lengthOf: { resolved($0).flatMap(Self.integer) })
        else { return nil }
        var header = PDFParser(bytes: data, at: 0)
        var offsets: [Int] = []
        for _ in 0..<count {
            guard header.integer() != nil, let relative = header.integer(), first + relative < data.count else { return nil }
            offsets.append(first + relative)
        }
        return (data, offsets)
    }

    /// A stream's bytes, decoded: no filter or FlateDecode, with a PNG
    /// predictor undone. Nil for anything else.
    private static func streamData(_ bytes: [UInt8], dictionary: PDFDictionary, from start: Int?,
                                   lengthOf: (PDFValue) -> Int?) -> [UInt8]? {
        guard let start else { return nil }
        let length = dictionary["Length"].flatMap { integer($0) ?? lengthOf($0) }
        let end: Int
        if let length, length >= 0, start + length <= bytes.count {
            end = start + length
        } else if let found = bytes[start...].firstRange(of: Array("endstream".utf8)) {
            end = found.lowerBound
        } else {
            return nil
        }
        var data = Array(bytes[start..<end])
        let filters: [PDFValue] = dictionary["Filter"].map { $0.array ?? [$0] } ?? []
        guard filters.count <= 1 else { return nil }
        if let filter = filters.first {
            guard filter == .name("/FlateDecode") || filter == .name("/Fl"), let inflated = inflate(data) else { return nil }
            data = inflated
        }
        let parameters = (dictionary["DecodeParms"] ?? dictionary["DP"]).flatMap { $0.array?.first ?? $0 }?.dictionary
        if let parameters, let predictor = parameters["Predictor"].flatMap(integer), predictor >= 10 {
            let columns = parameters["Columns"].flatMap(integer) ?? 1
            let colors = parameters["Colors"].flatMap(integer) ?? 1
            let bits = parameters["BitsPerComponent"].flatMap(integer) ?? 8
            guard let undone = undoPNGPredictor(data, columns: columns, bytesPerPixel: max(1, colors * bits / 8))
            else { return nil }
            data = undone
        } else if let parameters, let predictor = parameters["Predictor"].flatMap(integer), predictor > 1 {
            return nil
        }
        return data
    }

    /// zlib data inflated: Foundation's decoder takes raw DEFLATE, so the
    /// two-byte zlib header goes first.
    static func inflate(_ data: [UInt8]) -> [UInt8]? {
        guard data.count > 2, data[0] & 0x0F == 8, (Int(data[0]) << 8 | Int(data[1])) % 31 == 0 else { return nil }
        let raw = Data(data.dropFirst(2))
        if let out = try? (raw as NSData).decompressed(using: .zlib) { return [UInt8](out as Data) }
        // Some writers leave bytes after the checksum; without the last four.
        guard raw.count > 4, let out = try? (raw.dropLast(4) as NSData).decompressed(using: .zlib) else { return nil }
        return [UInt8](out as Data)
    }

    /// Undoes the PNG predictors (None, Sub, Up, Average, Paeth), each row
    /// led by its own type byte.
    static func undoPNGPredictor(_ data: [UInt8], columns: Int, bytesPerPixel: Int) -> [UInt8]? {
        guard columns > 0 else { return nil }
        let stride = columns * bytesPerPixel
        var out: [UInt8] = []
        var previous = [UInt8](repeating: 0, count: stride)
        var at = 0
        while at + 1 + stride <= data.count {
            let kind = data[at]
            var row = Array(data[(at + 1)..<(at + 1 + stride)])
            for i in 0..<stride {
                let left = i >= bytesPerPixel ? Int(row[i - bytesPerPixel]) : 0
                let up = Int(previous[i])
                let upLeft = i >= bytesPerPixel ? Int(previous[i - bytesPerPixel]) : 0
                let add: Int
                switch kind {
                case 0: add = 0
                case 1: add = left
                case 2: add = up
                case 3: add = (left + up) / 2
                case 4:
                    let p = left + up - upLeft
                    let (pa, pb, pc) = (abs(p - left), abs(p - up), abs(p - upLeft))
                    add = pa <= pb && pa <= pc ? left : (pb <= pc ? up : upLeft)
                default: return nil
                }
                row[i] = UInt8((Int(row[i]) + add) & 0xFF)
            }
            out += row
            previous = row
            at += 1 + stride
        }
        return out
    }

    static func integer(_ value: PDFValue) -> Int? {
        if case .number(let raw) = value { Int(raw) } else { nil }
    }
}

/// A reader of PDF syntax over bytes.
struct PDFParser {
    let bytes: [UInt8]
    private(set) var at: Int

    init(bytes: [UInt8], at: Int) {
        self.bytes = bytes
        self.at = at
    }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    static func isDelimiter(_ byte: UInt8) -> Bool {
        "()<>[]{}/%".utf8.contains(byte)
    }

    mutating func skipWhitespace() {
        while at < bytes.count {
            if Self.isWhitespace(bytes[at]) { at += 1; continue }
            if bytes[at] == UInt8(ascii: "%") {
                while at < bytes.count, bytes[at] != 0x0A, bytes[at] != 0x0D { at += 1 }
                continue
            }
            break
        }
    }

    mutating func peek(_ word: String) -> Bool {
        skipWhitespace()
        return bytes[at...].starts(with: Array(word.utf8))
    }

    mutating func skip(_ count: Int) { at = min(bytes.count, at + count) }

    /// A run of regular characters.
    mutating func word() -> String? {
        skipWhitespace()
        let start = at
        while at < bytes.count, !Self.isWhitespace(bytes[at]), !Self.isDelimiter(bytes[at]) { at += 1 }
        return at > start ? String(decoding: bytes[start..<at], as: UTF8.self) : nil
    }

    mutating func integer() -> Int? {
        let saved = at
        guard let word = word(), let value = Int(word) else { at = saved; return nil }
        return value
    }

    /// `n g obj value`, and where its stream's data starts if it has one.
    mutating func indirectObject() -> (number: Int, value: PDFValue, streamStart: Int?)? {
        guard let number = integer(), integer() != nil, word() == "obj", let value = value() else { return nil }
        guard peek("stream") else { return (number, value, nil) }
        skip(6)
        if at < bytes.count, bytes[at] == 0x0D { at += 1 }
        if at < bytes.count, bytes[at] == 0x0A { at += 1 }
        return (number, value, at)
    }

    mutating func value(depth: Int = 0) -> PDFValue? {
        guard depth < 64 else { return nil }
        skipWhitespace()
        guard at < bytes.count else { return nil }
        let byte = bytes[at]
        switch byte {
        case UInt8(ascii: "<") where at + 1 < bytes.count && bytes[at + 1] == UInt8(ascii: "<"):
            at += 2
            var dictionary = PDFDictionary()
            while true {
                skipWhitespace()
                guard at + 1 < bytes.count else { return nil }
                if bytes[at] == UInt8(ascii: ">"), bytes[at + 1] == UInt8(ascii: ">") { at += 2; return .dictionary(dictionary) }
                guard case .name(let key)? = value(depth: depth + 1), let item = value(depth: depth + 1) else { return nil }
                dictionary.entries.append((String(key.dropFirst()), item))
            }
        case UInt8(ascii: "<"):
            let start = at
            while at < bytes.count, bytes[at] != UInt8(ascii: ">") { at += 1 }
            guard at < bytes.count else { return nil }
            at += 1
            return .string(String(decoding: bytes[start..<at], as: UTF8.self))
        case UInt8(ascii: "("):
            let start = at
            var level = 0
            while at < bytes.count {
                let current = bytes[at]
                if current == UInt8(ascii: "\\") { at += 2; continue }
                if current == UInt8(ascii: "(") { level += 1 }
                if current == UInt8(ascii: ")") { level -= 1; if level == 0 { at += 1; break } }
                at += 1
            }
            guard level == 0 else { return nil }
            return .string(String(decoding: bytes[start..<at], as: UTF8.self))
        case UInt8(ascii: "["):
            at += 1
            var items: [PDFValue] = []
            while true {
                skipWhitespace()
                guard at < bytes.count else { return nil }
                if bytes[at] == UInt8(ascii: "]") { at += 1; return .array(items) }
                guard let item = value(depth: depth + 1) else { return nil }
                items.append(item)
            }
        case UInt8(ascii: "/"):
            let start = at
            at += 1
            while at < bytes.count, !Self.isWhitespace(bytes[at]), !Self.isDelimiter(bytes[at]) { at += 1 }
            return .name(String(decoding: bytes[start..<at], as: UTF8.self))
        default:
            guard let token = word() else { return nil }
            switch token {
            case "true": return .boolean(true)
            case "false": return .boolean(false)
            case "null": return .null
            default: break
            }
            guard token.first.map({ $0.isNumber || "+-.".contains($0) }) == true else { return nil }
            // `n g R`: a reference, or two numbers and whatever follows.
            if let number = Int(token) {
                let saved = at
                if let generation = integer(), word() == "R" { return .reference(number: number, generation: generation) }
                at = saved
            }
            return .number(token)
        }
    }
}
