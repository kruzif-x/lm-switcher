// =============================================================================
//  DomainTypes.swift
//  LM Switcher — value types shared across the app
// =============================================================================
//  ModelBackend, ModelEntry, ModelState, and AppSettings. Extracted from the
//  former single-file LlamaMenubarApp.swift (audit A-1: split >3000-line file).
// =============================================================================

import Foundation


// MARK: - Model Domain Types
// -----------------------------------------------------------------------------
//  These types model the things this app cares about: which model engines
//  (backends) we support, the model entries themselves, and their runtime
//  state.

// MARK:   ModelBackend
/// Distinguishes the model file format / inference engine.
// MARK: - Model name parsing (redesign Phase 2)
//
//  Model filenames carry the metadata users scan for — family, size,
//  quant — but read as noise ("cerebras_Qwen3-Coder-REAP-25B-A3B-
//  Q4_K_M.gguf"). Parse them into a display name + quant token; the
//  raw name stays available as a tooltip. Best-effort: any surprise
//  falls back to the raw name with no quant chip.

struct ParsedModelName {
    let display: String
    let quant: String?      // "Q4_K_M", "Q8_0", "OQ4", "4-BIT", …
}

func parseModelName(_ raw: String) -> ParsedModelName {
    var name = raw
    for ext in [".gguf", ".GGUF"] where name.hasSuffix(ext) {
        name = String(name.dropLast(ext.count))
    }

    // Quant token FIRST — its underscores (q5_k_m) would otherwise fool
    // the publisher-prefix heuristic below. Last match wins (quants sit
    // near the end). Covers Q4_K_M / Q8_0 / IQ4_XS / oQ4 / 4-bit / f16.
    var quant: String? = nil
    let pattern = #"(?i)(?:^|[-_.])((?:i|o)?q\d(?:_[a-z0-9]+)*|\d+-?bit|b?f16)(?=$|[-_.])"#
    if let re = try? NSRegularExpression(pattern: pattern) {
        let ns = name as NSString
        let matches = re.matches(in: name, range: NSRange(location: 0, length: ns.length))
        if let m = matches.last, m.numberOfRanges > 1 {
            quant = ns.substring(with: m.range(at: 1)).uppercased()
            // Remove the token plus its leading separator from the name.
            name = ns.replacingCharacters(in: m.range, with: "")
        }
    }

    // Publisher prefix ("cerebras_", "deepreinforce-ai_"): strip when the
    // part before the first underscore is all lowercase slug characters.
    if let us = name.firstIndex(of: "_") {
        let prefix = name[..<us]
        let slugSet = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        if !prefix.isEmpty, name.index(after: us) < name.endIndex,
           prefix.unicodeScalars.allSatisfy({ slugSet.contains($0) }) {
            name = String(name[name.index(after: us)...])
        }
    }

    // Tokenize on "-", drop noise tokens, rejoin with spaces.
    let noise: Set<String> = ["ud", "imat", "gguf", "mlx"]
    let tokens = name.split(whereSeparator: { $0 == "-" })
        .map(String.init)
        .filter { !$0.isEmpty && !noise.contains($0.lowercased()) }
    let display = tokens.joined(separator: " ")
        .trimmingCharacters(in: .whitespaces)

    guard display.count >= 3 else { return ParsedModelName(display: raw, quant: nil) }
    return ParsedModelName(display: display, quant: quant)
}


