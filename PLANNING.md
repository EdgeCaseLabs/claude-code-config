# Plan: multi-backend stable (Studio, Codex, Gemini) with cross-checking

Status: drafted 2026-12-23. Not approved. Phase 0 prerequisites and the MLX relay are done or in hand (see `TASKS.md`); phases 1 to 5 are not started. Two decisions open (see end).

## Goal

Hand work from Claude Code to other backends: the models on the Studio box, OpenAI Codex, and Google Gemini. Three intended uses:

1. Models critiquing each other's work (adversarial cross-check).
2. Several backends developing in parallel, with cross-checking.
3. Security checks run by specifically chosen models.

## Where things stand

- **Jev** (`src/hooks/jev_router.py`) only decides how large a Claude model a job needs, then hands it to one of four Claude helper agents (`router-tiny`, `router-everyday`, `router-large`, `router-hardest`). It knows nothing about other vendors.
- **`mlx-local`** (`src/agents/mlx-local.md`) is the first working backend and the seed of `stable-relay`. A small, cheap Claude agent acts only as a relay and runs a headless nested `claude -p` that talks to the MLX endpoint. Tested by hand; the agent itself has not been run end to end. What carries over into `stable-relay`: the nested `claude -p` call with the four `ANTHROPIC_*` variables, the 600000 ms timeout, the heredoc quoting for the task, the limit that a nested session is non-interactive (read and search only, no gated edits), and the error path (rerun once without `2>/dev/null`, report the exact error, never answer yourself). What changes: the backend is chosen by argument instead of hard-coded to Qwen, and the endpoint and model are overridable, with a backend enabled only when its settings exist (see "Enabling backends").
- **Studio box** (`http://<studio-tailscale-ip>:11234`, Tailscale only, speaks both OpenAI and Anthropic APIs) holds one model in memory at a time. Requesting another model auto-loads it and evicts the current one; the swap to DeepSeek took about 38 seconds. DeepSeek ran at 3.8 tokens per second. Models seen on the box:
  - `ddalcu/Qwen3.8-Flash-Next-MLX-Serve-iQ-MLX-4.7bpw` (70GB, the everyday one)
  - `ddalcu/DeepSeek-V4.1-Flash-1017-MLX-Serve-iQ-MLX-3.0bpw` (209GB, slow)
  - `ddalcu/Inkling-2-Mini-MLX-8bit` (16.9GB; chat, tool_use, vision)
  - `TokenAI-zer/Inkling-2-Mini-Uncensored-oQ8-mtp` (16.9GB; chat, tool_use, vision)
  - `Runpod/FLUX.2-klein-4B-mflux-4bit` (image only, not usable for this)

  The box reports a 524288 context and 65536 output limit for the chat models. At the last check (end of phase 0) a different DeepSeek was loaded (`botdevhq/DeepSeek-V4.1-Flash-1214-MLX-256GB-v3`), `ddalcu/Qwen4-35B-A3B-MLX-Serve-8bit` was also listed, and a request for Qwen failed with HTTP 503 "not enough memory ... no loaded model can be evicted". So a swap can be refused, not just slow, and the dispatcher must report that clearly. The model list changes over time; re-read `/v1/models` before trusting this list.
- **CLIs:** `gemini` 0.40.1 and `codex` 0.180.0 are installed (codex was reinstalled; its native binary had been missing). Neither works headless yet: `codex exec` needs `codex login` ("access token could not be refreshed"), and `gemini -p` has no credentials (needs `GEMINI_API_KEY` or a one-time interactive login). `opencode` 2.3.2 is installed and configured for the Studio box: `~/.config/opencode/opencode.json`, provider `mlx-studio`, already lists Qwen, DeepSeek and both Inkling models. Keep that file and the backend table below in step when either changes.
- **ecc plugin** ships similar skills (`santa-loop`, `council-multi-model`, `multi-*`, aimed at Codex and Antigravity). Not read yet; none know about the Studio box.

## Recommended design

Jev stays the size router for Claude. A new layer picks a backend and a role, started by explicit slash commands, because cross-checking is a workflow and not a routing decision. Three pieces:

1. **Dispatcher script** `src/stable/stable.py`: standard-library Python with a backend table like Jev's `SIZES` table. Usage: `stable run <backend> --mode read|write --cwd <dir>`. Hides the differences between the CLIs, enforces a timeout, and logs each call as JSONL. Adding a model later means adding one table row. Each row names what enables it, and `stable list` shows every backend as enabled or disabled with the reason (see "Enabling backends").
2. **One generic relay agent** `stable-relay`, replacing `mlx-local`. Lets the main session fan work out in the background and keeps raw output out of the main context.
3. **Three commands** in `src/commands/tools/`: `cross-check`, `security-check`, `parallel-dev`.

