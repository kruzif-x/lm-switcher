# Changelog

All notable changes to LM Switcher are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [0.9.18b] - 2026-12-02

### Added
- **MLX-VLM backend** (mlx-vlm). Vision MLX packs — directories carrying `processor_config.json`
  or a `vision_config` in `config.json` — are now auto-detected as `MLX-VLM` and launched with
  `mlx_vlm.server` instead of `mlx_lm.server`, which cannot load vision architectures
  (`deepseekocr`, VLMs generally: no vision tower, projector or image tokens). Discovery parity
  across the app (`mlxEntry`), the `llama` CLI and MCP `StateReader`; sampling flags are
  deliberately not passed (mlx_vlm.server has no `--temp/--top-p/--top-k/--seed`) and
  `--trust-remote-code` is, since ports ship custom modelling code.
- New Settings → Local → Backends field: `mlx_vlm.server` path (`mlxVlmServerPath`), with
  auto-resolution via `MLX_VLM_SERVER`, `which`, Python user-install bins, then project venvs.

### Fixed
- **mlx-vlm 0.8.1 cannot serve requests at all** — every generation returned HTTP 500
  `There is no Stream(gpu, 2) in current thread` because the server loaded the model on the
  startup thread and ran generation on a worker thread (MLX streams are thread-local). 0.8.2
  fixes it; pin `mlx-vlm>=0.8.2` for any server use. Verified end-to-end: image → SVG in 2.8 s,
  451 tokens, loopback :8080.

## [0.9.17b] - 2026-10-22