/// Each backend has its own launch command and SF Symbol icon.
enum ModelBackend: String, CaseIterable, Identifiable {
    /// GGUF format (used by `llama.cpp` / `llama-server`). One file per model.
    case gguf = "GGUF"
    /// Apple MLX format. A directory containing `*.safetensors` and
    /// `config.json`. Served by `mlx_lm.server`.
    case mlx = "MLX"
    /// Vision-capable Apple MLX model (mlx-vlm). Same on-disk shape as
    /// `.mlx` plus a `processor_config.json` (image preprocessing) or a
    /// `vision_config` block in `config.json`. Served by `mlx_vlm.server`
    /// — `mlx_lm.server` cannot load VLM architectures such as
    /// `deepseekocr` (it has no vision tower, projector or image tokens).
    case mlxvlm = "MLX-VLM"
    /// oMLX server (jundot/omlx). One `omlx serve --model-dir` process
    /// serves every model under the oMLX model directory on a single
    /// port (default 8000). MTP/VLM settings live in oMLX's own
    /// `~/.omlx/model_settings.json`, not in this app.
    case omlx = "oMLX"
    /// MTPLX server (mtplx). Serves one model with native MTP speculative
    /// decoding. Requires `mtplx_runtime.json` in the model directory.
    /// Binary is `mtplx serve` (installed via pip, typically in the
    /// oMLX env or a dedicated venv).
    case mtplx = "MTPLX"
    /// DwarfStar (ds4-server). A purpose-built Metal engine serving
    /// curated GGUF models (DeepSeek V4 Flash/PRO, GLM 5.x,
    /// Qwen3.8-Flash-Next). One server per model; Qwen3.8 models also
    /// require their external PLE n-gram sidecar (passed as --ple).
    case ds4 = "DS4"
    /// mlx-serve (ddalcu) — native Zig server sharing ONE process across
    /// every model in its store (`~/.mlx-serve/models`), served on
    /// `mlxServePort` (11234 by convention). OpenAI/Anthropic/Ollama
    /// compatible; models load on demand, unload model-by-model via
    /// POST /v1/unload-model. A LaunchAgent usually keeps it running.
    case mlxserve = "mlx-serve"
    /// Splash (paperniuk/splash — the M1/M2 fork of incoai/splash): a
    /// Metal inference engine with register-matrix kernels. ONE server
    /// per model (like MTPLX); models are Hugging Face "Splash packages"
    /// installed under the engine's own root
    /// (`~/Library/Application Support/Splash/models/<org>/<repo>`,
    /// symlinked into the shared HF cache). Binary: `splash-m1`.
    case splash = "Splash"
    /// sushi (beamivalice/sushi) — the mlx-serve fork serving EXL3/affine
    /// "sushi quants". ONE shared server serves every model in its store
    /// (`~/.sushi/models`) on `sushiPort` (12345 by convention). Models
    /// load on demand; unload frees one model via POST /v1/unload-model
    /// and the server stays up.
    case sushi = "sushi"
    /// Strata (Niko1221/Strata) — its own Metal engine that runs
    /// Qwen3.8-Flash-Next GGUF packs on Apple Silicon. ONE server process
    /// per model: the run config (`strata-<model>.json`) names the pack,
    /// the engine binary and the decode flags, and the server loads that
    /// model at startup. Model-level free/reload afterwards via
    /// POST /v1/unload and /v1/load (`auto_load` reloads on the next
    /// request). Runs from its own venv (`<engine>/.venv/bin/python
    /// serve/server.py --engine strata --config <cfg>`).
    case strata = "Strata"

    /// `Identifiable` conformance uses the raw value (e.g. "GGUF").
    var id: String { rawValue }

    /// The SF Symbol used to represent this backend in the UI.
    /// `doc.text` for GGUF (a generic file icon).
    /// `cpu`      for MLX (a chip icon, evoking Apple Silicon).
    /// `server.rack` for oMLX (a multi-model server).
    /// `forward` for MTPLX (fast-forward icon).
    var sfSymbol: String {
        switch self {
        case .gguf: return "doc.text"
        case .mlx: return "cpu"
        case .mlxvlm: return "eye"
        case .omlx: return "server.rack"
        case .mtplx: return "forward"
        case .ds4: return "star"
        case .mlxserve: return "bolt.horizontal"
        case .splash: return "drop"
        case .sushi: return "fish"
        case .strata: return "square.stack.3d.up"
        }
    }
}

// MARK:   ModelEntry
/// A discovered model on disk. This is a *value type* — instances are
/// immutable. The `id` is the absolute path, which is stable across launches
/// (a model's name/filename doesn't change unless the file moves).
///
/// Used as the element type of `ServerManager.models` and as the parameter
/// for `loadModel` / `unloadModel`.
struct ModelEntry: Identifiable, Hashable {

    /// Stable unique identifier. Currently the absolute path, which is
    /// unique and survives across app launches.
    let id: String

    /// Human-readable name shown in menus. Usually the filename for GGUF,
    /// the directory name for MLX.
    let name: String

    /// Where the model lives on disk:
    /// - For GGUF: a file URL pointing at the `.gguf` file.
    /// - For MLX: a directory URL pointing at the model directory.
    let path: URL

    /// Which backend the model belongs to.
    let backend: ModelBackend

