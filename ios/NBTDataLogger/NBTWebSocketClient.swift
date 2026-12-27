import Foundation

final class NBTWebSocketClient: NSObject {
    var onSample: ((VehicleSample) -> Void)?
    var onStateChange: ((Bool) -> Void)?

    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private(set) var isConnected = false

    func connect(urlString: String) {
        disconnect()
        guard let url = URL(string: urlString) else { return }
        let session = URLSession(configuration: .default)
        self.session = session
        let task = session.webSocketTask(with: url)
        self.task = task
        task.resume()
        isConnected = true
        onStateChange?(true)
        receive()
    }

    func disconnect() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        session?.invalidateAndCancel()
        session = nil
        if isConnected {
            isConnected = false
            onStateChange?(false)
        }
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                let data: Data?
                switch message {
                case .data(let d): data = d
                case .string(let s): data = s.data(using: .utf8)
                @unknown default: data = nil
                }
                if let data,
                   let sample = try? JSONDecoder().decode(VehicleSample.self, from: data) {
                    DispatchQueue.main.async { self.onSample?(sample) }
                }
                self.receive()
            case .failure:
                DispatchQueue.main.async {
                    self.isConnected = false
                    self.onStateChange?(false)
                }
            }
        }
    }
}
