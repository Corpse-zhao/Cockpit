import Foundation
import CoreMedia
import UIKit

/// Cockpit → 九号 5 寸仪表投屏引擎。
///
/// 链路：ReplayKit 整屏抓帧 → VideoToolbox H.264 → RTP(PT32) → UDP 5012
///       RTCP 心跳/探活 → UDP 5013
///
/// 从 NinebotCast 移植了已实机调通的核心（编码 / RTP 打包 / 限流发送 / 心跳），
/// 只保留 ReplayKit 一个画面源——Cockpit 任何页面都能整屏投出去。
///
/// 线程模型：
/// - frameQueue：按帧率取最新抓屏帧 + 提交编码（在飞帧 ≥3 就跳过，防延迟滚雪球）
/// - videoQueue：RTP 打包 + 每毫秒限流发包（运动画面不砸丢仪表网卡）
/// - callbackQueue：RTCP 心跳与探活回包
final class CockpitCastEngine: ObservableObject {
    @Published var statusText: String = "待机"
    @Published var isRunning: Bool = false
    @Published var isProbing: Bool = false
    /// 投屏中：界面据此切到「中间安全区」布局，避免被 aspect-fill 裁掉内容
    @Published var castActive: Bool = false {
        didSet { if oldValue != castActive { recomputeMode() } }
    }

    /// 显示模式：true=投屏模式（三个小圆避开 P 挡），false=手机模式（原版大圆）
    ///
    /// 注意：这里必须是真正的 `@Published` 存储属性。
    /// 之前写成「计算属性 + 手动 objectWillChange.send()」，SwiftUI 在重建
    /// 分段选择器时读到的还是 UserDefaults 里的旧值，表现就是点一下「投屏模式」
    /// 立刻弹回「手机模式」。
    @Published var castMode: Bool = CockpitCastEngine.storedCastMode() {
        didSet {
            guard oldValue != castMode else { return }
            UserDefaults.standard.set(castMode, forKey: CockpitCastEngine.castModeKey)
            recomputeMode()
        }
    }

    /// 界面实际用哪套布局 = 用户选择 或 正在投屏（投屏时强制投屏布局）
    @Published private(set) var effectiveCastMode: Bool = false

    static let castModeKey = "cast_view_mode"

    static func storedCastMode() -> Bool {
        UserDefaults.standard.bool(forKey: castModeKey)
    }

    private func recomputeMode() {
        let eff = castActive || castMode
        if eff != effectiveCastMode { effectiveCastMode = eff }
    }
    @Published var sentFrames: Int = 0
    @Published var sentPackets: Int = 0
    @Published var pongCount: Int = 0
    @Published var lastRTTMs: Int = -1
    @Published var measuredFps: Int = 0
    @Published var dashboardReport: String = ""
    @Published var localIPText: String = "-"

    private let preset = DashboardPreset.fiveInch
    private let fps: Int32 = 20
    private let gop = 10
    private let packetSize = 1380

    private var videoChannel: UDPChannel?
    private var controlChannel: UDPChannel?
    private var probeChannel: UDPChannel?
    private var encoder: H264Encoder?
    private var retiredEncoders: [H264Encoder] = []
    private var screenSource: ScreenCaptureSource?

    private var frameTimer: DispatchSourceTimer?
    private var pingTimer: DispatchSourceTimer?
    private var pacerTimer: DispatchSourceTimer?
    private var statTimer: DispatchSourceTimer?
    private var probeTimer: DispatchSourceTimer?

    private var frameIndex: Int64 = 0
    private var encodedFrameIndex: Int64 = 0
    private var pingCounter: UInt32 = 0
    private var pingSentTimes: [UInt32: Int] = [:]
    private var host: String = ""

    private let frameQueue = DispatchQueue(label: "cockpitcast.frames")
    private let callbackQueue = DispatchQueue(label: "cockpitcast.rtcp")
    private let videoQueue = DispatchQueue(label: "cockpitcast.videosend")
    private let queueKey = DispatchSpecificKey<Int>()

    // 只由 videoQueue 访问
    private var packer: RTPPacker?
    private var pendingPackets: [Data] = []
    private var sendCursor = 0

    private let inflightLock = NSLock()
    private var inflightFrames = 0
    private var bytesWindow = 0
    private var framesWindow = 0
    private var packetsWindow = 0
    private var lastSampleFrames = 0
    private var statTicks = 0

    init() {
        callbackQueue.setSpecific(key: queueKey, value: 1)
        // 冷启动就按上次选的模式渲染，不然选了投屏模式重启又回到大圆
        effectiveCastMode = castMode
    }

    deinit {
        stop()
        stopProbe()
    }

    // MARK: - 手动启动 / 停止

    func start(host: String) {
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            statusText = "仪表 IP 为空"
            return
        }
        stopProbe()
        stop()

        self.host = target
        frameIndex = 0
        encodedFrameIndex = 0
        pingCounter = 0
        pingSentTimes = [:]

