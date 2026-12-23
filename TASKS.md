# Tasks: multi-backend stable

See `PLANNING.md` for the design and reasoning. The plan is not yet approved. Phase 0 and the MLX track have been worked on (below); phases 1 to 5 are not started.

## Decisions needed first

- [ ] Which repos may send code to OpenAI or Google? (proposed: opt in per repo, Studio-only otherwise)
- [ ] Parallel development: competing full implementations of one spec (proposed), or split tasks across backends?

## Phase 0: prerequisites

- [x] Reinstall the codex CLI (reinstalled `@openai/codex` under mise node 23.11.0; `codex --version` gives 0.180.0)
- [ ] Verify `codex exec` runs headless and logged in. Not yet: it reports "access token could not be refreshed". You need to run `codex login` yourself, then rerun a trivial `codex exec` from an empty directory.
- [ ] Verify `gemini -p` runs headless and logged in. Not yet: it needs `GEMINI_API_KEY` in the environment, or a one-time interactive `gemini` login. You need to do one of these.
- [x] Add an environment-flag guard so nested Claude sessions skip `jev_router.py`, text-to-speech hooks and ecc hooks. `CLAUDE_STABLE_NESTED=1` makes `jev_router.py`, `notification.py`, `stop.py` and `subagent_stop.py` exit 0. For ecc's hooks (in the plugin, not editable) the supported route is `claude --bare`, which skips all settings and plugin hooks; tested against the Studio box with `ANTHROPIC_AUTH_TOKEN`. Note: `--bare` also drops CLAUDE.md, auto-memory and plugins in the nested session.
- [x] Make Jev stay silent on subagent hand-back messages and background-task notifications. The router log shows the hand-back reached the hook as a prompt of its exact length (5904 characters, 64 ms after it was queued). It arrives wrapped in `<agent-message from="...">`; task completions in `<task-notification>`. The router now ignores prompts starting with either tag. Caveat: the hook payload itself is not logged, so the tag at the start is inferred from the transcript, not seen in the hook input. If Jev still fires on a hand-back, log the first 40 characters of such prompts to confirm.
- [x] Read ecc's `santa-loop`, `council-multi-model` and `multi-*` skills; decide reuse or build. Verdicts are in `PLANNING.md` (alternatives): borrow ideas from `santa-loop`, ignore the others. Build.
- [ ] Test the localhost path of `mlx-local` on a host that serves models itself (untested: no local server was available)

## MLX track (the seed of phase 1)

- [x] Relay pattern proven by hand (nested `claude -p` against the Studio box)
- [x] Auto-load of an unloaded model confirmed (swap to DeepSeek took about 38 s)
- [x] opencode config updated (`~/.config/opencode/opencode.json`, provider `mlx-studio`: Qwen, DeepSeek, both Inkling models)
- [x] `mlx-local` enabled by `MLX_BASE_URL` (no built-in endpoint; unset or empty disables it with a plain message, exit 3); `MLX_MODEL` keeps its Qwen default and stays overridable; guard and default checked by a shell test (unset, set and empty `MLX_BASE_URL`); failure path names the endpoint and model used
- [ ] Set `MLX_BASE_URL=http://<studio-tailscale-ip>:11234` in this host's shell profile via chezmoi (until then the Studio backends are disabled here). Set `MLX_BASE_URL=http://127.0.0.1:11234` on a host that serves models itself. Never in `src/settings.json`
- [ ] Run `mlx-local` end to end as an agent (blocked at the last check: the Studio box refused to load Qwen with HTTP 503 because another DeepSeek is loaded and cannot be evicted; eject it on the box first)
- [ ] Time the swap back to Qwen
- [ ] Try an Inkling model (`ddalcu/Inkling-2-Mini-MLX-8bit`) as a fast small backend; compare quality and speed with Qwen
- [ ] Keep the backend table and the opencode config in step when models change

## Phase 1: dispatcher and relay

- [ ] Create `src/stable/stable.py` with the backend table (`studio-qwen`, `studio-deepseek`, `codex`, `gemini`; `studio-inkling` once tried)
- [ ] Each backend row names what enables it: Studio rows need `MLX_BASE_URL` set and non-empty (`MLX_MODEL` has the Qwen default and is overridable); codex and gemini rows need the CLI installed and credentials present. No built-in endpoint, no auto-probing or fallback between endpoints
- [ ] Disabled versus broken: missing settings or credentials mean disabled (skipped quietly, listed with the reason); a failed call with settings present is an error and reports the exact message. Asking explicitly for a disabled backend returns a plain statement of the missing setting, with no fallback
- [ ] `stable list`: print each backend as enabled or disabled, with the reason
- [ ] Settle how to detect a stored codex login and a stored gemini login (verify on this host; do not assume a file path)
- [ ] Support `--mode read|write`, `--cwd`, a timeout, and JSONL logging
- [ ] Serialize calls to the Studio box (one model in memory at a time)
- [ ] Add the `src/stable/` symlink to `setup.sh`
- [ ] Create `src/agents/stable-relay.md` from `src/agents/mlx-local.md` (keep its invocation, timeout, quoting, read-only limit and error path; backend chosen by argument); retire `mlx-local.md`
- [ ] Validate: one read-only prompt returns an answer from all four backends

## Phase 2: `/tools:cross-check`

- [ ] Write `src/commands/tools/cross-check.md`
- [ ] Use only enabled backends; print which ran and which were skipped, with the reason; stop if no reviewer from a different model family than the author is enabled
- [ ] Reviewers come from a different model family than the author
- [ ] Adversarial prompt; every finding must cite file and line
- [ ] Main session verifies each finding against the code and drops unconfirmed ones
- [ ] Validate on a real diff with a known planted bug

## Phase 3: `/tools:security-check`

- [ ] Write `src/commands/tools/security-check.md` on the cross-check mechanism
- [ ] Use only enabled backends; print which ran and which were skipped, with the reason; stop if the restriction to Studio leaves no Studio backend enabled
- [ ] Per-repo model choice and allowlist; Studio-only default for sensitive repos
- [ ] Validate on a diff with a known vulnerability

## Phase 4: `/tools:parallel-dev`

- [ ] Write `src/commands/tools/parallel-dev.md`
- [ ] Use only enabled backends; print which ran and which were skipped, with the reason; stop if too few enabled backends remain for parallel work to mean anything
- [ ] One git worktree per backend, write access limited to its own worktree
- [ ] Each backend reviews another's diff
- [ ] Main session picks or merges
- [ ] Validate on a small, well-specified feature

## Phase 5: optional

- [ ] Auto-trigger cross-check on large diffs
- [ ] Make Jev aware of the non-Claude backends

## Housekeeping found along the way

- [ ] Fix stale model IDs in Jev's `SIZES` table (tiny helper reports `claude-haiku-5-5`, table says `claude-haiku-4-5`)
- [ ] Report the ecc `ambiguous scopes` installer bug upstream (affaan-m/ECC)
- [ ] Decide whether to add the FLUX image model to the opencode config (skipped: image only)
