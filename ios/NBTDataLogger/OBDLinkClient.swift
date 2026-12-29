import Foundation
import ExternalAccessory

/// OBDLink MX+ 接続（読み取り専用、実機未検証）。
///
/// MX+はBluetooth Classic (SPP) でBLEではない。iOSではExternalAccessory
/// フレームワーク経由で、プロトコル文字列は "com.obdlink"。
/// MFi Product Plan登録は本来App Store審査用の手続きで、個人サイドロード
/// （無料署名）で実際にセッションが開けるかは実機テストで確認する前提。
/// 開けない場合はこの機能は使えず、NBT polling経路に戻る。
///
/// ヘッダ方針: 標準PID（010C等）もブレーキ圧（DME宛て 22 58 B7）も
/// すべてDME物理アドレス 7E0 宛てに統一する。機能アドレス 7DF と
/// 7E0 を毎回切り替えるとATコマンド2往復分の遅延が毎サイクル乗るため。
/// 受信フィルタは ATCRA7E8（DMEの返信アドレス）固定。
/// 標準PIDをDMEが7E0宛てで答えるかは実機未検証（答えなければ
/// 7DF/7E0切替方式への変更が必要）。
///
/// 書き込み系コマンド（排気バルブ制御等）は実装しない。読み取りのみ。
final class OBDLinkClient: NSObject, ObservableObject {
    @Published var isConnected = false
    @Published var statusText = "未接続"

    /// 1サイクル分の値。鮮度切れ（2秒以上更新なし）の項目はnilで送る。
    struct Values {
        var rpm: Double?
        var acceleratorPercent: Double?
        var brakePressureBar: Double?
        var speedKmh: Double?
        var coolantC: Double?
        var oilC: Double?
    }
    var onValues: ((Values) -> Void)?

    private let protocolName = "com.obdlink"
    private var session: EASession?
    private var inputStream: InputStream?
    private var outputStream: OutputStream?
    private var pollingTask: Task<Void, Never>?

    // 応答待ち（MainActor上でのみ触る）
    private var receiveBuffer = ""
    private var pendingID = 0
    private var pending: (id: Int, continuation: CheckedContinuation<String?, Never>)?