### Added
- **Strata backend** (Niko1221/Strata — its own Metal engine for Qwen3.8-Flash-Next GGUF packs on Apple
  Silicon). ONE server process per run config (`strata-<model>.json`): the config names the pack, the engine
  binary and the decode flags, and the server loads that model at startup. Model-level free/reload follows
  Strata's own API — `POST /v1/unload` frees the model and keeps the process, `POST /v1/load` (or the next
  request, `auto_load`) brings it back. Runs from the checkout's venv (`<engine>/.venv/bin/python
  serve/server.py --engine strata --config <cfg> --port N`), default port **13000** (Strata's own 8080
  collides with llama.cpp). Settings → Backends gains three fields: engine dir, config dir, port.
- Same backend in all three surfaces: app (spawn/adopt, ps reconciler keyed on `--config`, residency from
  `/v1/models` `status.value`), `llama` CLI (`list`/`load`/`status`/`unload`), and the MCP StateReader —
  MCP load/unload reach it through the CLI, as for every other engine.

### Fixed
- README banner was still on v0.9.15b after the 0.9.16b release (both banner and "Current:" line).

## [0.9.16b] - 2026-10-21

### Fixed
- Splash backend: discover 1.3.x resolved upstream models (`model.json` + `target/`) — the 1.0.x-only `manifest.json` marker hid every model after the engine move to mlx-community 4-bit repos; same fix in the MCP StateReader.
- Splash footprint: count `target/*.safetensors` and `draft/*.safetensors`, not just `.bin` (1.3.x layout), so file_size_only estimates are non-zero again.

## [0.9.15b] - unreleased

**Splash servers started outside the app are visible in the menu again (ps-parse fix).**

### Fixed
- The 3 s `ps` reconciler matched Splash servers with `(/.+?Splash/models/[^ ]+?)/target`, which anchored on the FIRST `/` of the full argv and swallowed the interpreter path (`…/Splash-M1/<ver>/python/bin/python3 -u …/server/server.py`). The extracted "model dir" never matched a discovered model id, so a launchd- or CLI-loaded Splash model served on its port while the menu showed it stopped (reproduced on Nova: 1.8 GB resident and invisible). The model dir is now resolved from the known Splash root (`splashModelDir`, else `~/Library/Application Support/Splash/models`), taking the first space-delimited token after it and stripping the trailing `/target`.
- Same fix in `mcp/StateReader.swift` so the MCP scan and the app agree.

### Note
- Local/build-channel bump only: deployed to Sirius + Nova ad hoc. No notarized DMG cut for this version yet.

## [0.9.14b] - 2026-10-09

**oMLX rows track true per-model residency — loading one model no longer marks its siblings loaded.**

### Fixed
- Clicking **load** on an oMLX model no longer paints every oMLX row as running. The app mapped the shared `omlx serve` process onto ALL oMLX entries, so loading CyberTiel also showed MiMo as loaded — and nothing was ever actually loaded (a healthy shared server only means "available on demand"). Rows now follow GET /v1/models/status residency, and load makes the clicked model resident (POST /v1/models/<id>/load).
- **Unload** of an oMLX model frees JUST that model (POST /v1/models/<id>/unload); the shared server keeps serving its siblings. Before, unloading any oMLX row killed the shared server and dropped every other oMLX model's residency with it. Stop the server itself with `pkill -f 'omlx[- ]serve'`.
- MCP `status` now sees the `omlx-server` worker (it only matched `omlx serve`, so externally-launched servers were invisible) and reports per-model residency instead of all-or-nothing.
- CLI (`llama`): `load` on a healthy oMLX server loads THIS model; `unload` frees THIS model; `status` lists oMLX residents from /v1/models/status; oMLX loads write no pidfile (one process serves every model — residency is the truth).

## [0.9.13b] - 2026-09-30

**Menu-bar bolt mirrors the cloud rail: a running OrcaRouter counts toward the status colour.**

### Changed
- The status-bar bolt encodes how many models are running (idle → monochrome, 1 → green, 2+ → blue). An **active OrcaRouter** now counts as one running unit — cloud-only users see **green**, and cloud + one local model reads **blue** (matching the green dot on the panel's cloud row). Live-verified: OrcaRouter alone → green; loading Cyber-Prime alongside → blue.

## [0.9.12b] - 2026-09-30

**Docs refresh: the engine-selection map gains the OrcaRouter cloud rail; README introduces it up top.**

### Changed
- Engine map (in-app **Help → Which engine runs your model?** + the README diagram): new full-width **OrcaRouter cloud rail** below the five-engine row — enable in Settings → OrcaRouter; the menu-bar row loads it (route to `api.orcarouter.ai/v1`, no local process); the key lives in the macOS Keychain; local discovery and the MCP agent surface are untouched. Header, aria-label and a new "Good to know" bullet cover it; viewBox grows to 1500×860.
- README: OrcaRouter named in the opening line + a ☁️ feature bullet; the Discover list now includes **mlx-serve** (was the one list missing it); diagram caption and alt text mention the cloud rail.

### Fixed
- `scripts/export-engine-map-svg.py` now derives the exported SVG's width/height from the map's own viewBox instead of hardcoding 1500×800.

## [0.9.11b] - 2026-09-30

**OrcaRouter — optional cloud provider with its own Settings tab (API key in the Keychain).**

### Added
- **OrcaRouter Settings tab** (new tab): enable toggle, base URL (default `https://api.orcarouter.ai/v1`), API key stored in the **macOS Keychain** (never UserDefaults), a **Default model dropdown** (`orcarouter/auto` plus the live catalog fetched by **Test connection**, cached in `orcaModelCatalog`; custom values preserved as their own option), and the referral sign-up link. Cloud surfaces are additive: local discovery, launching, and MCP are untouched (cloud models do NOT appear in local scans).
- **Menu bar row**: with OrcaRouter enabled, an **OrcaRouter row** sits at the top of the model list — click to load/unload (green = active; quick-state only, no local process), hover to **Copy base URL**, right-click for Copy base URL / Copy model id / OrcaRouter settings.
- **Sign in with OrcaRouter (OAuth 2.0 + PKCE)**: the OrcaRouter tab now leads with a one-click sign-in — browser approval mints the key straight into the macOS Keychain (loopback `http://127.0.0.1:<port>/cb` callback, S256 challenge, CSRF state check, single-use code exchanged over HTTPS; 10-minute window). New users sign up mid-flow; the referral code rides along automatically. Manual key paste stays as the fallback; `app_id` plumbing is ready for the Verified badge + usage attribution once OrcaRouter issues it.
- Help: new **“Cloud provider — OrcaRouter”** section (Contents renumbered: Troubleshooting is now section 11). About: cloud-provider note + OrcaRouter reference link.
- Repo: `integrations/orcarouter.toml` + `integrations/README.md` (OrcaRouter Built-with listing in review), README section, referral link.

### Changed
- The Settings tab formerly called **“Global”** is now **“Local”** — it only ever governed local engines, and the name would collide with the new cloud option. Badge language follows: per-model `GLOBAL` chip → `LOCAL`, “Override Global Settings” → “Override Local Settings”, “Reset to Global” → “Reset to Local”. README/Help updated to match.
- OrcaRouter tab: **Sign in with OrcaRouter** and **Test connection** are now blue prominent buttons; new **Copy key** button (stored key → clipboard for Hermes / pi / opencode / Codex setups).
- Builds now sign with the **Developer ID Application** identity when present — ad-hoc rebuilds changed the app's Keychain identity every time, re-triggering the "wants to use your confidential information" prompt for the OrcaRouter key.

### Fixed
- **MCP discovery lost every GGUF / Splash / sushi / mlx-serve model when path settings held empty strings** (the app persists `""` for auto-detect paths, but the MCP treated `""` as a literal path): `hasPrefix(ds4Dir + "/")` degenerated to `hasPrefix("/")` and excluded *all* GGUF files, and empty Splash/sushi/mlx-serve roots skipped those scans. Empty values now fall back to defaults — the agent surface lists the same set as the app/CLI (reproduced on Sirius: 1 of 7 models visible → all 7, model switching verified end-to-end).

### Notes
- OrcaRouter (orcarouter.ai) is a 200+ model OpenAI-compatible gateway billed at provider rates with no markup. Sign-ups through the in-app referral link support development (OrcaRouter pays this project 5% of referred workspaces' eligible spend).

## [0.9.10b] - 2026-09-29

**sushi backend — the eighth engine (beamivalice/sushi, the mlx-serve fork with EXL3/affine "sushi quants"), plus two latent fixes.**

### Added
- **sushi backend** (beamivalice/sushi): discovery in all three surfaces (app `ServerManager`, CLI `list_all_models`, MCP `StateReader`), load/unload with adoption of externally-launched servers, and settings — sushi binary path, sushi model dir (default `~/.sushi/models`), sushi port (default 12345). ONE shared server; models load on demand (`POST /v1/load-model`, synchronous — the row goes running only once really resident) and unload one at a time (`POST /v1/unload-model`) while the server stays up, same semantics as mlx-serve. App/CLI spawns use the valid 64 GB recipe: explicit `--ctx-size 131072` (context-billed load) + `--max-resident-mem 0` (the free-RAM-derived registry cap otherwise refuses a 49 GB pack), log to `~/.sushi/logs/serve.log`.
- Engine map: sushi card + fan-out (now 8 engines, `docs/engine-map.html` → regenerated `docs/engine-map.svg`); chat page preset `12345`; Help coverage (install step, Backends card, "Which engine" list, browser-access section).

### Fixed
- **Menu fit hint mis-sized DS4 and Splash rows.** The MenuView sizing scan's single-file branch was keyed on `.gguf` only: DS4 packs (plain `.gguf` files, backend `.ds4`) fell to the directory branch, failed, and were never sized — a 137 GiB DS4 pack showed **no** `won't fit` tag while a 49 GiB directory model was correctly flagged. Splash packages (root has no `*.safetensors`) summed to 0 and were skipped the same way. Both now size properly (DS4: file bytes; Splash: resolved `target/` + `draft/` bins), and the memory-bar hover preview works for them too.
- **Splash settings were never persisted** — `splashServerPath` / `splashModelDir` / `splashPort` were missing from `loadSettings`/`saveSettings` entirely, so those selections were forgotten on every app restart. Now persisted like every other backend's.
- **MCP CLI timeout raised 60 s → 300 s** (`Launcher.cliTimeout`): a shared-server load (mlx-serve, sushi) blocks `llama load` until the model is RESIDENT — 40-55 s for the 49 GB sushi pack, and a cold ds4 model can take ~180 s to bind its port. The old cap killed the CLI child mid-load while the server-side load could still land, so agents saw a failure for a load that actually succeeded.

### Notes
- Measured on Sirius (M2 Max 64 GB, 2026-09-29, ctx 131072): sushi-3bpw ~30 tok/s decode / ~337 tok/s prefill vs ds4 Q2's ~26 / ~265 on the same box. ds4 Q2 pack retired on that machine (137 GiB reclaimed); the ds4 backend itself is unchanged. Comparison artifacts: `~/ds4-bench/sushi-vs-ds4/`.

## [0.9.9b] - 2026-09-27

**Splash backend — the paperniuk/splash M1/M2 fork (seventh engine), plus the retired Youssofal MTPLX pack.**

### Added
- **Splash backend** (paperniuk/splash, the Apple7/8 fork of incoai/splash): discovery in all three surfaces (app in `ServerManager`, CLI `list_all_models`, MCP `StateReader`), load/unload with adoption of externally-launched servers, and settings — splash-m1 path, Splash model dir (default `~/Library/Application Support/Splash/models`), Splash port (default 8095). One server per model; per-model port overrides win.
- Splash packages `incoai/Qwen3.8-27B-Splash` (17 GB dense) and `incoai/Qwen3.6-35B-A3B-Splash` (21 GB MoE) are discovered as `[Splash]` once the installer symlinks them into the Splash root.
- Backends card + Help entries (install via `install-m1.sh`, package layout, port map), MCP `list_models` reports `vision` for Splash packs, and the MCP footprint estimator sums exact weights from `target/` + `draft/`.

### Fixed
- Splash packages are installed as **symlinks** into the shared HF cache — the Splash scans accept them on purpose (CLI globs `*/`, Swift `fileExists` follows the link), unlike every other scanner, which skips symlinks. `find -type d` was verified to miss them.
- **Menu panel surface is opaque again.** The MenuBarExtra panel shipped with no explicit background, so on macOS 26/27 it inherited the system's translucent glass material and every label was washed out (reported as "the UI looks greyed out but it is working"). The panel root now paints the window background colour.
- **MTPLX packs under the oMLX root listed twice.** A pack carrying `mtplx_runtime.json` inside the oMLX root was claimed by both scans — `[mtplx]` by the generic scan and `[oMLX]` by the oMLX scan; the CLI and MCP double-listed it and the app's row showed the wrong backend. All three discovery surfaces now skip the oMLX root and the mlx-serve store before the MTPLX claim.

### Notes
- The engine's `--model` takes the full Hugging Face repo id (`owner/repo`) and REJECTS local paths; the CLI/app derive it from the package path under the Splash root.
- Measured on an M2 Max 64 GB (2026-09-27, greedy 400-token runs, same harness): Splash 27B ≈ 2.3× MTPLX turbo depth-3 decode (69.8 vs 30.2 tok/s client-side) at equal prefill (116 vs 115 tok/s); 35B-A3B ≈ 203 tok/s.
- MCP note: Splash packs carry no KV geometry, so agent loads are refused unless "Allow swap for agent loads" is ON (file-size-only estimate; the weight number itself is exact).
- The Youssofal Qwen3.8-27B-MTPLX-Optimized-Speed pack was deleted (+40 GB reclaimed with its session bank) — superseded by the Splash 27B on M1/M2 Macs.

## [0.9.8b] - 2026-09-17

**Backend resolution fixes found while engine-testing MLX models, a size-aware load grace, and honest vision reporting.**

### Fixed
- **oMLX model root** defaulted to `~/models/omlx` in the app, the CLI and the MCP while the Help text (and the real layout) said `~/AI/models/omlx` — the oMLX scan found nothing and oMLX-tree models listed as plain `[mlx]`. All three now default to `~/AI/models/omlx`.
- **oMLX binary resolution** only probed Homebrew paths, so the documented venv install (`~/AI/envs/omlx-env/bin/omlx`) was missed and loads died with `nohup: omlx: No such file or directory`. The venv path is now first in the CLI, the app and the MCP (which also gained oMLX/MTPLX preflight branches — both previously checked the wrong binary).
- **mlx_lm.server selection** used a string-sorted `Library/Python/*/bin` glob, picking Python/3.9 — whose stale mlx_lm 0.29.1 has no `qwen3_5` model, failing every qwen3_5 load with `Model type qwen3_5 not supported`. Now: the saved `mlxServerPath` setting first, then a version-sorted (`sort -V` / numeric) pick. Same string-sort bug fixed in the app's and MCP's fallback branches.
- **Cold loads of large GGUFs were killed mid-startup.** `llama load` polls with a flat 15 s grace (only ds4 had 90 s); a cold 9.5 GB Q8_0 needs ~18 s before llama-server binds its port, so the CLI SIGTERMed its own child and printed "Failed to start". The grace is now size-aware (≥20 GB → 300 s, ≥8 GB → 180 s, else 90 s; ds4 180 s) and still fails the instant the child dies.
- **`llama status` mis-named entries.** Three defects compounded: MTPLX runs as `python -m mtplx.server.openai …`, so the generic ` -m ` extraction matched *python's* module flag and printed the whole argv as the model name; `\S` is not valid ERE on macOS bash 3.2 (the `--model` capture silently missed); and `local a="" b` resets only `a` on bash 3.2, so one entry displayed the previous entry's name. All three fixed — status now shows `Youssofal-…-FP16 :8085`, `Qwen3-VL-4B-Instruct-Q6_K.gguf :8084`, etc.
- **mlx-serve store discovery missed diffusers-style image models.** The store scan (app, CLI and MCP) required a root-level `config.json` + `*.safetensors`; an image pipeline keeps its weights in component subdirs (`transformer/`, `text_encoder/`, `vae/`) and identifies itself with `model_index.json` — so `ddalcu/Qwen-Image-2.1-MLX-Serve-8bit` was served by the server yet invisible in all three surfaces. All three scans now accept `model_index.json` as a model marker, and the MCP footprint estimator sums the component subdirs' weights for such models (was falling back to the directory entry's few hundred bytes instead of the real 16.4 GB).

### Added
- **MCP `list_models` reports `vision` for MLX and mlx-serve models** (shard-index `vision_tower.*` weights + `config.json` `vision_config` fallback). Previously GGUF-only, so a tower-carrying mlx-vlm conversion and a text-only mlx-lm conversion listed identically and agents could not tell which accepts images.
- **`docs/chat.html` — a single-file browser chat client for every engine** (port presets for llama.cpp/oMLX/MTPLX/DS4/mlx-serve, model list from `/v1/models`, streaming with thinking dimming, `?port=` / `?q=` params). It distinguishes "nothing listening" from "server blocks cross-origin calls" and points at the engine's own UI when it has one (MTPLX answers 403 to `file://`). Installed to `~/AI/tools/lm-switcher-chat.html` and bundled into the app as `Resources/chat.html`.
- **Help → 8. Browser access (chat in a web page)** — the per-engine UI map (llama.cpp `:port/`, MTPLX `:8085/` + `/dashboard/` + `/docs`, mlx-serve `:11234/`), the shipped chat page, the CORS table and the port list, with a button that opens the page in the default browser. Step 4 cross-references it; Command line → 9, Troubleshooting → 10.
- **README**: an engine-selection map rendered as an SVG image (generated from `docs/engine-map.html` by `scripts/export-engine-map-svg.py`) and a "Chat with your models in a browser" section with the per-engine UI/CORS table and worked examples (Qwen3.8-27B via MTPLX, DS4/oMLX via the chat page).

## [0.9.7b] - 2026-09-16

**mlx-serve state tells the truth, `load` actually loads, and an MCP crasher is gone.**

### Fixed
- **Stopping an mlx-serve model now sticks.** The shared server is always-on (the LaunchAgent keeps it up) and loads models from disk lazily, so "the server is up" was reported as "model running" in all three surfaces: stopping a model in the menu flipped its row back to RUNNING within one 3s sync tick (the ps-scan mapped the server onto every store entry, and the staleness pass kept the row alive because the shared PID never dies). Running state is now read from the server's own residency (`GET /v1/models`, per-model `loaded`) in the app, the CLI and the MCP; a failed probe falls back to presence-only and is never read as "unloaded".
- **The MCP can no longer SIGTRAP on a duplicated model.** `Dictionary(uniqueKeysWithValues:)` over discovered models or running entries traps with `Fatal error: Duplicate values for key` when a model is discovered twice (a double-listing regression, or two scans claiming one tree) — that killed the MCP mid-tool-call. The three remaining sites (`readRunning`'s `byHash`/`byPath`, `listModels`' running map) build duplicate-tolerant dictionaries now, matching the port map fixed in 0.9.6b.

### Changed
- **`load` on an mlx-serve model actually loads it.** `POST /v1/load-model` (server-side synchronous: it answers only once the model is resident) replaces the old "already loaded" no-op in the CLI, and the app loads off the main thread — polling `/health` first when it just spawned the server — so a large model cannot freeze the menu; a stop issued during an in-flight load still wins.
- **`llama status` lists resident mlx-serve models** (the shared server writes no pid file, so the pid-file scan could never see them) and reports which models in the store are actually loaded.

## [0.9.6b] - 2026-09-16

**mlx-serve — the sixth engine — plus an in-app engine-selection map.** `ddalcu/mlx-serve`, a native Zig server that shares ONE process across every model in its store (`~/.mlx-serve/models`) on a single port (default 11234), OpenAI + Anthropic + Ollama compatible. Help explains how engines are chosen and shows the map in a window; the map ships inside the app bundle.

### Added
- **mlx-serve backend** (`ModelBackend.mlxserve`). Discovery scans the store (`mlxServeModelDir`, org/model nesting depth ≤ 2) and the tree is excluded from the plain MLX scan in all three surfaces (app `mlxEntry`, CLI `list_all_models`, MCP `discoverModels`). The shared server is adopted when healthy (e.g. the LaunchAgent `com.rolandchia.mlx-serve`) or spawned on load; **unload frees ONE model via `POST /v1/unload-model` and leaves the server running** for other models/agents.
- Settings rows (binary / model dir / port, default 11234) in Global → Backends, plus a Help entry and a `mlxserve` install hint.
- CLI: `list` shows `[mlxserve]` entries; `load` adopts-or-spawns the shared server; `unload` posts a model-level unload and says the server stays up.
- **Help: "Which engine runs your model?"** — explains engine selection (format + owning tree) and opens a new HTML/SVG **engine-selection map** (`docs/engine-map.html`, deployed to `~/AI/tools/lm-switcher-engine-map.html` by install.sh) in an **in-app WKWebView window** (`EngineMapWindow`; the map ships in the app bundle as `Contents/Resources/engine-map.html` and install.sh also deploys a copy to `~/AI/tools`). A `file://` Link was tried first and shipped broken: it hands the file to LaunchServices, which cold-starts the default browser (Safari here) — slow, another Space, or nothing at all, indistinguishable from a dead click. Step 0/Step 4 help text now covers mlx-serve.
- **About** now lists **six** engines and links mlx-serve in References.

### Fixed
- **ps-scan false positives on shared-server text** — the mlx-serve matcher in the app and the MCP is anchored on the real argv (command token `.../mlx-serve serve`), so a `grep mlx-serve serve` or a shell wrapper merely quoting the string can no longer be adopted as a server. That case used to trap the MCP with `Fatal error: Duplicate values for key`.
- **Port map tolerates shared ports** — `status` no longer traps when several running entries share one port (shared-server models map onto the same port).

## [0.9.5b] - 2026-09-15

**Security & robustness hardening** — fixes from a coverage-led audit of the CLI, MCP server and app.

### Security
- **MCP model-metadata hardening:** GGUF/MLX geometry is bounds-checked and the KV arithmetic can no longer trap, so a malformed or crafted model directory degrades to a file-size estimate instead of aborting the MCP server (the agent's tool channel).
- **Swap guard fails closed:** an agent load whose KV cache cannot be estimated (`file_size_only`) is refused unless *Allow swap for agent loads* is enabled.
- **Identity-checked unloads:** `llama unload` refuses to signal a PID whose command line is not one of our engines (the pidfile is parked as `<name>.pid.rejected`); the oMLX worker port sweep only kills engine-looking listeners — and now actually runs (the port was previously read after the pidfile had been removed, so it was dead code).
- **Agent action log** (`events.jsonl`) is written under the app's flock with `O_APPEND`, mode 0600, so the app's read-then-truncate can no longer discard an entry.
- **Loopback binding:** the extra-args `--host` strip now works on the argument array, so a quoted or escaped `--host 0.0.0.0` can no longer be reinstated after the loopback binding; quoted values such as `--chat-template "/p a/t.jinja"` are no longer split.
- **MLX loads** pass `--max-kv-size` when configured, matching the swap-guard estimate and the app's own launch.
- **install.sh** validates its target directory (symlink / owner / group-world-writable), compiles only the sources it staged, and guards + XML-escapes the LaunchAgent plist write.

### Changed
- About tab: the description and References now cover all five engines (oMLX, MTPLX and DS4 (DwarfStar) added).

## [0.9.4b] - 2026-09-15

**Beta release.**

### Added
- **Help tab now documents every backend.** oMLX had NO Help coverage at all despite
  having its own settings rows: added `omlx` and `oMLX model dir · oMLX port` entries
  (auto-detect order, the org/model ≤2-level discovery rule, single-SHARED-server
  semantics — stopping any oMLX model stops them all — and the split where sampling /
  MTP / VLM live in oMLX's own `~/.omlx/model_settings.json`). Refreshed the MTPLX
  entries: the built-in web chat at `http://127.0.0.1:<port>/` plus `/dashboard/` and
  `/docs` (so nobody installs Open WebUI for nothing), `mtplx tune --model <folder>
  --depths 1,2,3` with the measured M2 Max 64 GB numbers (≈12 t/s plain vs ≈18 / 19 / 25
  t/s at depth 1 / 2 / 3), and the pack install/update path (`mtplx pull` downloads to
  `~/.mtplx/models/…` which the scan can't see — move the real folder into the Models
  directory; update in place with `mtplx models --update <repo> --installed-path`).
  §1 "Talk to it" now states MTPLX has a built-in chat page too (DS4 has none).
  Every command quoted in the new Help text was verified against mtplx 2.11.2
  (`tune --help`, `models --help`, `connect --help`).

### Fixed
- **A second instance crashed with SIGTRAP instead of exiting** — `ServerManager`'s
  single-instance guard called `NSApp.terminate(nil)` at the top of `init()`, but `NSApp`
  is still nil that early in the SwiftUI lifecycle (`App.main()` instantiates the `App`
  struct before `NSApplication` exists). Any second launch — double-click while the
  LaunchAgent instance is running, `open -a` twice, launching `~/bin/lm-switcher` from a
  terminal, or a duplicated bundle — trapped at `ServerManager.swift:188` with
  `Unexpectedly found nil while implicitly unwrapping an Optional value` and left a crash
  report in `~/Library/Logs/DiagnosticReports/lm-switcher-*.ips` (four reports existed,
  2026-09-10 → 09-12). The guard now optional-chains: `NSApp?.terminate(nil)` before
  `exit(0)`. Verified: exit code -5 (SIGTRAP) → 0, no crash report.

### Changed
- **macOS 27 (Golden Gate) readiness** — audited the app against the macOS 27 release
  notes. No functional blockers: the binary is arm64-only (no Rosetta/Intel dependency),
  the LaunchAgent path is unchanged (macOS 27 only stops loading plists carrying a
  quarantine xattr), and the new "menu items hide SF Symbol images by default" behaviour
  does not apply — the panel is `MenuBarExtra` + `.menuBarExtraStyle(.window)` (a window,
  not an NSMenu) and every `.contextMenu` / `.pickerStyle(.menu)` here holds text-only
  items. Building against the macOS 27 SDK needs Xcode 27 — the 27 SDK's SwiftUI turns
  `@State` into an external macro whose `SwiftUIMacros` plugin ships only inside Xcode 27
  (Command Line Tools alone cannot build SwiftUI against `MacOSX27.0.sdk`). **The app now
  builds with Xcode 27 against the macOS 27 SDK** (`LC_BUILD_VERSION: sdk 27.0, minos
  26.0`) and that build is clean — 0 errors, 0 warnings; no `@State` migration was needed,
  the ~41 `_x = State(initialValue: ...)` assignments in `SettingsView.init()` compile
  unchanged under the macro-based `@State`.
- **Deployment target pinned, docs corrected** — `scripts/install.sh` now passes
  `-target arm64-apple-macos26.0` for both binaries. Without it swiftc silently inherits
  the host OS version, which is how the shipped binary's `minos` became 26.0 while the
  README claimed "macOS 13+". The README now says macOS 26+ on Apple Silicon.
- **`.textFieldStyle(.roundedBorder)` deliberately kept** — the 27 SDK soft-deprecates it
  in favour of `.bordered`, but `.bordered` is *only available in macOS 27.0 or newer*
  (verified with `swiftc -typecheck`: "'bordered' is only available in macOS 27.0 or
  newer"), so adopting it would raise the app's floor or force `if #available` branching
  at every call site. `.roundedBorder` emits no warning today; migrate when the deployment
  target moves to 27.

## [0.9.3b] - 2026-09-11

**Beta release.**

### Added
- **DS4 backend** (ModelBackend.ds4, "DwarfStar") — fifth backend: the purpose-built Metal engine (`ds4-server`, github.com/ivanfioravanti/ds4-metal, branch `qwen3.8-flash-next`) for curated large models (DeepSeek V4 Flash/PRO, GLM 5.x, Qwen3.8-Flash-Next). One server per model; discovery scans `ds4ModelDir` (default `~/Projects/ds4-metal/gguf`) for `.gguf` models — the `ds4flash.gguf` symlink and `*PLE*`/`mmproj-*` companions are skipped, and the tree is excluded from the generic GGUF scan in all three surfaces. Qwen3.8-Flash-Next models get their required PLE n-gram sidecar attached automatically (`--ple`). Launch defaults are the measured daily settings for 64 GB Macs: `--metal --prefill-chunk 1024 --cors` (CORS so local browser chat pages can call the API; `--chdir` to the engine directory so the runtime finds its Metal kernels from any launch CWD), context from the global/per-model ctx setting, and `--mtp --mtp-exact-sampling` gated by the MTP toggle (measured +22% decode — 26.6 vs 21.7 t/s at 64K, 81% acceptance — on an M2 Max 64GB, 2026-09-11). Settings: `ds4ServerPath` (auto-resolve `~/Projects/ds4-metal/ds4-server` → PATH), `ds4ModelDir`, `ds4Port` (default 8090 — clear of 8080/8085/8000). CLI (`llama list`/`load`/`status`/`unload`) and MCP (`list_models`/`load_model`/`status`/swap-guard/binary checks) parity.

### Fixed

- **MTPLX showed the wrong port in the menu bar** — a MTPLX load spawned
  the server on its real port (e.g. 8085) but the menu / Copy endpoint
  displayed the generic `nextAvailablePort()` value (e.g. 8080).
  `loadModel()` now stores the backend's resolved port (`statePort`:
  per-model override / mtplxPort / omlxPort) in model state.
- **MTPLX servers invisible to the 3s ps-sync** — the scan matched
  `mtplx serve`, but the server actually runs as
  `python -m mtplx.server.openai`, so externally-launched / CLI MTPLX
  servers were never adopted (menu + MCP status showed nothing).
  `collectExternalStatesFromPS` and the MCP `StateReader` now also match
  `mtplx.server`; StateReader extracts MTPLX model paths via `--model`
  (the generic `-m` match hit `-m mtplx.server.openai`).

## [0.9.2b] - 2026-08-23

**Beta release.**

### Added
- **MTPLX backend** (ModelBackend.mtplx): fourth backend — MTP speculative-decoding via `mtplx serve`. Models are MLX dirs carrying `mtplx_runtime.json` (excluded from the MLX scan); one server per model, per-model port override or global `mtplxPort` (default 8085). Settings: `mtplxServerPath`, `mtplxPort`, `mtplxDepth` (1-3, default 3), `mtplxProfile` (turbo/sustained/exact). CLI (`llama list`/`load`/`status`/`unload`) and MCP (`list_models`/`load_model`/`unload_model`) parity.

### Changed
- Version bumped to 0.9.2b (CFBundleShortVersionString/CFBundleVersion, MCP `serverVersion`, about panel, README, HANDOFF).

## [0.9b] - 2026-08-17

**Beta release** — version renumbered to 0.9b to reflect beta status.

### Added
- **oMLX backend** (jundot/omlx): third model backend alongside GGUF/MLX.
  - Discovery: scans `omlxModelDir` (default `~/AI/models/omlx`, org/model nesting depth ≤ 2) for dirs with `config.json` + `*.safetensors`; excluded from the generic MLX scan to prevent double-listing.
  - One shared server per port: loading any oMLX entry ensures `omlx serve --model-dir <root> --port <omlxPort>` is up (health check first — externally-launched servers are adopted); unloading any entry stops the shared server.
  - Settings: `omlxServerPath` (auto-resolve: `~/AI/envs/omlx-env/bin/omlx` → Homebrew → PATH), `omlxModelDir`, `omlxPort` (default 8000) — UI rows + UserDefaults + CLI env/defaults parity.
  - MTP/VLM config is oMLX's own (`~/.omlx/model_settings.json`); the switcher passes no sampling flags.
  - CLI: `llama list`/`load`/`status`/`unload` handle omlx entries (port-health load no-op, pidfile per entry, sibling pidfile sweep, port-listener kill).
  - MCP: `list_models`/`status` report oMLX models with shared-server running state (ps-scan matches both `omlx serve` parent and `omlx-server` worker child).

### Fixed
- oMLX worker daemonization: `omlx serve` spawns an `omlx-server` child that outlives the parent — unload paths now kill by port listener (`lsof -tiTCP:<port>`) in addition to the recorded PID (app, CLI pidfile path, CLI external path).
- CLI `status` name extraction: pidfile-stem fallback was clobbered by the empty-`mpath` fallback; port now falls back to the pidfile's second line when the macOS python launcher hides argv flags.

## [Unreleased] - 2026-08-13

### Fixed
- **CLI/MCP loads now honor the app's saved `defaultCtxSize`/`defaultPort`**
  — previously the CLI fell back to a hardcoded 4096 ctx (vs the app's
  65536), so MCP-driven loads silently launched at 4096 while menu-bar
  loads used the setting, and MCP swap-guard estimates diverged from the
  actual launch. Env overrides (`LLAMA_CTX_SIZE`/`LLAMA_PORT`) still win.
- **PID file migration shim** — pre-8250ec5 binaries wrote
  `$PIDS_DIR/<hash>.pid`; the current scheme is `<hash>.<basename>.pid`.
  `pidfile_for` now falls back to a legacy file holding a live PID, so
  servers loaded by an older CLI can still be `status`/`unload`ed after
  upgrading the binary.
- **MCP `readRunning` hash extraction** — `StateReader` parsed the pid
  file stem with `dropLast(4)`, which on the new `<hash>.<basename>.pid`
  naming produced a bogus hash (`<hash>.<basename>`), so `unload_model`
  reported "not running" and refused to stop the server. Now the hash is
  the first dot-separated component (handles both naming schemes).

## [1.4.0] - 2026-08-12

### Added
- **DFlash drafter support** — auto-detects a `dflash-*.gguf` companion
  (e.g. Muse Glimmer's `dflash-kquant.gguf`) next to a GGUF model and
  attaches `--spec-type draft-dflash --spec-draft-model <file>
  --spec-draft-n-max 15 --spec-draft-p-min 0.4`. New **DFlash** toggle in
  Settings → Global → Inference (default ON, skipped when no companion
  exists) plus a per-model override row. Mutually exclusive with MTP.
- **dflash-*.gguf exclusion** — drafter files no longer appear as
  standalone models in the menu bar, CLI (`llama list`), or MCP
  (`StateReader.discoverModels`).
- **Per-model `suppressReasoning` override** — reasoning suppression is
  no longer global-only; it can be flipped per model (Settings →
  Per-Model → Suppress reasoning, or `model.<hash>.suppressReasoning`).
  Required for Muse Glimmer, whose thinking leaks raw into content when
  `--reasoning off` is applied.
- **CLI honors per-model overrides** — new `pm()`/`pm_bool()` helpers in
  `src/llama` read `model.<hash>.<key>` first for temperature, topP,
  topK, repeatPenalty, kvCacheTypeK/V, thinkingEnabled,
  suppressReasoning, enableMtp, enableDflash (previously only port/ctx
  were per-model in the CLI). MCP loads (which shell out to the CLI) now
  behave like app loads.
- **DFlash-aware sampling** — `--top-p`/`--top-k`/`--repeat-penalty` are
  omitted when a DFlash drafter is attached (they skew the verification
  distribution and collapse block acceptance: measured 63% → 13%,
  25 → 7.5 t/s on Muse Glimmer). Temperature stays user-controlled.

### Fixed
- **Muse Glimmer speed trap** — q8_0/q4_0 KV cache costs ~23% on the
  muse-glimmer arch (7.4 vs 9.7 t/s); suppressReasoning garbles its
  output; the drafter was a net loss on open-ended prompts (7.5 vs 10
  t/s baseline) until `--spec-draft-p-min 0.4` was added so llama.cpp
  disengages the drafter adaptively. Documented in Help → Inference →
  DFlash and the hf-model-research reference.

## [1.3.0] - 2026-07-13

### Added
- **Redesign, phases 1–5** — the menu bar dropdown and Per-Model tab
  rebuilt around five focus areas:
  - *Discoverability*: hovering a running model reveals inline copy /
    pin / unload buttons (hovering a stopped model reveals load) —
    right-click keeps the full action list, including Switch to.
  - *Legibility*: model filenames are parsed into a clean display name
    with a monospaced quant chip (`Q4_K_M`, `Q8_0`, etc.); the raw
    filename moves to a tooltip. Agent access settings graduated from
    the Inference card into their own "Agent access (MCP)" card.
  - *Memory spine*: the old text memory line became a stacked bar at
    the top of the menu — system/other apps, each running model, free
    RAM — with a predictive ghost segment on hovering a stopped model
    showing whether it would fit before you click Load.
  - *Per-Model master-detail*: replaced the disclosure-group wall with
    a sidebar (running state + override-count badge) and a detail pane
    tagging every field OVERRIDE or GLOBAL, so customizations are
    visible without diffing against the Global tab by eye.
  - *Trust and speed*: an Agent Activity feed (clock icon) shows recent
    MCP loads/unloads; "Unload all" drops its would-be confirmation
    dialog in favor of a 5-second Undo; a type-to-filter field appears
    once the library passes 10 models.
- **TTL auto-unload** — optional "Idle unload (min)" setting stops GGUF
  models with no request activity (via llama-server's `/slots`
  endpoint), notifying when it happens. Off by default; pinned and MLX
  models are exempt.
- **Agent action notifications** — a macOS notification on every
  MCP-driven load/unload, toggleable independently of the Activity
  feed's history (the two used to be wrongly coupled — fixed here).
- **Smarter memory messaging** — the memory bar and Help now distinguish
  leftover swap during normal pressure (harmless, drains on its own)
  from swap under real memory pressure (actionable — unload something).
  Loading a model that's flagged "won't fit" shows a one-time toast
  estimating how much will go to swap before the load proceeds.
- **Copy endpoint** and a **first-run onboarding view** (engine check
  with a copyable install command, a Hugging Face link, and a folder
  picker) when no models are found yet.
- Help tab rewritten end-to-end: reorganized around what a new user is
  trying to do (getting started → everyday use → settings → tuning →
  agents → CLI → troubleshooting) instead of mirroring Settings' field
  order, with a plain-language line plus an optional technical detail
  line per entry, and a troubleshooting/glossary section.

### Fixed
- A model's error state now prints inline under the row instead of
  requiring a hover on a small warning icon.
- CLI `MODELS_DIR` now falls back to the app's saved Models Directory
  setting instead of a hardcoded `~/models`.

## [1.2.0] - 2026-07-12

### Added
- **Agent access (MCP)** — new standalone `lm-switcher-mcp` stdio server
  (MCP over newline-delimited JSON-RPC 2.0) lets agents (Hermes,
  Hermes, opencode…) list, load, unload, and switch models. Gated by the
  new **Agent access (MCP)** toggle (Settings → Global → Inference card,
  below MTP; OFF by default — every tool call is refused while OFF).
  Register with: `hermes mcp add lm-switcher --command ~/bin/lm-switcher-mcp`.
- **Swap guard** — agent loads that would exceed free RAM (minus a fixed
  OS headroom) are refused with the largest context size that would fit,
  unless the new **Allow swap for agent loads** toggle is ON. Footprint is
  estimated from the GGUF header / MLX config.json plus KV-cache math.
- **Model pinning** — right-click a running model → Pin. Agents cannot
  unload pinned models; the user's own Unload buttons are unaffected.
- **Ephemeral CLI overrides** — `llama load --ctx N --port N` beat saved
  per-model settings for that launch only and are never persisted (used
  by the MCP for per-call overrides).
- Help section 9 "Agent access (MCP)"; Mlock and No-mmap toggles surfaced
  in the Inference card; Help tab audited against the current UI.
- **TTL auto-unload** — Settings → Global → "Idle unload (min)": GGUF
  models with no request activity (observed via the server's /slots
  endpoint, launched with `--slots`) are auto-unloaded after the
  configured idle time, with a notification. Pinned and MLX models are
  exempt. Off by default.
- **Agent-action notifications** — the MCP logs successful loads/unloads
  to events.jsonl; the app posts a macOS notification per event
  ("Notify on agent actions" toggle, ON by default).
- **Copy endpoint** — right-click a running model → Copy endpoint puts
  `http://127.0.0.1:PORT/v1` on the clipboard.
- **Fit hint** — stopped models whose weights likely exceed current free
  RAM are dimmed in the dropdown (hover the badge for the explanation).
- **README** — new "Agent control (MCP)" section with the tool table and
  registration instructions.
- **Memory footer** — the menu dropdown shows "N GB free of M · pressure"
  (swap appears only when in use or pressure is elevated), refreshed every
  3 s while the panel is open, zero cost while closed. Hovering a running
  model's port shows that server's resident memory. `SystemMetrics.swift`
  is compiled into both the app and the MCP (the one deliberate exception
  to the no-shared-sources rule — read-only, no side effects).

### Removed
- r/hermesagent Reddit megathread link from the About page.

## [1.1.0] - 2026-06-29

### Added
- **MTP file exclusion** — `mtp-*.gguf` multi-token-prediction heads are
  excluded from the model list (loaded automatically by llama-server from
  model metadata). Only the `mtp-` prefix is excluded; `-mtp-` as an infix
  is treated as a normal model.
- **mmproj fallback matching** — when name-based matching fails, pair with
  any `mmproj-*.gguf` in the directory (handles QAT/generic naming like
  `mmproj-BF16.gguf`).
- **Chat Template Override** — configure a custom `.jinja`/`.json` template
  (Settings → Global, or `LLAMA_CHAT_TEMPLATE` for the CLI) for agentic
  harnesses that need custom tool-calling templates.
- **Gemma 4 reasoning suppression** — auto-applies
  `--reasoning off --reasoning-format none` (gated behind the
  `suppressReasoning` setting).
- Per-model port/context overrides, KV-cache quantization, flash attention,
  sampling, and performance settings; menu layout overhaul.

### Fixed
- **CLI `switch` never unloaded old models** — `cmd_switch` referenced an
  undefined `$PID_DIR` (typo for `$PIDS_DIR`), so the old-PID snapshot was
  always empty and `switch` just stacked a new model on top of the running
  ones.
- **CLI and app computed different per-model hashes** — `id_hash` used a
  here-string (`md5 -q <<< "$path"`), which appends a newline, so its digest
  never matched the app's MD5 of the raw path bytes. Per-model port/ctx set
  via the CLI were invisible to the app (and vice-versa). Switched to
  `md5 -q -s`.
- **App icon was never installed** — `install.sh` looked for the icon in
  `$BIN_DIR`, where nothing ever placed it; now sourced from
  `assets/AppIcon.icns`.
- **`uninstall.sh` left stale Swift sources** — only removed the legacy
  single-file `llama-menubar.swift`; now removes the whole multi-file module
  copied into `$BIN_DIR`.
- **`switchModel` froze the UI** — the readiness poll (up to 5s) ran on the
  main thread; moved to the background `syncQueue` with the final state
  mutation hopped back to main.

### Changed
- **CLI now matches the app's llama-server flags** — reads the shared
  `local.llama-menubar` settings (KV cache, flash attention, sampling,
  thinking, threads, batch, mlock/mmap) instead of hardcoding a small subset.
- **CLI mmproj quant-stripping** aligned with the Swift regex (now also
  strips I-quants and `F16/F32/BF16`).

## [1.0.1] - 2026-06-09

### Fixed
- **UI freeze after extended uptime** (the headline bug). Three issues
  were stacking to freeze the menu bar app:
  1. The 3-second `ps` reconciliation timer fired on the main run loop
     and called `Process.waitUntilExit()` + `readDataToEndOfFile()`
     there. A slow `ps` (large process table, sleep/wake races, NFS
     hiccups) blocked the main thread and the entire menu bar stopped
     responding. Moved the timer + spawn + pipe reads to a private
     background serial queue (`syncQueue`); state mutations are hopped
     back to main via `DispatchQueue.main.async`.
  2. The child server process (`llama-server` / `mlx_lm.server`) had
     its stdout/stderr wired to a `Pipe()` that the Swift app never
     read. The local `Pipe` reference went out of scope at the end of
     `loadModel`, the read end was closed, and the kernel pipe buffer
     (~64KB on macOS) filled the moment the child produced enough log
     output. The child's `write(2)` then blocked in the kernel and
     model loading froze silently (status said "loaded", server never
     served). Redirected child stdout/stderr to `/dev/null` via
     `FileHandle(forWritingAtPath:)`. The `llama` CLI continues to
     capture per-model log files as before.
  3. The reconciliation timer was never held or invalidated — leaking
     on every restart. Stored as `@ObservationIgnored private var
     syncTimer` and cancelled in `deinit` alongside the directory
     watcher.
- **`unloadAll` race condition**. After the refactor above, the
  `ps`-driven state merge ran asynchronously on the main queue, but
  `unloadAll` iterated over `modelStates` immediately after to send
  SIGTERM to external processes. External processes were never
  discovered before the loop. Extracted a synchronous
  `mergeExternalStates(_:)` helper and made `unloadAll` call
  `collectExternalStatesFromPS()` + `mergeExternalStates` inline.
- **Menu bar icon missing on macOS 26/Tahoe**. A custom `View` label
  (an `HStack` with a `LinearGradient` and a conditional `Text`) inside
  `MenuBarExtra` failed to register as an `NSStatusItem` on macOS 26:
  the app launched and stayed running, but the status bar item never
  appeared. Replaced the custom label with the simpler
  `Image(systemName:)` overload, which is reliably registered across
  macOS versions. The icon is now a solid `bolt.fill` (active) or
  `bolt` (inactive) SF Symbol.
- **Stale entries in `modelStates` / `processes`**. Entries for
  models that no longer exist on disk were never removed, causing the
  dictionaries to grow unboundedly over weeks of uptime. Added
  garbage-collection in `mergeExternalStates`.

### Changed
- Pre-existing corrupted type annotation (`var models: [URL>][ModelEntry]`)
  corrected to `[ModelEntry]` (the project did not compile before this
  fix).

### Verified
- Compiles cleanly with `swiftc -parse-as-library -O` (no warnings).
- Stress-tested continuously for several hours — no freeze.
- 30-second benchmark: app sits at 0.0-0.2% CPU with stable ~135 MB
  RSS while the timer fires every 3s.

## [1.0.0] - 2026-06-08

### Added
- **Menu bar app** (Swift/SwiftUI) for managing local LLM models
  - Recursive directory scan for GGUF and MLX models
  - Per-model load/unload with checkbox selection
  - Per-model port auto-assignment
  - Per-model context size configuration
  - Custom app icon (purple-to-blue gradient with neural-network motif)
  - Solid menu bar icon (`bolt.fill` when active, `bolt` when idle)
  - Two-tab settings window (Global / Per-Model)
  - Real-time directory watching (DispatchSource)
  - Cross-process state sync via `ps` (every 3s, off the main thread)
  - Auto-pairing of `mmproj-*.gguf` with vision-capable base models
  - Per-backend SF Symbols (GGUF: `doc.text`, MLX: `cpu`)
- **CLI** (`llama`, bash) with subcommands:
  - `list`, `load`, `unload`, `switch`, `status`
  - `ctx <model> <size>` — per-model context size
  - `port <model> <port>` — per-model port
  - `menubar`, `uninstall`, `help`
  - Recursive scan, fuzzy model matching
  - Per-model PID files in `~/.local/share/llama-menubar/pids/`
  - Per-model log files
  - Shared state with menu bar app via UserDefaults
- **Installer** (`install.sh`)
  - Compiles Swift to native binary
  - Creates `~/Applications/LM Switcher.app` bundle
  - Ad-hoc codesigning
  - Launch Services registration (Launchpad, Spotlight)
  - LaunchAgent for auto-start
- **Uninstaller** (`uninstall.sh`) — full cleanup
- **Icon generator** (`make_icon.py`) — procedural Python+Pillow
- **Per-model exclusion** of `mmproj-*` and `modernbert-embed-*` files
- **Multi-model concurrency** — each model gets its own process/port
- **Cross-tool sync** — CLI launches are detected by the menu bar app, and vice versa

### Notes
- Requires macOS 13+ (uses `MenuBarExtra`, `@Observable`, `Settings` scene)
- Universal binary (Apple Silicon + Intel)
- No external Swift dependencies (pure SwiftUI/AppKit)
- No external bash dependencies (just standard Unix tools + `defaults`)
