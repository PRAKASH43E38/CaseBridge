# Case CLI

AI coding harness and model provider control center.

## Quick Start

```bash
# Run the interactive dashboard
./case.sh

# Or use subcommands
./case.sh configure opencode nvidia   # Configure OpenCode with NVIDIA NIM
./case.sh launch opencode             # Launch OpenCode with generated config
./case.sh status                      # Show current configuration
./case.sh diagnose                    # Run diagnostics
```

## Commands

| Command | Description |
|---------|-------------|
| `dashboard` | Interactive terminal dashboard |
| `configure [harness] [provider]` | Configure a harness/provider/model profile |
| `launch [harness] [args...]` | Launch a configured harness |
| `status` | Show current configuration status |
| `harnesses list` | List detected coding harnesses |
| `providers list` | List providers and configuration state |
| `providers configure <id>` | Configure provider endpoint and API key |
| `providers test <id>` | Test provider connectivity/model listing |
| `models discover <provider>` | Discover and cache provider models |
| `models select <provider>` | Interactively select models |
| `models add <provider> <id>` | Manually register a model ID |
| `models list <provider>` | List cached/selected models |
| `profiles set <h> <p> <model> [small]` | Set a harness profile non-interactively |
| `profiles show` | Show harness profiles |
| `profiles clear <harness>` | Clear a harness profile |
| `compat [harness] [provider]` | Show compatibility matrix |
| `diagnose` | Run diagnostics |
| `security-check` | Audit local secret/config permissions |
| `config generate <harness>` | Generate isolated harness configuration |
| `config show <harness>` | Show generated configuration |
| `config validate <harness>` | Validate generated configuration |
| `config clean <harness>` | Remove generated configuration |
| `logs [n]` | Show recent log lines |
| `version` | Print version |
| `help` | Print help |

## Supported Harnesses

| Harness | Binary | Status |
|---------|--------|--------|
| OpenCode | `opencode` | ✅ Fully supported |
| Claude Code | `claude` | ⚠️ Requires Anthropic-compatible API |
| Codex CLI | `codex` | ⚠️ Requires OpenAI Responses API |
| Gemini CLI | `gemini` | ⚠️ Requires Google generateContent API |

## Supported Providers

| Provider | API Style | NVIDIA NIM Compatible |
|----------|-----------|----------------------|
| NVIDIA NIM | OpenAI-compatible | ✅ **Primary target** |
| OpenRouter | OpenAI-compatible | ✅ |
| Z.ai / GLM | OpenAI + Anthropic | ✅ |
| Anthropic | Anthropic Messages | ❌ (Claude Code only) |
| OpenAI | OpenAI Chat/Responses | ✅ (Codex, OpenCode) |
| Google Gemini | Google generateContent | ❌ (Gemini CLI only) |
| Custom OpenAI-compatible | OpenAI-compatible | ⚠️ Conditional |
| Custom Anthropic-compatible | Anthropic Messages | ⚠️ Conditional |
| Custom Gemini-compatible | Google generateContent | ⚠️ Conditional |

## NVIDIA NIM + OpenCode Integration (Verified Working)

```bash
# 1. Store NVIDIA API key
./case.sh secrets set nvidia
# Enter your key from https://build.nvidia.com

# 2. Discover models (works without auth)
./case.sh models discover nvidia

# 3. Select models
./case.sh models select nvidia

# 4. Set OpenCode profile
./case.sh profiles set opencode nvidia nvidia/nemotron-3-ultra-550b-a55b

# 5. Generate and validate config
./case.sh config generate opencode
./case.sh config validate opencode

# 6. Launch OpenCode (uses OPENCODE_CONFIG isolation)
./case.sh launch opencode
```

**Generated OpenCode config** (`~/.local/share/case-cli/generated/opencode/opencode.json`):
- Uses `@ai-sdk/openai-compatible` provider
- Points to `https://integrate.api.nvidia.com/v1`
- Injects API key via `CASE_OPENCODE_API_KEY` environment variable
- Never stores credentials in generated config
- Validated against OpenCode's schema

## Configuration Isolation

