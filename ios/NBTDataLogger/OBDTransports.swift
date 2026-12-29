import Foundation
import ExternalAccessory
import CoreBluetooth

/// OBDアダプタへのトランスポート抽象。ATコマンド層（OBDLinkClient）は
/// 共通で、ここだけ差し替える。
/// - MXTransport: OBDLink MX+（Bluetooth Classic、ExternalAccessory）
/// - BLETransport: Veepeak OBDCheck BLE+ 等（BLE GATTシリアル）
protocol OBDTransport: AnyObject {
    /// 受信文字列（断片でよい。プロンプト判定はクライアント側）
    var onReceive: ((String) -> Void)? { get set }
    /// 状態通知。(表示文言, 通信可能になったか)
    var onState: ((String, Bool) -> Void)? { get set }
    /// 接続開始。相手が見つからなければfalse（その場合onStateで理由通知）
    func start() -> Bool
    func write(_ data: Data) -> Bool
    func close()
}

// MARK: - OBDLink MX+（ExternalAccessory）

/// MX+はBluetooth Classic (SPP) でBLEではない。iOSではExternalAccessory
/// 経由、プロトコル文字列は "com.obdlink"。
/// MFi Product Plan登録は本来App Store審査用の手続きで、個人サイドロード
/// （無料署名）で実際にセッションが開けるかは実機未検証。
final class MXTransport: NSObject, OBDTransport {
    var onReceive: ((String) -> Void)?
    var onState: ((String, Bool) -> Void)?

    private let protocolName = "com.obdlink"
    private var session: EASession?
    private var inputStream: InputStream?
    private var outputStream: OutputStream?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(accessoryDidDisconnect(_:)),
            name: .EAAccessoryDidDisconnect, object: nil)
        EAAccessoryManager.shared().registerForLocalNotifications()
    }

    func start() -> Bool {
        let accessories = EAAccessoryManager.shared().connectedAccessories
        guard let accessory = accessories.first(where: {
            $0.protocolStrings.contains(protocolName)
        }) else {
            onState?("MX+が見つからない（iPhoneのBluetooth設定でペアリング済みか確認）", false)
            return false
        }
        guard let session = EASession(accessory: accessory,
                                      forProtocol: protocolName),
              let input = session.inputStream,
              let output = session.outputStream else {
            onState?("セッションを開けない（サイドロードでは不可の可能性）", false)
            return false
        }
        self.session = session
        inputStream = input
        outputStream = output
        for stream in [input as Stream, output as Stream] {
            stream.delegate = self
            stream.schedule(in: .main, forMode: .default)
            stream.open()
        }
        onState?("接続中: \(accessory.name)", true)
        return true
    }

    func write(_ data: Data) -> Bool {
        guard let outputStream else { return false }
        let written = data.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return 0 }
            return outputStream.write(base.assumingMemoryBound(to: UInt8.self),
                                      maxLength: data.count)
        }
        return written == data.count
    }

    func close() {
        inputStream?.close()
        outputStream?.close()
        inputStream = nil
        outputStream = nil
        session = nil
    }

    @objc private func accessoryDidDisconnect(_ notification: Notification) {
        guard session != nil else { return }
        onState?("切断された", false)
    }
}

extension MXTransport: StreamDelegate {
    func stream(_ aStream: Stream, handle eventCode: Stream.Event) {
        switch eventCode {
        case .hasBytesAvailable:
            guard aStream === inputStream, let inputStream else { return }
            var buffer = [UInt8](repeating: 0, count: 1024)
            let count = inputStream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return }
            onReceive?(String(decoding: buffer[..<count], as: UTF8.self))
        case .errorOccurred, .endEncountered:
            if session != nil { onState?("切断された", false) }
        default:
            break
        }
    }
}

// MARK: - Veepeak OBDCheck BLE+（BLE GATTシリアル）

/// Veepeak BLE系は一般に GATT service FFF0、notify FFF1、write FFF2 の
/// ELM327互換シリアル（実機未検証。個体・ファームで異なる可能性あり）。
/// スキャンはサービスUUIDで絞らず、名前（VEEPEAK / OBDCheck等）で選ぶ。
final class BLETransport: NSObject, OBDTransport {
    var onReceive: ((String) -> Void)?
    var onState: ((String, Bool) -> Void)?

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var scanTimeout: DispatchWorkItem?

    private let serviceUUID = CBUUID(string: "FFF0")
    private let notifyUUID = CBUUID(string: "FFF1")
    private let writeUUID = CBUUID(string: "FFF2")
    private let nameKeywords = ["veepeak", "obdcheck"]

    func start() -> Bool {
        central = CBCentralManager(delegate: self, queue: .main)
        onState?("BLE検索中", false)
        return true
    }

    func write(_ data: Data) -> Bool {
        guard let peripheral, let characteristic = writeCharacteristic else {
            return false
        }
        let type: CBCharacteristicWriteType =
            characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        // BLEの1パケット上限を避けて20バイトずつ送る（アダプタ側で
        // 改行までバッファされる前提）
        var offset = 0
        while offset < data.count {
            let chunk = data.subdata(in: offset..<min(offset + 20, data.count))
            peripheral.writeValue(chunk, for: characteristic, type: type)
            offset += chunk.count
        }
        return true
    }

    func close() {
        scanTimeout?.cancel()
        if let peripheral {
            central?.cancelPeripheralConnection(peripheral)
        }
        central?.stopScan()
        peripheral = nil
        writeCharacteristic = nil
        central = nil
    }
}

extension BLETransport: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            // サービスUUIDをスキャンフィルタにしない（広告に載らない個体対策）
            central.scanForPeripherals(withServices: nil, options: nil)
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.peripheral == nil else { return }
                self.central?.stopScan()
                self.onState?("Veepeakが見つからない（電源・距離を確認）", false)
            }
            scanTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timeout)
        case .poweredOff:
            onState?("Bluetoothオフ", false)
        case .unauthorized:
            onState?("Bluetooth未許可", false)
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any],
                        rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
            ?? peripheral.name ?? ""
        guard nameKeywords.contains(where: {
            name.localizedCaseInsensitiveContains($0)
        }) else { return }
        scanTimeout?.cancel()
        central.stopScan()
        self.peripheral = peripheral
        peripheral.delegate = self
        onState?("接続試行中: \(name)", false)
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager,
                        didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        onState?("接続失敗", false)
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        writeCharacteristic = nil
        onState?("切断された", false)
    }
}

extension BLETransport: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: {
            $0.uuid == serviceUUID
        }) else {
            onState?("FFF0サービスが見つからない", false)
            return
        }
        peripheral.discoverCharacteristics([notifyUUID, writeUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == notifyUUID {
                peripheral.setNotifyValue(true, for: characteristic)
            } else if characteristic.uuid == writeUUID {
                writeCharacteristic = characteristic
            }
        }
        if writeCharacteristic != nil {
            onState?("接続中: \(peripheral.name ?? "Veepeak")", true)
        } else {
            onState?("FFF2が見つからない", false)
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == notifyUUID,
              let data = characteristic.value else { return }
        onReceive?(String(decoding: data, as: UTF8.self))
    }
}
