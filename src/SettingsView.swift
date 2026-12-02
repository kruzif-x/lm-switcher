// =============================================================================
//  SettingsView.swift
//  LM Switcher — settings window (Local / Per-Model / OrcaRouter / Help / About)
// =============================================================================

import SwiftUI
import AppKit
import UniformTypeIdentifiers


// MARK: - onChange modifier bundles (help Swift's type checker)

private struct LocalSettingsModifier: ViewModifier {
    @Bindable var manager: ServerManager
    @Binding var modelsDir: String
    @Binding var defaultPort: String
    @Binding var defaultCtxSize: String
    @Binding var globalExtraArgs: String
    @Binding var enableMtp: Bool
    @Binding var enableDflash: Bool
    @Binding var mcpEnabled: Bool
    @Binding var allowSwapLoads: Bool
    @Binding var notifyAgentActions: Bool
    @Binding var ttlMinutesStr: String
    @Binding var kvCacheTypeK: String
    @Binding var kvCacheTypeV: String
    @Binding var flashAttention: Bool
    @Binding var thinkingEnabled: Bool
    @Binding var suppressReasoning: Bool
    @Binding var llamaServerPath: String
    @Binding var mlxServerPath: String
    @Binding var omlxServerPath: String
    @Binding var omlxModelDir: String
    @Binding var omlxPortStr: String
    @Binding var chatTemplatePath: String
    @Binding var temperature: Double
    @Binding var topP: Double
    @Binding var topK: Int
    @Binding var repeatPenalty: Double
    @Binding var seedStr: String
    @Binding var cpuThreadsStr: String
    @Binding var batchSizeStr: String
    @Binding var mlock: Bool
    @Binding var noMmap: Bool
    @Binding var mlxMaxKvSizeStr: String

    func body(content: Content) -> some View {
        content
            .modifier(ServerDefaultsModifier(manager: manager, modelsDir: $modelsDir, defaultPort: $defaultPort, defaultCtxSize: $defaultCtxSize, globalExtraArgs: $globalExtraArgs, enableMtp: $enableMtp, enableDflash: $enableDflash, mcpEnabled: $mcpEnabled, allowSwapLoads: $allowSwapLoads, notifyAgentActions: $notifyAgentActions, ttlMinutesStr: $ttlMinutesStr))
            .modifier(KvCacheModifier(manager: manager, kvCacheTypeK: $kvCacheTypeK, kvCacheTypeV: $kvCacheTypeV, flashAttention: $flashAttention, thinkingEnabled: $thinkingEnabled, suppressReasoning: $suppressReasoning, llamaServerPath: $llamaServerPath, mlxServerPath: $mlxServerPath, omlxServerPath: $omlxServerPath, omlxModelDir: $omlxModelDir, omlxPortStr: $omlxPortStr, chatTemplatePath: $chatTemplatePath))
            .modifier(PerfSamplingModifier(manager: manager, temperature: $temperature, topP: $topP, topK: $topK, repeatPenalty: $repeatPenalty, seedStr: $seedStr, cpuThreadsStr: $cpuThreadsStr, batchSizeStr: $batchSizeStr, mlock: $mlock, noMmap: $noMmap, mlxMaxKvSizeStr: $mlxMaxKvSizeStr))
    }
}

private struct ServerDefaultsModifier: ViewModifier {
    @Bindable var manager: ServerManager
    @Binding var modelsDir: String
    @Binding var defaultPort: String
    @Binding var defaultCtxSize: String
    @Binding var globalExtraArgs: String
    @Binding var enableMtp: Bool
    @Binding var enableDflash: Bool
    @Binding var mcpEnabled: Bool
    @Binding var allowSwapLoads: Bool
    @Binding var notifyAgentActions: Bool
    @Binding var ttlMinutesStr: String
    func body(content: Content) -> some View {
        content
            .onChange(of: modelsDir)      { _, v in manager.settings.modelsDir = v; manager.refreshModels(); manager.startWatching() }
            .onChange(of: defaultPort)    { _, v in if let p = Int(v), p > 0, p < 65536 { manager.settings.defaultPort = p } }
            .onChange(of: defaultCtxSize) { _, v in if let c = manager.parseCtxInput(v) { manager.settings.defaultCtxSize = c } }
            .onChange(of: globalExtraArgs){ _, v in manager.settings.globalExtraArgs = v }
            .onChange(of: enableMtp)      { _, v in manager.settings.enableMtp = v }
            .onChange(of: enableDflash)   { _, v in manager.settings.enableDflash = v }
            .onChange(of: mcpEnabled)     { _, v in manager.settings.mcpEnabled = v }
            .onChange(of: allowSwapLoads) { _, v in manager.settings.allowSwapLoads = v }
            .onChange(of: notifyAgentActions) { _, v in manager.settings.notifyAgentActions = v }
            .onChange(of: ttlMinutesStr)  { _, v in manager.settings.ttlMinutes = Int(v) ?? 0 }
    }
}

private struct KvCacheModifier: ViewModifier {
    @Bindable var manager: ServerManager
    @Binding var kvCacheTypeK: String
    @Binding var kvCacheTypeV: String
    @Binding var flashAttention: Bool
    @Binding var thinkingEnabled: Bool
    @Binding var suppressReasoning: Bool
    @Binding var llamaServerPath: String
    @Binding var mlxServerPath: String
    @Binding var omlxServerPath: String
    @Binding var omlxModelDir: String
    @Binding var omlxPortStr: String
    @Binding var chatTemplatePath: String
    func body(content: Content) -> some View {
        content
            .onChange(of: kvCacheTypeK)      { _, v in manager.settings.kvCacheTypeK = v }
            .onChange(of: kvCacheTypeV)      { _, v in manager.settings.kvCacheTypeV = v }
            .onChange(of: flashAttention)    { _, v in manager.settings.flashAttention = v }
            .onChange(of: thinkingEnabled)   { _, v in manager.settings.thinkingEnabled = v }
            .onChange(of: suppressReasoning) { _, v in manager.settings.suppressReasoning = v }
            .onChange(of: llamaServerPath)   { _, v in manager.settings.llamaServerPath = v }
            .onChange(of: mlxServerPath)     { _, v in manager.settings.mlxServerPath = v }
            .onChange(of: omlxServerPath)    { _, v in manager.settings.omlxServerPath = v }
            .onChange(of: omlxModelDir)      { _, v in manager.settings.omlxModelDir = v }
            .onChange(of: omlxPortStr)       { _, v in manager.settings.omlxPort = Int(v) ?? 8000 }
            .onChange(of: chatTemplatePath)  { _, v in manager.settings.chatTemplatePath = v }
    }
}

private struct PerfSamplingModifier: ViewModifier {
    @Bindable var manager: ServerManager
    @Binding var temperature: Double
    @Binding var topP: Double
    @Binding var topK: Int
    @Binding var repeatPenalty: Double
    @Binding var seedStr: String
    @Binding var cpuThreadsStr: String
    @Binding var batchSizeStr: String
    @Binding var mlock: Bool
    @Binding var noMmap: Bool
    @Binding var mlxMaxKvSizeStr: String
    func body(content: Content) -> some View {
        content
            .onChange(of: temperature)   { _, v in manager.settings.temperature = v }
            .onChange(of: topP)          { _, v in manager.settings.topP = v }
            .onChange(of: topK)          { _, v in manager.settings.topK = v }
            .onChange(of: repeatPenalty) { _, v in manager.settings.repeatPenalty = v }
            .onChange(of: seedStr)       { _, v in manager.settings.seed = Int(v) ?? 0 }
            .modifier(PerfExtraModifier(manager: manager, cpuThreadsStr: $cpuThreadsStr, batchSizeStr: $batchSizeStr, mlock: $mlock, noMmap: $noMmap, mlxMaxKvSizeStr: $mlxMaxKvSizeStr))
    }
}

private struct PerfExtraModifier: ViewModifier {
    @Bindable var manager: ServerManager
    @Binding var cpuThreadsStr: String
    @Binding var batchSizeStr: String
    @Binding var mlock: Bool
    @Binding var noMmap: Bool
    @Binding var mlxMaxKvSizeStr: String
    func body(content: Content) -> some View {
        content
            .onChange(of: cpuThreadsStr)   { _, v in manager.settings.cpuThreads = Int(v) ?? 0 }
            .onChange(of: batchSizeStr)    { _, v in manager.settings.batchSize = Int(v) ?? 2048 }
            .onChange(of: mlock)           { _, v in manager.settings.mlock = v }
            .onChange(of: noMmap)          { _, v in manager.settings.noMmap = v }
            .onChange(of: mlxMaxKvSizeStr) { _, v in manager.settings.mlxMaxKvSize = Int(v) ?? 0 }
    }
}


// MARK: - Settings View

struct SettingsView: View {
    @Bindable var manager: ServerManager
    @State private var selectedTab: Int
    @State private var savedFeedback: Bool = false
    /// Selected model in the Per-Model master-detail view (redesign Phase 4).
    @State private var selectedModelID: String? = nil

    // Local @State mirrors of manager.settings
    @State private var modelsDir: String
    @State private var extraModelsDirsStr: String
    @State private var defaultPort: String
    @State private var defaultCtxSize: String
    @State private var llamaServerPath: String
    @State private var mlxServerPath: String
    @State private var mlxVlmServerPath: String
    @State private var omlxServerPath: String
    @State private var omlxModelDir: String
    @State private var omlxPortStr: String
    @State private var mtplxServerPath: String
    @State private var mtplxPortStr: String
    @State private var mtplxDepthStr: String
    @State private var mtplxProfile: String
    @State private var ds4ServerPath: String
    @State private var ds4ModelDir: String
    @State private var ds4PortStr: String
    @State private var mlxServeServerPath: String
    @State private var mlxServeModelDir: String
    @State private var mlxServePortStr: String
    @State private var splashServerPath: String
    @State private var splashModelDir: String
    @State private var splashPortStr: String
    @State private var sushiServerPath: String
    @State private var sushiModelDir: String
    @State private var sushiPortStr: String
    @State private var strataEngineDir: String
    @State private var strataConfigDir: String
    @State private var strataPortStr: String
    @State private var globalExtraArgs: String
    @State private var chatTemplatePath: String
    @State private var enableMtp: Bool
    @State private var enableDflash: Bool
    @State private var mcpEnabled: Bool
    @State private var allowSwapLoads: Bool
    @State private var notifyAgentActions: Bool
    @State private var ttlMinutesStr: String
    @State private var kvCacheTypeK: String
    @State private var kvCacheTypeV: String
    @State private var flashAttention: Bool
    @State private var thinkingEnabled: Bool
    @State private var suppressReasoning: Bool
    @State private var temperature: Double
    @State private var topP: Double
    @State private var topK: Int
    @State private var repeatPenalty: Double
    @State private var seedStr: String
    @State private var cpuThreadsStr: String
    @State private var batchSizeStr: String
    @State private var mlock: Bool
    @State private var noMmap: Bool
    @State private var mlxMaxKvSizeStr: String

    // OrcaRouter (optional cloud provider) — @State mirrors + local UI state.
    @State private var orcaEnabled: Bool
    @State private var orcaBaseURL: String
    @State private var orcaDefaultModel: String
    @State private var orcaCatalog: [String] = []

    // "Sign in with OrcaRouter" (OAuth2 + PKCE) — controller + status.
    @State private var orcaSignIn = OrcaSignInController()
    @State private var orcaSignInStatus: String = ""
    @State private var orcaSignInOK: Bool = true
    @State private var orcaSignInBusy: Bool = false
    @State private var orcaCopyFeedback: String = ""
    @State private var orcaKeyInput: String = ""
    @State private var orcaKeyIsSet: Bool
    @State private var orcaTestStatus: String = ""
    @State private var orcaTestOK: Bool = true
    @State private var orcaTesting: Bool = false

    init(manager: ServerManager, initialTab: Int = 0) {
        self.manager = manager
        _selectedTab    = State(initialValue: initialTab)
        _modelsDir      = State(initialValue: manager.settings.modelsDir)
        _extraModelsDirsStr = State(initialValue: manager.settings.extraModelsDirs.joined(separator: ", "))
        _defaultPort    = State(initialValue: "\(manager.settings.defaultPort)")
        _defaultCtxSize = State(initialValue: manager.formatCtxDisplay(manager.settings.defaultCtxSize))
        _llamaServerPath  = State(initialValue: manager.settings.llamaServerPath)
        _mlxServerPath    = State(initialValue: manager.settings.mlxServerPath)
        _mlxVlmServerPath = State(initialValue: manager.settings.mlxVlmServerPath)
        _omlxServerPath   = State(initialValue: manager.settings.omlxServerPath)
        _omlxModelDir     = State(initialValue: manager.settings.omlxModelDir)
        _omlxPortStr      = State(initialValue: "\(manager.settings.omlxPort)")
        _mtplxServerPath  = State(initialValue: manager.settings.mtplxServerPath)
        _mtplxPortStr     = State(initialValue: "\(manager.settings.mtplxPort)")
        _mtplxDepthStr    = State(initialValue: "\(manager.settings.mtplxDepth)")
        _mtplxProfile     = State(initialValue: manager.settings.mtplxProfile)
        _ds4ServerPath    = State(initialValue: manager.settings.ds4ServerPath)
        _ds4ModelDir      = State(initialValue: manager.settings.ds4ModelDir)
        _ds4PortStr       = State(initialValue: "\(manager.settings.ds4Port)")
        _mlxServeServerPath = State(initialValue: manager.settings.mlxServeServerPath)
        _mlxServeModelDir   = State(initialValue: manager.settings.mlxServeModelDir)
        _mlxServePortStr    = State(initialValue: "\(manager.settings.mlxServePort)")
        _splashServerPath   = State(initialValue: manager.settings.splashServerPath)
        _splashModelDir     = State(initialValue: manager.settings.splashModelDir)
        _splashPortStr      = State(initialValue: "\(manager.settings.splashPort)")
        _sushiServerPath    = State(initialValue: manager.settings.sushiServerPath)
        _sushiModelDir      = State(initialValue: manager.settings.sushiModelDir)
        _sushiPortStr       = State(initialValue: "\(manager.settings.sushiPort)")
        _strataEngineDir    = State(initialValue: manager.settings.strataEngineDir)
        _strataConfigDir    = State(initialValue: manager.settings.strataConfigDir)
        _strataPortStr      = State(initialValue: "\(manager.settings.strataPort)")
        _globalExtraArgs  = State(initialValue: manager.settings.globalExtraArgs)
        _chatTemplatePath = State(initialValue: manager.settings.chatTemplatePath)
        _enableMtp        = State(initialValue: manager.settings.enableMtp)
        _enableDflash      = State(initialValue: manager.settings.enableDflash)
        _mcpEnabled       = State(initialValue: manager.settings.mcpEnabled)
        _allowSwapLoads   = State(initialValue: manager.settings.allowSwapLoads)
        _notifyAgentActions = State(initialValue: manager.settings.notifyAgentActions)
        _ttlMinutesStr    = State(initialValue: manager.settings.ttlMinutes == 0 ? "" : "\(manager.settings.ttlMinutes)")
        _kvCacheTypeK     = State(initialValue: manager.settings.kvCacheTypeK)
        _kvCacheTypeV     = State(initialValue: manager.settings.kvCacheTypeV)
        _flashAttention   = State(initialValue: manager.settings.flashAttention)
        _thinkingEnabled  = State(initialValue: manager.settings.thinkingEnabled)
        _suppressReasoning = State(initialValue: manager.settings.suppressReasoning)
        _temperature      = State(initialValue: manager.settings.temperature)
        _topP             = State(initialValue: manager.settings.topP)
        _topK             = State(initialValue: manager.settings.topK)
        _repeatPenalty    = State(initialValue: manager.settings.repeatPenalty)
        _seedStr          = State(initialValue: manager.settings.seed == 0 ? "" : "\(manager.settings.seed)")
        _cpuThreadsStr    = State(initialValue: manager.settings.cpuThreads == 0 ? "" : "\(manager.settings.cpuThreads)")
        _batchSizeStr     = State(initialValue: "\(manager.settings.batchSize)")
        _mlock            = State(initialValue: manager.settings.mlock)
        _noMmap           = State(initialValue: manager.settings.noMmap)
        _mlxMaxKvSizeStr  = State(initialValue: manager.settings.mlxMaxKvSize == 0 ? "" : "\(manager.settings.mlxMaxKvSize)")
        _orcaEnabled      = State(initialValue: manager.settings.orcaEnabled)
        _orcaBaseURL      = State(initialValue: manager.settings.orcaBaseURL)
        _orcaDefaultModel = State(initialValue: manager.settings.orcaDefaultModel)
        _orcaCatalog      = State(initialValue: UserDefaults.standard.stringArray(forKey: "orcaModelCatalog") ?? [])
        _orcaKeyIsSet     = State(initialValue: OrcaRouter.loadKey() != nil)
    }

