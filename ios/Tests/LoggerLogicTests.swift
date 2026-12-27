import XCTest
@testable import NBTDataLogger

final class LoggerLogicTests: XCTestCase {
    func testVehicleSampleDecoding() throws {
        let json = """
        {"timestamp_ms":1000,"rpm":6500,"speed_kmh":120.5,
         "accelerator_percent":100,"brake_pressure_bar":42.0,"oil_c":121}
        """.data(using: .utf8)!
        let sample = try JSONDecoder().decode(VehicleSample.self, from: json)
        XCTAssertEqual(sample.rpm, 6500)
        XCTAssertEqual(sample.brakePressureBar, 42.0)
        XCTAssertNil(sample.boostBar)
    }

    func testCircuitDetectionTC1000() {
        // TC1000スタート/フィニッシュライン中点付近
        let location = CLLocation(latitude: 36.150244, longitude: 139.924506)
        XCTAssertEqual(Circuits.nearest(to: location)?.id, "tc1000")
    }

    func testCircuitDetectionHonjo() {
        let location = CLLocation(latitude: 36.171307, longitude: 139.109375)
        XCTAssertEqual(Circuits.nearest(to: location)?.id, "honjo")
    }

    func testCSVHeader() {
        XCTAssertTrue(CSVWriter.header.hasPrefix("timestamp_ms,lap_number"))
        XCTAssertTrue(CSVWriter.header.contains("brake_pressure_bar"))
    }
}
