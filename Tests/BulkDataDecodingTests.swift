import Foundation
import XCTest
@testable import SwiftCBOR

final class BulkDataDecodingTests: XCTestCase {
    private struct BinaryRecord: Codable, Equatable {
        let payload: Data
    }

    private struct WrappedData: Decodable {
        let payload: Data

        init(from decoder: Decoder) throws {
            payload = try decoder.singleValueContainer().decode(Data.self)
        }
    }

    func testBulkByteStringThroughEachContainer() throws {
        let encoder = CodableCBOREncoder()
        let decoder = CodableCBORDecoder()

        for count in [0, 23, 24, 255, 256, 65_535, 65_536] {
            let bytes = Data(repeating: 0xab, count: count)
            let record = BinaryRecord(payload: bytes)
            let array = [bytes, Data([0xcd])]
            XCTAssertEqual(try decoder.decode(BinaryRecord.self, from: encoder.encode(record)), record)
            XCTAssertEqual(try decoder.decode([Data].self, from: encoder.encode(array)), array)
            XCTAssertEqual(try decoder.decode(WrappedData.self, from: encoder.encode(bytes)).payload, bytes)
        }
    }

    func testDecodesByteStringWithEightByteLength() throws {
        let encoded = Data([0x5b, 0, 0, 0, 0, 0, 0, 0, 1, 0xab])
        let decoded = try CodableCBORDecoder().decode(WrappedData.self, from: encoded)
        XCTAssertEqual(decoded.payload, Data([0xab]))
    }

    func testPreservesDepthLimitForNestedData() throws {
        let record = BinaryRecord(payload: Data([42]))
        let bytes = try CodableCBOREncoder().encode(record)
        let decoder = CodableCBORDecoder()

        decoder.maximumDepth = 1
        XCTAssertThrowsError(try decoder.decode(BinaryRecord.self, from: bytes)) { error in
            guard case DecodingError.dataCorrupted(let context) = error else {
                return XCTFail("Expected a depth error, got \(error)")
            }
            XCTAssertEqual(context.codingPath.last?.stringValue, "payload")
            XCTAssertTrue(context.debugDescription.contains("Maximum decoding depth"))
        }

        decoder.maximumDepth = 2
        XCTAssertEqual(try decoder.decode(BinaryRecord.self, from: bytes), record)
    }

    func testPreservesNestedDataFromIntegerArray() throws {
        let decoder = CodableCBORDecoder()
        let encoded = try CodableCBOREncoder().encode(["payload": [1, 255]])
        XCTAssertEqual(
            try decoder.decode(BinaryRecord.self, from: encoded).payload,
            Data([1, 255])
        )
    }

    func testTruncatedByteStringThrows() throws {
        let bytes = try CodableCBOREncoder().encode(Data(repeating: 42, count: 256))
        XCTAssertThrowsError(try CodableCBORDecoder().decode(WrappedData.self, from: bytes.dropLast()))
    }
}