Case CLI never modifies your harness's user configuration:
- **OpenCode**: Uses `OPENCODE_CONFIG` env var for isolated config overlay
- **Claude Code**: Uses `ANTHROPIC_BASE_URL` / `ANTHROPIC_AUTH_TOKEN` env vars
- **Codex CLI**: Uses `-c` config overrides (doesn't rewrite `~/.codex/config.toml`)
- **Gemini CLI**: Uses `GEMINI_CLI_HOME` overlay directory

## Credential Security

- Credentials stored in system keyring (via `secret-tool`) when available
- Falls back to `0600` files in `~/.local/share/case-cli/secrets/`
- Generated configurations **never** contain raw credentials
- Uses environment variable interpolation (`{env:VAR_NAME}`)

## Requirements

- Bash 4.0+
- curl
- jq
- Optional: `gum` or `fzf` for enhanced UI, `secret-tool` for keyring

## Installation

```bash
# Clone and run
git clone <repo> case-cli
cd case-cli
./case.sh
```

## Project Structure

```
case-cli/
├── case.sh              # Main entry point
├── lib/                 # Core modules
│   ├── common.sh        # Logging, utilities, runtime checks
│   ├── registry.sh      # Provider/harness/compat registry
│   ├── providers.sh     # Provider management, HTTP, model discovery
│   ├── models.sh        # Model selection and persistence
│   ├── harness.sh       # Harness detection and launch
│   ├── adapters/        # Harness-specific config generators
│   │   ├── opencode.sh  # OpenCode @ai-sdk/openai-compatible
│   │   ├── claude.sh    # Claude Code env var injection
│   │   ├── codex.sh     # Codex CLI TOML overrides
│   │   └── gemini.sh    # Gemini CLI settings overlay
│   ├── state.sh         # JSON state management (atomic, locked)
│   ├── secrets.sh       # Credential storage (keyring + file fallback)
│   ├── compat.sh        # Compatibility matrix and probes
│   ├── config_engine.sh # Config generation and validation
│   ├── launch.sh        # Launch orchestration
│   ├── diagnostics.sh   # System diagnostics
│   ├── dashboard.sh     # Interactive terminal dashboard
│   └── ui.sh            # Terminal UI (gum/fzf/raw backends)
├── config/              # Registry definitions
│   ├── providers.json   # Provider definitions
│   ├── harnesses.json   # Harness definitions
│   └── compatibility.json # Compatibility overrides
├── data/                # Runtime data (state, secrets, generated configs)
└── tests/               # Test suite (unit, integration)
```

## Testing

```bash
# Run smoke tests (all offline)
CASE_NONINTERACTIVE=1 ./test_smoke.sh

# Syntax checks
bash -n case.sh
bash -n lib/*.sh lib/adapters/*.sh

# ShellCheck (if installed)
shellcheck case.sh lib/*.sh lib/adapters/*.sh
```

## Verified Functionality (v1.0.0)

✅ **Working:**
- Application launches and dashboard starts
- All subcommands functional (configure, launch, status, providers, models, profiles, compat, diagnose, security-check, config, secrets, logs)
- NVIDIA NIM model discovery (30 models, no auth required)
- Model selection and persistence
- OpenCode configuration generation with `@ai-sdk/openai-compatible`
- Config validation against OpenCode schema
- Credential storage (file backend, 0600 permissions)
- Config isolation via `OPENCODE_CONFIG` env var
- No credential leakage in generated configs
- Compatibility matrix with static overrides and live probes
- Diagnostics (runtime, deps, harnesses, providers, filesystem, network)
- Security audit (permissions, credential leakage, gitignore)
- State management (atomic writes, file locking, backup on corruption)
- Provider configuration (custom endpoints, auth styles, headers)
- Tool-calling capability tracking

⚠️ **Untested / Live API Required:**
- Actual NVIDIA chat completions streaming
- NVIDIA tool calling via OpenCode
- NVIDIA Responses API (for Codex compatibility)
- Rate limit handling
- Long-context (1M token) requests

❌ **Not Implemented:**
- Bats test suite (directory exists, no tests yet)
- GitHub release workflow
- Man pages
- ShellCheck CI integration

## License

MIT