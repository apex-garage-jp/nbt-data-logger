import SwiftUI
import AudioToolbox

struct ContentView: View {
    @StateObject private var viewModel = LoggerViewModel()
    @State private var showingCSVPicker = false
    @State private var shareURL: URL?
    @State private var pendingShareURL: URL?
    @State private var lastRpm: Double = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    statusSection
                    lapSection
                    vehicleSection
                    controlSection
                    lapListSection
                }
                .padding()
            }
            .navigationTitle("NBT Data Logger")
            .onAppear { viewModel.startServices() }
            .sheet(isPresented: $showingCSVPicker, onDismiss: {
                shareURL = pendingShareURL
                pendingShareURL = nil
            }) {
                CSVPickerView(urls: viewModel.savedCSVURLs) { url in
                    pendingShareURL = url
                    showingCSVPicker = false
                }
            }
            .sheet(item: $shareURL) { url in
                ShareSheet(items: [url])
            }
        }
        .overlay { shiftFlashOverlay }
        .onChange(of: viewModel.sample.rpm) { newValue in
            let rpm = newValue ?? 0
            // 6,200rpm到達で短い音、6,500rpm到達で強い音＋振動
            if lastRpm < 6200 && rpm >= 6200 && rpm < 6500 {
                AudioServicesPlaySystemSound(1057)
            }
            if lastRpm < 6500 && rpm >= 6500 {
                AudioServicesPlayAlertSound(1005)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
            lastRpm = rpm
        }
    }

    // シフトアップ目安: 6,000rpmで黄色、6,200rpmで橙、6,500rpm以上で赤く点滅
    private var shiftFlashOverlay: some View {
        let rpm = viewModel.sample.rpm ?? 0
        return TimelineView(.periodic(from: .now, by: 0.12)) { context in
            let phase = Int(context.date.timeIntervalSince1970 / 0.12) % 2 == 0
            ZStack {
                if rpm >= 6500 {
                    Color.red.opacity(phase ? 0.55 : 0.05)
                    Text("SHIFT")
                        .font(.system(size: 72, weight: .black))
                        .foregroundStyle(.white)
                        .opacity(phase ? 1 : 0.2)
                } else if rpm >= 6200 {
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(Color.orange, lineWidth: phase ? 28 : 8)
                        .padding(6)
                } else if rpm >= 6000 {
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(Color.yellow, lineWidth: 14)
                        .padding(6)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(viewModel.circuit?.name ?? "サーキット未検出")
                .font(.title2.bold())
            Text(viewModel.statusText)
            HStack {
                Label(viewModel.nbtConnected ? "NBT接続" : "NBT未接続",
                      systemImage: viewModel.nbtConnected ? "wifi" : "wifi.slash")
                Label("GoPro: \(viewModel.goPro.statusText)",
                      systemImage: "camera")
            }
            .font(.caption)
            HStack {
                Label("OBD: \(viewModel.obdLink.statusText)",
                      systemImage: "car")
                    .font(.caption)
                Spacer()
                if viewModel.obdLink.isActive {
                    Button("切断") { viewModel.disconnectOBD() }
                        .buttonStyle(.bordered)
                } else {
                    Button("MX+") { viewModel.connectOBD(.mxPlus) }
                        .buttonStyle(.bordered)
                    Button("Veepeak") { viewModel.connectOBD(.veepeakBLE) }
                        .buttonStyle(.bordered)
                }
            }
            HStack {
                TextField("WebSocket URL", text: $viewModel.serverURL)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Button("再接続") { viewModel.reconnectNBT() }
            }
            HStack {
                TextField("remote user", text: $viewModel.remoteUser)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                SecureField("remote password", text: $viewModel.remotePassword)
                    .textFieldStyle(.roundedBorder)
            }
            Toggle("ブレーキ圧polling（暫定実験）", isOn: Binding(
                get: { viewModel.pollingEnabled },
                set: { viewModel.setPolling(enabled: $0) }))
            Picker("サーキット", selection: $viewModel.circuit) {
                Text("自動").tag(Circuit?.none)
                ForEach(Circuits.all) { circuit in
                    Text(circuit.name).tag(Circuit?.some(circuit))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lapSection: some View {
        VStack(spacing: 4) {
            Text(format(ms: viewModel.currentLapMs))
                .font(.system(size: 48, weight: .bold, design: .monospaced))
            HStack(spacing: 16) {
                Text("BEST \(format(ms: viewModel.bestLapMs))")
                Text("THEO \(format(ms: viewModel.theoreticalBestMs))")
                if let delta = viewModel.deltaToBestMs {
                    Text(String(format: "Δ %+.2f", Double(delta) / 1000))
                        .foregroundStyle(delta <= 0 ? .green : .red)
                }
            }
            .font(.headline.monospacedDigit())
        }
    }

    private var vehicleSection: some View {
        let s = viewModel.sample
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                   GridItem(.flexible())], spacing: 12) {
            gauge("回転数", s.rpm, "rpm", digits: 0)
            gauge("速度", s.speedKmh, "km/h", digits: 0)
            gauge("アクセル", s.acceleratorPercent, "%", digits: 0)
            gauge("ブレーキ圧", s.brakePressureBar, "bar", digits: 1)
            gauge("ブレーキ", s.brakePercent, "%", digits: 0)
            gauge("ステアリング", s.steeringAngleDeg, "°", digits: 0)
            gauge("横G", s.lateralG, "G", digits: 2)
            gauge("前後G", s.longitudinalG, "G", digits: 2)
            gauge("トルク", s.torqueNm, "Nm", digits: 0)
            gauge("水温", s.coolantC, "°C", digits: 0)
            gauge("油温", s.oilC, "°C", digits: 0)
            gauge("ブースト", s.boostBar, "bar", digits: 2)
        }
    }

    private func gauge(_ title: String, _ value: Double?,
                       _ unit: String, digits: Int) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.map { String(format: "%.\(digits)f", $0) } ?? "--")
                .font(.title3.bold().monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10))
    }

    private var controlSection: some View {
        VStack(spacing: 10) {
            Button(viewModel.isArmed ? "自動開始を解除" : "ピットアウト自動開始を待つ") {
                viewModel.toggleArm()
            }
            .buttonStyle(.bordered)

            Button(viewModel.isRecording ? "記録停止" : "記録開始") {
                if viewModel.isRecording {
                    viewModel.stopRecording()
                } else {
                    viewModel.startRecording()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(viewModel.isRecording ? .red : .green)

            Button("CSVを共有") {
                viewModel.refreshSavedCSVs()
                showingCSVPicker = true
            }
            .buttonStyle(.bordered)
        }
    }

    private var lapListSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ラップ").font(.headline)
            ForEach(viewModel.laps) { lap in
                HStack {
                    Text("\(lap.number)")
                    Spacer()
                    Text(format(ms: lap.timeMs)).monospacedDigit()
                    Text(lap.sectorTimesMs.map { format(ms: $0) }.joined(separator: " / "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func format(ms: Int64?) -> String {
        guard let ms else { return "--:--.---" }
        let minutes = ms / 60000
        let seconds = (ms % 60000) / 1000
        let millis = ms % 1000
        return String(format: "%d:%02d.%03d", minutes, seconds, millis)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension URL: Identifiable {
    public var id: String { absoluteString }
}

struct CSVPickerView: View {
    var urls: [URL]
    var onSelect: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if urls.isEmpty {
                    Text("保存済みCSVがありません")
                        .foregroundStyle(.secondary)
                } else {
                    List(urls, id: \.absoluteString) { url in
                        Button {
                            onSelect(url)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.lastPathComponent)
                                    .foregroundStyle(.primary)
                                if let date = modificationDate(of: url) {
                                    Text(date, style: .date)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(date, style: .time)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("共有するCSVを選択")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate
    }
}
