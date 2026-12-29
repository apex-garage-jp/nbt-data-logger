import Foundation

/// 暫定実験用: nbt_remote の file download で TuningHealth reader の
/// RAM S3 レコード (/fs/ram3/tuning-health-did) を polling する。
/// S3 形式: "S3 <refused_mask> <time_ms0> <raw0> <time_ms1> <raw1> ...\n"
/// (platform/sport-reader/records.hpp Samples::format)
/// raw は符号なし表現。signed 変換はここで行う。
struct S3Record {
    var refusedMask: UInt32
    /// channel index -> (NBT monotonic ms, raw unsigned)
    var entries: [(timeMs: Int64, raw: UInt32)]

    static func parse(_ text: String) -> S3Record? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
        guard parts.count >= 2, parts[0] == "S3",
              let refused = UInt32(parts[1]) else { return nil }
        let rest = Array(parts.dropFirst(2))
        guard rest.count % 2 == 0 else { return nil }
        var entries: [(timeMs: Int64, raw: UInt32)] = []
        for i in stride(from: 0, to: rest.count, by: 2) {
            guard let t = Int64(rest[i]), let raw = UInt32(rest[i + 1]) else {
                return nil
            }
            entries.append((timeMs: t, raw: raw))
        }
        return S3Record(refusedMask: refused, entries: entries)
    }

    /// DME 12 58B7 (1byte) の raw をそのまま bar とみなす。拒否・欠測 (timeMs == 0) は nil。
    /// 2026-12-29 停車実測: 離す raw=0 / 軽く raw=37 / 全力 raw=112。
    /// DSC 29 DBE5 は bad-reply で読めなかった。raw=bar (全力112bar) は仮説で未確定。
    func brakePressureBar(channelIndex: Int) -> (nbtTimeMs: Int64, bar: Double)? {
        guard channelIndex >= 0, channelIndex < entries.count else { return nil }
        if refusedMask & (UInt32(1) << UInt32(channelIndex)) != 0 { return nil }
        let entry = entries[channelIndex]
        guard entry.timeMs > 0 else { return nil }
        return (nbtTimeMs: entry.timeMs, bar: Double(entry.raw))
    }
}

final class NBTRemotePollingClient {
    /// 新しいブレーキ圧 sample (NBT monotonic ms, bar)。重複 timeMs は通知しない。
    var onBrakePressure: ((Int64, Double) -> Void)?
    /// 拒否・欠測・通信失敗で値が無効になったとき
    var onBrakeInvalid: (() -> Void)?
    var onStateChange: ((Bool) -> Void)?

    /// channels ファイルで DME 12 58B7 を置いた枠 (index 2)
    var channelIndex = 2
    private var timer: Timer?
    private var lastNbtTimeMs: Int64 = 0
    private var lastSeenAt: Date?
    private var inFlight = false

    func start(host: String, user: String, password: String) {
        stop()
        lastNbtTimeMs = 0
        lastSeenAt = nil
        // reader は最速でも 250ms 間隔。poll は 250ms、重複は timeMs で捨てる。
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.poll(host: host, user: user, password: password)
        }
        poll(host: host, user: user, password: password)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func poll(host: String, user: String, password: String) {
        guard !inFlight else { return }
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = 8000
        components.path = "/download"
        components.queryItems = [
            URLQueryItem(name: "path", value: "/fs/ram3/tuning-health-did")
        ]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        let credential = Data("\(user):\(password)".utf8).base64EncodedString()
        request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        inFlight = true
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            self.inFlight = false
            let ok = (response as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { self.onStateChange?(ok) }
            guard ok, let data,
                  let text = String(data: data, encoding: .utf8),
                  let record = S3Record.parse(text) else {
                DispatchQueue.main.async { self.onBrakeInvalid?() }
                return
            }
            guard let brake = record.brakePressureBar(channelIndex: self.channelIndex) else {
                DispatchQueue.main.async { self.onBrakeInvalid?() }
                return
            }
            if brake.nbtTimeMs != self.lastNbtTimeMs {
                self.lastNbtTimeMs = brake.nbtTimeMs
                self.lastSeenAt = Date()
                DispatchQueue.main.async {
                    self.onBrakePressure?(brake.nbtTimeMs, brake.bar)
                }
            } else if let seen = self.lastSeenAt,
                      Date().timeIntervalSince(seen) > 2 {
                // 値が 2 秒以上更新されない = reader 停止・ページ非フォーカス等
                DispatchQueue.main.async { self.onBrakeInvalid?() }
            }
        }.resume()
    }
}
