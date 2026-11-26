# Case CLI

**One CLI to manage AI coding harnesses and LLM providers.**

Case CLI is a Bash-based control center for configuring AI coding agents, switching model providers, discovering models, and managing isolated harness configurations.

## Features

- Multi-provider and multi-harness management.
- Automatic model discovery and manual registration.
- Interactive model selection.
- Provider–harness compatibility checks.
- Isolated configuration generation.
- Secure credential management.
- Diagnostics and terminal dashboard.

## Tech Stack

`Bash` · `cURL` · `jq` · `JSON` · `Git`

## Supported Integrations

| Harness | Provider / API compatibility |
|---|---|
| OpenCode | OpenAI-compatible APIs |
| Claude Code | Anthropic Messages |
| Codex CLI | OpenAI Responses |
| Gemini CLI | Google Gemini API |

Provider compatibility depends on endpoint and model capabilities.

## Quick Start

```bash
git clone https://github.com/<username>/case-cli.git
cd case-cli
chmod +x case.sh
./case.sh
```

### NVIDIA NIM + OpenCode

```bash
./case.sh secrets set nvidia
./case.sh models discover nvidia
./case.sh models select nvidia
./case.sh profiles set opencode nvidia <model-id>
./case.sh config generate opencode
./case.sh launch opencode
```

## Requirements

- Ubuntu Linux
- Bash 4+
- `curl`
- `jq`
- OpenCode or another supported harness

## Project Status

**V1 — Active Development**

- Core CLI and dashboard implemented.
- NVIDIA model discovery implemented.
- OpenCode configuration generation implemented.
- Live inference and agent tool-calling validation pending.

## Security

- Credentials stored outside generated configurations.
- System keyring preferred.
- File fallback uses `0600` permissions.
- Never commit API keys or runtime secrets.

## License

MIT

---

**Case CLI — One interface. Multiple agents. Multiple models.**
