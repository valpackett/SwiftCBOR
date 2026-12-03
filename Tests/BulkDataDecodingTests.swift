import Foundation
import XCTest
@testable import SwiftCBOR

final class BulkDataDecodingTests: XCTestCase {
    struct BinaryRecord: Codable, Equatable {
        let payload: Data
    }

    struct WrappedData: Decodable {
        let payload: Data

        init(from decoder: Decoder) throws {
            payload = try decoder.singleValueContainer().decode(Data.self)
        }
    }

    func testBulkByteStringThroughEachContainer() throws {
        let payload = Data((0...255).map { UInt8($0) })
        let encoder = CodableCBOREncoder()
        let decoder = CodableCBORDecoder()

        for bytes in [Data(), payload] {
            let record = BinaryRecord(payload: bytes)
            XCTAssertEqual(try decoder.decode(BinaryRecord.self, from: encoder.encode(record)), record)
            XCTAssertEqual(try decoder.decode([Data].self, from: encoder.encode([bytes])), [bytes])
            XCTAssertEqual(try decoder.decode(WrappedData.self, from: encoder.encode(bytes)).payload, bytes)
        }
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

    func testTruncatedRecordThrows() throws {
        let record = BinaryRecord(payload: Data(repeating: 42, count: 256))
        let bytes = try CodableCBOREncoder().encode(record)
        XCTAssertThrowsError(try CodableCBORDecoder().decode(BinaryRecord.self, from: bytes.dropLast()))
    }
}