    // MARK:   Hashable / Equatable
    // Two entries are equal iff their ids match. We only hash the id, not
    // the full URL, for performance and stability.

    static func == (lhs: ModelEntry, rhs: ModelEntry) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK:   ModelState
/// Runtime state for a single model: whether it's running, its PID, port,
/// context size, and any extra args. Stored in `ServerManager.modelStates`
/// keyed by `ModelEntry.id`.
///
/// This is a *mutable* struct (despite being in SwiftUI land) because it's
/// stored in a dictionary in a class; SwiftUI views observe the class's
/// `@Observable` properties, so changes propagate.
struct ModelState {
    /// True if the server process for this model is currently running.
    var isRunning: Bool = false

    /// PID of the running process. `nil` when not running.
    var pid: Int32? = nil

    /// TCP port the server is listening on.
    var port: Int = 0

    /// Context size (in tokens) the server was started with.
    var ctxSize: Int = 0

    /// Last spawn/runtime error for this model, if any. Set when
    /// `Process.run()` throws (e.g. wrong binary path). Surfaced in the
    /// menu so the user gets feedback instead of a silent no-op. Cleared
    /// on a successful load. `nil` when there's nothing to report.
    var lastError: String? = nil
}


/// One MCP-agent action (load/unload), drained from events.jsonl and
/// retained for the menu's Agent Activity view (redesign Phase 5).
/// Independent of the "Notify on agent actions" toggle — that controls
/// whether a macOS notification is also POSTED, not whether history is
/// kept for this on-demand feed.
struct AgentEvent: Identifiable {
    let id = UUID()
    let action: String     // "loaded" | "unloaded"
    let model: String      // raw filename, as the MCP wrote it
    let port: Int?
    let timestamp: Date
}


// MARK:   AppSettings
// -----------------------------------------------------------------------------
//  Plain data type for global app settings. Mutated in place by both
//  the SwiftUI views and the companion CLI (via UserDefaults).

struct AppSettings {
    /// Root directory to scan for models (recursively).
    var modelsDir: String = ""

    /// Extra root directories scanned in addition to `modelsDir`. Lets
    /// local-only GGUFs stay visible while the primary root lives on an
    /// external volume (one llama.cpp app, several directories).
    var extraModelsDirs: [String] = []

    /// Default TCP port. Used when a model has no per-model port set.
    var defaultPort: Int = 8080

    /// Default context size in tokens. Used when a model has no per-model
    /// context size set.
    var defaultCtxSize: Int = 4096

    /// Absolute path to the `llama-server` binary.
    var llamaServerPath: String = "/opt/homebrew/bin/llama-server"

    /// Absolute path to the `mlx_lm.server` entry point script.
    var mlxServerPath: String = ""

    /// Absolute path to the `mlx_vlm.server` entry point script (vision
    /// models: image/video input). Empty = auto-resolve (`which`, then the
    /// Python user-install bins, then common venv locations).
    var mlxVlmServerPath: String = ""

    /// Absolute path to the `omlx` binary (oMLX server). Empty = auto-resolve
    /// (default: `/opt/homebrew/bin/omlx`, else `/usr/local/bin/omlx`,
    /// else `omlx` from PATH).
    var omlxServerPath: String = ""

    /// Root directory scanned for oMLX-served models (model subdirectories
    /// containing `config.json` + `*.safetensors`). Empty = `~/models/omlx`.
    var omlxModelDir: String = ""

    /// TCP port for the single oMLX server (all oMLX models share it).
    var omlxPort: Int = 8000

    /// Absolute path to the `mtplx` binary. Empty = auto-resolve
    /// (prefer: `~/AI/envs/omlx-env/bin/mtplx`, else PATH).
    var mtplxServerPath: String = ""

    /// TCP port for MTPLX server instances.
    var mtplxPort: Int = 8085

    /// MTPLX draft depth (1-3). Recommended: 3.
    var mtplxDepth: Int = 3

    /// MTPLX profile: turbo, sustained, exact, etc.
    var mtplxProfile: String = "turbo"

    /// Absolute path to the `ds4-server` binary (DwarfStar engine).
    /// Empty = auto-resolve (`~/Projects/ds4-metal/ds4-server`, then PATH).
    var ds4ServerPath: String = ""

    /// Directory scanned for ds4-served GGUFs (the ds4-metal checkout's
    /// `gguf/` directory by default). DS4 serves curated model files
    /// only — llama.cpp-compatible GGUFs are not loadable by ds4-server.
    var ds4ModelDir: String = ""