    /// Tab container, extracted from `body`. One single expression holding the
    /// tab view + ~25 `.onChange` + two `.modifier(...)` calls exceeded the
    /// type-checker budget under Swift 6.3 ("unable to type-check this
    /// expression in reasonable time"); each `some View` property is checked
    /// on its own, which keeps the solver well inside its limit.
    private var tabsView: some View {
        VStack(spacing: 0) {
            TabView(selection: $selectedTab) {
                globalPane
                    .tabItem { Label("Local",     systemImage: "gear") }.tag(0)
                modelsPane
                    .tabItem { Label("Per-Model", systemImage: "cube") }.tag(1)
                orcaPane
                    .tabItem { Label("OrcaRouter", systemImage: "cloud") }.tag(2)
                helpPane
                    .tabItem { Label("Help",      systemImage: "questionmark.circle") }.tag(3)
                aboutPane
                    .tabItem { Label("About",     systemImage: "info.circle") }.tag(4)
            }

            // Pinned footer — hidden on Help and About tabs
            if selectedTab < 3 {
                Divider()
                HStack {
                    Button("Restore Defaults") { restoreDefaults() }
                    Spacer()
                    if savedFeedback {
                        Text("Saved")
                            .foregroundStyle(Color.green)
                            .font(.caption)
                    }
                    Button("Save") { save() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .frame(width: 580, height: selectedTab < 3 ? 520 : 500)
    }

    /// Settings-sync modifiers, extracted from `body` for the same
    /// type-checker reason as `tabsView`.
    private var syncedView: some View {
        tabsView
        .onReceive(NotificationCenter.default.publisher(
            for: UserDefaults.didChangeNotification)
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)) { _ in
            reloadMirrors()
        }
    }

    /// Defaults-sync modifier stage (32 bindings), split out for the same
    /// type-checker reason.
    private var defaultsSyncedView: some View {
        syncedView
        .modifier(LocalSettingsModifier(
            manager: manager,
            modelsDir: $modelsDir, defaultPort: $defaultPort,
            defaultCtxSize: $defaultCtxSize, globalExtraArgs: $globalExtraArgs,
            enableMtp: $enableMtp, enableDflash: $enableDflash, mcpEnabled: $mcpEnabled, allowSwapLoads: $allowSwapLoads, notifyAgentActions: $notifyAgentActions, ttlMinutesStr: $ttlMinutesStr, kvCacheTypeK: $kvCacheTypeK,
            kvCacheTypeV: $kvCacheTypeV, flashAttention: $flashAttention,
            thinkingEnabled: $thinkingEnabled, suppressReasoning: $suppressReasoning,
            llamaServerPath: $llamaServerPath, mlxServerPath: $mlxServerPath,
            omlxServerPath: $omlxServerPath, omlxModelDir: $omlxModelDir, omlxPortStr: $omlxPortStr,
            chatTemplatePath: $chatTemplatePath,
            temperature: $temperature, topP: $topP, topK: $topK,
            repeatPenalty: $repeatPenalty, seedStr: $seedStr,
            cpuThreadsStr: $cpuThreadsStr, batchSizeStr: $batchSizeStr,
            mlock: $mlock, noMmap: $noMmap, mlxMaxKvSizeStr: $mlxMaxKvSizeStr))
    }

    /// Per-engine `.onChange` sync stage, split out for the same reason.
    private var onChangeSyncedView: some View {
        defaultsSyncedView
        .onChange(of: mtplxServerPath) { _, v in manager.settings.mtplxServerPath = v }
        .onChange(of: mtplxPortStr)    { _, v in manager.settings.mtplxPort = Int(v) ?? 8085 }
        .onChange(of: mtplxDepthStr)   { _, v in manager.settings.mtplxDepth = Int(v) ?? 3 }
        .onChange(of: mtplxProfile)    { _, v in manager.settings.mtplxProfile = v }
        .onChange(of: ds4ServerPath)   { _, v in manager.settings.ds4ServerPath = v }
        .onChange(of: ds4ModelDir)     { _, v in manager.settings.ds4ModelDir = v; manager.refreshModels() }
        .onChange(of: ds4PortStr)      { _, v in manager.settings.ds4Port = Int(v) ?? 8090 }
    }

    /// MLX-family engine `.onChange` stage.
    private var engineOnChangeView: some View {
        onChangeSyncedView
        .onChange(of: mlxServeServerPath) { _, v in manager.settings.mlxServeServerPath = v }
        .onChange(of: mlxServeModelDir)   { _, v in manager.settings.mlxServeModelDir = v; manager.refreshModels() }
        .onChange(of: mlxServePortStr)    { _, v in manager.settings.mlxServePort = Int(v) ?? 11234 }
        .onChange(of: splashServerPath)   { _, v in manager.settings.splashServerPath = v }
        .onChange(of: splashModelDir)     { _, v in manager.settings.splashModelDir = v; manager.refreshModels() }
        .onChange(of: splashPortStr)      { _, v in manager.settings.splashPort = Int(v) ?? 8095 }
    }

    /// Remaining engine `.onChange` stage.
    private var sushiOnChangeView: some View {
        engineOnChangeView
        .onChange(of: sushiServerPath)    { _, v in manager.settings.sushiServerPath = v }
        .onChange(of: sushiModelDir)      { _, v in manager.settings.sushiModelDir = v; manager.refreshModels() }
        .onChange(of: sushiPortStr)       { _, v in manager.settings.sushiPort = Int(v) ?? 12345 }
    }

    var body: some View {
        sushiOnChangeView
        .modifier(StrataSettingsSync(engineDir: $strataEngineDir,
                                     configDir: $strataConfigDir,
                                     portStr: $strataPortStr,
                                     manager: manager))
        .onChange(of: orcaEnabled)      { _, v in manager.settings.orcaEnabled = v }
        .onChange(of: orcaBaseURL)      { _, v in manager.settings.orcaBaseURL = v }
        .onChange(of: orcaDefaultModel) { _, v in manager.settings.orcaDefaultModel = v }
    }

    // MARK: - Save / Restore

    private func save() {
        manager.saveSettings()
        withAnimation { savedFeedback = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { savedFeedback = false }
        }
    }

    /// Secondary scan roots. Lives in its own `AnyView` property so the
    /// already-large `modelsCard` expression stays inside the solver budget.
    private var extraRootsRow: AnyView {
        AnyView(HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Extra model roots")
                    .font(.system(size: 12, weight: .medium))
                Text("Comma-separated paths scanned with the root above — Return applies")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            TextField("~/AI/models/gguf", text: $extraModelsDirsStr)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .frame(width: 300)
                .onSubmit { applyExtraRoots() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6))
    }

    private func applyExtraRoots() {
        let dirs = extraModelsDirsStr
            .split(whereSeparator: { $0 == "," || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        manager.settings.extraModelsDirs = dirs
        manager.saveSettings()
        manager.refreshModels()
    }

    private func restoreDefaults() {
        let d = AppSettings()
        modelsDir       = d.modelsDir
        extraModelsDirsStr = d.extraModelsDirs.joined(separator: ", ")
        defaultPort     = "\(d.defaultPort)"
        defaultCtxSize  = manager.formatCtxDisplay(d.defaultCtxSize)
        llamaServerPath = d.llamaServerPath
        mlxServerPath   = d.mlxServerPath
        mlxVlmServerPath = d.mlxVlmServerPath
        omlxServerPath  = d.omlxServerPath
        omlxModelDir    = d.omlxModelDir
        omlxPortStr     = "\(d.omlxPort)"
        mtplxServerPath = d.mtplxServerPath
        mtplxPortStr    = "\(d.mtplxPort)"
        mtplxDepthStr   = "\(d.mtplxDepth)"
        mtplxProfile    = d.mtplxProfile
        ds4ServerPath   = d.ds4ServerPath
        ds4ModelDir     = d.ds4ModelDir
        ds4PortStr      = "\(d.ds4Port)"
        mlxServeServerPath = d.mlxServeServerPath
        mlxServeModelDir   = d.mlxServeModelDir
        mlxServePortStr    = "\(d.mlxServePort)"
        splashServerPath   = d.splashServerPath
        splashModelDir     = d.splashModelDir
        splashPortStr      = "\(d.splashPort)"
        sushiServerPath    = d.sushiServerPath
        sushiModelDir      = d.sushiModelDir
        sushiPortStr       = "\(d.sushiPort)"
        strataEngineDir    = d.strataEngineDir
        strataConfigDir    = d.strataConfigDir
        strataPortStr      = "\(d.strataPort)"
        globalExtraArgs = d.globalExtraArgs
        chatTemplatePath = d.chatTemplatePath
        enableMtp       = d.enableMtp
        enableDflash     = d.enableDflash
        mcpEnabled      = d.mcpEnabled
        allowSwapLoads  = d.allowSwapLoads
        notifyAgentActions = d.notifyAgentActions
        ttlMinutesStr   = d.ttlMinutes == 0 ? "" : "\(d.ttlMinutes)"
        kvCacheTypeK    = d.kvCacheTypeK
        kvCacheTypeV    = d.kvCacheTypeV
        flashAttention  = d.flashAttention
        thinkingEnabled = d.thinkingEnabled
        suppressReasoning = d.suppressReasoning
        temperature     = d.temperature
        topP            = d.topP
        topK            = d.topK
        repeatPenalty   = d.repeatPenalty
        seedStr         = d.seed == 0 ? "" : "\(d.seed)"
        cpuThreadsStr   = d.cpuThreads == 0 ? "" : "\(d.cpuThreads)"
        batchSizeStr    = "\(d.batchSize)"
        mlock           = d.mlock
        noMmap          = d.noMmap
        mlxMaxKvSizeStr = d.mlxMaxKvSize == 0 ? "" : "\(d.mlxMaxKvSize)"
        orcaEnabled     = d.orcaEnabled
        orcaBaseURL     = d.orcaBaseURL
        orcaDefaultModel = d.orcaDefaultModel
        manager.settings = d
        manager.settings.modelsDir = modelsDir
        manager.saveSettings()
        manager.refreshModels()
        manager.startWatching()
        withAnimation { savedFeedback = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { savedFeedback = false }
        }
    }

    private func reloadMirrors() {
        manager.loadSettings()
        let s = manager.settings
        modelsDir       = s.modelsDir
        defaultPort     = "\(s.defaultPort)"
        defaultCtxSize  = manager.formatCtxDisplay(s.defaultCtxSize)
        llamaServerPath = s.llamaServerPath
        mlxServerPath   = s.mlxServerPath
        mlxVlmServerPath = s.mlxVlmServerPath
        omlxServerPath  = s.omlxServerPath
        omlxModelDir    = s.omlxModelDir
        omlxPortStr     = "\(s.omlxPort)"
        mtplxServerPath = s.mtplxServerPath
        mtplxPortStr    = "\(s.mtplxPort)"
        mtplxDepthStr   = "\(s.mtplxDepth)"
        mtplxProfile    = s.mtplxProfile
        ds4ServerPath   = s.ds4ServerPath
        ds4ModelDir     = s.ds4ModelDir
        ds4PortStr      = "\(s.ds4Port)"
        mlxServeServerPath = s.mlxServeServerPath
        mlxServeModelDir   = s.mlxServeModelDir
        mlxServePortStr    = "\(s.mlxServePort)"
        splashServerPath   = s.splashServerPath
        splashModelDir     = s.splashModelDir
        splashPortStr      = "\(s.splashPort)"
        sushiServerPath    = s.sushiServerPath
        sushiModelDir      = s.sushiModelDir
        sushiPortStr       = "\(s.sushiPort)"
        strataEngineDir    = s.strataEngineDir
        strataConfigDir    = s.strataConfigDir
        strataPortStr      = "\(s.strataPort)"
        globalExtraArgs = s.globalExtraArgs
        chatTemplatePath = s.chatTemplatePath
        enableMtp       = s.enableMtp
        enableDflash     = s.enableDflash
        mcpEnabled      = s.mcpEnabled
        allowSwapLoads  = s.allowSwapLoads
        notifyAgentActions = s.notifyAgentActions
        ttlMinutesStr   = s.ttlMinutes == 0 ? "" : "\(s.ttlMinutes)"
        kvCacheTypeK    = s.kvCacheTypeK
        kvCacheTypeV    = s.kvCacheTypeV
        flashAttention  = s.flashAttention
        thinkingEnabled = s.thinkingEnabled
        suppressReasoning = s.suppressReasoning
        temperature     = s.temperature
        topP            = s.topP
        topK            = s.topK
        repeatPenalty   = s.repeatPenalty
        seedStr         = s.seed == 0 ? "" : "\(s.seed)"
        cpuThreadsStr   = s.cpuThreads == 0 ? "" : "\(s.cpuThreads)"
        batchSizeStr    = "\(s.batchSize)"
        mlock           = s.mlock
        noMmap          = s.noMmap
        mlxMaxKvSizeStr = s.mlxMaxKvSize == 0 ? "" : "\(s.mlxMaxKvSize)"
        orcaEnabled     = s.orcaEnabled
        orcaBaseURL     = s.orcaBaseURL
        orcaDefaultModel = s.orcaDefaultModel
    }


    // MARK: - Local tab

    private var globalPane: some View {
        ScrollView {
            VStack(spacing: 12) {
                modelsCard
                backendsCard
                inferenceCard
                agentCard
                advancedCard
            }
            .padding(16)
        }
    }

    // MARK: - Models card

    private var modelsCard: some View {
        settingsCard(label: "Models", symbol: "folder") {
            pathRow(
                label: "Models directory",
                hint: "Root directory scanned for .gguf files and MLX model folders",
                text: $modelsDir,
                isDir: true
            ) { url in
                modelsDir = url.path
                manager.settings.modelsDir = url.path
                manager.refreshModels()
                manager.startWatching()
            }
            Divider().padding(.leading, 14)
            extraRootsRow
            Divider().padding(.leading, 14)
            HStack(spacing: 0) {
                shortFieldRow(label: "Default port", placeholder: "8080", text: $defaultPort)
                    .help("Starting port. Additional models increment — 8080, 8081…")
                Divider().frame(width: 1)
                shortFieldRow(label: "Context size", placeholder: "4k", text: $defaultCtxSize)
                    .help("Context window in tokens. Accepts k-suffix (4k, 8k) or plain integers.")
                Divider().frame(width: 1)
                shortFieldRow(label: "Idle unload (min)", placeholder: "off", text: $ttlMinutesStr)
                    .help("Auto-unload GGUF models idle this long. Empty/0 = off. Pinned and MLX models exempt.")
            }
            Divider().padding(.leading, 14)
            inlineFieldRow(label: "Extra args", placeholder: "--no-mmap", text: $globalExtraArgs)
                .help("Arguments appended to every server launch.")
        }
    }

    // MARK: - Backends card

    /// Strata backend settings, kept out of `backendsCard`'s expression:
    /// three more rows pushed the SwiftUI type-checker over its limit
    /// ("unable to type-check this expression in reasonable time").
    @ViewBuilder
    private var strataBackendRows: some View {
        Divider().padding(.leading, 14)
        pathRow(
            label: "Strata engine dir",
            hint: "Strata checkout (default: ~/Projects/Strata) — needs .venv/bin/python, serve/server.py and the strata-<model>.json run configs",
            text: $strataEngineDir,
            isDir: true,
            checkExecutable: false
        ) { url in
            strataEngineDir = url.path
            manager.settings.strataEngineDir = url.path
            manager.refreshModels()
        }
        Divider().padding(.leading, 14)
        pathRow(
            label: "Strata config dir",
            hint: "Where strata-*.json run configs are scanned (one config = one model; empty = the engine dir)",
            text: $strataConfigDir,
            isDir: true,
            checkExecutable: false
        ) { url in
            strataConfigDir = url.path
            manager.settings.strataConfigDir = url.path
            manager.refreshModels()
        }
        Divider().padding(.leading, 14)
        inlineFieldRow(
            label: "Strata port",
            placeholder: "13000",
            text: $strataPortStr
        )
        .help("TCP port for a Strata server (default 13000 — Strata's own default 8080 collides with llama.cpp). One server per model: set a per-model port to run two configs at once.")
    }

    private var backendsCard: some View {
        settingsCard(label: "Backends", symbol: "terminal") {
            pathRow(
                label: "llama-server",
                hint: "Binary for GGUF inference",
                text: $llamaServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                llamaServerPath = url.path
                manager.settings.llamaServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "mlx_lm.server",
                hint: "Binary for Apple MLX inference",
                text: $mlxServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                mlxServerPath = url.path
                manager.settings.mlxServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "mlx_vlm.server",
                hint: "Binary for vision MLX models (image input). Auto-detected packs show the MLX-VLM badge.",
                text: $mlxVlmServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                mlxVlmServerPath = url.path
                manager.settings.mlxVlmServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "omlx",
                hint: "oMLX server binary — serves all models under the oMLX model dir on one port",
                text: $omlxServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                omlxServerPath = url.path
                manager.settings.omlxServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "oMLX model dir",
                hint: "Root scanned for oMLX-served models (MTP/VLM settings live in ~/.omlx/model_settings.json)",
                text: $omlxModelDir,
                isDir: true,
                checkExecutable: false
            ) { url in
                omlxModelDir = url.path
                manager.settings.omlxModelDir = url.path
            }
            Divider().padding(.leading, 14)
            inlineFieldRow(
                label: "oMLX port",
                placeholder: "8000",
                text: $omlxPortStr
            )
            .help("Shared TCP port for the oMLX server (all oMLX models).")
            Divider().padding(.leading, 14)
            pathRow(
                label: "mtplx",
                hint: "MTPLX binary — serves one model with native MTP spec-decode (pip install mtplx)",
                text: $mtplxServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                mtplxServerPath = url.path
                manager.settings.mtplxServerPath = url.path
            }
            Divider().padding(.leading, 14)
            HStack(spacing: 0) {
                shortFieldRow(label: "MTPLX port", placeholder: "8085", text: $mtplxPortStr)
                    .help("TCP port for MTPLX server.")
                Divider().frame(width: 1)
                shortFieldRow(label: "Depth", placeholder: "3", text: $mtplxDepthStr)
                    .help("MTP draft depth (1-3). 3 recommended.")
                Divider().frame(width: 1)
                shortFieldRow(label: "Profile", placeholder: "turbo", text: $mtplxProfile)
                    .help("turbo, sustained, or exact.")
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "ds4-server",
                hint: "DwarfStar engine — serves curated GGUFs (DeepSeek V4, GLM, Qwen3.8-Flash-Next); one server per model",
                text: $ds4ServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                ds4ServerPath = url.path
                manager.settings.ds4ServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "DS4 model dir",
                hint: "Directory with ds4-served GGUFs (default: the ds4-metal checkout's gguf/ folder)",
                text: $ds4ModelDir,
                isDir: true,
                checkExecutable: false
            ) { url in
                ds4ModelDir = url.path
                manager.settings.ds4ModelDir = url.path
                manager.refreshModels()
            }
            Divider().padding(.leading, 14)
            inlineFieldRow(
                label: "DS4 port",
                placeholder: "8090",
                text: $ds4PortStr
            )
            .help("TCP port for DS4 server instances (default 8090).")
            Divider().padding(.leading, 14)
            pathRow(
                label: "mlx-serve",
                hint: "mlx-serve binary (ddalcu) — one server serves the whole ~/.mlx-serve/models store; models load on demand",
                text: $mlxServeServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                mlxServeServerPath = url.path
                manager.settings.mlxServeServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "mlx-serve model dir",
                hint: "Root scanned for mlx-serve models (default: ~/.mlx-serve/models — the store shared with the MLX Core app)",
                text: $mlxServeModelDir,
                isDir: true,
                checkExecutable: false
            ) { url in
                mlxServeModelDir = url.path
                manager.settings.mlxServeModelDir = url.path
                manager.refreshModels()
            }
            Divider().padding(.leading, 14)
            inlineFieldRow(
                label: "mlx-serve port",
                placeholder: "11234",
                text: $mlxServePortStr
            )
            .help("Shared TCP port for the mlx-serve server (default 11234).")
            Divider().padding(.leading, 14)
            pathRow(
                label: "splash-m1",
                hint: "splash-m1 launcher (paperniuk/splash M1/M2 fork) — one server per model; install with install-m1.sh from the fork's releases",
                text: $splashServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                splashServerPath = url.path
                manager.settings.splashServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "Splash model dir",
                hint: "Root scanned for Splash packages (default: ~/Library/Application Support/Splash/models — org/model nesting, symlinked into the shared HF cache)",
                text: $splashModelDir,
                isDir: true,
                checkExecutable: false
            ) { url in
                splashModelDir = url.path
                manager.settings.splashModelDir = url.path
                manager.refreshModels()
            }
            Divider().padding(.leading, 14)
            inlineFieldRow(
                label: "Splash port",
                placeholder: "8095",
                text: $splashPortStr
            )
            .help("TCP port for Splash server instances (default 8095). One server per model — set a per-model port to run two Splash models at once.")
            Divider().padding(.leading, 14)
            pathRow(
                label: "sushi",
                hint: "sushi binary (beamivalice/sushi — the mlx-serve fork with EXL3/affine sushi quants) — one server serves the whole ~/.sushi/models store; models load on demand",
                text: $sushiServerPath,
                isDir: false,
                checkExecutable: true
            ) { url in
                sushiServerPath = url.path
                manager.settings.sushiServerPath = url.path
            }
            Divider().padding(.leading, 14)
            pathRow(
                label: "sushi model dir",
                hint: "Root scanned for sushi models (default: ~/.sushi/models)",
                text: $sushiModelDir,
                isDir: true,
                checkExecutable: false
            ) { url in
                sushiModelDir = url.path
                manager.settings.sushiModelDir = url.path
                manager.refreshModels()
            }
            Divider().padding(.leading, 14)
            inlineFieldRow(
                label: "sushi port",
                placeholder: "12345",
                text: $sushiPortStr
            )
            .help("Shared TCP port for the sushi server (default 12345).")
            strataBackendRows
            Divider().padding(.leading, 14)
            pathRow(
                label: "Chat template",
                hint: "Custom .jinja/.json override for agentic harnesses — leave empty for built-in",
                text: $chatTemplatePath,
                isDir: false,
                placeholder: "Use built-in template",
                allowedExts: ["jinja", "json"]
            ) { url in
                chatTemplatePath = url.path
                manager.settings.chatTemplatePath = url.path
            }
        }
    }

    // MARK: - Inference card

    private var inferenceCard: some View {
        settingsCard(label: "Inference", symbol: "slider.horizontal.3") {
            toggleRow(
                label: "Flash attention",
                hint: "Reduces KV memory on Apple Silicon — no reason to disable",
                isOn: $flashAttention
            )
            Divider().padding(.leading, 14)
            toggleRow(
                label: "Thinking mode",
                hint: "Model reasons before responding — better for coding, slower",
                isOn: $thinkingEnabled
            )
            Divider().padding(.leading, 14)
            toggleRow(
                label: "Suppress reasoning",
                hint: "Hides Gemma 4 reasoning_content from clients that don't handle it",
                isOn: $suppressReasoning
            )
            Divider().padding(.leading, 14)
            toggleRow(
                label: "MTP",
                hint: "Multi-token prediction — ON by default, auto-disabled for models without MTP",
                isOn: $enableMtp,
                tint: Color.orange
            )
            Divider().padding(.leading, 14)
            toggleRow(
                label: "DFlash",
                hint: "Block-diffusion speculative decoding — ON by default, auto-skipped without a dflash-*.gguf companion",
                isOn: $enableDflash,
                tint: Color.purple
            )
            Divider().padding(.leading, 14)
            toggleRow(label: "Mlock", hint: "Lock model in RAM to prevent swap — GGUF only", isOn: $mlock)
            Divider().padding(.leading, 14)
            toggleRow(label: "No-mmap", hint: "Disable memory-mapped file loading — GGUF only", isOn: $noMmap)
        }
    }

    // MARK: - Agent access card (redesign Phase 2: graduated from the
    // Inference card once it grew to three toggles + a caption)

    private var agentCard: some View {
        settingsCard(label: "Agent access (MCP)", symbol: "antenna.radiowaves.left.and.right") {
            toggleRow(
                label: "Allow agent control",
                hint: "Lets MCP-connected agents list, load, and unload models — OFF blocks all agent control",
                isOn: $mcpEnabled,
                tint: Color.purple
            )
            if mcpEnabled {
                Divider().padding(.leading, 14)
                toggleRow(
                    label: "Allow swap for agent loads",
                    hint: "OFF: agent loads that don't fit in free RAM are refused instead of swapping",
                    isOn: $allowSwapLoads
                )
                Divider().padding(.leading, 14)
                toggleRow(
                    label: "Notify on agent actions",
                    hint: "macOS notification when an agent loads or unloads a model",
                    isOn: $notifyAgentActions
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("Register:  hermes mcp add lm-switcher --command ~/bin/lm-switcher-mcp")
                        .font(.system(size: 10, design: .monospaced))
                        .textSelection(.enabled)
                    Text("Hermes, opencode, and other clients: see Help → 7. Agent access (MCP)")
                        .font(.system(size: 10))
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
        }
    }

    // MARK: - Advanced card

    private var advancedCard: some View {
        DisclosureGroup {
            VStack(spacing: 0) {
                // KV Cache
                advSubHeader(label: "KV cache", symbol: "memorychip")
                HStack(spacing: 0) {
                    pickerRow(label: "K cache type", selection: $kvCacheTypeK, options: [
                        ("f16", "f16  (full)"), ("q8_0", "q8_0  (half)"), ("q4_0", "q4_0  (quarter)")
                    ]).help("Key cache quantization. Lower = less memory, slight quality loss.")
                    Divider().frame(width: 1)
                    pickerRow(label: "V cache type", selection: $kvCacheTypeV, options: [
                        ("f16", "f16  (full)"), ("q8_0", "q8_0  (half)"), ("q4_0", "q4_0  (quarter)")
                    ]).help("Value cache quantization. q8_0 K + q4_0 V is the Mac default.")
                }

                // Sampling
                Divider()
                advSubHeader(label: "Sampling", symbol: "dial.low")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 0) {
                    shortFieldRow(label: "Temperature", placeholder: "0.8", text: Binding(
                        get: { String(format: "%.2f", temperature) },
                        set: { if let v = Double($0) { temperature = v } }
                    )).help("0.6 coding · 0.8 chat · 1.0 research")
                    Divider().frame(width: 1)
                    shortFieldRow(label: "Top-P", placeholder: "0.95", text: Binding(
                        get: { String(format: "%.2f", topP) },
                        set: { if let v = Double($0) { topP = v } }
                    )).help("Nucleus sampling threshold. 1.0 = off.")
                    Divider().frame(width: 1)
                    shortFieldRow(label: "Top-K", placeholder: "20", text: Binding(
                        get: { "\(topK)" },
                        set: { if let v = Int($0) { topK = v } }
                    )).help("Limits sampling to top K tokens. 0 = off.")
                }
                HStack(spacing: 0) {
                    shortFieldRow(label: "Repeat penalty", placeholder: "1.0", text: Binding(
                        get: { String(format: "%.2f", repeatPenalty) },
                        set: { if let v = Double($0) { repeatPenalty = v } }
                    )).help("Penalizes repeated tokens. 1.0 = off.")
                    Divider().frame(width: 1)
                    shortFieldRow(label: "Seed", placeholder: "random", text: $seedStr)
                        .help("Fixed seed for reproducible output. Empty = random.")
                }

                // Performance
                Divider()
                advSubHeader(label: "Performance  (llama-server)", symbol: "cpu")
                HStack(spacing: 0) {
                    shortFieldRow(label: "CPU threads", placeholder: "auto", text: $cpuThreadsStr)
                        .help("CPU threads for GGUF inference. Empty = auto-detect.")
                    Divider().frame(width: 1)
                    shortFieldRow(label: "Batch size", placeholder: "2048", text: $batchSizeStr)
                        .help("Prompt processing batch size.")
                }
                // MLX
                Divider()
                advSubHeader(label: "MLX", symbol: "m.square")
                shortFieldRow(label: "Max KV size", placeholder: "unlimited", text: $mlxMaxKvSizeStr)
                    .help("Caps KV cache memory for MLX. Empty = unlimited.")
            }
            .background(Color.secondary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.18), lineWidth: 0.5)
            )
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.below.square.filled.and.square")
                    .imageScale(.small)
                    .foregroundStyle(Color.secondary)
                Text("Advanced settings")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondary)
                Spacer()
                Text("KV cache · Sampling · Performance · MLX")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.secondary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 0.5)
        )
    }

    // MARK: - Card building blocks

    private func settingsCard<Content: View>(
        label: String,
        symbol: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .imageScale(.small)
                    .foregroundStyle(Color.secondary)
                Text(label.uppercased())
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .tracking(0.4)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color.secondary.opacity(0.06))

            content()
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 0.5)
        )
    }

    private func advSubHeader(label: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).imageScale(.small).foregroundStyle(Color.secondary)
            Text(label.uppercased())
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color.secondary)
                .tracking(0.4)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.05))
    }

    private func pathRow(
        label: String,
        hint: String,
        text: Binding<String>,
        isDir: Bool,
        placeholder: String = "",
        allowedExts: [String] = [],
        checkExecutable: Bool = false,
        onPick: @escaping (URL) -> Void
    ) -> some View {
        // Live existence check for backend binaries — these fields are
        // never actually empty (a guessed default always fills them), so
        // the old empty-vs-not styling gave zero signal about whether the
        // guess is actually correct. Recomputed on every render, cheap
        // (a single stat() call).
        let missing = checkExecutable && !text.wrappedValue.isEmpty
            && !FileManager.default.isExecutableFile(atPath: text.wrappedValue)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 12))
                if missing {
                    Text("not found")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.red)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.red.opacity(0.5), lineWidth: 0.5))
                        .help("Nothing executable at this path — install the engine or fix the path.")
                }
                Spacer()
                Button("Browse…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = !isDir
                    panel.canChooseDirectories = isDir
                    panel.allowsMultipleSelection = false
                    if isDir { panel.directoryURL = URL(fileURLWithPath: text.wrappedValue) }
                    if !allowedExts.isEmpty {
                        panel.allowedContentTypes = allowedExts.compactMap { UTType(filenameExtension: $0) }
                    }
                    if panel.runModal() == .OK, let url = panel.url { onPick(url) }
                }
                .font(.system(size: 11))
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }
            TextField(placeholder.isEmpty ? (isDir ? "/Users/…/models" : "/usr/local/bin/…") : placeholder, text: text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(text.wrappedValue.isEmpty ? Color.secondary : Color.primary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func inlineFieldRow(label: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 12)).fixedSize()
            TextField(placeholder, text: text)
                .font(.system(size: 12))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func shortFieldRow(label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11)).foregroundStyle(Color.secondary)
            TextField(placeholder, text: text)
                .font(.system(size: 12))
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func toggleRow(label: String, hint: String, isOn: Binding<Bool>, tint: Color = Color.accentColor) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 12))
                Text(hint).font(.system(size: 11)).foregroundStyle(Color.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn).toggleStyle(.switch).labelsHidden()
                .tint(tint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func pickerRow(label: String, selection: Binding<String>, options: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11)).foregroundStyle(Color.secondary)
            Picker("", selection: selection) {
                ForEach(options, id: \.0) { tag, name in
                    Text(name).tag(tag)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }


    // MARK: - OrcaRouter tab (optional cloud provider)
    //
    //  Additive by design: this tab configures the OPTIONAL cloud side
    //  (base URL / API key / default model). It never touches local
    //  engine discovery, launching, or the menu — cloud models do not
    //  appear in local scans. The API key lives in the macOS Keychain.

    private var orcaPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("OrcaRouter is an optional cloud provider — 200+ models (DeepSeek, GLM, Kimi and more) behind one OpenAI-compatible endpoint, billed at provider rates with no markup. It is completely separate from your local engines: nothing here changes local discovery, launching, or the menu.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                settingsCard(label: "OrcaRouter", symbol: "cloud") {
                    toggleRow(label: "Enable OrcaRouter",
                              hint: "Off = the app never calls OrcaRouter. Local models are unaffected either way.",
                              isOn: $orcaEnabled)
                    Divider().opacity(0.5)
                    shortFieldRow(label: "Base URL", placeholder: OrcaRouter.defaultBaseURL, text: $orcaBaseURL)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Button {
                                startOrcaSignIn()
                            } label: {
                                Label("Sign in with OrcaRouter", systemImage: "person.badge.key")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.blue)
                            .disabled(orcaSignInBusy)
                            if orcaSignInBusy {
                                ProgressView().scaleEffect(0.55).frame(width: 12, height: 12)
                                Button("Cancel") { cancelOrcaSignIn() }
                                    .font(.system(size: 11))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.secondary)
                            }
                        }
                        if !orcaSignInStatus.isEmpty {
                            Text(orcaSignInStatus)
                                .font(.system(size: 11))
                                .foregroundStyle(orcaSignInOK ? Color.green : Color.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Opens your browser — new users sign up right there. Approve once and the key is stored automatically (no copy-paste).")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("API key — or paste an existing one").font(.system(size: 12))
                        HStack(spacing: 8) {
                            SecureField(orcaKeyIsSet ? "•••••••• (stored in Keychain)" : "Paste your OrcaRouter key…", text: $orcaKeyInput)
                                .font(.system(size: 11, design: .monospaced))
                            Button("Save") { saveOrcaKey() }
                                .font(.system(size: 11))
                                .buttonStyle(.plain)
                                .foregroundStyle(orcaKeyInput.isEmpty ? Color.secondary : Color.accentColor)
                                .disabled(orcaKeyInput.isEmpty)
                            if orcaKeyIsSet {
                                Button("Copy key") { copyOrcaKey() }
                                    .font(.system(size: 11))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.accentColor)
                                    .help("Copy the stored key to the clipboard — for Hermes, pi, opencode, Codex…")
                                Button("Remove") { removeOrcaKey() }
                                    .font(.system(size: 11))
                                    .buttonStyle(.plain)
                                    .foregroundStyle(Color.red.opacity(0.8))
                            }
                        }
                        Text(orcaKeyIsSet
                             ? "Key stored in the macOS Keychain — it is never written to settings files." + (orcaCopyFeedback.isEmpty ? "" : "  \(orcaCopyFeedback)")
                             : "No key stored yet — sign in above, or paste an existing key and Save.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Default model").font(.system(size: 12))
                        Picker("", selection: $orcaDefaultModel) {
                            Text("orcarouter/auto — auto-route").tag("orcarouter/auto")
                            ForEach(orcaCatalog, id: \.self) { id in
                                Text(id).tag(id)
                            }
                            if !orcaDefaultModel.isEmpty
                                && orcaDefaultModel != "orcarouter/auto"
                                && !orcaCatalog.contains(orcaDefaultModel) {
                                Text("\(orcaDefaultModel) — custom").tag(orcaDefaultModel)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(orcaCatalog.isEmpty
                             ? "Keep auto-route, or hit Test connection above to fetch the catalog and pick a specific model."
                             : "Catalog: \(orcaCatalog.count) models — the picked model is what “Copy model id” and the menu bar row use.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Button(orcaTesting ? "Testing…" : "Test connection") { testOrcaConnection() }
                                .font(.system(size: 11))
                                .buttonStyle(.borderedProminent)
                                .tint(.blue)
                                .disabled(orcaTesting)
                            if !orcaTestStatus.isEmpty {
                                Text(orcaTestStatus)
                                    .font(.system(size: 11))
                                    .foregroundStyle(orcaTestOK ? Color.green : Color.red)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Text("Calls GET <base>/models with your key — verifies the key and lists the live catalog.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider().opacity(0.5)
                    HStack(spacing: 6) {
                        Button("Sign up / get a key — supports this app (referral link)") {
                            if let u = URL(string: OrcaRouter.referralURL) { NSWorkspace.shared.open(u) }
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }

                settingsCard(label: "Using it", symbol: "terminal") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Any OpenAI-compatible client works: base URL \(orcaBaseURL.isEmpty ? OrcaRouter.defaultBaseURL : orcaBaseURL), header Authorization: Bearer <key>, model = an id from the catalog — e.g. orcarouter/auto (auto-routes) or a specific one like deepseek/deepseek-v4.1-flash or z-ai/glm-5.3-flash.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Ready-made snippets (Codex CLI + generic) ship in the repo under integrations/.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .padding(.bottom, 12)
        }
    }

    private func saveOrcaKey() {
        let k = orcaKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        if OrcaRouter.saveKey(k) {
            orcaKeyInput = ""
            orcaKeyIsSet = true
            orcaTestStatus = ""
        }
    }

    private func copyOrcaKey() {
        guard let k = OrcaRouter.loadKey() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(k, forType: .string)
        orcaCopyFeedback = "✓ Copied to clipboard."
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if orcaCopyFeedback == "✓ Copied to clipboard." { orcaCopyFeedback = "" }
        }
    }

    private func removeOrcaKey() {
        _ = OrcaRouter.deleteKey()
        orcaKeyIsSet = false
        orcaTestStatus = ""
        orcaCopyFeedback = ""
    }

    private func startOrcaSignIn() {
        orcaSignInBusy = true
        orcaSignInStatus = "Waiting for approval in your browser…"
        orcaSignInOK = true
        let c = orcaSignIn
        c.onFinish = { msg, ok in
            orcaSignInBusy = false
            orcaSignInStatus = msg
            orcaSignInOK = ok
            if ok { orcaKeyIsSet = true }
        }
        c.start()
    }

    private func cancelOrcaSignIn() {
        orcaSignIn.cancel()
        orcaSignInBusy = false
        orcaSignInStatus = ""
    }

    private func testOrcaConnection() {
        orcaTesting = true
        orcaTestStatus = ""
        let base = orcaBaseURL
        let key  = orcaKeyInput.isEmpty
            ? (OrcaRouter.loadKey() ?? "")
            : orcaKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let r = await OrcaRouter.testConnection(baseURL: base, apiKey: key)
            await MainActor.run {
                orcaTesting = false
                orcaTestOK = r.ok
                orcaTestStatus = r.message
                if r.ok && !r.modelIDs.isEmpty {
                    orcaCatalog = r.modelIDs
                    UserDefaults.standard.set(r.modelIDs, forKey: "orcaModelCatalog")
                }
            }
        }
    }

    // MARK: - Per-Model tab (redesign Phase 4: master-detail)
    //
    //  Was a DisclosureGroup wall repeating 11 TextFields per model.
    //  Now a sidebar (running state + override-count pill) + a detail
    //  pane reusing the Local tab's row language, with per-field
    //  OVERRIDE/LOCAL badges so "what did I customize?" reads at a
    //  glance instead of requiring a value-by-value diff against Local.

    /// The field keys that make up a model's overridable settings —
    /// shared by the sidebar's count pill and the detail rows' badges.
    private static let overrideKeys = [
        "port", "ctx", "temperature", "topP", "topK", "repeatPenalty",
        "kvCacheTypeK", "kvCacheTypeV", "thinkingEnabled", "suppressReasoning", "enableMtp", "enableDflash", "extraArgs",
    ]

    private func overrideCount(for model: ModelEntry) -> Int {
        guard manager.perModelOverrideEnabled(for: model) else { return 0 }
        return Self.overrideKeys.filter { manager.perModelSettingExists($0, for: model) }.count
    }

    private var selectedModel: ModelEntry? {
        manager.models.first(where: { $0.id == selectedModelID }) ?? manager.models.first
    }

    private var modelsPane: some View {
        Group {
            if manager.models.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "cube").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("No models found").font(.system(size: 13, weight: .medium))
                    Text("Set a Models directory in the Local tab.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    modelSidebar
                    Divider()
                    if let model = selectedModel {
                        modelDetail(for: model)
                    }
                }
            }
        }
    }

    // MARK: Sidebar

    private var modelSidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(manager.models) { model in
                    sidebarRow(for: model)
                }
            }
            .padding(6)
        }
        .frame(width: 168)
        .background(Color.secondary.opacity(0.035))
    }

    private func sidebarRow(for model: ModelEntry) -> some View {
        let _ = manager.refreshTrigger
        let state = manager.state(for: model)
        let isSelected = selectedModel?.id == model.id
        let count = overrideCount(for: model)
        return HStack(spacing: 6) {
            Circle()
                .fill(state.isRunning ? Color.green : Color.clear)
                .overlay(
                    Circle().stroke(state.isRunning ? Color.clear : Color.secondary.opacity(0.5), lineWidth: 1.2)
                )
                .frame(width: 6, height: 6)
            Text(parseModelName(model.name).display)
                .font(.system(size: 12))
                .lineLimit(1)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isSelected ? Color.white.opacity(0.95) : Color.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        (isSelected ? Color.white.opacity(0.24) : Color.secondary.opacity(0.16)),
                        in: Capsule()
                    )
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isSelected ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { selectedModelID = model.id }
    }

    // MARK: Detail

    @ViewBuilder
    private func modelActionButton(for model: ModelEntry, state: ModelState) -> some View {
        if state.isRunning {
            Button("Unload") { manager.unloadModel(model) }.controlSize(.small)
        } else if manager.switchingTo == model.id {
            Text("Switching…").font(.system(size: 11)).foregroundStyle(.secondary)
        } else {
            HStack(spacing: 4) {
                Button("Load") { manager.loadModel(model) }.controlSize(.small)
                if manager.anyRunning {
                    Button("Switch") { manager.switchModel(model) }.controlSize(.small)
                }
            }
        }
    }

    private func backendChip(_ backend: ModelBackend) -> some View {
        Text(backend.rawValue)
            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(backend == .mlx ? Color.purple : Color.secondary)
    }

    /// Small "OVERRIDE" / "LOCAL" indicator — the badge language that
    /// makes per-field customization legible without a value-by-value
    /// comparison against the Local tab.
    private func overrideBadge(active: Bool) -> some View {
        Text(active ? "OVERRIDE" : "LOCAL")
            .font(.system(size: 8, weight: .bold))
            .tracking(0.3)
            .foregroundStyle(active ? Color.accentColor : Color.secondary.opacity(0.55))
            .frame(width: 58, alignment: .trailing)
    }

    private func overrideRow<Content: View>(
        label: String, key: String, model: ModelEntry, overrideOn: Bool,
        @ViewBuilder field: () -> Content
    ) -> some View {
        let active = overrideOn && manager.perModelSettingExists(key, for: model)
        return HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            field()
            Spacer()
            overrideBadge(active: active)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func modelDetail(for model: ModelEntry) -> some View {
        let _ = manager.refreshTrigger
        let state = manager.state(for: model)
        let overrideOn = manager.perModelOverrideEnabled(for: model)
        let parsed = parseModelName(model.name)

        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(parsed.display).font(.system(size: 14, weight: .bold)).lineLimit(1)
                    if let q = parsed.quant { quantChip(q) }
                    backendChip(model.backend)
                    Spacer()
                    modelActionButton(for: model, state: state)
                }
                Text(model.name)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)

                Divider()

                HStack {
                    Toggle(isOn: Binding<Bool>(
                        get: { overrideOn },
                        set: { newVal in
                            manager.setPerModelOverride(newVal, for: model)
                            manager.refreshTrigger += 1
                        }
                    )) { Text("Override Local Settings").font(.system(size: 12)) }
                    .toggleStyle(.switch).controlSize(.small)
                    Spacer()
                    if overrideOn {
                        Button("Reset to Local") {
                            manager.resetPerModel(for: model)
                            manager.refreshTrigger += 1
                        }
                        .controlSize(.small).foregroundStyle(Color.red)
                    }
                }

                VStack(spacing: 0) {
                    overrideRow(label: "Port", key: "port", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { String(format: "%d", manager.perModelPort(for: model)) },
                            set: { if let p = Int($0), p >= 0, p < 65536 { manager.setPerModelPort(p, for: model) } }
                        )).frame(width: 70).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Context", key: "ctx", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { manager.formatCtxDisplay(manager.perModelCtxSize(for: model)) },
                            set: { if let c = manager.parseCtxInput($0) { manager.setPerModelCtxSize(c, for: model) } }
                        )).frame(width: 70).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Temperature", key: "temperature", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { String(format: "%.2f", manager.perModelSetting("temperature", default: manager.settings.temperature, for: model) as Double) },
                            set: { if let v = Double($0) { manager.setPerModelSetting(v, for: model, key: "temperature") } }
                        )).frame(width: 60).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Top-P", key: "topP", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { String(format: "%.2f", manager.perModelSetting("topP", default: manager.settings.topP, for: model) as Double) },
                            set: { if let v = Double($0) { manager.setPerModelSetting(v, for: model, key: "topP") } }
                        )).frame(width: 60).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Top-K", key: "topK", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { String(format: "%d", manager.perModelSetting("topK", default: manager.settings.topK, for: model) as Int) },
                            set: { if let v = Int($0) { manager.setPerModelSetting(v, for: model, key: "topK") } }
                        )).frame(width: 60).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Repeat penalty", key: "repeatPenalty", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { String(format: "%.2f", manager.perModelSetting("repeatPenalty", default: manager.settings.repeatPenalty, for: model) as Double) },
                            set: { if let v = Double($0) { manager.setPerModelSetting(v, for: model, key: "repeatPenalty") } }
                        )).frame(width: 60).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "K cache", key: "kvCacheTypeK", model: model, overrideOn: overrideOn) {
                        Picker("", selection: Binding<String>(
                            get: { manager.perModelSetting("kvCacheTypeK", default: manager.settings.kvCacheTypeK, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "kvCacheTypeK") }
                        )) {
                            Text("f16").tag("f16"); Text("q8_0").tag("q8_0"); Text("q4_0").tag("q4_0")
                        }.pickerStyle(.menu).frame(width: 80).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "V cache", key: "kvCacheTypeV", model: model, overrideOn: overrideOn) {
                        Picker("", selection: Binding<String>(
                            get: { manager.perModelSetting("kvCacheTypeV", default: manager.settings.kvCacheTypeV, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "kvCacheTypeV") }
                        )) {
                            Text("f16").tag("f16"); Text("q8_0").tag("q8_0"); Text("q4_0").tag("q4_0")
                        }.pickerStyle(.menu).frame(width: 80).controlSize(.small).disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Thinking", key: "thinkingEnabled", model: model, overrideOn: overrideOn) {
                        Toggle("", isOn: Binding<Bool>(
                            get: { manager.perModelSetting("thinkingEnabled", default: manager.settings.thinkingEnabled, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "thinkingEnabled") }
                        )).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Suppress reasoning", key: "suppressReasoning", model: model, overrideOn: overrideOn) {
                        Toggle("", isOn: Binding<Bool>(
                            get: { manager.perModelSetting("suppressReasoning", default: manager.settings.suppressReasoning, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "suppressReasoning") }
                        )).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "MTP", key: "enableMtp", model: model, overrideOn: overrideOn) {
                        Toggle("", isOn: Binding<Bool>(
                            get: { manager.perModelSetting("enableMtp", default: manager.settings.enableMtp, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "enableMtp") }
                        )).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "DFlash", key: "enableDflash", model: model, overrideOn: overrideOn) {
                        Toggle("", isOn: Binding<Bool>(
                            get: { manager.perModelSetting("enableDflash", default: manager.settings.enableDflash, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "enableDflash") }
                        )).toggleStyle(.switch).controlSize(.small).labelsHidden().disabled(!overrideOn)
                    }
                    Divider().padding(.leading, 12)
                    overrideRow(label: "Extra args", key: "extraArgs", model: model, overrideOn: overrideOn) {
                        TextField("", text: Binding<String>(
                            get: { manager.perModelSetting("extraArgs", default: manager.settings.globalExtraArgs, for: model) },
                            set: { manager.setPerModelSetting($0, for: model, key: "extraArgs") }
                        )).textFieldStyle(.roundedBorder).controlSize(.small).disabled(!overrideOn)
                    }
                }
                .background(Color.secondary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.18), lineWidth: 0.5)
                )

                if overrideOn {
                    HStack {
                        Spacer()
                        Button("Reset to Default") {
                            let d = AppSettings()
                            manager.setPerModelPort(d.defaultPort, for: model)
                            manager.setPerModelCtxSize(d.defaultCtxSize, for: model)
                            manager.setPerModelSetting(d.temperature, for: model, key: "temperature")
                            manager.setPerModelSetting(d.topP, for: model, key: "topP")
                            manager.setPerModelSetting(d.topK, for: model, key: "topK")
                            manager.setPerModelSetting(d.repeatPenalty, for: model, key: "repeatPenalty")
                            manager.setPerModelSetting(d.kvCacheTypeK, for: model, key: "kvCacheTypeK")
                            manager.setPerModelSetting(d.kvCacheTypeV, for: model, key: "kvCacheTypeV")
                            manager.setPerModelSetting(d.thinkingEnabled, for: model, key: "thinkingEnabled")
                            manager.setPerModelSetting(d.suppressReasoning, for: model, key: "suppressReasoning")
                            manager.setPerModelSetting(d.enableMtp, for: model, key: "enableMtp")
                            manager.setPerModelSetting(d.enableDflash, for: model, key: "enableDflash")
                            manager.setPerModelSetting(d.globalExtraArgs, for: model, key: "extraArgs")
                            manager.refreshTrigger += 1
                        }
                        .controlSize(.small).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
        }
    }


    // MARK: - Help tab

    private var helpPane: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Table of contents
                    tocSection(proxy: proxy)

                    // Sections — task-oriented: get started → daily use →
                    // tune → connect → fix. Reference material last.
                    helpSection(number: "1", title: "Getting started", id: "s1", proxy: proxy) {
                        helpEntry("LM Switcher runs AI models entirely on your Mac.",
                                  "No account, no cloud, no data leaving your machine. You download model files; this app starts and stops them for you.",
                                  mono: false)
                        helpEntry("Step 0 — Install an engine (one-time)",
                                  "In Terminal: brew install llama.cpp — that covers GGUF models, which is all most people need. For Apple MLX models, also: pip install mlx-lm. For MTPLX models (native MTP spec-decode), install: pip install mtplx. For Splash (the M1/M2 Metal engine), run install-m1.sh from the paperniuk/splash releases page — it installs splash-m1 to /opt/homebrew/bin. For sushi (the mlx-serve fork with EXL3 packs): brew install beamivalice/tap/sushi.",
                                  detail: "Paths are auto-detected; override in Local → Backends. Defaults: /opt/homebrew/bin/llama-server, the newest Python user-install of mlx_lm.server, your active venv's mtplx (LM Switcher checks ~/AI/envs/omlx-env/bin/mtplx first), mlx-serve (~/AI/tools/mlx-serve/current/mlx-serve, then /opt/homebrew/bin/mlx-serve), splash-m1 (/opt/homebrew/bin/splash-m1, then ~/.local/bin/splash-m1), and sushi (/opt/homebrew/bin/sushi, then ~/.local/bin/sushi).",
                                  mono: false)
                        helpEntry("Step 1 — Download a model",
                                  "Models are free files from Hugging Face (links below). Not sure what fits your Mac? Use the table in section 5 — e.g. with 16 GB of RAM, search \"Qwen3.5 9B GGUF\" and download the file ending in Q4_K_M.gguf.",
                                  detail: "GGUF = a single .gguf file. MLX = a folder containing config.json + *.safetensors.",
                                  mono: false)
                        helpLinks([("Hugging Face — GGUF models", "https://huggingface.co/models?library=gguf"),
                                   ("MLX community", "https://huggingface.co/mlx-community")])
                        helpEntry("Step 2 — Tell the app where your models live",
                                  "Settings → Local → Models directory: pick the folder you download models into. The app watches it — new downloads appear automatically.",
                                  detail: "Scanned recursively. Hidden folders and mmproj-*/mtp-* companion files are excluded from the list on purpose — they belong to other models.",
                                  mono: false)
                        helpEntry("Step 3 — Load it",
                                  "Click the model in the menu bar dropdown. A green dot and a port number (like :8080) mean it's running.",
                                  mono: false)
                        helpEntry("Step 4 — Talk to it",
                                  "Simplest: open the model's address in your browser — GGUF (llama.cpp), MTPLX and Splash models include a built-in chat page (MTPLX also serves /dashboard/ and /docs; Splash serves its chat at http://127.0.0.1:8095/; mlx-serve serves its own front page at http://127.0.0.1:11234/; sushi serves its chat page at http://127.0.0.1:12345/). See section 8 for the one-file chat page that covers the engines without a UI. Or right-click the running model → Copy endpoint, and paste it into any chat app that accepts an \"OpenAI-compatible\" server (no API key needed — type anything if a key is required).",
                                  detail: "Endpoint is http://127.0.0.1:PORT/v1 — standard OpenAI chat-completions API, bound to 127.0.0.1, so other machines can't reach it.",
                                  mono: false)
                    }

                    helpSection(number: "2", title: "Everyday use", id: "s2", proxy: proxy) {
                        helpEntry("Click a model to load it; Unload to stop it.",
                                  "Each model gets its own port, so several can run at once — if they fit in memory.",
                                  mono: false)
                        helpEntry("Hover a row for quick actions.",
                                  "Hovering a running model reveals small copy / pin / unload buttons right there — no menu needed. Hovering a stopped model reveals a load button. Right-click still gives the full list, including \"Switch to\".",
                                  mono: false)
                        helpEntry("Switch = swap safely.",
                                  "\"Switch to\" loads the new model first, checks it's healthy, THEN stops the others. If the new one fails, the old one keeps running.",
                                  mono: false)
                        helpEntry("Running 2+ models shows checkboxes.",
                                  "Untick the ones you want to keep, then \"Unload selected\". The ⏹ footer button stops everything at once — no confirmation dialog; you get a few seconds to Undo instead if that was a mistake. ↻ re-scans your models folder.",
                                  mono: false)
                        helpEntry("The memory bar is your dashboard.",
                                  "A stacked bar at the TOP of the menu — grey for other apps, colored segments for your running models, empty track for free RAM. Green normal = all is well. Orange warning or red critical = your Mac is running out of memory: unload something.",
                                  detail: "Refreshed every 3 s while the menu is open, same formula as Activity Monitor. Hover any segment for its name and size; hover a running model's port for that model's RAM use.",
                                  mono: false)
                        helpEntry("\"Swap left over\" ≠ unload anything.",
                                  "If you see this with a green normal state, it's memory OTHER apps got displaced while a big model was loaded — not the model you just unloaded (that memory is freed the instant it exits). It drains on its own as those apps wake up, or clears fully on reboot. Nothing to do here.",
                                  mono: false)
                        helpEntry("Hover a stopped model to preview it.",
                                  "The memory bar previews what loading that model WOULD do — a translucent segment appended to the bar, with a line underneath saying how much would be left, or that it won't fit.",
                                  mono: false)
                        helpEntry("Dimmed models probably won't fit.",
                                  "A greyed-out model, tagged \"won't fit\", is bigger than your current free memory. You can still load it — clicking Load shows a quick warning first (roughly how much will go to swap), then proceeds.",
                                  mono: false)
                        helpEntry("Pin anything that must stay up.",
                                  "Pinning protects a model from automation — AI agents and idle auto-unload can't stop it. Your own Unload buttons always work.",
                                  mono: false)
                        helpEntry("Type to filter.",
                                  "Once your library gets large, a search field appears below the memory bar — type any part of a model's name to narrow the list.",
                                  mono: false)
                        helpEntry("Clock icon = agent activity.",
                                  "Shows what MCP-connected agents have loaded or unloaded while you weren't looking. Click again (now an ✕) to go back to your models.",
                                  detail: "This history is kept whether or not \"Notify on agent actions\" is on — that toggle only controls the macOS notification, not what the clock icon can show you.",
                                  mono: false)
                        helpEntry("Which engine runs your model?",
                                  "The engine is decided when the app DISCOVERS the model — the file format plus the folder it lives in. GGUF files → llama-server (or ds4-server when they sit in the DS4 folder). Folders → MLX-shaped, then the tree that owns them wins: mtplx_runtime.json → MTPLX, the mlx-serve store → mlx-serve, the sushi store → sushi, the oMLX root → oMLX, a Splash package (manifest.json + target/, under the Splash root) → Splash, a Strata run config (strata-<model>.json in the Strata config dir) → Strata, otherwise mlx_lm.server. Nine engines, one owner per tree — nothing double-lists.",
                                  detail: "There is no engine picker: to run the same weights on another engine, put a REAL copy in that engine's root (symlinks are ignored — except in the Splash root, where the installer symlinks packages on purpose). Or hot-load any MLX folder into mlx-serve with POST /v1/load-model. \"Switch\" swaps WHICH model runs, never the engine. Full map — opens in a window right here:",
                                  mono: false)
                        Button("Open the engine-selection map") { EngineMapWindow.shared.show() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .padding(.bottom, 8)
                    }

                    helpSection(number: "3", title: "Settings explained", id: "s3", proxy: proxy) {
                        Group {
                            helpSub("Models card")
                            helpEntry("Models directory", "The folder the app scans for models.")
                            helpEntry("Default port", "Where the first model listens; the rest count up from it (8080, 8081, …). Change it if something else already uses 8080.")
                            helpEntry("Context size", "How much conversation the model remembers at once. 4k ≈ a few pages of text; 64k ≈ a short book. Bigger remembers more but uses more memory.",
                                      detail: "Tokens; accepts k-suffix or plain integers; passed as --ctx-size. Memory cost grows linearly — see section 5.")
                            helpEntry("Idle unload (min)", "Automatically stop models nobody has used for this many minutes. Empty = never. You get a notification when it happens; pinned models are exempt.",
                                      detail: "Activity observed via llama-server's /slots endpoint, checked ~every 30 s. GGUF only — MLX servers don't expose activity.")
                            helpEntry("Extra args", "Power-user field: anything typed here is passed to every server launch.",
                                      detail: "Quote-aware parsing; per-model extra args are appended after these.")
                        }
                        Group {
                            helpSub("Backends card")
                            helpEntry("llama-server / mlx_lm.server", "Where the two engines live. Only touch these if you installed an engine somewhere unusual. A red \"not found\" tag means nothing executable exists at that path yet — install the engine (section 1) or fix the path.")
                            helpEntry("omlx", "oMLX server binary — ONE process serves every model under the oMLX model dir on a single port. Leave empty to auto-detect: LM Switcher checks ~/AI/envs/omlx-env/bin/omlx first, then /opt/homebrew/bin/omlx, then PATH.",
                                      detail: "A model folder under the oMLX root (org/model nesting up to 2 levels) is listed as an oMLX model and excluded from the plain MLX scan, so it is never double-listed. An oMLX server that is already running is adopted instead of spawning a second one.")
                            helpEntry("oMLX model dir · oMLX port", "Root folder scanned for oMLX-served models (default ~/AI/models/omlx) and the shared port for the one oMLX server (default 8000 — clear of llama.cpp 8080, MTPLX 8085, DS4 8090).",
                                      detail: "oMLX is the one SHARED server: stopping any oMLX model stops the server for all of them (the omlx-server worker is killed by port listener, since it survives its parent). Sampling, MTP and vision settings for oMLX models are oMLX's own — they live in ~/.omlx/model_settings.json (mtp_enabled) and LM Switcher passes no sampling flags for oMLX.")
                            helpEntry("mtplx", "MTPLX binary — the pipeline for models with native MTP spec-decode. Leave empty to auto-detect: LM Switcher checks ~/AI/envs/omlx-env/bin/mtplx first, then ~/.local/bin/mtplx, then PATH.", 
                                      detail: "Recognized automatically when a model directory contains mtplx_runtime.json. One server per model, port/depth/profile configurable here and per-model.")
                            helpEntry("MTPLX port · Depth · Profile", "Port for MTPLX servers (default 8085). Depth = MTP draft depth 1–3 (start at 3). Profile: turbo (fastest), sustained, or exact.",
                                      detail: "Measured on an M2 Max 64 GB with Qwen3.8-27B-MTPLX-Optimized-Speed: ≈12 t/s plain autoregressive vs ≈18 / 19 / 25 t/s at depth 1 / 2 / 3 — depth 3 is ~2×. Run `mtplx tune --model <model folder> --depths 1,2,3` to benchmark the depths for a specific model; it saves the best depth for that model automatically (artifacts under ~/outputs/cli/tune/).")
                            helpEntry("MTPLX models in your library", "An MTPLX model is a folder containing mtplx_runtime.json next to config.json + *.safetensors. Put packs in the Models directory as REAL folders: `mtplx pull <repo>` downloads to ~/.mtplx/models/<org>--<name>, which the app will NOT see (it does not follow symlinks) — move the folder in. Update a pack in place with `mtplx models --update <repo> --installed-path <folder>`.",
                                      detail: "Only folders with mtplx_runtime.json are treated as MTPLX — plain MLX folders are untouched, and MTPLX models always use their own tokenizer template rather than the Chat template field. Depth and profile can be set per model in the Per-Model tab.")
                            helpEntry("MTPLX chat UI (no Open WebUI needed)", "Every loaded MTPLX model serves its own web chat at http://127.0.0.1:<port>/ while it runs — plus /dashboard/ for live stats and /docs for the OpenAI-compatible API reference. Nothing to install.",
                                      detail: "Launched with --no-auth and bound to 127.0.0.1 only, like every other backend here — reaching it from a phone or another Mac means relaunching that model by hand with --host 0.0.0.0 plus an --api-key. Use `mtplx connect openwebui --port <port> --model-id <id>` only if you specifically want Open WebUI (Docker: point it at http://host.docker.internal:<port>/v1).")
                            helpEntry("ds4-server", "DwarfStar engine binary — a purpose-built Metal engine for curated large models (DeepSeek V4 Flash/PRO, GLM 5.x, Qwen3.8-Flash-Next). Leave empty to auto-detect ~/Projects/ds4-metal/ds4-server, then PATH.",
                                      detail: "Models live in their own directory (default ~/Projects/ds4-metal/gguf) and are recognized automatically; one server per model. Qwen3.8-Flash-Next models additionally need their PLE sidecar next to the model file — LM Switcher attaches it automatically.")
                            helpEntry("DS4 model dir · DS4 port", "Directory with ds4-served GGUFs (default: the ds4-metal checkout's gguf/ folder). Port for DS4 servers, default 8090 — clear of llama.cpp 8080, MTPLX 8085, and oMLX 8000.",
                                      detail: "DS4 models launch at the daily settings measured for 64 GB Macs: 1024-token prefill chunks, MTP speculation with exact sampling, context from Context size above. Memory: ~44.8 GiB planned at 64K context, plus demand-paged PLE pages.")
                            helpEntry("mlx-serve", "mlx-serve (ddalcu) — ONE native server serves every model in its store (~/.mlx-serve/models) on a single port (default 11234). Models load on demand when a request names them; Unload frees ONE model's RAM and the server stays up, ready for agents. Leave the binary empty to auto-detect ~/AI/tools/mlx-serve/current/mlx-serve, then /opt/homebrew/bin/mlx-serve, then PATH.",
                                      detail: "Install: brew install mlx-serve (tap ddalcu/mlx-serve) or stage a release tarball from github.com/ddalcu/mlx-serve/releases. Serves OpenAI, Anthropic AND Ollama wires at http://127.0.0.1:11234 — Claude Code, pi, opencode can point straight at it. A LaunchAgent (com.rolandchia.mlx-serve) keeps it always available. Its store is excluded from the plain MLX scan, so models never double-list.")
                            helpEntry("splash-m1", "splash-m1 launcher — the paperniuk/splash fork of incoai/splash, a Metal engine for M1/M2 Macs (register-matrix kernels; measured ~2.3× MTPLX on the 27B). ONE server per model. Leave empty to auto-detect /opt/homebrew/bin/splash-m1, then ~/.local/bin/splash-m1, then PATH.",
                                      detail: "Install: download install-m1.sh from github.com/paperniuk/splash releases (release 1.0.2-m1.1) and run it in Terminal — it verifies a SHA-256, installs per-user under ~/Library/Application Support/Splash-M1, and never touches a brew-installed splash. Needs macOS 26.4+ (Metal 4).")
                            helpEntry("Splash model dir · Splash port", "Root scanned for Splash packages (default ~/Library/Application Support/Splash/models — org/model nesting up to 2 levels) and the port for Splash servers (default 8095 — clear of llama.cpp 8080, oMLX 8000, MTPLX 8085, DS4 8090, mlx-serve 11234).",
                                      detail: "A Splash package is the engine's own layout: manifest.json + target/ (layer bins) + draft/ (DFlash2 drafter) + tokenizer/, optionally vision/. Only packages under this root load — --model takes the Hugging Face repo id (owner/repo) and the engine rejects plain GGUF/MLX files entirely. One server per model: set a per-model port to run two packs at once.")
                            helpEntry("Splash packs to run", "Download the official packages (the installer symlinks them into the Splash root; `hf download incoai/Qwen3.8-27B-Splash` also works). Two packs: incoai/Qwen3.8-27B-Splash (~17 GB dense — strongest 27B on this Mac) and incoai/Qwen3.6-35B-A3B-Splash (~21 GB MoE — the agent-throughput pick, ~203 tok/s on M2 Max).",
                                      detail: "Measured on an M2 Max 64 GB (2026-09-27, greedy 400-token runs, same harness): the 27B decoded ~2.3× faster than MTPLX turbo depth-3 at equal prefill. MCP note: Splash packages carry no KV geometry, so the agent swap guard sees file-size-only estimates and refuses an MCP load unless \"Allow swap for agent loads\" is ON — app loads are never blocked.")
                            helpEntry("sushi", "sushi (beamivalice/sushi) — the mlx-serve fork serving EXL3/affine \"sushi quants\": ONE shared server serves every model in its store (~/.sushi/models) on a single port (default 12345), with a built-in chat page at http://127.0.0.1:12345/. Unload frees ONE model's RAM (POST /v1/unload-model) and the server stays up. Leave the binary empty to auto-detect /opt/homebrew/bin/sushi, then ~/.local/bin/sushi, then PATH.",
                                      detail: "Install: brew install beamivalice/tap/sushi — or stage a release tarball from github.com/beamivalice/sushi/releases. Loads on a 64 GB Mac spawn with an explicit --ctx-size 131072 and --max-resident-mem 0 (the free-RAM-derived default cap would otherwise refuse a 49 GB pack). Qwen3.8-Flash-Next-Sushi-3bpw on an M2 Max 64 GB (2026-09-29): ~30 tok/s decode, ~337 tok/s prefill — faster than ds4 Q2 (26 / 265) on the same box. The store is excluded from the plain MLX scan, so models never double-list.")
                            helpEntry("Chat template", "Leave empty — the model's built-in template is right for normal chat. Set a custom .jinja file only if a coding agent misbehaves with tool calls. MTPLX models always use their own tokenizer template — the chat template field does not apply to them.",
                                      detail: "Passed as --chat-template-file. Needed mainly for Gemma 4 agentic use — see section 6.")
                        }
                        Group {
                            helpSub("Inference card")
                            helpEntry("Flash attention", "Faster and leaner on Apple Silicon. Leave ON.")
                            helpEntry("Thinking mode", "Whether the model reasons before answering: usually better for coding, slower replies. ON for quality, OFF for speed. Not the same as Suppress reasoning — this decides if thinking happens at all.",
                                      detail: "For tool-calling/agentic harnesses specifically, reports are mixed — some setups do better with it ON, some get more reliable tool calls with it OFF (a few harnesses mishandle tool calls made mid-\"thinking\"). Worth testing both ways with your model and harness rather than assuming. OFF sends --chat-template-kwargs {\"enable_thinking\":false}.")
                            helpEntry("Suppress reasoning", "Whether the thinking is SHOWN to your chat app. The model still reasons (if Thinking mode is ON); this just hides the internal monologue from apps that would crash or print it. Leave ON unless your app displays reasoning natively.",
                                      detail: "Strips Gemma 4's reasoning_content field; applied as --reasoning off --reasoning-format none.")
                            helpEntry("MTP (speed boost)", "Lets supported models write several words at a time. Leave ON; models without MTP simply ignore it. This toggle is for llama-server — MTPLX models (mtplx_runtime.json) handle their own MTP and ignore this setting.",
                                      detail: "Detected via companion mtp-*.gguf (same folder or MTP/ subfolder) or -MTP- in the filename; attached with --spec-type draft-mtp.")
                            helpEntry("DFlash (speed boost)", "Block-diffusion speculative decoding for Muse Glimmer and similar models. Leave ON; skipped automatically when no dflash-*.gguf companion sits next to the model.",
                                      detail: "Attached with --spec-type draft-dflash --spec-draft-model <dflash-*.gguf> --spec-draft-n-max 15. On M2 Max this takes Muse Glimmer Q4 from ~9 to ~25 t/s. Mutually exclusive with MTP — DFlash is skipped when an MTP head is attached.")
                            helpEntry("Mlock", "Pins the model into RAM so macOS can never move it to disk. Only enable with plenty of spare memory. GGUF only.",
                                      detail: "Not related to \"Allow swap for agent loads\": Mlock governs the OS's treatment of a model already in memory, for every load, agent or not.")
                            helpEntry("No-mmap", "Loads the model into memory up front instead of streaming from disk. Can help on some setups; fine to ignore. GGUF only.")
                        }
                        Group {
                            helpSub("Agent access (MCP) card")
                            helpEntry("Allow agent control", "The master switch that lets AI assistants manage your models. OFF = agents are completely blocked. Turning it ON reveals the two toggles below. See section 7.")
                            helpEntry("Allow swap for agent loads", "Shown when agent control is ON. OFF: an agent load that doesn't fit in free RAM is refused, and the agent is told the largest context size that WOULD fit. ON: the load proceeds and the agent gets a swap warning.",
                                      detail: "An admission policy for agent requests only — it never changes how a loaded model is kept in memory (that's Mlock) and never affects loads you start yourself.")
                            helpEntry("Notify on agent actions", "Shown when agent control is ON. Posts a macOS notification whenever an agent loads or unloads a model — nothing happens behind your back. ON by default.")
                        }
                        Group {
                            helpSub("Advanced settings (collapsed at the bottom)")
                            helpEntry("K / V cache type", "Compresses conversation memory. The default (q8_0 + q4_0) roughly halves memory use with barely any quality loss. f16 = maximum quality, maximum memory.")
                            helpEntry("Temperature · Top-P · Top-K", "Creativity dials — how deterministic vs. varied the output is. See \"Suggested starting points by task\" below for concrete numbers.")
                            helpEntry("Repeat penalty", "Raise to 1.1–1.5 if the model gets stuck repeating itself. 1.0 = off.")
                            helpEntry("Seed", "Set a number to make output reproducible. Empty = random.")
                            helpEntry("CPU threads / Batch size", "Leave empty/default unless you know why. GGUF only.")
                            helpEntry("Max KV size (MLX)", "Caps conversation memory for MLX models. Set 4096–8192 on 16 GB Macs to avoid running out.")
                        }
                        Group {
                            helpSub("Suggested starting points by task")
                            helpEntry("These are starting points, not rules.",
                                      "Every model and harness behaves a little differently — treat the numbers below as where to begin, then adjust Temperature/Top-P/Top-K/Repeat penalty yourself in Local or Per-Model until it feels right. Nothing here is enforced or auto-applied.",
                                      mono: false)
                            helpEntry("General chat", "Temp 0.7 · Top-P 0.8 · Top-K 20 · Repeat penalty 1.0 · Thinking OFF.",
                                      detail: "Qwen's own published non-thinking-mode defaults — verified against Qwen3's model card, not folklore.")
                            helpEntry("Coding", "Temp 0.6 · Top-P 0.95 · Top-K 20 · Repeat penalty 1.0 · Thinking ON.",
                                      detail: "Qwen's own published thinking-mode defaults.")
                            helpEntry("Agentic / tool use", "Temp 0.6 · Top-P 0.95 · Top-K 20 · Repeat penalty 1.1 (a touch higher — tool-call loops are the most common failure mode reported for this use case) · Context: 64k or more if your model supports it — tool schemas and multi-turn history eat context fast.",
                                      detail: "Thinking ON or OFF is genuinely disputed for tool-calling reliability — see the Thinking mode entry above. More importantly: if a model loops or fumbles tool calls, that's usually a harness-configuration or quantization issue (community reports point at both far more often than sampling settings), not something these numbers alone will fix.",
                                      mono: false)
                            helpEntry("Creative writing", "Temp 1.0 · Top-P 0.95 · Top-K 40 · Repeat penalty 1.1 · Thinking OFF.")
                            helpEntry("Not covered here: min_p.", "Qwen's docs also recommend min_p=0 for both modes. LM Switcher doesn't expose a min_p field, so there's nothing to set — llama-server uses its own default.",
                                      mono: false)
                        }
                    }

                    helpSection(number: "4", title: "Per-model overrides", id: "s4", proxy: proxy) {
                        helpEntry("Pick a model on the left, then flip \"Override Local Settings\".",
                                  "The list shows every model with a running-state dot, same as the menu bar. The grey inherited values on the right become editable for that model only. A number badge shows how many fields you've actually customized.",
                                  mono: false)
                        helpEntry("OVERRIDE vs LOCAL",
                                  "Each row is tagged: OVERRIDE means this field has its own value; LOCAL means it's still inheriting from the Local tab, even with overrides turned on.",
                                  mono: false)
                        helpEntry("Load, Unload, or Switch right from here.",
                                  "The header has the same buttons as the menu bar dropdown — no need to close Settings to start a model.",
                                  mono: false)
                        helpEntry("Changes apply on the next load.",
                                  "Already running? Unload and load again.",
                                  mono: false)
                        helpEntry("Two reset buttons.",
                                  "\"Reset to Local\" = inherit everything again. \"Reset to Default\" = factory values.",
                                  detail: "Overrides persist in the shared settings store, so the CLI honors them too. Per-model extra args are APPENDED to global extra args, not replacing them.",
                                  mono: false)
                    }

                    helpSection(number: "5", title: "Performance & memory", id: "s5", proxy: proxy) {
                        helpEntry("The one rule: models must fit in RAM.",
                                  "When they don't, macOS moves data to disk (\"swap\") and things can slow down. The memory bar (section 2) warns you before that happens — and tells you when leftover swap is actually nothing to worry about.",
                                  mono: false)
                        helpEntry("What to download for your Mac",
                                  "Model names below are examples — any similar-sized model works the same way.",
                                  mono: false)
                        Group {
                            helpEntry("8 GB",  "e.g. Qwen3.5-4B Q4_K_M — light chat only.")
                            helpEntry("16 GB", "e.g. Qwen3.5-9B Q4_K_M — the practical floor for agentic tool use.")
                            helpEntry("24 GB", "e.g. Qwen3.6-27B Q4_K_M — strong coding.")
                            helpEntry("32 GB", "e.g. Qwen3.6-35B-A3B MLX 4-bit — MoE sweet spot (~3B active per token).")
                            helpEntry("48 GB+", "e.g. Qwen3.6-27B Q6_K — the 'serious agent' quant. Q4 drifts on long tool traces.")
                            helpEntry("64 GB+", "e.g. Qwen3.6-27B Q8 — near-full precision.")
                        }
                        helpEntry("Q4? Q8? That's quantization — compression for models.",
                                  "Lower numbers = smaller and faster, slightly less precise. Q4_K_M is the everyday choice; Q6_K / Q8 when quality matters more than memory.",
                                  detail: "Model quantization is baked into the file. KV-cache quantization (Advanced settings) is separate and applies at runtime — any combination works.",
                                  mono: false)
                        helpEntry("Memory = model + conversation.",
                                  "The model file is the fixed cost; the conversation (KV cache) grows with context size. A 9B Q4_K_M at 4k context ≈ 6–7 GB total.",
                                  mono: false)
                        helpEntry("Three levers when memory is tight:",
                                  "Use a smaller quant, lower the context size, or keep KV cache at q8_0/q4_0. Idle unload (section 3) frees memory automatically when you forget.",
                                  mono: false)
                    }

                    helpSection(number: "6", title: "Vision models (Gemma 4 / Qwen2-VL)", id: "s6", proxy: proxy) {
                        helpEntry("mmproj auto-pairing",
                                  "Vision-capable models (Gemma 4, Qwen2-VL, and others) require a companion mmproj-*.gguf projection file for image processing. LM Switcher finds and attaches it automatically — no configuration needed.")

                        // mmproj folder rules — highlighted
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Two rules for reliable auto-pairing:")
                                .font(.caption).fontWeight(.semibold)
                            Text("1. The model and its mmproj file must be in the same folder.")
                                .font(.caption)
                            Text("2. That folder must contain only one model. If multiple models share a folder, the app cannot tell which mmproj belongs to which model and may pair incorrectly.")
                                .font(.caption)
                            // Directory tree example
                            VStack(alignment: .leading, spacing: 2) {
                                Text("~/models/").font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                                Group {
                                    Text("  ✓  qwen2-vl-7b/                  ← one model per folder")
                                        .foregroundStyle(Color.green)
                                    Text("       qwen2-vl-7b-Q4_K_M.gguf")
                                        .foregroundStyle(.secondary)
                                    Text("       mmproj-qwen2-vl-7b-BF16.gguf")
                                        .foregroundStyle(.secondary)
                                    Text("")
                                    Text("  ✓  gemma-4-12b-it/               ← one model per folder")
                                        .foregroundStyle(Color.green)
                                    Text("       gemma-4-12b-it-Q4_K_M.gguf")
                                        .foregroundStyle(.secondary)
                                    Text("       mmproj-BF16.gguf")
                                        .foregroundStyle(.secondary)
                                    Text("")
                                    Text("  ✗  vision-models/                ← multiple models, ambiguous")
                                        .foregroundStyle(Color.red)
                                    Text("       qwen2-vl-7b-Q4_K_M.gguf")
                                        .foregroundStyle(.secondary)
                                    Text("       gemma-4-12b-it-Q4_K_M.gguf")
                                        .foregroundStyle(.secondary)
                                    Text("       mmproj-BF16.gguf            ← which model owns this?")
                                        .foregroundStyle(Color.red)
                                }
                                .font(.system(size: 11, design: .monospaced))
                            }
                            .padding(8)
                            .background(Color.secondary.opacity(0.07))
                            .cornerRadius(6)
                        }
                        .padding(.leading, 16)
                        .padding(.bottom, 8)

                        helpEntry("mtp-*.gguf exclusion", "MTP encoder heads are excluded from the model list — they are not standalone models. When MTP is ON, the app finds the head (same folder or MTP/ subfolder) and attaches it via --spec-type draft-mtp automatically. Third-party sidecars (e.g. HauhauCS FastMTP) must be renamed to mtp-*.gguf to be detected — the app only looks for the mtp- prefix, not FastMTP or other naming conventions.")
                        helpEntry("dflash-*.gguf exclusion", "DFlash block-diffusion drafters (e.g. Muse Glimmer's dflash-kquant.gguf) are excluded from the model list. When DFlash is ON, the app finds the drafter next to the model and attaches it via --spec-type draft-dflash automatically.")
                        helpEntry("Reasoning suppression (Gemma 4)", "Applied automatically via --reasoning off --reasoning-format none. Now per-model overridable (Per-Model tab → Suppress reasoning) — keep ON for Gemma 4, turn OFF for Muse Glimmer, whose thinking leaks raw into output while suppressed.", detail: "Set per model with model.<hash>.suppressReasoning or the Per-Model tab. Muse Glimmer with suppression ON also collapses DFlash drafter acceptance.")
                        helpEntry("Chat template bugs (Gemma 4)", "The standard Gemma 4 template has 4 bugs that break multi-turn tool calling. Use a custom .jinja template via Local → Backends → Chat template for agentic harnesses.")
                    }

                    helpSection(number: "7", title: "Agent access (MCP)", id: "s7", proxy: proxy) {
                        Group {
                            helpEntry("Let AI assistants drive.",
                                      "Hermes, opencode, and other MCP clients can list, load, and switch your models themselves — your assistant says \"I need the coding model\" and makes it happen. MCP is the standard plug that makes this work.",
                                      mono: false)
                            helpLinks([("What is MCP?", "https://modelcontextprotocol.io")])
                            helpEntry("It's OFF by default, and you're always in charge.",
                                      "Nothing happens silently — every agent load/unload posts a notification. Pin any model an agent must never touch. Agents can't change your settings (read-only). Loads that would overflow memory are refused automatically unless you enable \"Allow swap for agent loads\". Flipping the toggle OFF blocks agents instantly but never stops running models.",
                                      mono: false)
                        }
                        Group {
                            helpEntry("Register — Hermes", "One Terminal command (after turning the toggle ON):", mono: false)
                            helpCode(["hermes mcp add lm-switcher --command ~/bin/lm-switcher-mcp"])
                            helpEntry("Register — Hermes", "Add under mcp_servers: in ~/.hermes/config.yaml, then restart the gateway:", mono: false)
                            helpCode(["lm-switcher:",
                                      "  command: /Users/YOU/bin/lm-switcher-mcp",
                                      "  args: []",
                                      "  timeout: 300"])
                            helpEntry("Register — anything else (opencode, pi, …)",
                                      "Configure a local/stdio MCP server with command ~/bin/lm-switcher-mcp and no arguments.",
                                      detail: "Standard JSON-RPC 2.0 over stdio. Tools: status, list_models, load_model, unload_model, unload_all, switch_model, get_settings. Every response embeds a fresh state snapshot.",
                                      mono: false)
                        }
                    }

                    helpSection(number: "8", title: "Browser access (chat in a web page)", id: "s8", proxy: proxy) {
                        helpEntry("Every engine serves a web API — and most serve a web page too.",
                                  "Load a model, then open its address in any browser. llama.cpp (GGUF) answers at http://127.0.0.1:<its port>/ with a built-in chat. MTPLX serves its own chat at http://127.0.0.1:8085/ plus /dashboard/ for live stats and /docs for the API. Splash serves its own chat UI at http://127.0.0.1:8095/ while a pack is loaded. mlx-serve has a front page with a chat box at http://127.0.0.1:11234/. sushi serves its own chat page at http://127.0.0.1:12345/. oMLX, DS4 and plain MLX (mlx_lm.server) have no page of their own — use the chat page below.",
                                  mono: false)
                        helpEntry("LM Switcher ships one chat page for every engine.",
                                  "A single HTML file: no install, no server, no account. Open it, pick the engine (or just type a port), and it lists whatever that server has loaded — including each engine's own model ids. It also accepts ?port=<n> and ?q=<prompt> (prefills and sends), so you can bookmark \"ask this model this question\".",
                                  detail: "Installed as ~/AI/tools/lm-switcher-chat.html (the repo copy is docs/chat.html). Nothing to configure — it talks straight to 127.0.0.1.",
                                  mono: false)
                        Button("Open the chat page in my browser") { openChatPage() }
                            .buttonStyle(.link)
                            .font(.caption)
                            .padding(.bottom, 8)
                        helpEntry("One catch: cross-origin (CORS).",
                                  "A page opened from a file may only call servers that allow cross-origin requests. llama.cpp, mlx-serve, oMLX, DS4 and sushi do; MTPLX and Splash deliberately refuse (403) — use their own pages (MTPLX http://127.0.0.1:8085/, Splash http://127.0.0.1:8095/). The chat page detects which case you hit and says so instead of failing silently.",
                                  mono: false)
                        helpEntry("Ports at a glance.",
                                  "llama.cpp & MLX count up from the Default port (8080, 8081, …) · oMLX 8000 · MTPLX 8085 · DS4 8090 · Splash 8095 · mlx-serve 11234 · sushi 12345. The engine map (section 2) shows which engine owns which tree.",
                                  detail: "Everything is bound to 127.0.0.1 — other machines on your network cannot reach your models, and neither can the browser page unless it runs on this Mac.",
                                  mono: false)
                    }

                    helpSection(number: "9", title: "Command line (for terminal users)", id: "s9", proxy: proxy) {
                        helpEntry("Everything the menu does, scriptable.",
                                  "The llama CLI and the app share the same settings and see each other's models.",
                                  mono: false)
                        helpCode(["llama list                     all models + status",
                                  "llama load <name>              load (fuzzy match, e.g. \"qwen\")",
                                  "llama load --ctx 8192 <name>   one-off context override (not saved)",
                                  "llama unload <name> | all",
                                  "llama switch <name>            load new → verify → stop the rest",
                                  "llama status                   running models, ports, PIDs",
                                  "llama ctx <model> <size>       save a per-model context size",
                                  "llama port <model> <port>      save a per-model port",
                                  "llama menubar · uninstall · help"])
                        helpEntry("Environment overrides",
                                  "LLAMA_MODELS_DIR, LLAMA_PORT, LLAMA_CTX_SIZE, LLAMA_SERVER, MLX_SERVER.",
                                  detail: "Precedence for port/ctx: --flags → saved per-model → defaults.",
                                  mono: false)
                    }

                    helpSection(number: "10", title: "Cloud provider — OrcaRouter", id: "s10", proxy: proxy) {
                        helpEntry("OrcaRouter is the optional cloud half.",
                                  "LM Switcher stays local-first. The OrcaRouter tab adds an OPTIONAL cloud provider — 200+ models (DeepSeek, GLM, Kimi and more) behind one OpenAI-compatible endpoint, billed at provider rates with no markup. Turn it on only if you want cloud models alongside your local ones; local engines, discovery, and the menu are untouched.",
                                  mono: false)
                        helpEntry("Set it up in the OrcaRouter tab.",
                                  "Click Sign in with OrcaRouter — your browser opens; approve (new users can sign up right on that page) and the key is stored automatically in the macOS Keychain. Prefer manual? Paste a key created in the OrcaRouter dashboard instead. Keep the default base URL (https://api.orcarouter.ai/v1), then hit Test connection — it verifies the key and fills the Default model dropdown with the live catalog (keep orcarouter/auto to auto-route, or pick a specific one like deepseek/deepseek-v4.1-flash or z-ai/glm-5.3-flash).",
                                  detail: "Sign-in is OAuth 2.0 + PKCE: approval in the browser sends a one-time code to a local 127.0.0.1 callback; the app exchanges it over HTTPS for the key. No password ever touches the app. Test connection calls GET /models with the key and lists the live catalog size.")
                        helpEntry("Agents & MCP.",
                                  "Agent access (MCP) covers LOCAL models only — OrcaRouter is deliberately not in the agent surface: no tool lists cloud models, settings stay read-only for agents, and the key never leaves the Keychain. Agents that want cloud models set up OrcaRouter themselves as an ordinary OpenAI-compatible provider (see Using it from other tools).",
                                  mono: false)
                        helpEntry("The menu bar row.",
                                  "Once enabled, an “OrcaRouter” row sits at the top of the menu list. Click it to load/unload (green dot = loaded — this arms the quick actions; cloud needs no local process), hover to copy the base URL, right-click for Copy base URL / Copy model id / these settings.",
                                  detail: "The row shows the model picked in the Default model dropdown (orcarouter/auto = auto-route).")
                        helpEntry("Getting a key also supports this app.",
                                  "The Sign in button carries the referral link automatically — sign-ups made that way are credited to LM Switcher (OrcaRouter pays it 5% of what referred workspaces spend on inference). The link is also in the OrcaRouter tab, in About, and in the repo's README.",
                                  detail: "https://www.orcarouter.ai/ref/ref_a1a2c3f77b1a87bde5f8")
                        helpEntry("Using it from other tools.",
                                  "Anything that speaks OpenAI-compatible chat works: base URL + Authorization: Bearer <key> + a catalog model id. The Copy key button moves the stored key to your clipboard for Hermes (custom_providers in config.yaml), pi (models.json), opencode, and Codex CLI (repo: integrations/orcarouter.toml).",
                                  mono: false)
                    }

                    helpSection(number: "11", title: "Troubleshooting & glossary", id: "s11", proxy: proxy) {
                        Group {
                            helpEntry("The list is empty",
                                      "The panel shows a 3-step setup guide automatically — follow it, or set Models directory yourself in the Local tab, then click ↻ Refresh. Note: mmproj-* and mtp-* files are hidden on purpose — they're companions, not models.",
                                      mono: false)
                            helpEntry("A model's name turns red with an error underneath",
                                      "The message under the row says exactly what went wrong — no need to hover anything. Most common: the engine isn't installed — run brew install llama.cpp (GGUF) or pip install mlx-lm (MLX).",
                                      mono: false)
                            helpEntry("It loads, then disappears",
                                      "Usually a port collision or out-of-memory. The last lines of the log say why: ~/.local/share/llama-menubar/logs/. Give the model its own port in Per-Model settings.",
                                      mono: false)
                            helpEntry("My Mac got very slow",
                                      "Check the memory bar. Orange or red means real memory pressure — unload something or use a smaller quant (section 5). Green with \"swap left over\" is NOT the cause — that's normal after a big model, clears on its own, and isn't slowing anything down.",
                                      mono: false)
                            helpEntry("I clicked Unload All by mistake",
                                      "Click \"Undo\" in the bar that appears at the bottom of the menu — you have about 5 seconds to bring everything back.",
                                      mono: false)
                            helpEntry("The model repeats itself forever",
                                      "Advanced settings → Repeat penalty → 1.1.",
                                      mono: false)
                            helpEntry("Weird tokens or broken formatting in a coding agent",
                                      "Chat-template issue. For normal chat, leave Chat template empty. For Gemma 4 with agents, see section 6.",
                                      mono: false)
                            helpEntry("My chat app can't connect",
                                      "The model must be RUNNING (green dot), and the URL needs the /v1: http://127.0.0.1:8080/v1. Only apps on this Mac can reach it.",
                                      mono: false)
                            helpEntry("An agent says \"access disabled\"",
                                      "That's the Agent access toggle doing its job. Turn it ON in Settings → Local if you want agents in control.",
                                      mono: false)
                        }
                        Group {
                            helpSub("Mini-glossary")
                            VStack(alignment: .leading, spacing: 3) {
                                glossaryLine("Model", "the AI brain, a file you download. Bigger = more capable + more RAM.")
                                glossaryLine("GGUF / MLX", "the two model formats: single file vs. Apple-optimized folder.")
                                glossaryLine("Quantization (Q4, Q8)", "compression level of a model. Smaller = lighter, slightly less precise.")
                                glossaryLine("Token", "the word-pieces models read and write (≈ ¾ of an English word).")
                                glossaryLine("Context", "how much conversation the model can keep in mind at once.")
                                glossaryLine("KV cache", "the RAM your conversation occupies while the model runs.")
                                glossaryLine("Endpoint", "the local web address chat apps use to reach a loaded model.")
                                glossaryLine("Swap", "macOS moving idle memory to disk when RAM is tight. Only slows things down while it's actively happening (elevated pressure); memory left in swap afterward just sits there harmlessly.")
                                glossaryLine("MCP / agent", "the standard plug, and the AI assistants that use it to control this app.")
                            }
                            .padding(.bottom, 8)
                        }
                    }
                }
                .padding(.bottom, 16)
            }
        }
    }

    private func tocSection(proxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Contents")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .tracking(0.5)

            let items: [(String, String, String)] = [
                ("1", "s1", "Getting started"),
                ("2", "s2", "Everyday use"),
                ("3", "s3", "Settings explained"),
                ("4", "s4", "Per-model overrides"),
                ("5", "s5", "Performance & memory"),
                ("6", "s6", "Vision models"),
                ("7", "s7", "Agent access (MCP)"),
                ("8", "s8", "Browser access (chat)"),
                ("9", "s9", "Command line"),
                ("10", "s10", "Cloud provider (OrcaRouter)"),
                ("11", "s11", "Troubleshooting"),
            ]

            let cols = [GridItem(.flexible()), GridItem(.flexible())]
            LazyVGrid(columns: cols, alignment: .leading, spacing: 4) {
                ForEach(items, id: \.1) { num, id, label in
                    Button {
                        withAnimation { proxy.scrollTo(id, anchor: .top) }
                    } label: {
                        HStack(spacing: 5) {
                            Text(num)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, alignment: .trailing)
                            Text(label)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.06))
        .id("toc")
    }

    /// Help → 8. Browser access: open the single-file chat page in the
    /// user's default browser. Prefers the deployed copy (what install.sh
    /// writes to ~/AI/tools) and falls back to the copy bundled in the app
    /// (DMG installs have no repo checkout).
    private func openChatPage() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var candidates = [home.appendingPathComponent("AI/tools/lm-switcher-chat.html").path]
        if let bundled = Bundle.main.path(forResource: "chat", ofType: "html") {
            candidates.append(bundled)
        }
        for p in candidates where FileManager.default.fileExists(atPath: p) {
            NSWorkspace.shared.open(URL(fileURLWithPath: p))
            return
        }
    }

    private func helpSection<Content: View>(number: String, title: String, id: String, proxy: ScrollViewProxy, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(number) · \(title)".uppercased())
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .tracking(0.4)
                Spacer()
                Button("↑ Contents") {
                    withAnimation { proxy.scrollTo("toc", anchor: .top) }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(Color.accentColor)
            }
            .padding(.bottom, 2)

            content()
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .id(id)
    }

    /// Two-tier help entry: a plain-language lead everyone reads, plus an
    /// optional smaller `detail` line for technical users. `mono: false`
    /// renders sentence-style leads in the regular face (setting names
    /// stay monospaced so they look like the controls they describe).
    private func helpEntry(_ key: String, _ description: String,
                           detail: String? = nil, mono: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key)
                .font(mono ? .system(.body, design: .monospaced).weight(.medium)
                           : .system(size: 12, weight: .semibold))
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text("⚙ \(detail)")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.secondary.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 6)
    }

    /// Card-name subheader inside a help section (MODELS, BACKENDS, …).
    private func helpSub(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Color.secondary.opacity(0.8))
            .tracking(0.6)
            .padding(.top, 2)
            .padding(.bottom, 4)
    }

    /// Copyable monospaced block (commands, config snippets).
    private func helpCode(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .textSelection(.enabled)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07))
        .cornerRadius(6)
        .padding(.bottom, 8)
    }

    /// One glossary line: bold term + plain definition.
    private func glossaryLine(_ term: String, _ def: String) -> some View {
        Text("\(Text(term).fontWeight(.semibold)) — \(def)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Inline external link row.
    private func helpLinks(_ links: [(String, String)]) -> some View {
        HStack(spacing: 14) {
            ForEach(Array(links.enumerated()), id: \.offset) { _, l in
                if let url = URL(string: l.1) {
                    Link(l.0, destination: url).font(.caption)
                }
            }
        }
        .padding(.bottom, 8)
    }


    // MARK: - About tab

    private var aboutPane: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Icon + title
                VStack(spacing: 8) {
                    if let img = NSImage(named: "AppIcon") {
                        Image(nsImage: img)
                            .resizable()
                            .frame(width: 72, height: 72)
                    } else {
                        Image(systemName: "cpu")
                            .font(.system(size: 48))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 72, height: 72)
                    }
                    Text("LM Switcher")
                        .font(.title2).fontWeight(.medium)
                    Text("Version 0.9.18b (beta)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.top, 24)
                .padding(.bottom, 16)

                // Description
                VStack(alignment: .leading, spacing: 8) {
                    Text("LM Switcher is a macOS menu bar app for running and switching between local language models without touching the terminal. It manages eight engines on your behalf — llama-server (GGUF), mlx_lm.server (Apple MLX), oMLX, MTPLX, ds4-server (DwarfStar), mlx-serve, Splash (the M1/M2 fork of incoai/splash) and sushi (the mlx-serve fork with EXL3 packs). Models start on demand, serve on a local port, and stop cleanly when you unload them. On top of those local engines, an optional cloud provider — OrcaRouter — can serve 200+ hosted models (DeepSeek, GLM, Kimi and more) behind the same OpenAI-compatible endpoint; it lives in its own Settings tab and never touches your local setup.")
                        .font(.body).foregroundStyle(.secondary)
                    Text("Discovered models appear in the menu bar dropdown. Click one to load it, right-click for single-model actions, or use the bulk controls to load and unload multiple models at once. All settings — context size, KV cache, sampling, per-model overrides — are persisted and shared with the companion llama CLI, so the terminal and the app always stay in sync.")
                        .font(.body).foregroundStyle(.secondary)
                    Text("Built for Apple Silicon. Designed to stay out of your way.")
                        .font(.body).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 16)

                Divider().padding(.horizontal, 40)

                // Author
                VStack(spacing: 4) {
                    Text("Author")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .textCase(.uppercase).tracking(0.5)
                        .padding(.top, 14)
                    Text("Roland Chia").font(.headline)
                    if let url = URL(string: "mailto:z3r09er@gmail.com") {
                        Link("z3r09er@gmail.com", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://github.com/kruzif-x") {
                        Link("github.com/kruzif-x", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://x.com/rolandchia65") {
                        Link("x.com/rolandchia65", destination: url).font(.caption)
                    }
                }
                .padding(.bottom, 14)

                Divider().padding(.horizontal, 40)

                // References
                VStack(spacing: 6) {
                    Text("References")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .textCase(.uppercase).tracking(0.5)
                        .padding(.top, 14)
                    if let url = URL(string: "https://github.com/ggml-org/llama.cpp") {
                        Link("llama.cpp", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://github.com/ml-explore/mlx-examples") {
                        Link("MLX Examples", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://github.com/jundot/omlx") {
                        Link("oMLX", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://pypi.org/project/mtplx/") {
                        Link("MTPLX", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://github.com/ivanfioravanti/ds4-metal") {
                        Link("DS4 (DwarfStar)", destination: url).font(.caption)
                    }
                    if let url = URL(string: "https://github.com/ddalcu/mlx-serve") {
                        Link("mlx-serve", destination: url).font(.caption)
                    }
                    if let url = URL(string: OrcaRouter.referralURL) {
                        Link("OrcaRouter (optional cloud provider)", destination: url).font(.caption)
                    }
                    // MTP issue link removed — fixed in llama.cpp b9859+
                }
                .padding(.bottom, 14)

                Divider().padding(.horizontal, 40)

                // State
                VStack(spacing: 4) {
                    Text("State")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                        .textCase(.uppercase).tracking(0.5)
                        .padding(.top, 14)
                    Text("~/.local/share/llama-menubar/")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                    Text("UserDefaults: local.llama-menubar")
                        .font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                }
                .padding(.bottom, 16)

                Text("© 2026 Roland Chia · Do not resell or repackage")
                    .font(.caption2).foregroundStyle(.secondary)
                    .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity)
        }
    }
}


// MARK: - Strata settings sync

/// Strata's three backend fields, kept in their own modifier: adding three
/// more `.onChange` links to SettingsView.body pushed the SwiftUI
/// type-checker over its limit ("unable to type-check this expression in
/// reasonable time"), so they live here and cost the body ONE element.
private struct StrataSettingsSync: ViewModifier {
    @Binding var engineDir: String
    @Binding var configDir: String
    @Binding var portStr: String
    let manager: ServerManager

    func body(content: Content) -> some View {
        content
            .onChange(of: engineDir) { _, v in
                manager.settings.strataEngineDir = v
                manager.refreshModels()
            }
            .onChange(of: configDir) { _, v in
                manager.settings.strataConfigDir = v
                manager.refreshModels()
            }
            .onChange(of: portStr) { _, v in
                manager.settings.strataPort = Int(v) ?? 13000
            }
    }
}
