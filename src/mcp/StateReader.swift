// =============================================================================
//  StateReader.swift — lm-switcher-mcp
//  Live-truth reads: PID files, ps, lsof, UserDefaults (MCP_SPEC §3.5).
//  The MCP holds NO state in memory between calls — everything here is
//  re-read per tool call so user actions in the app are seen immediately.
// =============================================================================

import Foundation
import CryptoKit

let prefsDomain = "local.llama-menubar" as CFString

/// State dir shared with the app and CLI (PID files, logs).
let llamaDir: String = ProcessInfo.processInfo.environment["LLAMA_DIR"]
    ?? (NSHomeDirectory() + "/.local/share/llama-menubar")

/// The `llama` CLI — the single battle-tested mutations path (§3.8).
let llamaCliPath: String = ProcessInfo.processInfo.environment["LLAMA_CLI"]
    ?? (NSHomeDirectory() + "/bin/llama")

// MARK: - Settings (fresh CFPreferences read, synced per call)

struct Prefs {
    /// Sync first, every call, so a toggle flip in the app is seen
    /// immediately (§3.5).
    static func sync() { CFPreferencesAppSynchronize(prefsDomain) }

    static func value(_ key: String) -> Any? {
        CFPreferencesCopyAppValue(key as CFString, prefsDomain)
    }
    static func bool(_ key: String, default def: Bool = false) -> Bool {
        (value(key) as? Bool) ?? ((value(key) as? Int).map { $0 != 0 }) ?? def
    }
    static func int(_ key: String, default def: Int = 0) -> Int {
        (value(key) as? Int) ?? def
    }
    static func string(_ key: String, default def: String = "") -> String {
        (value(key) as? String) ?? def
    }
    /// Path-valued preference. The app persists EMPTY strings for
    /// auto-detect paths; an empty value must fall back to the default,
    /// not act as a literal path — with "" the prefix exclusions below
    /// degenerate (`hasPrefix("" + "/")` matches EVERY absolute path) and
    /// the scans silently lose every model. Reproduced 2026-09-30:
    /// discovery returned only oMLX while the app listed everything.
    /// Array-valued preference (e.g. `extraModelsDirs`).
    static func stringArray(_ key: String) -> [String] {
        (value(key) as? [String]) ?? []
    }
    static func path(_ key: String, default def: String) -> String {
        let v = string(key)
        return v.isEmpty ? def : v
    }
}

// MARK: - Model identity (must match app + CLI exactly)

/// First 12 hex chars of MD5 of the absolute path — identical to the app's
/// `perModelKey` and the CLI's `id_hash` (`md5 -q -s <path>`).
func idHash12(_ path: String) -> String {
    let digest = Insecure.MD5.hash(data: Data(path.utf8))
    return String(digest.map { String(format: "%02x", $0) }.joined().prefix(12))
}

func perModelValue(_ suffix: String, hash: String) -> Any? {
    Prefs.value("model.\(hash).\(suffix)")
}

// MARK: - Discovery (mirrors the CLI's list_all_models)

struct DiscoveredModel {
    let backend: String   // "GGUF" | "MLX" | "oMLX" | "MTPLX" | "DS4" | "mlx-serve" | "Splash" | "sushi"
    let path: String
    let name: String
    var hash: String { idHash12(path) }
}

