import Flutter
import UIKit
import UniformTypeIdentifiers

/// 调试时用系统文档选择器选择只读输入或新文件的目标目录。
public final class NetCorgiPlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate {
    /// 正式构建不创建通道或选择器。
    public static func register(with registrar: FlutterPluginRegistrar) {
        #if DEBUG
        let instance = NetCorgiPlugin()
        instance.registrar = registrar
        let channel = FlutterMethodChannel(name: "dev.netcorgi/mock", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.publish(instance)
        #endif
    }

    #if DEBUG
    /// UTF-8 文件大小限制。
    private static let limit = 4 * 1024 * 1024

    /// 在每次用户操作时获取本引擎的前台视图。
    private weak var registrar: FlutterPluginRegistrar?

    /// 仅等待一次选择。
    private var pending: FlutterResult?

    /// 跟踪本插件弹出的选择器。
    private weak var picker: UIDocumentPickerViewController?

    /// 当前是否正在选择导出目录。
    private var folder = false

    /// 限本次调用使用，保留系统提供的安全作用域 URL。
    private var destination: (token: String, url: URL)?

    /// 释放选择状态，避免引擎退出后还向旧页面发送结果。
    public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        picker?.dismiss(animated: false)
        picker = nil
        pending = nil
        destination = nil
        self.registrar = nil
    }

    /// 先取得目录凭证，待 Dart 复核预览后才能创建新文件。
    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        if call.method == "discard" || call.method == "write" {
            guard let args = call.arguments as? [String: Any],
                  let target = destination, args["token"] as? String == target.token else {
                result(FlutterError(code: "expired", message: nil, details: nil))
                return
            }
            destination = nil
            if call.method == "discard" { result(nil); return }
            guard let bytes = args["bytes"] as? FlutterStandardTypedData, bytes.data.count <= Self.limit else {
                result(FlutterError(code: "invalid", message: nil, details: nil))
                return
            }
            transfer(target.url, data: bytes.data, result: result)
            return
        }
        guard call.method == "pick" || call.method == "folder" else {
            result(FlutterMethodNotImplemented)
            return
        }
        guard let host = registrar?.viewController, host.viewIfLoaded?.window != nil,
              host.presentedViewController == nil, pending == nil, destination == nil else {
            result(FlutterError(code: "unavailable", message: nil, details: nil))
            return
        }
        folder = call.method == "folder"
        let panel = UIDocumentPickerViewController(forOpeningContentTypes: [folder ? .folder : .json], asCopy: false)
        panel.delegate = self
        panel.modalPresentationStyle = .fullScreen
        pending = result
        picker = panel
        host.present(panel, animated: true)
    }

    /// 系统取消不产生导入或保存结果。
    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard controller === picker else { return }
        let result = pending
        pending = nil
        picker = nil
        result?(nil)
    }

    /// 读取文件或签发一次性目录凭证，不向 Flutter 返回沙盒路径。
    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker, let result = pending else { return }
        pending = nil
        picker = nil
        guard let url = urls.first else { result(nil); return }
        if folder {
            let token = UUID().uuidString
            destination = (token, url)
            result(token)
        } else {
            transfer(url, data: nil, result: result)
        }
    }

    /// 在后台协调文档提供方读写，所有退出路径都结束安全作用域访问。
    private func transfer(_ url: URL, data: Data?, result: @escaping FlutterResult) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let coordinator = NSFileCoordinator()
            var failure: NSError?
            var answer: Any?
            if let data = data {
                coordinator.coordinate(writingItemAt: url, options: [], error: &failure) { directory in
                    let file = directory.appendingPathComponent("mock-\(UUID().uuidString).netcorgi.json")
                    // 独占创建，不能覆盖既有文件。仅清理本次独占创建的失败文件。
                    let fd = Darwin.open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
                    guard fd >= 0 else { return }
                    let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    do {
                        try output.write(contentsOf: data)
                        try output.close()
                        answer = true
                    } catch {
                        try? output.close()
                        try? FileManager.default.removeItem(at: file)
                    }
                }
            } else {
                coordinator.coordinate(readingItemAt: url, options: [], error: &failure) { file in
                    do {
                        let input = try FileHandle(forReadingFrom: file)
                        defer { try? input.close() }
                        var buffer = Data()
                        while let chunk = try input.read(upToCount: min(16384, Self.limit + 1 - buffer.count)),
                              !chunk.isEmpty {
                            if buffer.count + chunk.count > Self.limit {
                                answer = FlutterError(code: "file_too_large", message: nil, details: nil)
                                return
                            }
                            buffer.append(chunk)
                        }
                        answer = FlutterStandardTypedData(bytes: buffer)
                    } catch { return }
                }
            }
            let response = failure == nil ? answer : nil
            DispatchQueue.main.async { [weak self] in
                guard self?.registrar != nil else { return }
                result(response ?? FlutterError(code: "io", message: nil, details: nil))
            }
        }
    }
    #endif
}
