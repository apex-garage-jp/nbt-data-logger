import Foundation

enum CSVWriter {
    static let header = "timestamp_ms,lap_number,lap_time_ms,sector_number,"
        + "rpm,speed_kmh,accelerator_percent,brake_pressure_bar,brake_percent,"
        + "steering_angle_deg,lateral_g,longitudinal_g,torque_nm,"
        + "coolant_c,oil_c,boost_bar,latitude,longitude,gps_speed_kmh,gps_accuracy_m"

    static func line(for row: LogRow) -> String {
        let s = row.sample
        return [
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
        ].joined(separator: ",")
    }

    static func makeURL(circuitName: String) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let safeName = circuitName.replacingOccurrences(of: " ", with: "_")
        let fileName = "nbt-log-\(safeName)-\(formatter.string(from: Date())).csv"
        return FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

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

/// 記録しながら逐次書き込むCSVライター。
/// アプリが落ちても、直近のフラッシュ分まではファイルに残る。
final class CSVStreamWriter {
    let url: URL
    private var handle: FileHandle?
    private var buffer: [String] = []
    private var lastFlush = Date()

    init(circuitName: String) throws {
        url = CSVWriter.makeURL(circuitName: circuitName)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        buffer.append(CSVWriter.header)
        flush()
    }

    func append(_ row: LogRow) {
        buffer.append(CSVWriter.line(for: row))
        // 50行ごと、または5秒ごとにディスクへ書く
        if buffer.count >= 50 || Date().timeIntervalSince(lastFlush) >= 5 {
            flush()
        }
    }

    func flush() {
        guard let handle, !buffer.isEmpty else { return }
        let text = buffer.joined(separator: "\n") + "\n"
        buffer.removeAll()
        lastFlush = Date()
        handle.write(Data(text.utf8))
        try? handle.synchronize()
    }

    func close() {
        flush()
        try? handle?.close()
        handle = nil
    }
}
