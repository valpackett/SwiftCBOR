import Foundation

extension _CBORDecoder {
    final class UnkeyedContainer {
        var codingPath: [CodingKey]

        var nestedCodingPath: [CodingKey] {
            return self.codingPath + [AnyCodingKey(intValue: self.isReadingUntilBreak ? self.currentIndex : (self.count ?? 0))]
        }

        var userInfo: [CodingUserInfoKey: Any]

        var data: ArraySlice<UInt8>
        var index: Data.Index

        let options: CodableCBORDecoder._Options
        let currentDepth: Int

        // Track if this is a byte string being decoded as an array
        let isByteString: Bool

        lazy var count: Int? = {
            do {
                let format = try self.readByte()
                switch format {
                case 0x80...0x97 :
                    return Int(format & 0x1F)
                case 0x98:
                    return Int(try read(UInt8.self))
                case 0x99:
                    return Int(try read(UInt16.self))
                case 0x9a:
                    return Int(try read(UInt32.self))
                case 0x9b:
                    return Int(try read(UInt64.self))
                case 0x9f:
                    let containers = try self.readContainersUntilBreak()
                    self._nestedContainers = containers
                    return containers.count
                // Byte strings (0x40-0x5f) - return length so they can be decoded as arrays
                case 0x40...0x57:
                    return Int(format & 0x1F)
                case 0x58:
                    return Int(try read(UInt8.self))
                case 0x59:
                    return Int(try read(UInt16.self))
                case 0x5a:
                    return Int(exactly: try read(UInt32.self))
                case 0x5b:
                    return Int(exactly: try read(UInt64.self))
                default:
                    return nil
                }
            } catch {
                return nil
            }
        }()

        var currentIndex: Int = 0

        private var _nestedContainers: [CBORDecodingContainer]?
        private var isReadingUntilBreak = false

        func decodeByteString() throws -> Data {
            guard let count = self.count, count <= self.data.endIndex - self.index else {
                throw unexpectedEndOfDataError(codingPath: self.codingPath)
            }
            let start = self.index
            self.index += count
            self.currentIndex = count
            return Data(self.data[start..<self.index])
        }

        /// The containers for the items of this array.
        ///
        /// Building them can fail on malformed data, in which case the error is thrown to the
        /// caller rather than trapping the process.
        func nestedContainers() throws -> [CBORDecodingContainer] {
            if let cached = self._nestedContainers {
                return cached
            }

            guard let count = self.count else {
                self._nestedContainers = []
                return []
            }

            if let cached = self._nestedContainers {
                return cached
            }

            var containers: [CBORDecodingContainer] = []

            // Check if this container was created for a byte string
            if self.isByteString {
                // Byte string: treat each byte as a UInt8 array element
                // Note: self.count has already consumed the format byte and length,
                // so self.index now points to the first content byte

                for _ in 0..<count {
                    let byte = try self.readByte()

                    // Wrap byte in proper CBOR encoding for UInt8
                    let cborBytes: [UInt8]
                    if byte < 24 {
                        // Small integers 0-23 encode directly
                        cborBytes = [byte]
                    } else {
                        // Larger integers use 0x18 prefix
                        cborBytes = [0x18, byte]
                    }

                    let container = _CBORDecoder.SingleValueContainer(
                        data: cborBytes[...],
                        codingPath: self.nestedCodingPath,
                        userInfo: self.userInfo,
                        options: self.options,
                        currentDepth: self.currentDepth
                    )
                    containers.append(container)
                }
            } else {
                // Normal array: decode each element
                for _ in 0..<count {
                    let container = try self.decodeContainer()
                    containers.append(container)
                }
            }
            self.currentIndex = 0
            self._nestedContainers = containers
            return containers
        }

        /// The container for the item at the given index.
        func nestedContainer(at index: Int) throws -> CBORDecodingContainer {
            let containers = try self.nestedContainers()
            guard index < containers.count else {
                throw DecodingError.dataCorruptedError(in: self, debugDescription: "Unexpected end of data")
            }
            return containers[index]
        }

        func readContainersUntilBreak() throws -> [CBORDecodingContainer] {
            self.isReadingUntilBreak = true
            defer { self.isReadingUntilBreak = false }

            var containers: [CBORDecodingContainer] = []
            while true {
                guard self.index < self.data.endIndex else {
                    throw DecodingError.dataCorruptedError(in: self, debugDescription: "Unexpected end of data")
                }
                if self.data[self.index] == 0xff {
                    break
                }
                containers.append(try self.decodeContainer())
            }
            self.currentIndex = 0
            return containers
        }

