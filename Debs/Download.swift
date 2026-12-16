import Foundation
import Combine
import SwiftUI

/// Single-file download with progress, size and cancel.
@MainActor
final class FileDownloader: NSObject, ObservableObject {
    @Published var fraction: Double = 0
    @Published var written: Int64 = 0
    @Published var expected: Int64 = 0
    @Published var isDownloading = false

    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var session: URLSession?

    var percentText: String { "\(Int((fraction * 100).rounded()))%" }
    var sizeText: String {
        let w = ByteCountFormatter.string(fromByteCount: written, countStyle: .file)
        guard expected > 0 else { return w }
        let e = ByteCountFormatter.string(fromByteCount: expected, countStyle: .file)
        return "\(w) / \(e)"
    }

    func download(from url: URL, expectedSize: Int64 = 0) async throws -> (URL, URLResponse) {
        fraction = 0; written = 0; expected = expectedSize; isDownloading = true
        defer { isDownloading = false; task = nil }
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            let cfg = URLSessionConfiguration.default
            let s = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
            session = s
            let t = s.downloadTask(with: url)
            task = t
            t.resume()
        }
    }

    func cancel() {
        task?.cancel()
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
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        // Move out of the temp location before the delegate returns.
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

struct DownloadProgressView: View {
    @ObservedObject var downloader: FileDownloader
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView(value: downloader.fraction)
                Text(downloader.percentText)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
            HStack {
                Text(downloader.sizeText)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) { downloader.cancel() } label: {
                    Label("取消下载", systemImage: "xmark.circle")
                        .font(.caption)
                }
            }
        }
    }
}