        let localIP = LocalAddress.primaryIPv4()
        localIPText = localIP ?? "（没取到 Wi-Fi 地址）"
        if let localIP, localIP == target {
            statusText = "填的是本机地址，仪表 IP 不是这个"
            return
        }
        Diag.log("CockpitCast start \(preset.width)x\(preset.height)@\(fps)fps host=\(target)")

        let video = UDPChannel(host: target, remotePort: 5012, localIP: localIP, localPort: 5012)
        video.start()
        videoChannel = video
        let control = UDPChannel(host: target, remotePort: 5013, localIP: localIP, localPort: 5013)
        control.start()
        controlChannel = control

        let fallback: (String) -> Void = { [weak self] note in
            DispatchQueue.main.async { self?.dashboardReport = note }
            Diag.log(note)
        }
        video.onFallback = fallback
        control.onFallback = fallback
        control.onReceive = { [weak self] data in self?.handleControl(data) }
        video.onReceive = { [weak self] data in self?.handleControl(data) }

        let source = ScreenCaptureSource(width: preset.width,
                                         height: preset.height)
        source.start()
        screenSource = source
        if !source.failureMessage.isEmpty {
            statusText = source.failureMessage
            stop()
            return
        }

        let enc = H264Encoder()
        guard enc.setup(width: preset.width, height: preset.height,
                        fps: fps, bitrate: preset.bitrate, gop: gop) else {
            statusText = "H.264 编码器初始化失败"
            return
        }
        enc.onAnnexBFrame = { [weak self] data, isKey in
            self?.handleEncoded(data, keyframe: isKey)
        }
        encoder = enc

        videoQueue.sync {
            packer = RTPPacker(chunkSize: packetSize)
            pendingPackets.removeAll()
            sendCursor = 0
        }
        startPacer()
        startStats()

        let ping = DispatchSource.makeTimerSource(queue: callbackQueue)
        ping.schedule(deadline: .now() + 0.3, repeating: .seconds(1))
        ping.setEventHandler { [weak self] in self?.sendPing() }
        ping.resume()
        pingTimer = ping

        let frame = DispatchSource.makeTimerSource(queue: frameQueue)
        frame.schedule(deadline: .now(), repeating: 1.0 / Double(fps))
        frame.setEventHandler { [weak self] in self?.produceFrame() }
        frame.resume()
        frameTimer = frame