        init(data: ArraySlice<UInt8>, codingPath: [CodingKey], userInfo: [CodingUserInfoKey : Any], options: CodableCBORDecoder._Options, currentDepth: Int = 0, isByteString: Bool = false) {
            self.codingPath = codingPath
            self.userInfo = userInfo
            self.data = data
            self.index = self.data.startIndex
            self.options = options
            self.currentDepth = currentDepth
            self.isByteString = isByteString
        }

        var isAtEnd: Bool {
            guard let count = self.count else {
                return true
            }

            return currentIndex >= count
        }

        var isEmpty: Bool {
            if let count = self.count, count == 0 {
                return true
            }
            return false
        }

        func checkCanDecodeValue() throws {
            if self.isReadingUntilBreak {
                return
            }
            guard !self.isAtEnd else {
                throw DecodingError.dataCorruptedError(in: self, debugDescription: "Unexpected end of data")
            }
        }

    }
}

extension _CBORDecoder.UnkeyedContainer: UnkeyedDecodingContainer {

    func decodeNil() throws -> Bool {
        if self.isEmpty {
            return false
        }
        try checkCanDecodeValue()
        defer { self.currentIndex += 1 }

        switch try self.nestedContainer(at: self.currentIndex) {
        case let singleValueContainer as _CBORDecoder.SingleValueContainer:
            return singleValueContainer.decodeNil()
        case is _CBORDecoder.UnkeyedContainer, is _CBORDecoder.KeyedContainer<AnyCodingKey>:
            return false
        default:
            let context = DecodingError.Context(codingPath: self.codingPath, debugDescription: "cannot decode nil for index: \(self.currentIndex)")
            throw DecodingError.typeMismatch(Any?.self, context)
        }
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try checkCanDecodeValue()
        defer { self.currentIndex += 1 }

        let container = try self.nestedContainer(at: self.currentIndex)
        let innerDecoder = _CBORDecoder(data: container.data, options: self.options, currentDepth: self.currentDepth + 1)
        innerDecoder.codingPath = self.codingPath + [AnyCodingKey(intValue: self.currentIndex)]
        innerDecoder.userInfo = self.userInfo
        return try innerDecoder.decode(type)
    }

    func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer {
        try checkCanDecodeValue()
        defer { self.currentIndex += 1 }

        guard let container = try self.nestedContainer(at: self.currentIndex) as? _CBORDecoder.UnkeyedContainer else {
            throw DecodingError.typeMismatch(
                UnkeyedDecodingContainer.self,
                DecodingError.Context(codingPath: self.codingPath, debugDescription: "Cannot decode a nested unkeyed container at index \(self.currentIndex)")
            )
        }

        return container
    }

    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type) throws -> KeyedDecodingContainer<NestedKey> {
        try checkCanDecodeValue()
        defer { self.currentIndex += 1 }

        guard let anyCodingKeyContainer = try self.nestedContainer(at: self.currentIndex) as? _CBORDecoder.KeyedContainer<AnyCodingKey> else {
            throw DecodingError.typeMismatch(
                KeyedDecodingContainer<AnyCodingKey>.self,
                DecodingError.Context(codingPath: self.codingPath, debugDescription: "Cannot decode a nested keyed container at index \(self.currentIndex)")
            )
        }

        let container = _CBORDecoder.KeyedContainer<NestedKey>(
            data: anyCodingKeyContainer.data,
            codingPath: anyCodingKeyContainer.codingPath,
            userInfo: anyCodingKeyContainer.userInfo,
            options: anyCodingKeyContainer.options,
            currentDepth: anyCodingKeyContainer.currentDepth
        )
        return KeyedDecodingContainer(container)
    }

    func superDecoder() throws -> Decoder {
        return _CBORDecoder(data: self.data, options: self.options, currentDepth: self.currentDepth + 1)
    }
}

