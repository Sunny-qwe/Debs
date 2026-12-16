import Foundation
import Combine
import SwiftUI

struct DownloadMeta {
    var name: String = ""
    var bundleID: String = ""
    var version: String = ""
    var iconURL: String = ""
}

/// Single-file download with progress, speed curve, pause/resume and cancel.
@MainActor
final class FileDownloader: NSObject, ObservableObject {
    @Published var fraction: Double = 0
    @Published var written: Int64 = 0
    @Published var expected: Int64 = 0
    @Published var isDownloading = false
    @Published var isPaused = false
    @Published var speed: Double = 0          // bytes/sec, smoothed
    @Published var samples: [Double] = []     // speed history for chart
    var meta = DownloadMeta()

    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var session: URLSession?
    private var lastTime = Date()
    private var lastBytes: Int64 = 0
    private var startTime = Date()

    var percentText: String { "\(Int((fraction * 100).rounded()))%" }
    var speedText: String { Self.rateText(speed) }
    var avgSpeed: Double {
        let elapsed = Date().timeIntervalSince(startTime)
        return elapsed > 0.5 ? Double(written) / elapsed : speed
    }
    var remainingText: String {
        guard expected > written, speed > 1024 else { return "--:--" }
        let secs = Int(Double(expected - written) / speed)
        return String(format: "%02d:%02d", secs / 60, secs % 60)
    }
    static func rateText(_ bps: Double) -> String {
        if bps >= 1_048_576 { return String(format: "%.1f MB/s", bps / 1_048_576) }
        if bps >= 1024 { return String(format: "%.0f KB/s", bps / 1024) }
        return "0 KB/s"
    }
    static func mbText(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }

    func download(from url: URL, expectedSize: Int64 = 0) async throws -> (URL, URLResponse) {
        fraction = 0; written = 0; expected = expectedSize
        speed = 0; samples = []; isPaused = false; isDownloading = true
        lastTime = Date(); lastBytes = 0; startTime = Date()
        defer { isDownloading = false; isPaused = false; task = nil }
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session = s
            let t = s.downloadTask(with: url)
            task = t
            t.resume()
        }
    }

    func togglePause() {
        guard let task else { return }
        if isPaused { task.resume(); isPaused = false; lastTime = Date(); lastBytes = written }
        else { task.suspend(); isPaused = true; speed = 0 }
    }

    func cancel() { task?.cancel() }

    private func record(bytes: Int64) {
        let now = Date()
        let dt = now.timeIntervalSince(lastTime)
        guard dt >= 0.25 else { return }
        let inst = Double(bytes - lastBytes) / dt
        speed = speed == 0 ? inst : speed * 0.6 + inst * 0.4
        samples.append(speed)
        if samples.count > 120 { samples.removeFirst(samples.count - 120) }
        lastTime = now; lastBytes = bytes
    }

    private func finish(_ result: Result<(URL, URLResponse), Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        session?.finishTasksAndInvalidate()
        session = nil
        switch result {
        case .success(let v): cont.resume(returning: v)
        case .failure(let e): cont.resume(throwing: e)
        }
    }
}

extension FileDownloader: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in
            self.written = totalBytesWritten
            if totalBytesExpectedToWrite > 0 { self.expected = totalBytesExpectedToWrite }
            self.fraction = self.expected > 0
                ? min(1, Double(totalBytesWritten) / Double(self.expected)) : 0
            self.record(bytes: totalBytesWritten)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            let response = downloadTask.response ?? URLResponse()
            Task { @MainActor in self.finish(.success((dest, response))) }
        } catch {
            Task { @MainActor in self.finish(.failure(error)) }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in self.finish(.failure(error)) }
    }
}

