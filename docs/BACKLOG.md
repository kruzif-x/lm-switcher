# Backlog

Deferred work, not scheduled. Specs are deliberately concrete so the next
release pass can implement without re-deciding anything.

## Next update

### Auto-load pinned models at login

Status: specified, approved in principle, deliberately deferred (2026-10-20).

Today the app has no auto-load concept. `pinned` only means "agents can't
unload it" + "exempt from idle auto-unload". Any model that comes up by
itself is started out of band — on Nova, `com.hermes.splash-load`
(`~/bin/llama load Qwen3.6-35B-A3B-Splash`) does it, which is exactly why the
Splash row looked stopped for weeks.

Behavior to build:

- New global setting `autoLoadPinned` (Bool, default **false**) — Settings →
  Local → "Load pinned models at login".
- Marker = the existing per-model pin (`model.<hash>.pinned`). No new per-model
  key, no new row UI.
- Trigger: `ServerManager.init`, after `refreshModels()`, fire ~15 s later so
  the 3 s `ps` reconciler and any external loader have settled first.
- For each pinned model, **sequentially**, 5 s apart:
  - skip if `modelStates[id].isRunning`
  - skip if a live pidfile exists (`~/.local/share/llama-menubar/pids/<hash>.*.pid`)
  - skip if its configured port already answers `/v1/models`
  - skip if memory pressure is critical, or RAM headroom < the model's
    footprint estimate and `allowSwapLoads` is off
  - otherwise `loadModel(model)` on its saved per-model port
- Log every decision (load / skip + reason) into the existing agent-action log.
- N pinned models → N loads, RAM/swap rules still apply.

Notes:

- "Bootup" is really login: the app is a per-user LaunchAgent, so the earliest
  it can act is the user session. Pre-login would need a root LaunchDaemon,
  which cannot own GUI/Metal session engines — do not go there.
- Once shipped, `com.hermes.splash-load` is redundant (one owner for load
  policy). Keep the skip-on-pidfile path so both can coexist during the switch.
- Touch: `ServerManager.swift` (~50 lines), `SettingsView.swift` (one toggle),
  version bump in all five places, CHANGELOG entry.
