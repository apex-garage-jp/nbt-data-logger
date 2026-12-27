import Foundation
import CoreBluetooth

/// GoPro HERO8 Bluetooth LE 制御（未検証）。
/// サービス 0xFEA6、コマンド特性 B5F90072-AA8D-11E3-9046-0002A5D5C51B。
/// 録画開始: 03 01 01 01 / 停止: 03 01 01 00（停止側は推定）。
final class GoProBLEManager: NSObject, ObservableObject {
    @Published var isConnected = false
    @Published var statusText = "未接続"

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var commandCharacteristic: CBCharacteristic?

    private let serviceUUID = CBUUID(string: "FEA6")
    private let commandUUID = CBUUID(string: "B5F90072-AA8D-11E3-9046-0002A5D5C51B")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func startScan() {
        guard central.state == .poweredOn else {
            statusText = "Bluetoothオフ"
            return
        }
        statusText = "検索中"
        central.scanForPeripherals(withServices: [serviceUUID], options: nil)
    }

    func startRecording() { send(Data([0x03, 0x01, 0x01, 0x01])) }
    func stopRecording() { send(Data([0x03, 0x01, 0x01, 0x00])) }

    private func send(_ data: Data) {
        guard let peripheral, let characteristic = commandCharacteristic else {
            statusText = "GoPro未接続"
            return
        }
        peripheral.writeValue(data, for: characteristic, type: .withResponse)
    }
}

extension GoProBLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { startScan() }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        self.peripheral = peripheral
        peripheral.delegate = self
        central.stopScan()
        central.connect(peripheral, options: nil)
        statusText = "接続中: \(peripheral.name ?? "GoPro")"
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        isConnected = false
        commandCharacteristic = nil
        statusText = "切断"
    }
}

extension GoProBLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics([commandUUID], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        for characteristic in service.characteristics ?? []
        where characteristic.uuid == commandUUID {
            commandCharacteristic = characteristic
            isConnected = true
            statusText = "接続済み"
        }
    }
}