    // 項目ごとの最終値と取得時刻（鮮度管理）
    private var lastValues: [String: (value: Double, at: Date)] = [:]

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessoryDidDisconnect(_:)),
            name: .EAAccessoryDidDisconnect, object: nil)
        EAAccessoryManager.shared().registerForLocalNotifications()
    }

    // MARK: - 接続 / 切断

    @MainActor
    func connect() {
        guard session == nil else { return }
        let accessories = EAAccessoryManager.shared().connectedAccessories
        guard let accessory = accessories.first(where: {
            $0.protocolStrings.contains(protocolName)
        }) else {
            statusText = "MX+が見つからない（iPhoneのBluetooth設定でペアリング済みか確認）"
            return
        }
        guard let session = EASession(accessory: accessory,
                                      forProtocol: protocolName),
              let input = session.inputStream,
              let output = session.outputStream else {
            statusText = "セッションを開けない（サイドロードでは不可の可能性）"
            return
        }
        self.session = session
        inputStream = input
        outputStream = output
        for stream in [input as Stream, output as Stream] {
            stream.delegate = self
            stream.schedule(in: .main, forMode: .default)
            stream.open()
        }
        statusText = "接続中: \(accessory.name)"
        pollingTask = Task { @MainActor [weak self] in
            await self?.runSession()
        }
    }

    @MainActor
    func disconnect() {
        pollingTask?.cancel()
        pollingTask = nil
        resumePending(with: nil)
        inputStream?.close()
        outputStream?.close()
        inputStream = nil
        outputStream = nil
        session = nil
        isConnected = false
        statusText = "未接続"
        lastValues.removeAll()
        onValues?(Values())
    }

    @objc private func accessoryDidDisconnect(_ notification: Notification) {
        Task { @MainActor [weak self] in
            guard let self, self.session != nil else { return }
            self.disconnect()
            self.statusText = "切断された"
        }
    }

    // MARK: - 初期化とポーリング

    @MainActor
    private func runSession() async {
        // ATZはリセットで時間がかかるため長めのタイムアウト
        guard await sendCommand("ATZ", timeout: 5) != nil else {
            statusText = "ATZに応答なし"
            disconnect()
            return
        }
        for command in ["ATE0", "ATL0", "ATS0", "ATH0", "ATSP6",
                        "ATSH7E0", "ATCRA7E8"] {
            if await sendCommand(command, timeout: 2) == nil {
                statusText = "\(command)に応答なし"
                disconnect()
                return
            }
        }
        isConnected = true
        statusText = "接続済み"

        var cycle = 0
        while !Task.isCancelled, session != nil {
            cycle += 1
            // 高速項目: 回転数・アクセル・ブレーキ圧は毎サイクル
            if let rpm = await query("010C", prefix: "410C", bytes: 2) {
                store("rpm", (Double(rpm[0]) * 256 + Double(rpm[1])) / 4)
            }
            // 0111はスロットル開度。ペダル開度(0149)ではない点に注意
            if let accel = await query("0111", prefix: "4111", bytes: 1) {
                store("accelerator", Double(accel[0]) * 100 / 255)
            }
            // ブレーキ圧: DME 22 58 B7、raw 0/37/112（離す/軽く/全力、
            // 2026-12-29 NBT経由で実測）。raw=barは仮説で未確定。
            // OBD経由で同じ値が返るかは実機未検証。
            if let brake = await query("2258B7", prefix: "6258B7", bytes: 1) {
                store("brake", Double(brake[0]))
            }
            if cycle % 2 == 0, let speed = await query("010D", prefix: "410D", bytes: 1) {
                store("speed", Double(speed[0]))
            }
            if cycle % 20 == 0 {
                if let coolant = await query("0105", prefix: "4105", bytes: 1) {
                    store("coolant", Double(coolant[0]) - 40)
                }
                // 油温015Cは対応可否不明。NO DATAなら欠測のまま
                if let oil = await query("015C", prefix: "415C", bytes: 1) {
                    store("oil", Double(oil[0]) - 40)
                }
            }
            emitValues()
        }
    }

    @MainActor
    private func store(_ key: String, _ value: Double) {
        lastValues[key] = (value, Date())
    }

    @MainActor
    private func emitValues() {
        func fresh(_ key: String) -> Double? {
            guard let entry = lastValues[key],
                  Date().timeIntervalSince(entry.at) < 2 else { return nil }
            return entry.value
        }
        onValues?(Values(rpm: fresh("rpm"),
                         acceleratorPercent: fresh("accelerator"),
                         brakePressureBar: fresh("brake"),
                         speedKmh: fresh("speed"),
                         coolantC: fresh("coolant"),
                         oilC: fresh("oil")))
    }

    // MARK: - コマンド送受信

    /// コマンドを送り、プロンプト '>' までの応答を返す。タイムアウトはnil。
    @MainActor
    private func sendCommand(_ command: String, timeout: TimeInterval) async -> String? {
        guard let outputStream else { return nil }
        pendingID += 1
        let id = pendingID
        let data = Data((command + "\r").utf8)
        let written = data.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return 0 }
            return outputStream.write(base.assumingMemoryBound(to: UInt8.self),
                                      maxLength: data.count)
        }
        guard written == data.count else { return nil }
        return await withCheckedContinuation { continuation in
            pending = (id, continuation)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                guard let self, self.pending?.id == id else { return }
                self.resumePending(with: nil)
            }
        }
    }

    @MainActor
    private func resumePending(with response: String?) {
        guard let pending else { return }
        self.pending = nil
        pending.continuation.resume(returning: response)
    }

    /// PIDを問い合わせ、応答ペイロードのバイト列を返す。NO DATA等はnil。
    @MainActor
    private func query(_ command: String, prefix: String, bytes: Int) async -> [UInt8]? {
        guard let response = await sendCommand(command, timeout: 1) else { return nil }
        // ATS0で空白なし、ATL0で改行なし想定だが、念のため除去して探す
        let cleaned = response.uppercased()
            .filter { $0.isHexDigit }
        guard let range = cleaned.range(of: prefix) else { return nil }
        let payload = cleaned[range.upperBound...]
        guard payload.count >= bytes * 2 else { return nil }
        var result: [UInt8] = []
        var index = payload.startIndex
        for _ in 0..<bytes {
            let next = payload.index(index, offsetBy: 2)
            guard let byte = UInt8(payload[index..<next], radix: 16) else { return nil }
            result.append(byte)
            index = next
        }
        return result
    }
}

extension OBDLinkClient: StreamDelegate {
    func stream(_ aStream: Stream, handle eventCode: Stream.Event) {
        guard aStream === inputStream else {
            if eventCode.contains(.errorOccurred) || eventCode.contains(.endEncountered) {
                Task { @MainActor [weak self] in self?.disconnect() }
            }
            return
        }
        switch eventCode {
        case .hasBytesAvailable:
            guard let inputStream else { return }
            var buffer = [UInt8](repeating: 0, count: 1024)
            let count = inputStream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return }
            let text = String(decoding: buffer[..<count], as: UTF8.self)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.receiveBuffer += text
                if let prompt = self.receiveBuffer.firstIndex(of: ">") {
                    let response = String(self.receiveBuffer[..<prompt])
                    self.receiveBuffer = String(
                        self.receiveBuffer[self.receiveBuffer.index(after: prompt)...])
                    self.resumePending(with: response)
                }
            }
        case .errorOccurred, .endEncountered:
            Task { @MainActor [weak self] in self?.disconnect() }
        default:
            break
        }
    }
}
