import Foundation
import JavaScriptCore

final class PluginWorker: @unchecked Sendable {
    static let argument = "--plugin-worker"

    private let context = JSContext()!
    private var buffer = LineBuffer()
    private var nextID = 0
    private var pending: [Int: (resolve: JSValue, reject: JSValue)] = [:]
    private var timers: [Int: DispatchSourceTimer] = [:]
    private var nextTimer = 0
    private var handlers: JSValue?

    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let worker = PluginWorker()
        guard WorkerSandbox.enter() else { exit(2) }
        let reader = Thread {
            while true {
                let data = FileHandle.standardInput.availableData
                if data.isEmpty { exit(0) }
                DispatchQueue.main.async { worker.receive(data) }
            }
        }
        reader.start()
        withExtendedLifetime(worker) { dispatchMain() }
    }

    private func receive(_ data: Data) {
        guard let lines = try? buffer.append(data) else { exit(1) }
        for line in lines {
            guard let message = try? JSONDecoder().decode(RPCMessage.self, from: line) else { continue }
            handle(message)
        }
    }

    private func send(_ message: RPCMessage) {
        do {
            try FileHandle.standardOutput.write(contentsOf: message.line())
        } catch {
            exit(1)
        }
    }

    private func handle(_ message: RPCMessage) {
        guard let method = message.method else {
            settle(message)
            return
        }
        guard let id = message.id else { return }
        let params = message.params ?? .null
        switch method {
        case "initialize":
            do {
                try initialize(params)
                send(RPCMessage(id: id, result: .bool(true)))
            } catch {
                send(RPCMessage(id: id, error: RPCError(code: -32000, message: error.localizedDescription)))
            }
        case "ping":
            send(RPCMessage(id: id, result: .bool(true)))
        case "invoke":
            invoke(id: id, params: params)
        case "settingsChanged":
            context.objectForKeyedSubscript("padly")?.setObject(value(params["settings"]), forKeyedSubscript: "settings" as NSString)
            callOptional("onSettings", arguments: [value(params["settings"])])
            send(RPCMessage(id: id, result: .bool(true)))
        default:
            send(RPCMessage(id: id, error: RPCError(code: -32601, message: "Unbekannte Methode")))
        }
    }

    private func initialize(_ params: JSONValue) throws {
        guard let code = params["code"].string else { throw PluginError("Kein Code übergeben.") }
        var failure: String?
        context.exceptionHandler = { _, exception in failure = exception?.toString() }
        installBridge(permissions: Set((params["permissions"].array ?? []).compactMap(\.string)), settings: params["settings"])
        context.evaluateScript(code)
        if let failure { throw PluginError(failure) }
        let registered = context.evaluateScript("padly.__handlers()")
        handlers = registered
        context.exceptionHandler = { [weak self] _, exception in
            self?.send(RPCMessage(method: "log", params: .object(["message": .string(exception?.toString() ?? "Fehler")])))
        }
        callOptional("onStart", arguments: [value(params["settings"])])
    }

    private func installBridge(permissions: Set<String>, settings: JSONValue) {
        let request: @convention(block) (String, JSValue) -> JSValue = { [weak self] method, params in
            let context = JSContext.current()!
            return JSValue(newPromiseIn: context) { resolve, reject in
                guard let self, let resolve, let reject else { return }
                self.nextID += 1
                self.pending[self.nextID] = (resolve, reject)
                self.send(RPCMessage(id: self.nextID, method: method, params: self.json(params)))
            }
        }
        let notify: @convention(block) (String, JSValue) -> Void = { [weak self] method, params in
            guard let self else { return }
            self.send(RPCMessage(method: method, params: self.json(params)))
        }
        let every: @convention(block) (Double, JSValue) -> Int = { [weak self] milliseconds, callback in
            guard let self, self.timers.count < 8 else { return 0 }
            self.nextTimer += 1
            let timer = DispatchSource.makeTimerSource(queue: .main)
            let interval = max(250, milliseconds.isFinite ? Int(milliseconds) : 1000)
            timer.schedule(deadline: .now() + .milliseconds(interval), repeating: .milliseconds(interval))
            timer.setEventHandler { callback.call(withArguments: []) }
            timer.resume()
            self.timers[self.nextTimer] = timer
            return self.nextTimer
        }
        let cancel: @convention(block) (Int) -> Void = { [weak self] id in
            self?.timers.removeValue(forKey: id)?.cancel()
        }
        context.setObject(request, forKeyedSubscript: "__request" as NSString)
        context.setObject(notify, forKeyedSubscript: "__notify" as NSString)
        context.setObject(every, forKeyedSubscript: "__every" as NSString)
        context.setObject(cancel, forKeyedSubscript: "__cancel" as NSString)
        context.setObject(Array(permissions), forKeyedSubscript: "__permissions" as NSString)
        context.setObject(value(settings), forKeyedSubscript: "__settings" as NSString)
        context.evaluateScript(Self.prelude)
    }

    private static let prelude = """
    (function () {
      const request = __request, notify = __notify, every = __every, cancel = __cancel;
      const granted = new Set(__permissions);
      let handlers = {};
      const host = {};
      const expose = (permission, name, method, build) => {
        if (granted.has(permission)) host[name] = (...args) => request(method, build(...args));
      };
      expose("keyboard", "sendKey", "host.keyboard.send", (keyCode, modifiers) => ({ keyCode, modifiers: modifiers || [] }));
      expose("media", "media", "host.media", (command) => ({ command }));
      expose("apps", "openApp", "host.app.open", (bundleIdentifier) => ({ bundleIdentifier }));
      expose("shell", "runScript", "host.shell.run", (setting) => ({ setting }));
      expose("network", "fetch", "host.network.fetch", (url, options) => Object.assign({ url }, options || {}));
      expose("notifications", "notify", "host.notify", (title, body) => ({ title, body }));
      expose("nowPlaying", "nowPlaying", "host.music.nowPlaying", (provider) => ({ provider: provider || "appleMusic" }));
      globalThis.padly = {
        settings: __settings,
        host: Object.freeze(host),
        register: (definition) => { handlers = definition; },
        setState: (action, state) => notify("state.set", Object.assign({ action }, state)),
        setOptions: (key, options) => notify("options.set", { key, options }),
        log: (message) => notify("log", { message: String(message) }),
        every: (milliseconds, callback) => every(milliseconds, callback),
        cancel: (id) => cancel(id),
        __handlers: () => handlers
      };
      for (const name of ["__request", "__notify", "__every", "__cancel", "__permissions", "__settings"]) delete globalThis[name];
    })();
    """

    private func invoke(id: Int, params: JSONValue) {
        let action = params["action"].string ?? ""
        guard let handler = handlers?.objectForKeyedSubscript("actions")?.objectForKeyedSubscript(action), handler.isObject else {
            send(RPCMessage(id: id, result: .object(["ok": .bool(false), "message": .string("Die Aktion ist im Plugin nicht registriert.")])))
            return
        }
        let done: @convention(block) (JSValue) -> Void = { [weak self] outcome in
            guard let self else { return }
            let result = self.json(outcome)
            let ok = result["ok"].bool ?? true
            self.send(RPCMessage(id: id, result: .object(["ok": .bool(ok), "message": result["message"]])))
        }
        let failed: @convention(block) (JSValue) -> Void = { [weak self] reason in
            let message = reason.objectForKeyedSubscript("message")
            let text = message?.isString == true ? message!.toString()! : reason.toString()!
            self?.send(RPCMessage(id: id, result: .object(["ok": .bool(false), "message": .string(String(text.prefix(200)))])))
        }
        let wrapper = context.evaluateScript("(function (handler, params, done, failed) { new Promise((resolve) => resolve(handler(params))).then(done, failed); })")
        wrapper?.call(withArguments: [handler, value(params["params"]), JSValue(object: done, in: context)!, JSValue(object: failed, in: context)!])
    }

    private func callOptional(_ name: String, arguments: [Any]) {
        guard let function = handlers?.objectForKeyedSubscript(name), function.isObject else { return }
        function.call(withArguments: arguments)
    }

    private func settle(_ message: RPCMessage) {
        guard let id = message.id, let promise = pending.removeValue(forKey: id) else { return }
        if let error = message.error {
            promise.reject.call(withArguments: [JSValue(newErrorFromMessage: error.message, in: context)!])
        } else {
            promise.resolve.call(withArguments: [value(message.result ?? .null)])
        }
    }

    private func value(_ json: JSONValue) -> JSValue {
        let text = String(decoding: (try? JSONEncoder().encode(json)) ?? Data("null".utf8), as: UTF8.self)
        return context.objectForKeyedSubscript("JSON").invokeMethod("parse", withArguments: [text])
    }

    private func json(_ value: JSValue) -> JSONValue {
        guard !value.isUndefined,
              let text = context.objectForKeyedSubscript("JSON").invokeMethod("stringify", withArguments: [value]),
              text.isString,
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: Data(text.toString().utf8)) else { return .null }
        return decoded
    }
}