    /// TCP port for DS4 server instances. Default 8090 — clear of
    /// llama.cpp (defaultPort, 8080), MTPLX (8085) and oMLX (8000).
    var ds4Port: Int = 8090

    /// Absolute path to the `mlx-serve` binary (ddalcu/mlx-serve). Empty =
    /// auto-resolve (`~/AI/tools/mlx-serve/current/mlx-serve`, then
    /// `/opt/homebrew/bin/mlx-serve`, then PATH).
    var mlxServeServerPath: String = ""

    /// Root directory scanned for mlx-serve models (default
    /// `~/.mlx-serve/models` — the store shared with the MLX Core app).
    var mlxServeModelDir: String = ""

    /// TCP port for the shared mlx-serve server. Default 11234 (mlx-serve's
    /// own convention — clear of llama.cpp 8080, oMLX 8000, MTPLX 8085,
    /// DS4 8090).
    var mlxServePort: Int = 11234

    /// Absolute path to the `splash-m1` launcher (paperniuk/splash M1/M2
    /// fork). Empty = auto-resolve (`/opt/homebrew/bin/splash-m1`, then
    /// `~/.local/bin/splash-m1`, then PATH).
    var splashServerPath: String = ""

    /// Root scanned for Splash packages (default
    /// `~/Library/Application Support/Splash/models` — the engine's own
    /// install root, `<org>/<repo>` nesting). Splash serves only those
    /// HF-installed packages; plain GGUF/MLX checkpoints cannot load.
    var splashModelDir: String = ""

    /// TCP port for Splash server instances. Default 8095 — clear of
    /// llama.cpp 8080, oMLX 8000, MTPLX 8085, DS4 8090, mlx-serve 11234.
    /// One server per model (like MTPLX); per-model port overrides win,
    /// so set one to run two Splash models at once.
    var splashPort: Int = 8095

    /// Absolute path to the `sushi` binary (beamivalice/sushi — the
    /// mlx-serve fork). Empty = auto-resolve (/opt/homebrew/bin/sushi,
    /// then ~/.local/bin/sushi, then PATH).
    var sushiServerPath: String = ""

    /// Root directory scanned for sushi models (default `~/.sushi/models`
    /// — sushi's own store, folder nesting up to 2).
    var sushiModelDir: String = ""

    /// TCP port for the shared sushi server. Default 12345 (sushi's own
    /// convention — clear of llama.cpp 8080, oMLX 8000, MTPLX 8085,
    /// DS4 8090, Splash 8095, mlx-serve 11234).
    var sushiPort: Int = 12345

    /// Root of the Strata checkout (`serve/server.py`, `.venv/bin/python`,
    /// `build-metal/strata`, and the `strata-<model>.json` run configs).
    /// Empty = `~/Projects/Strata`.
    var strataEngineDir: String = ""

    /// Directory scanned for Strata run configs (`strata-*.json`). Empty =
    /// the engine root, where `setup.sh` writes them.
    var strataConfigDir: String = ""

    /// TCP port for a Strata server. Default 13000 — clear of llama.cpp
    /// 8080, oMLX 8000, MTPLX 8085, DS4 8090, Splash 8095, mlx-serve 11234,
    /// sushi 12345 and Strata's own 8080 default. One server per model, so
    /// a per-model port override lets two Strata configs run at once.
    var strataPort: Int = 13000

    /// Free-form string of extra args passed to every server process.
    /// Parsed with `parseArgs` in `ServerManager` to handle quoting.
    var globalExtraArgs: String = ""

    /// Optional path to a custom chat template file (.jinja or .json).
    /// When set, passed as `--chat-template` to llama-server. Useful for
    /// agentic harnesses (opencode, pi) that need custom tool-calling
    /// templates. Empty string = use the model's built-in template.
    var chatTemplatePath: String = ""

    /// Enable MTP (Multi-Token Prediction) for GGUF models on macOS.
    /// MTP was historically a net loss on Apple Silicon Metal, but recent
    /// llama.cpp builds (9859+) have fixed the GPU memory duplication bug.
    /// ON by default — silently skipped for models without MTP support.
    var enableMtp: Bool = true

