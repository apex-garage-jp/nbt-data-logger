import Foundation
import CoreLocation
import Combine

@MainActor
final class LoggerViewModel: ObservableObject {
    @Published var sample = VehicleSample()
    @Published var nbtConnected = false
    @Published var isRecording = false
    @Published var isArmed = false
    @Published var circuit: Circuit?
    @Published var laps: [LapRecord] = []
    @Published var currentLapMs: Int64 = 0
    @Published var lastCSVURL: URL?
    @Published var savedCSVURLs: [URL] = []
    @Published var statusText = "待機中"
    @Published var serverURL = "ws://192.168.105.1:8765"
    /// 暫定実験: nbt_remote polling でブレーキ圧だけ受ける
    @Published var pollingEnabled = false
    @Published var remoteUser = "admin"
    @Published var remotePassword = ""

    let locationManager = LocationManager()
    let goPro = GoProBLEManager()
    let obdLink = OBDLinkClient()
    private let webSocket = NBTWebSocketClient()
    private let polling = NBTRemotePollingClient()

    private var csvWriter: CSVStreamWriter?
    private var previousLocation: CLLocation?
    private var lapStartDate: Date?
    private var sectorStartDate: Date?
    private var currentSectorTimes: [Int64] = []
    private var currentSector = 1
    private var fastSince: Date?
    private var slowSince: Date?
    private var recordingStartDate: Date?
    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    var bestLapMs: Int64? { laps.map(\.timeMs).min() }
    var theoreticalBestMs: Int64? {
        let sectorCount = laps.map(\.sectorTimesMs.count).max() ?? 0
        guard sectorCount > 0 else { return nil }
        var total: Int64 = 0
        for index in 0..<sectorCount {
            let best = laps.compactMap {
                index < $0.sectorTimesMs.count ? $0.sectorTimesMs[index] : nil
            }.min()
            guard let best else { return nil }
            total += best
        }
        return total
    }
    var deltaToBestMs: Int64? {
        guard let bestLapMs, lapStartDate != nil else { return nil }
        return currentLapMs - bestLapMs
    }

    init() {
        webSocket.onSample = { [weak self] sample in
            Task { @MainActor in
                guard let self else { return }
                // OBDLink接続中は車両値の主経路をOBD側にし、
                // WebSocket側の値で上書きしない（ステアリング/G等は残す）
                var merged = sample
                if self.obdLink.isConnected {
                    merged.rpm = self.sample.rpm
                    merged.acceleratorPercent = self.sample.acceleratorPercent
                    merged.brakePressureBar = self.sample.brakePressureBar
                    merged.brakePercent = self.sample.brakePercent
                    merged.speedKmh = self.sample.speedKmh
                    merged.coolantC = self.sample.coolantC
                    merged.oilC = self.sample.oilC
                }
                self.handle(sample: merged)
            }
        }
        webSocket.onStateChange = { [weak self] connected in
            Task { @MainActor in self?.nbtConnected = connected }
        }
        polling.onBrakePressure = { [weak self] _, bar in
            Task { @MainActor in
                // OBDLink接続中はそちらのブレーキ圧を優先（排他）
                guard let self, !self.obdLink.isConnected else { return }
                var merged = self.sample
                merged.brakePressureBar = bar
                // パーセント表示は全力実測 raw=112 を100%とした目安 (2026-12-29停車実測)
                merged.brakePercent = min(max(bar / 112 * 100, 0), 100)
                merged.timestampMs = Int64(Date().timeIntervalSince1970 * 1000)
                self.handle(sample: merged)
            }
        }
        polling.onBrakeInvalid = { [weak self] in
            Task { @MainActor in
                self?.sample.brakePressureBar = nil
                self?.sample.brakePercent = nil
            }
        }
        polling.onStateChange = { [weak self] connected in
            Task { @MainActor in
                guard let self, self.pollingEnabled else { return }
                self.nbtConnected = connected
            }
        }
        locationManager.onLocation = { [weak self] location in
            Task { @MainActor in self?.handle(location: location) }
        }
        goPro.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        obdLink.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        obdLink.onValues = { [weak self] values in
            Task { @MainActor in
                guard let self else { return }
                var merged = self.sample
                merged.rpm = values.rpm
                merged.acceleratorPercent = values.acceleratorPercent
                merged.brakePressureBar = values.brakePressureBar
                // パーセント表示は全力実測 raw=112 を100%とした目安
                merged.brakePercent = values.brakePressureBar.map {
                    min(max($0 / 112 * 100, 0), 100)
                }
                merged.speedKmh = values.speedKmh
                merged.coolantC = values.coolantC
                merged.oilC = values.oilC
                merged.timestampMs = Int64(Date().timeIntervalSince1970 * 1000)
                self.handle(sample: merged)
            }
        }
    }

    func startServices() {
        refreshSavedCSVs()
        locationManager.start()
        webSocket.connect(urlString: serverURL)
        goPro.startScan()
    }

    func reconnectNBT() { webSocket.connect(urlString: serverURL) }

    func connectOBD(_ adapter: OBDLinkClient.Adapter) {
        obdLink.connect(adapter)
    }

    func disconnectOBD() {
        obdLink.disconnect()
    }

    func setPolling(enabled: Bool) {
        pollingEnabled = enabled
        if enabled {
            polling.start(host: "192.168.105.1",
                          user: remoteUser, password: remotePassword)
            statusText = "ブレーキ圧polling中"
        } else {
            polling.stop()
            sample.brakePressureBar = nil
            statusText = "待機中"
        }
    }