| Backend | How it is invoked | What it suits | Enabled when |
|---|---|---|---|
| `studio-qwen` | nested `claude -p` pointed at the Studio box (proven) | review, private code, cheap development | `MLX_BASE_URL` is set and non-empty |
| `studio-deepseek` | same | review only, because it is slow (3.8 tokens per second measured) | same |
| `studio-inkling` (candidate, untested) | same; `ddalcu/Inkling-2-Mini-MLX-8bit` or the uncensored `oQ8-mtp` build | a fast small backend (16.9GB, so a quick swap); chat, tool_use and vision. Quality unknown | same |
| `codex` | `codex exec` | development and review | `codex` is installed and credentials exist (a stored login or `OPENAI_API_KEY`) |
| `gemini` | `gemini -p` | development and review, large context | `gemini` is installed and credentials exist (`GEMINI_API_KEY` or a stored login) |

### Enabling backends

A backend is enabled only when what it needs is present on this host. Missing means disabled, not an error. This replaces the earlier built-in endpoint default (`http://<studio-tailscale-ip>:11234`): there is no default endpoint any more, so a host with no `MLX_BASE_URL` has no Studio backends. Set `MLX_BASE_URL` in the host's shell profile (dotfiles are managed per host with chezmoi), for example `http://<studio-tailscale-ip>:11234` for the Studio box over Tailscale or `http://127.0.0.1:11234` for a host that serves models itself. `MLX_MODEL` keeps its default (the Qwen ID) and stays overridable. Never set these in `src/settings.json`, because that file is shared by every host. No automatic probing of localhost and no fallback between endpoints: explicit variables only. The localhost path is untested; no local server was available.

The behaviour that follows:

1. Disabled is different from broken. Settings or credentials absent: the backend is disabled, skipped quietly and listed as disabled with the reason. Settings present but the call fails (endpoint unreachable, token expired, model cannot load): that is an error and is reported with the exact message.
2. Asking explicitly for a disabled backend returns a short plain statement of the missing setting, for example "studio backends are disabled on this host: MLX_BASE_URL is not set". There is no fallback to another backend, and the relay never answers the task itself.
3. `stable list` prints each backend as enabled or disabled, with the reason.
4. The workflows use only enabled backends and say which ones they skipped and why. If too few remain for the workflow to mean anything, it says so and stops instead of running a weaker version. Cross-check needs at least one reviewer from a different model family than the author. Security-check restricted to Studio needs a Studio backend.

Detecting a stored codex or gemini login is not yet settled; it is a phase 1 item (see `TASKS.md`). Until it is, a stored login is not assumed to exist, and the check does not guess a file path.

### Nested sessions and the guard

Nested `claude -p` invocation that worked (this is what `mlx-local` runs):

```bash
if [ -z "${MLX_BASE_URL:-}" ]; then echo "mlx backend disabled: MLX_BASE_URL is not set" >&2; exit 3; fi
MLX_MODEL="${MLX_MODEL:-ddalcu/Qwen3.8-Flash-Next-MLX-Serve-iQ-MLX-4.7bpw}"
CLAUDE_STABLE_NESTED=1 \
ANTHROPIC_BASE_URL="$MLX_BASE_URL" \
ANTHROPIC_AUTH_TOKEN=local \
ANTHROPIC_MODEL="$MLX_MODEL" \
ANTHROPIC_DEFAULT_HAIKU_MODEL="$MLX_MODEL" \
claude --bare -p "<task>" </dev/null
```

Without a guard a nested session loads the global settings, re-enters the Jev router and fires the notification, stop and subagent-stop hooks (text-to-speech), plus the ecc plugin's hooks. Two measures, both in place:

- `CLAUDE_STABLE_NESTED=1`, set by the caller, makes `jev_router.py`, `notification.py`, `stop.py` and `subagent_stop.py` exit 0 immediately. The pre and post tool-use hooks do not check the variable, but under `--bare` (below) they do not run at all, so the dangerous-command block in `pre_tool_use.py` does **not** protect nested sessions. That is acceptable while nested sessions are read-only; it must be solved before any backend gets write access (phase 4), for example by dropping `--bare` for write mode and relying on the variable alone.
- `claude --bare` is the supported way to start without hooks (settings and plugin hooks), plugins, auto-memory and CLAUDE.md discovery, so ecc's hooks do not run and the plugin is not edited. It still authenticates with `ANTHROPIC_AUTH_TOKEN` against the custom endpoint (tested). Cost: no CLAUDE.md or user settings in the nested session; context must come in the prompt.

