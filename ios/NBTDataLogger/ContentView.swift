import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = LoggerViewModel()
    @State private var showingShare = false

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
            .sheet(isPresented: $showingShare) {
                if let url = viewModel.lastCSVURL {
                    ShareSheet(items: [url])
                }
            }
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
                TextField("WebSocket URL", text: $viewModel.serverURL)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled()
                Button("再接続") { viewModel.reconnectNBT() }
            }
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

            if viewModel.lastCSVURL != nil {
                Button("CSVを共有") { showingShare = true }
                    .buttonStyle(.bordered)
            }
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