/// Download card layout after the reference: icon/name/bundle/version + pause,
/// speed + percent, speed curve with average dashed line, progress bar,
/// downloaded/total and remaining time. System font, light theme.
struct DownloadProgressView: View {
    @ObservedObject var downloader: FileDownloader

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AsyncImage(url: URL(string: downloader.meta.iconURL)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14).fill(Color.blue.gradient)
                        Image(systemName: "shippingbox.fill").foregroundStyle(.white)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 2) {
                    Text(downloader.meta.name).font(.headline).lineLimit(1)
                    Text(downloader.meta.bundleID)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text("版本 \(downloader.meta.version)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { downloader.togglePause() } label: {
                    Label(downloader.isPaused ? "继续" : "暂停",
                          systemImage: downloader.isPaused ? "play.fill" : "pause.fill")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Color.blue.opacity(0.12)))
                }
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(downloader.isPaused ? "已暂停" : "下载中",
                          systemImage: "arrow.down.circle.fill")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(downloader.speedText)
                        .font(.title2.bold().monospacedDigit()).foregroundStyle(.blue)
                }
                Spacer()
                Text(downloader.percentText)
                    .font(.title2.bold().monospacedDigit()).foregroundStyle(.blue)
            }
            SpeedChart(samples: downloader.samples, average: downloader.avgSpeed)
                .frame(height: 110)
            ProgressView(value: downloader.fraction)
                .tint(.blue)
            HStack {
                Text("\(FileDownloader.mbText(downloader.written)) / \(FileDownloader.mbText(downloader.expected))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Text("剩余 \(downloader.remainingText)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Button(role: .destructive) { downloader.cancel() } label: {
                    Text("取消").font(.caption)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16)
            .fill(Color(.secondarySystemBackground)))
    }
}

struct SpeedChart: View {
    let samples: [Double]
    let average: Double

    var body: some View {
        Canvas { ctx, size in
            let maxV = max(samples.max() ?? 0, average, 1) * 1.15
            // gridlines with scale labels
            for i in 0...4 {
                let y = size.height * CGFloat(i) / 4
                var line = Path()
                line.move(to: CGPoint(x: 44, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(.gray.opacity(0.18)), lineWidth: 0.5)
                let value = maxV * Double(4 - i) / 4
                let label = Text(String(format: "%.1fM", value / 1_048_576))
                    .font(.system(size: 9)).foregroundColor(.secondary)
                ctx.draw(label, at: CGPoint(x: 20, y: y), anchor: .center)
            }
            guard samples.count > 1 else { return }
            let plotW = size.width - 44
            let stepX = plotW / CGFloat(max(samples.count - 1, 1))
            func point(_ i: Int, _ v: Double) -> CGPoint {
                CGPoint(x: 44 + stepX * CGFloat(i),
                        y: size.height - size.height * CGFloat(v / maxV))
            }
            // average dashed line + label
            let avgY = size.height - size.height * CGFloat(average / maxV)
            var dash = Path()
            dash.move(to: CGPoint(x: 44, y: avgY))
            dash.addLine(to: CGPoint(x: size.width, y: avgY))
            ctx.stroke(dash, with: .color(.orange.opacity(0.8)),
                       style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            let avgLabel = Text("均速 \(FileDownloader.rateText(average))")
                .font(.system(size: 9)).foregroundColor(.orange)
            ctx.draw(avgLabel, at: CGPoint(x: 48, y: avgY - 8), anchor: .leading)
            // filled area + curve
            var area = Path()
            area.move(to: CGPoint(x: 44, y: size.height))
            for (i, v) in samples.enumerated() { area.addLine(to: point(i, v)) }
            area.addLine(to: CGPoint(x: 44 + stepX * CGFloat(samples.count - 1), y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .color(.blue.opacity(0.18)))
            var curve = Path()
            curve.move(to: point(0, samples[0]))
            for (i, v) in samples.enumerated() where i > 0 { curve.addLine(to: point(i, v)) }
            ctx.stroke(curve, with: .color(.blue), lineWidth: 2)
            let last = point(samples.count - 1, samples[samples.count - 1])
            ctx.fill(Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)),
                     with: .color(.blue))
        }
    }
}