func discoverModels() -> [DiscoveredModel] {
    let fm = FileManager.default
    var out: [DiscoveredModel] = []
    // oMLX root known up front so the generic MLX scan below can skip it.
    let omlxDir = Prefs.path("omlxModelDir", default: NSHomeDirectory() + "/AI/models/omlx")
    let ds4Dir = Prefs.path("ds4ModelDir", default: NSHomeDirectory() + "/Projects/ds4-metal/gguf")
    let mlxServeDir = Prefs.path("mlxServeModelDir", default: NSHomeDirectory() + "/.mlx-serve/models")
    let sushiDir = Prefs.path("sushiModelDir", default: NSHomeDirectory() + "/.sushi/models")
    let modelsDir = Prefs.path("modelsDir", default: NSHomeDirectory() + "/models")
    // Primary root plus any extra roots (UserDefaults `extraModelsDirs`).
    // Mirrors the app's refreshModels() and the CLI's list_all_models().
    var scanRoots: [String] = []
    if !modelsDir.isEmpty { scanRoots.append(modelsDir) }
    for extra in Prefs.stringArray("extraModelsDirs") {
        let e = (extra as NSString).expandingTildeInPath
        if !e.isEmpty, !scanRoots.contains(e) { scanRoots.append(e) }
    }
    for root in scanRoots where !root.isEmpty {
      if let en = fm.enumerator(atPath: root) {
        var mlxDirs = Set<String>()
        for case let rel as String in en {
            let base = (rel as NSString).lastPathComponent
            if base.hasPrefix(".") { continue }
            let full = root + "/" + rel
            if base.hasSuffix(".gguf") {
                // Exclusions must stay in sync with the CLI + Swift ggufEntry.
                if base.hasPrefix("mmproj-") || base.hasPrefix("mtp-")
                    || base.hasPrefix("dflash-")
                    || base.hasPrefix("modernbert-embed-") { continue }
                // The DS4 curated dir is owned by the DS4 scan below —
                // those GGUFs load only in ds4-server.
                if full.hasPrefix(ds4Dir + "/") { continue }
                out.append(DiscoveredModel(backend: "GGUF", path: full, name: base))
            } else if base == "config.json" {
                let dir = (full as NSString).deletingLastPathComponent
                if !mlxDirs.contains(dir),
                   !dir.hasPrefix(omlxDir + "/"),
                   !dir.hasPrefix(mlxServeDir + "/"),
                   !dir.hasPrefix(sushiDir + "/"),
                   let files = try? fm.contentsOfDirectory(atPath: dir),
                   files.contains(where: { $0.hasSuffix(".safetensors") }) {
                    // Skip MTPLX models (have mtplx_runtime.json) — they get .mtplx backend below.
                    if !files.contains(where: { $0.lowercased() == "mtplx_runtime.json" }) {
                        // Vision packs load in mlx_vlm.server, not mlx_lm.server:
                        // they carry processor_config.json or a vision_config block.
                        let hasProcessor = files.contains { $0.lowercased() == "processor_config.json" }
                        let cfgText = (try? String(contentsOfFile: dir + "/config.json", encoding: .utf8)) ?? ""
                        let isVLM = hasProcessor || cfgText.contains("\"vision_config\"")
                        mlxDirs.insert(dir)
                        out.append(DiscoveredModel(backend: isVLM ? "MLX-VLM" : "MLX", path: dir,
                                                   name: (dir as NSString).lastPathComponent))
                    }
                }
            }
        }
      }
    }

    // oMLX: models under the oMLX root (org/model nesting, depth <= 2).
    // One shared server on omlxPort serves all of them.
    if !omlxDir.isEmpty, fm.fileExists(atPath: omlxDir) {
        var visited = Set<String>()
        if let en = fm.enumerator(atPath: omlxDir) {
            for case let rel as String in en {
                let depth = rel.split(separator: "/").count
                guard depth <= 2 else { en.skipDescendants(); continue }
                if (rel as NSString).lastPathComponent.hasPrefix(".") { continue }
                let dir = omlxDir + "/" + rel
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                      !visited.contains(dir) else { continue }
                if let files = try? fm.contentsOfDirectory(atPath: dir),
                   files.contains(where: { $0.lowercased() == "config.json" }),
                   files.contains(where: { $0.lowercased().hasSuffix(".safetensors") }) {
                    visited.insert(dir)
                    out.append(DiscoveredModel(backend: "oMLX", path: dir,
                                               name: (dir as NSString).lastPathComponent))
                }
            }
        }
    }

    // MTPLX: directories with config.json + safetensors + mtplx_runtime.json.
    // These sit inside modelsDir but were excluded from the MLX scan above.
    if !modelsDir.isEmpty {
        if let en = fm.enumerator(atPath: modelsDir) {
            var mtplxDirs = Set<String>()
            for case let rel as String in en {
                guard !rel.contains("/.") else { continue }
                let full = modelsDir + "/" + rel
                if (rel as NSString).lastPathComponent == "mtplx_runtime.json" {
                    let dir = (full as NSString).deletingLastPathComponent
                    // Trees owned by a dedicated scan (oMLX / mlx-serve) are
                    // skipped: a pack staged inside the oMLX root belongs to
                    // the oMLX row — claiming it here double-lists the same
                    // path under two backends (reproduced 2026-09-26).
                    guard !mtplxDirs.contains(dir),
                          !dir.hasPrefix(omlxDir + "/"),
                          !dir.hasPrefix(mlxServeDir + "/"),
                          !dir.hasPrefix(sushiDir + "/") else { continue }
                    if let files = try? fm.contentsOfDirectory(atPath: dir),
                       files.contains(where: { $0.hasSuffix(".safetensors") }) {
                        mtplxDirs.insert(dir)
                        out.append(DiscoveredModel(backend: "MTPLX", path: dir,
                                                   name: (dir as NSString).lastPathComponent))
                    }
                }
            }
        }
    }
    // mlx-serve (ddalcu): one shared server serves every model under the
    // store root (org/model nesting, depth <= 2).
    if !mlxServeDir.isEmpty, fm.fileExists(atPath: mlxServeDir) {
        var visited = Set<String>()
        if let en = fm.enumerator(atPath: mlxServeDir) {
            for case let rel as String in en {
                let depth = rel.split(separator: "/").count
                guard depth <= 2 else { en.skipDescendants(); continue }
                if (rel as NSString).lastPathComponent.hasPrefix(".") { continue }
                let dir = mlxServeDir + "/" + rel
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                      !visited.contains(dir) else { continue }
                if let files = try? fm.contentsOfDirectory(atPath: dir) {
                    let names = files.map { $0.lowercased() }
                    // Plain MLX dir (config.json + root safetensors) OR a
                    // diffusers-style pipeline (weights in component
                    // subdirs, marked by model_index.json — e.g. Qwen-Image).
                    let isPlainMLX = names.contains("config.json")
                        && names.contains(where: { $0.hasSuffix(".safetensors") })
                    let isPipeline = names.contains("model_index.json")
                    if isPlainMLX || isPipeline {
                        visited.insert(dir)
                        out.append(DiscoveredModel(backend: "mlx-serve", path: dir,
                                                   name: (dir as NSString).lastPathComponent))
                    }
                }
            }
        }
    }

    // sushi (beamivalice/sushi): one shared server serves every model
    // under its store root (folder nesting, depth <= 2).
    if !sushiDir.isEmpty, fm.fileExists(atPath: sushiDir) {
        var visited = Set<String>()
        if let en = fm.enumerator(atPath: sushiDir) {
            for case let rel as String in en {
                let depth = rel.split(separator: "/").count
                guard depth <= 2 else { en.skipDescendants(); continue }
                if (rel as NSString).lastPathComponent.hasPrefix(".") { continue }
                let dir = sushiDir + "/" + rel
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue,
                      !visited.contains(dir) else { continue }
                if let files = try? fm.contentsOfDirectory(atPath: dir) {
                    let names = files.map { $0.lowercased() }
                    let isModel = names.contains("config.json")
                        && names.contains(where: { $0.hasSuffix(".safetensors") })
                    if isModel {
                        visited.insert(dir)
                        out.append(DiscoveredModel(backend: "sushi", path: dir,
                                                   name: (dir as NSString).lastPathComponent))
                    }
                }
            }
        }
    }

    // Strata (Niko1221/Strata): ONE run config (`strata-*.json`) per model,
    // each served by its own process. The config's own model_name is the
    // label the server answers to.
    let strataCfgDir = Prefs.path("strataConfigDir",
                                  default: Prefs.path("strataEngineDir",
                                                      default: NSHomeDirectory() + "/Projects/Strata"))
    if fm.fileExists(atPath: strataCfgDir),
       let files = try? fm.contentsOfDirectory(atPath: strataCfgDir) {
        for f in files where f.hasPrefix("strata-") && f.hasSuffix(".json") {
            let full = strataCfgDir + "/" + f
            var name = (f as NSString).deletingPathExtension
            if let d = fm.contents(atPath: full),
               let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
               let mn = o["model_name"] as? String, !mn.isEmpty { name = mn }
            out.append(DiscoveredModel(backend: "Strata", path: full, name: name))
        }
    }

    // Splash (paperniuk/splash M1/M2 fork): packages under the engine's own
    // install root (<org>/<repo> nesting, depth <= 2). Installed entries are
    // SYMLINKS into the shared HF cache — fileExists follows them, so both
    // the real and symlinked layout discovery works. ONE server per model;
    // the root is outside every other scan tree, so no exclusion is needed.
    let splashDir = Prefs.path("splashModelDir", default: NSHomeDirectory() + "/Library/Application Support/Splash/models")
    if !splashDir.isEmpty, fm.fileExists(atPath: splashDir) {
        let orgs = (try? fm.contentsOfDirectory(atPath: splashDir)) ?? []
        for org in orgs where !org.hasPrefix(".") {
            let orgPath = splashDir + "/" + org
            var isD: ObjCBool = false
            guard fm.fileExists(atPath: orgPath, isDirectory: &isD), isD.boolValue else { continue }
            let repos = (try? fm.contentsOfDirectory(atPath: orgPath)) ?? []
            for repo in repos where !repo.hasPrefix(".") {
                let dir = orgPath + "/" + repo
                var isP: ObjCBool = false
                guard fm.fileExists(atPath: dir, isDirectory: &isP), isP.boolValue else { continue }
                if let files = try? fm.contentsOfDirectory(atPath: dir) {
                    let names = files.map { $0.lowercased() }
                    // A Splash package is the engine's own layout:
                    // manifest.json (1.0.x pack) or model.json (1.3.x resolved
                    // upstream MLX/GGUF model) + target/ (layer weights).
                    if (names.contains("manifest.json") || names.contains("model.json")),
                       names.contains("target") {
                        out.append(DiscoveredModel(backend: "Splash", path: dir,
                                                   name: (dir as NSString).lastPathComponent))
                    }
                }
            }
        }
    }

    // DS4 (DwarfStar): curated GGUF dir, one server per model.
    if !ds4Dir.isEmpty, fm.fileExists(atPath: ds4Dir) {
        if let files = try? fm.contentsOfDirectory(atPath: ds4Dir) {
            for f in files {
                let l = f.lowercased()
                guard l.hasSuffix(".gguf") else { continue }
                guard !l.hasPrefix("mmproj-"), !l.contains("-ple-") else { continue }
                let full = ds4Dir + "/" + f
                // Skip the ds4flash.gguf convenience symlink.
                if let attrs = try? fm.attributesOfItem(atPath: full),
                   (attrs[.type] as? FileAttributeType) == .typeSymbolicLink { continue }
                out.append(DiscoveredModel(backend: "DS4", path: full, name: f))
            }
        }
    }
    return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
}

