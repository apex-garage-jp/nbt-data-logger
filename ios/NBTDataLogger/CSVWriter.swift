import Foundation

enum CSVWriter {
    static let header = "timestamp_ms,lap_number,lap_time_ms,sector_number,"
        + "rpm,speed_kmh,accelerator_percent,brake_pressure_bar,brake_percent,"
        + "steering_angle_deg,lateral_g,longitudinal_g,torque_nm,"
        + "coolant_c,oil_c,boost_bar,latitude,longitude,gps_speed_kmh,gps_accuracy_m"

    static func write(rows: [LogRow], circuitName: String) throws -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let safeName = circuitName.replacingOccurrences(of: " ", with: "_")
        let fileName = "nbt-log-\(safeName)-\(formatter.string(from: Date())).csv"
        let url = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)

        var lines = [header]
        lines.reserveCapacity(rows.count + 1)
        for row in rows {
            let s = row.sample
            lines.append([
                String(row.timestampMs),
                String(row.lapNumber),
                String(row.lapTimeMs),
                String(row.sectorNumber),
                fmt(s.rpm), fmt(s.speedKmh), fmt(s.acceleratorPercent),
                fmt(s.brakePressureBar), fmt(s.brakePercent),
                fmt(s.steeringAngleDeg), fmt(s.lateralG), fmt(s.longitudinalG),
                fmt(s.torqueNm), fmt(s.coolantC), fmt(s.oilC), fmt(s.boostBar),
                fmt(row.latitude, digits: 7), fmt(row.longitude, digits: 7),
                fmt(row.gpsSpeedKmh), fmt(row.gpsAccuracyM),
            ].joined(separator: ","))
        }
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func fmt(_ value: Double?, digits: Int = 3) -> String {
        guard let value else { return "" }
        return String(format: "%.\(digits)f", value)
    }
}