    /// DFlash block-diffusion speculative decoding (Muse Glimmer's
    /// dflash-kquant.gguf companion drafter). ON by default — silently
    /// skipped for models without a dflash-*.gguf companion.
    var enableDflash: Bool = true

    /// Master toggle for MCP agent access (MCP_SPEC §3.9). The external
    /// lm-switcher-mcp server re-reads this key on every tools/call and
    /// refuses all tools while OFF. The app itself never acts on it.
    var mcpEnabled: Bool = false

    /// Permit agent-initiated loads that exceed free RAM (MCP_SPEC §3.7).
    /// OFF (default): the MCP swap guard refuses loads that would swap.
    /// Consumed only by lm-switcher-mcp; the app itself never acts on it.
    var allowSwapLoads: Bool = false

    /// Post a macOS notification when an agent loads/unloads a model via
    /// the MCP. The MCP writes events to events.jsonl; the app posts them.
    var notifyAgentActions: Bool = true

    /// Auto-unload GGUF models idle for this many minutes (0 = off).
    /// Idle = /slots response unchanged between polls. Pinned models and
    /// MLX models (no slots endpoint) are exempt.
    var ttlMinutes: Int = 0

    /// KV cache type for K cache. q8_0 is the community default for Mac
    /// (halves KV memory with minimal quality loss). f16 is full precision.
    var kvCacheTypeK: String = "q8_0"

    /// KV cache type for V cache. q4_0 is more aggressive (quarters memory).
    /// q8_0 is the balanced choice. f16 is full precision.
    var kvCacheTypeV: String = "q4_0"

    /// Flash attention. Reduces KV memory and speeds up long context.
    /// On by default — no reason to disable on Apple Silicon.
    var flashAttention: Bool = true

    /// Enable Qwen thinking mode. When ON, model generates reasoning tokens
    /// before responding. Better for coding/tools, worse for latency.
    /// When OFF, model responds directly — faster but less thorough.
    var thinkingEnabled: Bool = true

    /// Suppress Gemma 4 reasoning_content field that breaks OpenAI-compatible
    /// clients (opencode, pi, OpenClaw). On by default — only disable if
    /// you're using a client that handles reasoning_content natively.
    var suppressReasoning: Bool = true

    // MARK: - Sampling Defaults
    // Shared between llama-server and mlx_lm.server.

    /// Sampling temperature. Lower = more focused, higher = more creative.
    /// 0.6 for coding/tools, 0.8 for chat, 1.0 for research.
    var temperature: Double = 0.8

    /// Nucleus sampling threshold.
    var topP: Double = 0.95

    /// Top-K sampling. Qwen recommends 20 for all workloads.
    var topK: Int = 20

    /// Penalize repeated tokens. 1.0 = no penalty, 1.1-1.5 = mild.
    var repeatPenalty: Double = 1.0

    /// Random seed. Empty/0 = random each run.
    var seed: Int = 0

    // MARK: - Performance (llama-server only)
    // These are ignored by mlx_lm.server.

    /// CPU threads for prefill. 0 = auto (all cores).
    var cpuThreads: Int = 0

    /// Logical batch size for prompt processing.
    var batchSize: Int = 2048

    /// Lock model in RAM to prevent swap.
    var mlock: Bool = false

    /// Don't memory-map the model file. Faster load, more RAM.
    var noMmap: Bool = false

    // MARK: - MLX-specific
    // Only applied to mlx_lm.server.

    /// Max KV cache size for MLX. 0 = unlimited (use model default).
    var mlxMaxKvSize: Int = 0

    // MARK: - OrcaRouter (optional cloud provider)
    // Non-secret config only — the API key lives in the macOS Keychain
    // (managed by the app), never in UserDefaults or settings files.

    /// Enable the OrcaRouter cloud-provider surfaces in the app. Local
    /// engines are unaffected either way (default: off).
    var orcaEnabled: Bool = false

    /// Base URL of the OrcaRouter OpenAI-compatible API.
    var orcaBaseURL: String = "https://api.orcarouter.ai/v1"

    /// Preferred model id when pointing clients at OrcaRouter.
    /// Defaults to the auto-router; the Settings picker lists the live
    /// catalog fetched by "Test connection".
    var orcaDefaultModel: String = "orcarouter/auto"

    /// Quick "cloud pick is loaded" flag toggled from the menu bar row.
    /// Purely UI state — there is no local process for OrcaRouter.
    var orcaActive: Bool = false
}