// MARK: - Name resolution (mirrors the CLI: substring, exact wins)

enum Resolution {
    case one(DiscoveredModel)
    case none
    case ambiguous([DiscoveredModel])
}

func resolveModel(_ query: String) -> Resolution {
    let all = discoverModels()
    let q = query.lowercased()
    if let exact = all.first(where: { $0.name.lowercased() == q }) { return .one(exact) }
    let matches = all.filter { $0.name.lowercased().contains(q) }
    switch matches.count {
    case 0: return .none
    case 1: return .one(matches[0])
    default: return .ambiguous(matches)
    }
}

// MARK: - Running processes (PID files + ps, same truth as CLI/app)

struct RunningModel {
    let hash: String
    let pid: Int32
    let port: Int
    let model: DiscoveredModel?   // nil = external / not in current scan
    let displayName: String
    let backend: String
    let ctxSize: Int?
    /// true = CLI/MCP launch (PID file exists, `llama unload` works);
    /// false = ps-discovered (app/manual launch — must be TERMed directly).
    let fromPidFile: Bool
}

/// Union of two truth sources (§3.5, same as the app's mergeExternalStates):
/// PID files written by the CLI/MCP, plus a full `ps` scan that catches
/// models the APP launched (it writes no PID files) or any other
/// llama-server / mlx_lm.server whose model path is in our scan tree.
func readRunning(models: [DiscoveredModel]) -> [RunningModel] {
    // Duplicate-tolerant on purpose: `Dictionary(uniqueKeysWithValues:)`
    // TRAPS ("Duplicate values for key") when a model is discovered twice
    // — e.g. a tree two scans both claim, or the shared-backend exclusion
    // regressing. That SIGTRAP killed the MCP mid-tool-call (diagnostic
    // report 2026-09-16 22:23, `_NativeDictionary.merge trappingOnDuplicates`).
    // Last write wins; presence is all the callers need.
    var byHash: [String: DiscoveredModel] = [:]
    var byPath: [String: DiscoveredModel] = [:]
    for m in models { byHash[m.hash] = m; byPath[m.path] = m }
    var out: [RunningModel] = []
    var seenPids = Set<Int32>()

    // Source 1: PID files (CLI/MCP launches).
    let pidsDir = llamaDir + "/pids"
    for f in (try? FileManager.default.contentsOfDirectory(atPath: pidsDir)) ?? []
    where f.hasSuffix(".pid") {
        // Stem is `<hash>` (legacy pre-8250ec5) or `<hash>.<basename>`
        // (current). Hash is always the first dot-separated component.
        let stem = String(f.dropLast(4))
        let hash = stem.split(separator: ".").first.map(String.init) ?? stem
        guard !hash.isEmpty,
              let content = try? String(contentsOfFile: pidsDir + "/" + f, encoding: .utf8),
              let first = content.split(separator: "\n").first,
              let pid = Int32(first.trimmingCharacters(in: .whitespaces)),
              pid > 1,                              // 0 = caller's process group, 1 = launchd
              kill(pid, 0) == 0 else { continue }   // stale PID file — skip

        let args = runCapture("/bin/ps", ["-o", "args=", "-p", "\(pid)"]) ?? ""
        let port = firstMatch(#"--port (\d+)"#, in: content).flatMap(Int.init)
            ?? firstMatch(#"--port (\d+)"#, in: args).flatMap(Int.init) ?? 0
        let ctx = firstMatch(#"--ctx-size (\d+)"#, in: args).flatMap(Int.init)
        let model = byHash[hash]
        let name = model?.name
            ?? firstMatch(#"(?:-m|--model) (\S+)"#, in: args)
                .map { ($0 as NSString).lastPathComponent }
            ?? hash
        let backend = model?.backend ?? (args.contains("mlx") ? "MLX" : "GGUF")
        out.append(RunningModel(hash: hash, pid: pid, port: port, model: model,
                                displayName: name, backend: backend, ctxSize: ctx,
                                fromPidFile: true))
        seenPids.insert(pid)
    }

    // Source 2: ps scan for servers whose model path is in our tree.
    if let psOut = runCapture("/bin/ps", ["ax", "-o", "pid=,args="]) {
        for line in psOut.split(separator: "\n") {
            let text = String(line).trimmingCharacters(in: .whitespaces)
            guard text.contains("llama-server") || text.contains("mlx_lm")
                || text.contains("mlx_vlm")
                || text.contains("omlx serve") || text.contains("omlx-server")
                || text.contains("mtplx.server") || text.contains("mtplx serve")
                || text.contains("ds4-server")
                || (text.contains("Splash-M1/") && text.contains("server.py"))
                || (text.contains("serve/server.py") && text.contains("--config"))
                || text.range(of: #"^\d+\s+(?:\S*/)?mlx-serve\s+serve(\s|$)"#, options: .regularExpression) != nil
                || text.range(of: #"^\d+\s+(?:\S*/)?sushi\s+serve(\s|$)"#, options: .regularExpression) != nil else { continue }
            guard let sp = text.firstIndex(of: " "), let pid = Int32(text[..<sp]),
                  !seenPids.contains(pid) else { continue }
            let args = String(text[sp...])

            // oMLX: ONE server serves every model under the oMLX root.
            // The process renames itself to `omlx-server`, so match both
            // spellings — matching only `omlx serve` missed the renamed
            // process entirely.
            // Residency, not process liveness: report only the models the
            // server reports as loaded (GET /v1/models/status — the plain
            // /v1/models list carries no loaded flag and is ASCII-sorted,
            // so order must never be read as truth). A failed probe falls
            // back to reporting all (presence-only).
            if args.contains("omlx serve") || args.contains("omlx-server") {
                let omlxModels = models.filter { $0.backend == "oMLX" }
                guard !omlxModels.isEmpty else { continue }
                seenPids.insert(pid)
                let port = Prefs.int("omlxPort", default: 8000)
                let loaded = omlxLoadedIds(port: port)
                for m in omlxModels {
                    if let loaded = loaded,
                       !loaded.contains(omlxModelId(forPath: m.path)),
                       !loaded.contains((m.path as NSString).lastPathComponent) { continue }
                    out.append(RunningModel(hash: m.hash, pid: pid, port: port, model: m,
                                            displayName: m.name, backend: "oMLX", ctxSize: nil,
                                            fromPidFile: false))
                }
                continue
            }

            // mlx-serve: ONE server serves every model in its store.
            // Anchored on the REAL argv (`.../mlx-serve serve` as the
            // command token) — text merely mentioning the string (grep,
            // shell wrappers) must not be adopted as a server.
            if text.range(of: #"^\d+\s+(?:\S*/)?mlx-serve\s+serve(\s|$)"#, options: .regularExpression) != nil {
                let msModels = models.filter { $0.backend == "mlx-serve" }
                guard !msModels.isEmpty else { continue }
                seenPids.insert(pid)
                var msPort = Prefs.int("mlxServePort", default: 11234)
                if let p = firstMatch(#"--port (\d+)"#, in: args).flatMap(Int.init) { msPort = p }
                // Residency, not process liveness: the shared server is
                // always-on and loads models from disk lazily, so report
                // only the models it actually has loaded. A failed probe
                // falls back to reporting all (presence-only).
                let loaded = mlxServeLoadedIds(port: msPort)
                for m in msModels {
                    if let loaded = loaded,
                       !loaded.contains(mlxServeStoreId(forPath: m.path)),
                       !loaded.contains((m.path as NSString).lastPathComponent) { continue }
                    out.append(RunningModel(hash: m.hash, pid: pid, port: msPort, model: m,
                                            displayName: m.name, backend: "mlx-serve", ctxSize: nil,
                                            fromPidFile: false))
                }
                continue
            }

            // sushi: same shape as mlx-serve — ONE server serves every
            // model in its store; report only the models it actually has
            // loaded (residency, not process liveness). Anchored on the
            // REAL argv (`.../sushi serve` as the command token).
            if text.range(of: #"^\d+\s+(?:\S*/)?sushi\s+serve(\s|$)"#, options: .regularExpression) != nil {
                let shModels = models.filter { $0.backend == "sushi" }
                guard !shModels.isEmpty else { continue }
                seenPids.insert(pid)
                var shPort = Prefs.int("sushiPort", default: 12345)
                if let p = firstMatch(#"--port (\d+)"#, in: args).flatMap(Int.init) { shPort = p }
                let loaded = sushiLoadedIds(port: shPort)
                for m in shModels {
                    if let loaded = loaded,
                       !loaded.contains(sushiStoreId(forPath: m.path)),
                       !loaded.contains((m.path as NSString).lastPathComponent) { continue }
                    out.append(RunningModel(hash: m.hash, pid: pid, port: shPort, model: m,
                                            displayName: m.name, backend: "sushi", ctxSize: nil,
                                            fromPidFile: false))
                }
                continue
            }

            // Strata: ONE process per run config, so argv's --config path
            // identifies the row. Residency comes from /v1/models
            // (`status.value == "loaded"`) — the engine answers while the
            // model is unloaded and reloads it on the next request.
            if args.contains("serve/server.py") && args.contains("--config") {
                var stPort = Prefs.int("strataPort", default: 13000)
                if let p = firstMatch(#"--port (\d+)"#, in: args).flatMap(Int.init) { stPort = p }
                guard let cfg = firstMatch(#"--config (\S+)"#, in: args) else { continue }
                guard strataModelLoaded(port: stPort) else { continue }
                guard let m = models.first(where: { $0.backend == "Strata" && $0.path == cfg }) else { continue }
                seenPids.insert(pid)
                out.append(RunningModel(hash: m.hash, pid: pid, port: stPort, model: m,
                                        displayName: m.name, backend: "Strata", ctxSize: nil,
                                        fromPidFile: false))
                continue
            }

            // Splash (paperniuk/splash M1/M2 fork): the launcher execs as
            // `python3 -u …/Splash-M1/<ver>/server/server.py <model>/target
            // <model>/draft … --model org/repo --port N`. Only the server
            // line carries `server.py` (the `serve-native` engine child has
            // no port) — one pid per server. The model DIR is the positional
            // `<…>/Splash/models/<org>/<repo>`; map it to a discovered entry.
            if args.contains("Splash-M1/") && args.contains("server.py") {
                // Root-anchored on purpose — same fix as
                // ServerManager.collectExternalStatesFromPS: the old lazy
                // regex `(/.+?Splash/models/[^ ]+?)/target` anchored on the
                // first "/" of the argv and swallowed the interpreter path,
                // so the Splash server never mapped to a model.
                let splashRoot = Prefs.path("splashModelDir",
                    default: NSHomeDirectory() + "/Library/Application Support/Splash/models")
                var splashDir: String?
                if let rr = args.range(of: splashRoot + "/") {
                    var comp = String(args[rr.upperBound...].prefix(while: { $0 != " " }))
                    if comp.hasSuffix("/target") { comp.removeLast("/target".count) }
                    if !comp.isEmpty { splashDir = splashRoot + "/" + comp }
                }
                guard let dir = splashDir, let model = byPath[dir] else { continue }
                seenPids.insert(pid)
                let port = firstMatch(#"--port (\d+)"#, in: args).flatMap(Int.init) ?? 0
                out.append(RunningModel(hash: model.hash, pid: pid, port: port, model: model,
                                        displayName: model.name, backend: model.backend, ctxSize: nil,
                                        fromPidFile: false))
                continue
            }

            // MTPLX: the argv carries `-P -m mtplx.server.openai` BEFORE
            // `--model <dir>` — the generic `(?:-m|--model)` first match
            // would capture "mtplx.server.openai" and never map to a
            // model. Use the explicit `--model` form for mtplx lines.
            let pathPattern = (args.contains("mtplx.server") || args.contains("mtplx serve"))
                ? #"--model (\S+)"#
                : (args.contains("ds4-server") ? #"-m (\/.+?\.gguf)"# : #"(?:-m|--model) (\S+)"#)
            guard let path = firstMatch(pathPattern, in: args),
                  let model = byPath[path] else { continue }   // not one of ours
            let port = firstMatch(#"--port (\d+)"#, in: args).flatMap(Int.init) ?? 0
            let ctx = firstMatch(#"--ctx-size (\d+)"#, in: args).flatMap(Int.init)
                ?? firstMatch(#"--ctx (\d+)"#, in: args).flatMap(Int.init)
            out.append(RunningModel(hash: model.hash, pid: pid, port: port, model: model,
                                    displayName: model.name, backend: model.backend, ctxSize: ctx,
                                    fromPidFile: false))
            seenPids.insert(pid)
        }
    }
    return out.sorted { $0.port < $1.port }
}

func firstMatch(_ pattern: String, in text: String) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
          m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
    return String(text[r])
}

// MARK: - Health probe

/// llama-server serves /health; mlx_lm.server, oMLX, DS4, mlx-serve and
/// Splash serve /v1/models (§3.3).
func probeHealthy(port: Int, backend: String) -> Bool {
    let path = (backend == "MLX" || backend == "oMLX" || backend == "DS4" || backend == "mlx-serve" || backend == "Splash" || backend == "sushi" || backend == "Strata") ? "/v1/models" : "/health"
    guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else { return false }
    var req = URLRequest(url: url)
    req.timeoutInterval = 2.0
    var ok = false
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { _, resp, _ in
        if let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) { ok = true }
        sem.signal()
    }.resume()
    _ = sem.wait(timeout: .now() + 3.0)
    return ok
}

// MARK: - mlx-serve residency

/// Store-relative id the mlx-serve API uses (`org/model` under the store
/// root). Must mirror the app's `mlxServeModelId`.
func mlxServeStoreId(forPath path: String) -> String {
    let root = Prefs.path("mlxServeModelDir", default: NSHomeDirectory() + "/.mlx-serve/models")
    if path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
    return (path as NSString).lastPathComponent
}

/// Model ids currently RESIDENT on a mlx-serve server (GET /v1/models,
/// `loaded == true`). The store serves every model from ONE always-on
/// process and loads them lazily, so "server is up" says nothing about a
/// given model — residency is the truth. nil when the probe failed:
/// callers must then fall back to presence-only, never read "unknown" as
/// "unloaded".
func mlxServeLoadedIds(port: Int) -> Set<String>? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
    var req = URLRequest(url: url)
    req.timeoutInterval = 2.0
    let sem = DispatchSemaphore(value: 0)
    var ids: Set<String>? = nil
    URLSession.shared.dataTask(with: req) { data, resp, _ in
        defer { sem.signal() }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]] else { return }
        var loaded = Set<String>()
        for m in arr where (m["loaded"] as? Bool) == true {
            if let id = m["id"] as? String { loaded.insert(id) }
        }
        ids = loaded
    }.resume()
    _ = sem.wait(timeout: .now() + 3.0)
    return ids
}

// MARK: - sushi residency

/// Store-relative id the sushi API uses (path under the store root).
/// Must mirror the app's `sushiModelId`.
func sushiStoreId(forPath path: String) -> String {
    let root = Prefs.path("sushiModelDir", default: NSHomeDirectory() + "/.sushi/models")
    if path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
    return (path as NSString).lastPathComponent
}

/// Model ids currently RESIDENT on a sushi server (GET /v1/models,
/// `loaded == true`). The store serves every model from ONE process and
/// loads them lazily, so "server is up" says nothing about a given model
/// — residency is the truth. nil when the probe failed: callers must
/// then fall back to presence-only, never read "unknown" as "unloaded".
func sushiLoadedIds(port: Int) -> Set<String>? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return nil }
    var req = URLRequest(url: url)
    req.timeoutInterval = 2.0
    let sem = DispatchSemaphore(value: 0)
    var ids: Set<String>? = nil
    URLSession.shared.dataTask(with: req) { data, resp, _ in
        defer { sem.signal() }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]] else { return }
        var loaded = Set<String>()
        for m in arr where (m["loaded"] as? Bool) == true {
            if let id = m["id"] as? String { loaded.insert(id) }
        }
        ids = loaded
    }.resume()
    _ = sem.wait(timeout: .now() + 3.0)
    return ids
}

// MARK: - Strata residency

/// Is the Strata server on `port` reporting its model LOADED? The engine
/// answers /v1/models while unloaded (`auto_load` reloads on the next
/// request), so a live port alone must never be read as "running".
func strataModelLoaded(port: Int) -> Bool {
    guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return false }
    var req = URLRequest(url: url)
    req.timeoutInterval = 2.0
    let sem = DispatchSemaphore(value: 0)
    var loaded = false
    URLSession.shared.dataTask(with: req) { data, resp, _ in
        defer { sem.signal() }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]],
              let first = arr.first,
              let status = first["status"] as? [String: Any] else { return }
        loaded = (status["value"] as? String) == "loaded"
    }.resume()
    _ = sem.wait(timeout: .now() + 3.0)
    return loaded
}

// MARK: - oMLX residency

/// Store-relative id the oMLX server uses for `path` (oMLX reports model
/// ids as the directory name for root-level models; nested org/model
/// trees use the store-relative path). Must mirror the app's
/// `omlxModelId`.
func omlxModelId(forPath path: String) -> String {
    let root = Prefs.path("omlxModelDir", default: NSHomeDirectory() + "/AI/models/omlx")
    if path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
    return (path as NSString).lastPathComponent
}

/// Model ids currently RESIDENT on the oMLX server (GET /v1/models/status,
/// `loaded == true`). ONE server serves every model under its root and
/// loads them lazily, so "server is up" says nothing about a given model —
/// residency is the truth. The plain /v1/models list carries no per-model
/// loaded flag and is ASCII-sorted, so its order must never be read as
/// truth. nil when the probe failed: callers must then fall back to
/// presence-only, never read "unknown" as "unloaded".
func omlxLoadedIds(port: Int) -> Set<String>? {
    guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models/status") else { return nil }
    var req = URLRequest(url: url)
    req.timeoutInterval = 2.0
    let sem = DispatchSemaphore(value: 0)
    var ids: Set<String>? = nil
    URLSession.shared.dataTask(with: req) { data, resp, _ in
        defer { sem.signal() }
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let data = data,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["models"] as? [[String: Any]] else { return }
        var loaded = Set<String>()
        for m in arr where (m["loaded"] as? Bool) == true {
            if let id = m["id"] as? String { loaded.insert(id) }
        }
        ids = loaded
    }.resume()
    _ = sem.wait(timeout: .now() + 3.0)
    return ids
}

// MARK: - Port occupancy (lsof)

func listeningPorts() -> [Int: String] {
    // pid→command for LISTEN sockets in the scan range.
    guard let out = runCapture("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]) else {
        return [:]
    }
    var ports: [Int: String] = [:]
    var pid = "", cmd = ""
    for line in out.split(separator: "\n") {
        let tag = line.first
        let val = String(line.dropFirst())
        switch tag {
        case "p": pid = val
        case "c": cmd = val
        case "n":
            if let colon = val.lastIndex(of: ":"), let port = Int(val[val.index(after: colon)...]) {
                ports[port] = "pid \(pid) (\(cmd))"
            }
        default: break
        }
    }
    return ports
}

// MARK: - State snapshot (§3.3 — embedded in every response)

func stateSnapshot() -> [String: Any] {
    Prefs.sync()
    let models = discoverModels()
    let running = readRunning(models: models)
    let metrics = SystemMetrics.read()
    let defaultPort = Prefs.int("defaultPort", default: 8080)

    var runningJson: [[String: Any]] = []
    for r in running {
        var entry: [String: Any] = [
            "name": r.displayName,
            "backend": r.backend,
            "port": r.port,
            "endpoint": "http://127.0.0.1:\(r.port)/v1",
            "pid": Int(r.pid),
            "state": probeHealthy(port: r.port, backend: r.backend) ? "ready" : "starting",
            "pinned": (perModelValue("pinned", hash: r.hash) as? Bool) ?? false,
        ]
        if let ctx = r.ctxSize { entry["ctx_size"] = ctx }
        if let rss = SystemMetrics.rssBytes(pid: r.pid) { entry["actual_rss"] = humanBytes(rss) }
        if let m = r.model {
            let est = FootprintEstimator.estimate(model: m, ctxSize: r.ctxSize ?? Prefs.int("defaultCtxSize", default: 4096))
            entry["estimated_footprint"] = humanBytes(est.footprint)
            if let mcw = est.maxContextWindow { entry["max_context_window"] = mcw }
        }
        runningJson.append(entry)
    }

    // Port map over the scan range [defaultPort, defaultPort+200],
    // plus the oMLX shared port (fixed at 8000 by convention, usually
    // outside the llama.cpp scan range).
    let omlxPort = Prefs.int("omlxPort", default: 8000)
    let ds4Port = Prefs.int("ds4Port", default: 8090)
    let mlxServePort = Prefs.int("mlxServePort", default: 11234)
    let splashPort = Prefs.int("splashPort", default: 8095)
    let sushiPort = Prefs.int("sushiPort", default: 12345)
    var portLo = defaultPort
    var portHi = defaultPort + 200
    if omlxPort < portLo { portLo = omlxPort }
    if omlxPort > portHi { portHi = omlxPort }
    if ds4Port < portLo { portLo = ds4Port }
    if ds4Port > portHi { portHi = ds4Port }
    if mlxServePort < portLo { portLo = mlxServePort }
    if mlxServePort > portHi { portHi = mlxServePort }
    if splashPort < portLo { portLo = splashPort }
    if splashPort > portHi { portHi = splashPort }
    if sushiPort < portLo { portLo = sushiPort }
    if sushiPort > portHi { portHi = sushiPort }
    let strataPort = Prefs.int("strataPort", default: 13000)
    if strataPort < portLo { portLo = strataPort }
    if strataPort > portHi { portHi = strataPort }
    // A shared server (mlx-serve, oMLX) maps onto EVERY model it serves,
    // so several Running entries can share one port — build the map
    // tolerantly (first wins) instead of trapping on a duplicate key.
    var ourPorts: [Int: String] = [:]
    for r in running where ourPorts[r.port] == nil { ourPorts[r.port] = r.displayName }
    var portsJson: [String: Any] = [:]
    var nextFree = defaultPort
    let external = listeningPorts()
    for (port, occupant) in external where port >= portLo && port <= portHi {
        if let name = ourPorts[port] {
            portsJson["\(port)"] = ["occupied_by": name, "source": "lm-switcher"]
        } else {
            portsJson["\(port)"] = ["occupied_by": occupant, "source": "external"]
        }
    }
    while portsJson["\(nextFree)"] != nil || ourPorts[nextFree] != nil { nextFree += 1 }
    portsJson["next_free"] = nextFree

    return [
        "running": runningJson,
        "ports": portsJson,
        "system": [
            "ram_total": humanBytes(metrics.ramTotal),
            "ram_used": humanBytes(metrics.ramUsed),
            "ram_available": humanBytes(metrics.ramAvailable),
            "memory_pressure": metrics.memoryPressure,
            "swap_total": humanBytes(metrics.swapTotal),
            "swap_used": humanBytes(metrics.swapUsed),
            "allow_swap_loads": Prefs.bool("allowSwapLoads"),
        ] as [String: Any],
    ]
}
