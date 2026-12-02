import Foundation
import CoreMotion
import Observation

/// Phase 0 sensor validation spike: logs raw `CMDeviceMotion` samples to CSV
/// so they can be plotted / inspected before trusting the derived pipeline.
@Observable
final class SensorLogger {
    static let shared = SensorLogger()

    private var fileHandle: FileHandle?
    private(set) var fileURL: URL?
    private(set) var sampleCount: Int = 0
    private let queue = DispatchQueue(label: "airpods.sensorlogger")
    private var writtenCount = 0

    var isLogging: Bool = false

    func start() -> URL? {
        queue.sync {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            let name = "airpods_raw_\(formatter.string(from: Date())).csv"
            let url = docs.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            do {
                fileHandle = try FileHandle(forWritingTo: url)
                let header = "timestamp,sensorLocation,roll,pitch,yaw,userAccelX,userAccelY,userAccelZ,rotationRateX,rotationRateY,rotationRateZ,gravityX,gravityY,gravityZ\n"
                fileHandle?.write(header.data(using: .utf8)!)
                fileURL = url
                sampleCount = 0
                writtenCount = 0
                isLogging = true
                return url
            } catch {
                isLogging = false
                return nil
            }
        }
    }

    func log(_ motion: CMDeviceMotion) {
        guard isLogging else { return }
        queue.async { [weak self] in
            guard let self, let fh = self.fileHandle else { return }
            let a = motion.attitude
            let ua = motion.userAcceleration
            let rr = motion.rotationRate
            let g = motion.gravity
            let line = String(format: "%.6f,%d,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f\n",
                              motion.timestamp, motion.sensorLocation.rawValue,
                              a.roll, a.pitch, a.yaw,
                              ua.x, ua.y, ua.z,
                              rr.x, rr.y, rr.z,
                              g.x, g.y, g.z)
            fh.write(line.data(using: .utf8)!)
            self.writtenCount += 1
            let count = self.writtenCount
            DispatchQueue.main.async { self.sampleCount = count }
        }
    }

    func stop() -> URL? {
        queue.sync {
            isLogging = false
            try? fileHandle?.close()
            fileHandle = nil
            return fileURL
        }
    }
}