        sentFrames = 0
        sentPackets = 0
        pongCount = 0
        lastRTTMs = -1
        measuredFps = 0
        dashboardReport = ""
        statusText = "投屏中 → \(target):5012（本机 \(localIP ?? "-")）"
        isRunning = true
        castActive = true
        recomputeMode()
        BackgroundKeeper.shared.start()
        Diag.log("CockpitCast start 完成")
    }

    func stop() {
        frameTimer?.cancel(); frameTimer = nil
        pingTimer?.cancel(); pingTimer = nil
        pacerTimer?.cancel(); pacerTimer = nil
        statTimer?.cancel(); statTimer = nil
        videoQueue.sync {
            packer = nil
            pendingPackets.removeAll()
            sendCursor = 0
        }
        inflightLock.lock(); inflightFrames = 0; inflightLock.unlock()

        if let encoder {
            encoder.onAnnexBFrame = nil
            encoder.teardown()
            retiredEncoders.append(encoder)
            if retiredEncoders.count > 6 { retiredEncoders.removeFirst() }
        }
        encoder = nil
        screenSource?.stop(); screenSource = nil
        videoChannel?.stop(); videoChannel = nil
        controlChannel?.stop(); controlChannel = nil
        BackgroundKeeper.shared.stop()
        isRunning = false
        castActive = false
        recomputeMode()
        if statusText.hasPrefix("投屏中") { statusText = "已停止" }
        Diag.log("CockpitCast stop：\(sentFrames) 帧 / \(sentPackets) 包")
    }

    // MARK: - 自动探活（仪表进接收态就自动开投）

    /// 每 3 秒用临时端口向仪表 5013 发一次心跳；收到 pong 就自动 start。
    /// 注意：仪表进入接收态仍需九号出行触发（BLE 私有握手），这一步本 App 替代不了。
    func startProbe(host: String) {
        let target = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !isRunning else { return }
        stopProbe()
        self.host = target

        // 探活用临时本地端口，避开正式通道的 5012/5013
        let probe = UDPChannel(host: target, remotePort: 5013)
        probe.start()
        probeChannel = probe
        isProbing = true
        statusText = "探活中 → \(target)（打开九号出行的投屏导航后自动开投）"

        var counter: UInt32 = 0
        probe.onReceive = { [weak self] data in
            guard let self, RTCP.parsePong(data) != nil else { return }
            Diag.log("探活收到仪表 pong，自动开投")
            DispatchQueue.main.async {
                self.stopProbe()
                self.start(host: target)
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: callbackQueue)
        timer.schedule(deadline: .now() + 0.3, repeating: .seconds(3))
        timer.setEventHandler {
            counter &+= 1
            probe.send(RTCP.heartbeat())
            probe.send(RTCP.ping(counter: counter))
        }
        timer.resume()
        probeTimer = timer
    }

    func stopProbe() {
        probeTimer?.cancel(); probeTimer = nil
        probeChannel?.stop(); probeChannel = nil
        if isProbing {
            isProbing = false
            if statusText.hasPrefix("探活中") { statusText = "待机" }
        }
    }

    // MARK: - RTCP

    private func onSendQueue(_ block: () -> Void) {
        if DispatchQueue.getSpecific(key: queueKey) != nil { block(); return }
        callbackQueue.sync(execute: block)
    }

    private func sendPing() {
        pingCounter &+= 1
        pingSentTimes[pingCounter] = Int(Date().timeIntervalSince1970 * 1000)
        if pingSentTimes.count > 16 {
            pingSentTimes.removeValue(forKey: pingSentTimes.keys.first!)
        }
        controlChannel?.send(RTCP.ping(counter: pingCounter))
        controlChannel?.send(RTCP.heartbeat())
    }

    private func handleControl(_ data: Data) {
        if let seq = RTCP.parsePong(data) {
            var sentAt: Int? = nil
            onSendQueue { sentAt = pingSentTimes.removeValue(forKey: seq) }
            DispatchQueue.main.async {
                self.pongCount += 1
                if let sentAt {
                    self.lastRTTMs = Int(Date().timeIntervalSince1970 * 1000) - sentAt
                }
                if self.pongCount == 1 { Diag.log("仪表回 pong：在线") }
            }
            return
        }
        if let report = RTCP.parseApp(data) {
            if report.subtype == 3, let rate = report.value {
                encoder?.updateBitrate(rate)
            }
            DispatchQueue.main.async {
                self.dashboardReport = "仪表报告 subtype=\(report.subtype)"
            }
        }
    }

    // MARK: - 取帧 → 编码 → 发送

    private func produceFrame() {
        autoreleasepool {
            guard encoder != nil else { return }
            inflightLock.lock()
            let inflight = inflightFrames
            inflightLock.unlock()
            if inflight >= 3 { return }

            guard let buffer = screenSource?.latestFrame() else { return }
            inflightLock.lock(); inflightFrames += 1; inflightLock.unlock()
            frameIndex &+= 1
            encoder?.encode(buffer,
                            presentationTime: CMTime(value: frameIndex, timescale: fps))
        }
    }

    private func handleEncoded(_ annexB: Data, keyframe: Bool) {
        inflightLock.lock()
        if inflightFrames > 0 { inflightFrames -= 1 }
        inflightLock.unlock()
        guard !annexB.isEmpty else { return }

        videoQueue.async { [weak self] in
            guard let self, var currentPacker = self.packer else { return }
            self.encodedFrameIndex &+= 1
            let timestampMs = UInt32((self.encodedFrameIndex * 1000) / Int64(self.fps))
            let packets = currentPacker.packetizeFrame(
                annexB, timestampMs: timestampMs, isKeyframe: keyframe)
            self.packer = currentPacker
            guard !packets.isEmpty else { return }
            self.bytesWindow += annexB.count
            self.framesWindow += 1

            // 积压超过约 0.3 秒的量就丢整帧，别让延迟越滚越大
            if self.pendingPackets.count - self.sendCursor > 120 { return }
            self.pendingPackets.append(contentsOf: packets)
            let count = packets.count
            DispatchQueue.main.async {
                self.sentFrames += 1
                self.sentPackets += count
            }
        }
    }

    private func compactQueueIfNeeded() {
        guard sendCursor > 256 else { return }
        if sendCursor >= pendingPackets.count {
            pendingPackets.removeAll(keepingCapacity: true)
        } else {
            pendingPackets.removeFirst(sendCursor)
        }
        sendCursor = 0
    }

    private func startPacer() {
        let timer = DispatchSource.makeTimerSource(queue: videoQueue)
        timer.schedule(deadline: .now() + 0.001, repeating: .milliseconds(1),
                       leeway: .microseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let backlog = self.pendingPackets.count - self.sendCursor
            let drain = min(10, 2 + backlog / 20)
            var sent = 0
            while sent < drain, self.sendCursor < self.pendingPackets.count {
                let packet = self.pendingPackets[self.sendCursor]
                self.sendCursor += 1
                sent += 1
                self.packetsWindow += 1
                self.videoChannel?.send(packet)
            }
            self.compactQueueIfNeeded()
        }
        timer.resume()
        pacerTimer = timer
    }

    private func startStats() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.main)
        timer.schedule(deadline: .now() + 1, repeating: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.measuredFps = max(0, self.sentFrames - self.lastSampleFrames)
            self.lastSampleFrames = self.sentFrames
            self.videoQueue.async {
                let frames = self.framesWindow
                let bytes = self.bytesWindow
                let packets = self.packetsWindow
                self.framesWindow = 0
                self.bytesWindow = 0
                self.packetsWindow = 0
                self.statTicks += 1
                if self.statTicks % 5 == 0 {
                    let kb = frames > 0 ? bytes / frames / 1024 : 0
                    Diag.log("统计 fps=\(self.measuredFps) 帧均=\(kb)KB 包=\(packets)/s")
                }
            }
        }
        timer.resume()
        statTimer = timer
    }
}