    func refreshSavedCSVs() {
        let documents = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
        let files = (try? FileManager.default.contentsOfDirectory(
            at: documents,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
        savedCSVURLs = files
            .filter { $0.pathExtension.lowercased() == "csv" }
            .sorted {
                let lhs = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                let rhs = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                return lhs > rhs
            }
    }

    func toggleArm() {
        isArmed.toggle()
        statusText = isArmed ? "ピットアウト待ち" : "待機中"
    }

    func startRecording(auto: Bool = false) {
        guard !isRecording else { return }
        isRecording = true
        isArmed = false
        laps.removeAll()
        currentSectorTimes.removeAll()
        currentSector = 1
        lapStartDate = nil
        sectorStartDate = nil
        recordingStartDate = Date()
        slowSince = nil
        csvWriter = try? CSVStreamWriter(circuitName: circuit?.name ?? "unknown")
        goPro.startRecording()
        statusText = csvWriter == nil ? "CSVファイル作成失敗"
            : (auto ? "自動記録中" : "記録中")
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.lapStartDate else { return }
                self.currentLapMs = Int64(Date().timeIntervalSince(start) * 1000)
            }
        }
    }

    func stopRecording(auto: Bool = false) {
        guard isRecording else { return }
        isRecording = false
        timer?.invalidate()
        goPro.stopRecording()
        csvWriter?.close()
        lastCSVURL = csvWriter?.url
        csvWriter = nil
        refreshSavedCSVs()
        statusText = auto ? "自動終了・CSV保存済み" : "CSV保存済み"
    }

    private func handle(sample: VehicleSample) {
        self.sample = sample
        checkAutoStartStop(speedKmh: sample.speedKmh)
        guard isRecording else { return }
        let location = locationManager.location
        csvWriter?.append(LogRow(
            timestampMs: sample.timestampMs ?? Int64(Date().timeIntervalSince1970 * 1000),
            lapNumber: laps.count + 1,
            lapTimeMs: currentLapMs,
            sectorNumber: currentSector,
            sample: sample,
            latitude: location?.coordinate.latitude,
            longitude: location?.coordinate.longitude,
            gpsSpeedKmh: location.map { max($0.speed, 0) * 3.6 },
            gpsAccuracyM: location?.horizontalAccuracy
        ))
    }

    private func handle(location: CLLocation) {
        if circuit == nil || !isRecording {
            if let detected = Circuits.nearest(to: location) {
                circuit = detected
            }
        }
        checkAutoStartStop(speedKmh: max(location.speed, 0) * 3.6)
        defer { previousLocation = location }
        guard isRecording, let circuit, let previous = previousLocation else { return }

        if crossed(from: previous, to: location,
                   lineA: circuit.startFinishA, lineB: circuit.startFinishB) {
            registerLineCrossing(at: location)
            return
        }
        for (index, line) in circuit.sectorLines.enumerated()
        where currentSector == index + 1 {
            if crossed(from: previous, to: location, lineA: line.0, lineB: line.1) {
                registerSectorCrossing(at: location)
            }
        }
    }

    private func registerLineCrossing(at location: CLLocation) {
        let now = location.timestamp
        if let lapStartDate {
            if let sectorStartDate {
                currentSectorTimes.append(Int64(now.timeIntervalSince(sectorStartDate) * 1000))
            }
            laps.append(LapRecord(
                number: laps.count + 1,
                timeMs: Int64(now.timeIntervalSince(lapStartDate) * 1000),
                sectorTimesMs: currentSectorTimes
            ))
        }
        lapStartDate = now
        sectorStartDate = now
        currentSectorTimes = []
        currentSector = 1
        currentLapMs = 0
    }

    private func registerSectorCrossing(at location: CLLocation) {
        guard let sectorStartDate else { return }
        currentSectorTimes.append(
            Int64(location.timestamp.timeIntervalSince(sectorStartDate) * 1000))
        self.sectorStartDate = location.timestamp
        currentSector += 1
    }

    private func checkAutoStartStop(speedKmh: Double?) {
        guard let speedKmh else { return }
        let now = Date()
        if isArmed && !isRecording {
            if speedKmh > 40 {
                if fastSince == nil { fastSince = now }
                if let fastSince, now.timeIntervalSince(fastSince) >= 3 {
                    startRecording(auto: true)
                }
            } else {
                fastSince = nil
            }
        }
        if isRecording, let recordingStartDate,
           now.timeIntervalSince(recordingStartDate) > 60 {
            if speedKmh < 5 {
                if slowSince == nil { slowSince = now }
                if let slowSince, now.timeIntervalSince(slowSince) >= 20 {
                    stopRecording(auto: true)
                }
            } else {
                slowSince = nil
            }
        }
    }

    /// 移動区間とライン区間の交差判定（平面近似）
    private func crossed(from: CLLocation, to: CLLocation,
                         lineA: GeoPoint, lineB: GeoPoint) -> Bool {
        func orientation(_ p: (Double, Double), _ q: (Double, Double),
                         _ r: (Double, Double)) -> Double {
            (q.0 - p.0) * (r.1 - p.1) - (q.1 - p.1) * (r.0 - p.0)
        }
        let p1 = (from.coordinate.longitude, from.coordinate.latitude)
        let p2 = (to.coordinate.longitude, to.coordinate.latitude)
        let p3 = (lineA.longitude, lineA.latitude)
        let p4 = (lineB.longitude, lineB.latitude)
        let d1 = orientation(p3, p4, p1)
        let d2 = orientation(p3, p4, p2)
        let d3 = orientation(p1, p2, p3)
        let d4 = orientation(p1, p2, p4)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0))
            && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}