extension _CBORDecoder.UnkeyedContainer {
    func decodeContainer() throws -> CBORDecodingContainer {
        try checkCanDecodeValue()
        defer { self.currentIndex += 1 }

        let startIndex = self.index

        let length: Int
        let format = try self.readByte()

        switch format {
        // Integers
        case 0x00...0x1b, 0x20...0x3b:
            length = try getLengthOfItem(format: format, startIndex: startIndex)
        // Byte strings
        case 0x40...0x5b:
            length = try getLengthOfItem(format: format, startIndex: startIndex)
        // Terminated by break
        case 0x5f:
            // TODO: Is this ever going to get hit?
            throw DecodingError.dataCorruptedError(in: self, debugDescription: "Handling byte strings with break bytes is not supported yet")
        // UTF8 strings
        case 0x60...0x7b:
            length = try getLengthOfItem(format: format, startIndex: startIndex)
        // Terminated by break
        case 0x7f:
            // FIXME
            throw DecodingError.dataCorruptedError(in: self, debugDescription: "Handling UTF8 strings with break bytes is not supported yet")
        // Arrays
        case 0x80...0x9f:
            let container = _CBORDecoder.UnkeyedContainer(data: self.data.suffix(from: startIndex), codingPath: self.nestedCodingPath, userInfo: self.userInfo, options: self.options, currentDepth: self.currentDepth)
            _ = try container.nestedContainers()

            self.index = container.index
            // Ensure that we're moving the index along for indefinite arrays so
            // that we don't try and decode the break byte (0xff)
            if format == 0x9f {
                if self.data.suffix(from: self.index).count > 0 {
                    self.index = self.index.advanced(by: 1)
                }
            }
            return container
        // Maps
        case 0xa0...0xbf:
            let container = _CBORDecoder.KeyedContainer<AnyCodingKey>(data: self.data.suffix(from: startIndex), codingPath: self.nestedCodingPath, userInfo: self.userInfo, options: self.options, currentDepth: self.currentDepth)
            let _ = try container.nestedContainers() // FIXME

            self.index = container.index
            // Ensure that we're moving the index along for indefinite arrays so
            // that we don't try and decode the break byte (0xff)
            if format == 0xbf {
                if self.data.suffix(from: self.index).count > 0 {
                    self.index = self.index.advanced(by: 1)
                }
            }
            return container
        case 0xc0:
            throw DecodingError.dataCorruptedError(in: self, debugDescription: "Handling text-based date/time is not supported yet")
        // Tagged value (epoch-baed date/time)
        case 0xc1:
            length = try getLengthOfItem(format: try self.peekByte(), startIndex: startIndex.advanced(by: 1)) + 1
        case 0xc2...0xdb:
            // FIXME
            throw DecodingError.dataCorruptedError(in: self, debugDescription: "Handling tags (other than epoch-based date/time) is not supported yet")
        case 0xe0...0xfb, 0xff:
            length = try getLengthOfItem(format: format, startIndex: startIndex.advanced(by: 1))
        default:
            throw DecodingError.dataCorruptedError(in: self, debugDescription: "Invalid format: \(format)")
        }

        let range: Range<Data.Index> = startIndex..<self.index.advanced(by: length)

        guard range.startIndex >= self.data.startIndex && range.endIndex <= self.data.endIndex else {
            throw DecodingError.dataCorruptedError(
                in: self,
                debugDescription: "Data range \(range) is out of bounds for data with range \(self.data.startIndex)..<\(self.data.endIndex)"
            )
        }

        self.index = range.upperBound

        let container = _CBORDecoder.SingleValueContainer(
            data: self.data[range.startIndex..<(range.endIndex)],
            codingPath: self.codingPath,
            userInfo: self.userInfo,
            options: self.options,
            currentDepth: self.currentDepth
        )
        return container
    }

    func getLengthOfItem(format: UInt8, startIndex: Data.Index) throws -> Int {
        switch format {
        // Integers
        // Small positive and negative integers
        case 0x00...0x17, 0x20...0x37:
            return 0
        // UInt8 in following byte
        case 0x18, 0x38:
            return 1
        // UInt16 in following bytes
        case 0x19, 0x39:
            return 2
        // UInt32 in following bytes
        case 0x1a, 0x3a:
            return 4
        // UInt64 in following bytes
        case 0x1b, 0x3b:
            return 8
        // Byte strings
        case 0x40...0x57:
            return Int(format & 0x1f)
        case 0x58:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x40) + 1
        case 0x59:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x40) + 2
        case 0x5a:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x40) + 4
        case 0x5b:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x40) + 8
        // UTF8 strings
        case 0x60...0x77:
            return Int(format & 0x1f)
        case 0x78:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x60) + 1
        case 0x79:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x60) + 2
        case 0x7a:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x60) + 4
        case 0x7b:
            let remainingData = self.data.suffix(from: startIndex.advanced(by: 1))
            return try CBORDecoder(input: remainingData).readLength(format, base: 0x60) + 8
        case 0xe0...0xf3:
            return 0
        case 0xf4, 0xf5, 0xf6, 0xf7, 0xf8:
            return 0
        case 0xf9:
            return 2
        case 0xfa:
            return 4
        case 0xfb:
            return 8
        case 0xff:
            return 0
        default:
            throw DecodingError.dataCorruptedError(in: self, debugDescription: "Invalid format for getting length of item: \(format)")
        }

    }
}

extension _CBORDecoder.UnkeyedContainer: CBORDecodingContainer {}
