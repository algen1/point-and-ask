// PointAskVoice: listens once, sends your words to Hammerspoon, then quits.
//
// Hammerspoon starts it for each turn of a voice call. It uses the Mac's own
// speech recognition (on-device when available) and talks back through
// distributed notifications named "com.pointask.voice":
//   listening | level(value) | partial(text) | final(text) | timeout | cancelled | error(text)
// Posting "com.pointask.voice.stop" makes it stop early.

import Cocoa
import Speech
import AVFoundation

let NOTE = Notification.Name("com.pointask.voice")
let STOP = Notification.Name("com.pointask.voice.stop")

func post(_ info: [String: Any]) {
    DistributedNotificationCenter.default().postNotificationName(
        NOTE, object: nil, userInfo: info, deliverImmediately: true)
}

final class Listener: NSObject, NSApplicationDelegate {
    let engine = AVAudioEngine()
    var request: SFSpeechAudioBufferRecognitionRequest?
    var task: SFSpeechRecognitionTask?
    var recognizer: SFSpeechRecognizer?
    var latest = ""
    var silenceTimer: Timer?
    var waitTimer: Timer?
    var finished = false
    var tapInstalled = false
    var lastLevel = Date.distantPast
    let silence: TimeInterval   // seconds of quiet that end your turn
    let maxWait: TimeInterval   // give up if you say nothing for this long

    init(silence: TimeInterval, maxWait: TimeInterval) {
        self.silence = silence
        self.maxWait = maxWait
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(stopRequested(_:)), name: STOP, object: nil)

        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.fail("Speech Recognition is off for PointAskVoice. Turn it on in System Settings → Privacy & Security → Speech Recognition.")
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else {
                            self.fail("The microphone is off for PointAskVoice. Turn it on in System Settings → Privacy & Security → Microphone.")
                            return
                        }
                        self.start()
                    }
                }
            }
        }
    }

    func start() {
        guard let rec = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              rec.isAvailable else {
            fail("Speech recognition isn't available right now.")
            return
        }
        recognizer = rec

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if rec.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        if #available(macOS 13, *) { req.addsPunctuation = true }
        request = req

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self = self else { return }
            self.request?.append(buffer)
            self.sendLevel(buffer)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            fail("Couldn't start the microphone: \(error.localizedDescription)")
            return
        }
        post(["type": "listening"])

        task = rec.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self, !self.finished else { return }
                if let result = result {
                    self.latest = result.bestTranscription.formattedString
                    post(["type": "partial", "text": self.latest])
                    self.armSilenceTimer()
                    if result.isFinal { self.finish() }
                } else if let error = error {
                    if self.latest.isEmpty { self.fail(error.localizedDescription) } else { self.finish() }
                }
            }
        }

        waitTimer = Timer.scheduledTimer(withTimeInterval: maxWait, repeats: false) { [weak self] _ in
            guard let self = self, self.latest.isEmpty, !self.finished else { return }
            self.finished = true
            post(["type": "timeout"])
            self.quit()
        }
    }

    func sendLevel(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0] else { return }
        let n = Int(buffer.frameLength)
        if n == 0 { return }
        var sum: Float = 0
        for i in 0..<n { sum += samples[i] * samples[i] }
        let rms = sqrt(sum / Float(n))
        let value = min(1.0, Double(rms) * 14)
        DispatchQueue.main.async {
            let now = Date()
            if now.timeIntervalSince(self.lastLevel) < 0.06 { return }
            self.lastLevel = now
            post(["type": "level", "value": value])
        }
    }

    func armSilenceTimer() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: silence, repeats: false) { [weak self] _ in
            self?.finish()
        }
    }

    func finish() {
        if finished { return }
        finished = true
        let text = latest.trimmingCharacters(in: .whitespacesAndNewlines)
        post(text.isEmpty ? ["type": "timeout"] : ["type": "final", "text": text])
        quit()
    }

    @objc func stopRequested(_ n: Notification) {
        if finished { return }
        finished = true
        post(["type": "cancelled"])
        quit()
    }

    func fail(_ message: String) {
        finished = true
        post(["type": "error", "text": message])
        quit()
    }

    func quit() {
        silenceTimer?.invalidate()
        waitTimer?.invalidate()
        if engine.isRunning { engine.stop() }
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio()
        task?.cancel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { NSApp.terminate(nil) }
    }
}

// Optional arguments: --silence <seconds> --max-wait <seconds>
var silence: TimeInterval = 1.2
var maxWait: TimeInterval = 15
let args = CommandLine.arguments
for (i, a) in args.enumerated() where i + 1 < args.count {
    if a == "--silence", let v = Double(args[i + 1]) { silence = v }
    if a == "--max-wait", let v = Double(args[i + 1]) { maxWait = v }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let listener = Listener(silence: silence, maxWait: maxWait)
app.delegate = listener
app.run()
