import Foundation
import CoreLocation

struct VehicleSample: Codable {
    var timestampMs: Int64?
    var rpm: Double?
    var speedKmh: Double?
    var acceleratorPercent: Double?
    var brakePressureBar: Double?
    var brakePercent: Double?
    var steeringAngleDeg: Double?
    var lateralG: Double?
    var longitudinalG: Double?
    var torqueNm: Double?
    var coolantC: Double?
    var oilC: Double?
    var boostBar: Double?

    enum CodingKeys: String, CodingKey {
        case timestampMs = "timestamp_ms"
        case rpm
        case speedKmh = "speed_kmh"
        case acceleratorPercent = "accelerator_percent"
        case brakePressureBar = "brake_pressure_bar"
        case brakePercent = "brake_percent"
        case steeringAngleDeg = "steering_angle_deg"
        case lateralG = "lateral_g"
        case longitudinalG = "longitudinal_g"
        case torqueNm = "torque_nm"
        case coolantC = "coolant_c"
        case oilC = "oil_c"
        case boostBar = "boost_bar"
    }
}

struct GeoPoint: Codable, Hashable {
    var latitude: Double
    var longitude: Double
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct Circuit: Identifiable, Hashable {
    var id: String
    var name: String
    var center: GeoPoint
    var detectionRadiusM: Double
    var startFinishA: GeoPoint
    var startFinishB: GeoPoint
    var sectorLines: [(GeoPoint, GeoPoint)]

    static func == (lhs: Circuit, rhs: Circuit) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct LapRecord: Identifiable {
    var id = UUID()
    var number: Int
    var timeMs: Int64
    var sectorTimesMs: [Int64]
}

struct LogRow {
    var timestampMs: Int64
    var lapNumber: Int
    var lapTimeMs: Int64
    var sectorNumber: Int
    var sample: VehicleSample
    var latitude: Double?
    var longitude: Double?
    var gpsSpeedKmh: Double?
    var gpsAccuracyM: Double?
}
