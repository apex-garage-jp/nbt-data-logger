import Foundation

/// OBDアダプタ（OBDLink MX+ / Veepeak OBDCheck BLE+）読み取り専用クライアント。
/// どちらも実機未検証。トランスポートは OBDTransports.swift 参照。
///
/// ヘッダ方針: 標準PID（010C等）は機能アドレス 7DF、ブレーキ圧
/// （DME宛て 22 58 B7）は物理アドレス 7E0。2027-01-02実機（Veepeak）で
/// 初期化は通るのに7E0宛て標準PIDが全て無応答だったため切替方式に変更。
/// 受信フィルタは ATCRA7E8（DMEの返信アドレス）固定で、7DF宛てでも
/// DMEの返信だけを受ける。ヘッダ切替は必要なときだけ行う。
///
/// 書き込み系コマンド（排気バルブ制御等）は実装しない。読み取りのみ。
final class OBDLinkClient: NSObject, ObservableObject {
    @Published var isConnected = false
    /// 接続試行中または接続中
    @Published var isActive = false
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

    private var transport: OBDTransport?
    private var pollingTask: Task<Void, Never>?
    private var sessionStarted = false
    private var currentHeader = "7DF"

    // 応答待ち（MainActor上でのみ触る）
    private var receiveBuffer = ""
    private var pendingID = 0
    private var pending: (id: Int, continuation: CheckedContinuation<String?, Never>)?

    // 項目ごとの最終値と取得時刻（鮮度管理）
    private var lastValues: [String: (value: Double, at: Date)] = [:]

    enum Adapter {
        case mxPlus
        case veepeakBLE
    }

    @MainActor
    func connect(_ adapter: Adapter) {
        guard transport == nil else { return }
        let transport: OBDTransport = adapter == .mxPlus ? MXTransport() : BLETransport()
        self.transport = transport
        isActive = true
        sessionStarted = false
        transport.onReceive = { [weak self] text in
            Task { @MainActor in self?.handleReceived(text) }
        }
        transport.onState = { [weak self] status, ready in
            Task { @MainActor in
                guard let self, self.transport != nil else { return }
                self.statusText = status
                if ready, !self.sessionStarted {
                    self.sessionStarted = true
                    self.pollingTask = Task { @MainActor [weak self] in
                        await self?.runSession()
                    }
                } else if !ready, self.sessionStarted {
                    // 通信中の切断
                    self.disconnect()
                    self.statusText = status
                }
            }
        }
        if !transport.start() {
            // 理由はonStateで通知済み。状態表示を残して後始末だけする
            let status = statusText
            disconnect()
            statusText = status
        }
    }

    @MainActor
    func disconnect() {
        pollingTask?.cancel()
        pollingTask = nil
        resumePending(with: nil)
        transport?.close()
        transport = nil
        sessionStarted = false
        isConnected = false
        isActive = false
        statusText = "未接続"
        lastValues.removeAll()
        receiveBuffer = ""
        onValues?(Values())
    }

    // MARK: - 初期化とポーリング

    @MainActor
    private func runSession() async {
        // ATZはリセットで時間がかかるため長めのタイムアウト
        guard await sendCommand("ATZ", timeout: 5) != nil else {
            let status = "ATZに応答なし"
            disconnect()
            statusText = status
            return
        }
        for command in ["ATE0", "ATL0", "ATS0", "ATH0", "ATSP6",
                        "ATSH7DF", "ATCRA7E8"] {
            if await sendCommand(command, timeout: 2) == nil {
                let status = "\(command)に応答なし"
                disconnect()
                statusText = status
                return
            }
        }
        currentHeader = "7DF"
        isConnected = true
        statusText = "接続済み"

        var cycle = 0
        while !Task.isCancelled, transport != nil {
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
            // 物理アドレス7E0宛てが必要なためヘッダを切り替えて問い合わせ、
            // 終わったら標準PID用の7DFに戻す。
            await setHeader("7E0")
            if let brake = await query("2258B7", prefix: "6258B7", bytes: 1) {
                store("brake", Double(brake[0]))
            }
            await setHeader("7DF")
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

    @MainActor
    private func setHeader(_ header: String) async {
        guard header != currentHeader else { return }
        if await sendCommand("ATSH\(header)", timeout: 2) != nil {
            currentHeader = header
        }
    }

    // MARK: - コマンド送受信

    @MainActor
    private func handleReceived(_ text: String) {
        receiveBuffer += text
        if let prompt = receiveBuffer.firstIndex(of: ">") {
            let response = String(receiveBuffer[..<prompt])
            receiveBuffer = String(receiveBuffer[receiveBuffer.index(after: prompt)...])
            resumePending(with: response)
        }
    }

    /// コマンドを送り、プロンプト '>' までの応答を返す。タイムアウトはnil。
    @MainActor
    private func sendCommand(_ command: String, timeout: TimeInterval) async -> String? {
        guard let transport, transport.write(Data((command + "\r").utf8)) else {
            return nil
        }
        pendingID += 1
        let id = pendingID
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
        let cleaned = response.uppercased().filter { $0.isHexDigit }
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