Related, in the router itself: it now stays silent on prompts that are really harness messages, namely a subagent hand-back (`<agent-message from="...">`) and a background-task notification (`<task-notification>`).

## Phases

0. **Prerequisites.** Reinstall codex and verify codex and gemini work headless and logged in. Add an environment-flag guard so nested Claude sessions skip the Jev router, text-to-speech and ecc hooks. Read ecc's `santa-loop` and `multi-*` skills in case they can be reused. Status: codex reinstalled; guard, `--bare` and router filter done; logins for codex and gemini are the user's to do; ecc read (borrow ideas from `santa-loop`, ignore the rest).
   MLX track, folded into this plan: prove the relay by hand (done), confirm auto-load (done), update the opencode config (done), run `mlx-local` end to end as an agent, time the swap back to Qwen, try an Inkling model as a backend.
1. **Dispatcher and relay agent.** Done when the same read-only prompt returns an answer from all four backends.
2. **`/tools:cross-check`** (use 1). A diff or plan goes to several reviewers from a different model family than the author, with an adversarial prompt. Every finding must cite file and line. The main session checks each finding against the code and drops any it cannot confirm.
3. **`/tools:security-check`** (use 3). The same mechanism with a security prompt and a per-repo choice of models, Studio-only by default for sensitive repos.
4. **`/tools:parallel-dev`** (use 2). One git worktree per backend, all given the same spec, each allowed to write only inside its own worktree. Then each reviews another's diff, and the main session picks or merges.
5. **Optional, later.** Trigger cross-check automatically on large diffs, and make Jev aware of the backends.

Overall size: medium. Phases 0 to 3 are small and mostly glue; phase 4 is most of the work.

## Risks

- **High:** Codex and Gemini send source code to OpenAI and Google, so a per-repo allowlist is needed.
- **High:** without the guard, nested sessions re-enter the Jev router and fire the global hooks. Seen already: Jev fired on a subagent's hand-back message and sized it as if the user had typed it.
- **Medium:** adversarial reviewers over-report. The verification step is what makes the output usable.
- **Medium:** the Studio box is effectively one seat, so the dispatcher must run its models one after the other.
- **Medium:** a backend can be disabled without the user noticing (for example a missing `MLX_BASE_URL` or a logged-out CLI), so the workflows must always print which backends ran and which were skipped, with the reason.
- **Medium:** parallel development costs the most time and money and its value is the least certain, which is why it comes last.
- **Low:** the new `src/stable/` directory needs one more symlink line in `setup.sh`.

## Alternatives considered

- Use `opencode run` as the single runner for all non-Claude models. It is already configured for the Studio box, but it gives up the vendor CLIs' subscription logins and tuned behaviour.
- Adopt ecc's skills as they are. Judged in phase 0: no.
  - `santa-loop`: borrow ideas (two independent reviewers, structured PASS/FAIL JSON against an objective rubric, fresh reviewers each round, a cap of 3 rounds). Not reusable as is: it runs `git push` on approval, pins `gemini-2.5-pro`, and only knows Claude plus codex or gemini, not the Studio box.
  - `council-multi-model`: ignore the mechanism (it critiques a council decision, not code; its adapter accepts only codex 0.146.0 exactly and fails closed on the installed 0.180.0). Borrow the practices: ask consent before sending anything to OpenAI, wrap embedded content as untrusted data, run the external model in an empty temp directory, and label whether a critique is cross-provider.
  - `multi-plan` / `multi-execute`: ignore. They need the external `ccg-workflow` runtime (`codeagent-wrapper`, Antigravity), which is not installed and not part of ECC. One idea worth keeping for phase 4: external models get no write access and their diffs are treated as rough prototypes for Claude to apply.

## Open decisions

1. Which repos may send code to OpenAI or Google? Proposed default: opt in per repo, Studio-only otherwise.
2. For parallel development: competing full implementations of the same spec (proposed default), or splitting tasks across backends?

## Side notes found along the way

- Jev's `SIZES` table says tiny is `claude-haiku-4-5`, but the `router-tiny` helper reported `claude-haiku-5-5`. Table looks stale.
- ecc's `ecc setup` fails with "ambiguous scopes" when ecc is installed in three or more projects, because it does not filter the plugin list by project path (`scripts/lib/claude-scope-migration.js`). Worked around with `claude plugin enable ecc@ecc --scope local`.
