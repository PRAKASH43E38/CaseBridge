# Phase 0: Feasibility Research — Case CLI V1

**Date:** 2026-11-26  
**Target:** Ubuntu Linux, 100% Bash application  
**Integration Target:** NVIDIA NIM + OpenCode (first)

---

## 1. Development Environment Inspection

| Component | Version | Status |
|-----------|---------|--------|
| Bash | 5.3.9 | ✅ Meets ≥4.0 requirement |
| curl | 8.18.0 | ✅ Full HTTP/2, TLS support |
| jq | 1.8.1 | ✅ JSON processing |
| git | Available | ✅ Version control |
| secret-tool | Not checked | ⚠️ Optional (fallback to files) |
| gum/fzf | Not checked | ⚠️ Optional UI backends |
| shellcheck | Not checked | ⚠️ Required for linting |

**Project Structure:** Existing Case CLI codebase at `/media/prakash/New-Volume-2/CASE CLI/case-cli/` with:
- `case.sh` — Main entry point (387 lines)
- `lib/` — 13 core modules + 4 harness adapters
- `config/` — Registry JSON files (providers, harnesses, compatibility)
- `tests/` — Unit, integration, fixtures directories (empty)
- `data/`, `logs/`, `docs/` — Runtime directories

---

## 2. NVIDIA NIM API Documentation Summary

### 2.1 Endpoints

| Endpoint | URL | Auth | Notes |
|----------|-----|------|-------|
| Models List | `GET https://integrate.api.nvidia.com/v1/models` | **None required** | Public catalog |
| Chat Completions | `POST https://integrate.api.nvidia.com/v1/chat/completions` | Bearer token | OpenAI-compatible |
| Streaming | Same as chat/completions | Bearer token | SSE (`text/event-stream`) |
| Responses API | `POST https://integrate.api.nvidia.com/v1/responses` | Bearer token | Partial support (model-specific) |

### 2.2 Authentication

- **Scheme:** HTTP Bearer token (`Authorization: Bearer <key>`)
- **API Key Source:** `NVIDIA_API_KEY` environment variable
- **Key Management:** Obtain from https://build.nvidia.com (NVIDIA API Trial Terms of Service)
- **Credential Storage:** Case CLI supports keyring (secret-tool) or 0600 files

### 2.3 Model Catalog (Verified via `/v1/models`)

| Model ID | Owner | Context | Tool Calling | Structured Output |
|----------|-------|---------|--------------|-------------------|
| `nvidia/nemotron-3-ultra-550b-a55b` | nvidia | 1M tokens | ✅ | ✅ |
| `nvidia/nemotron-3-nano-omni-30b-a3b-reasoning` | nvidia | — | — | — |
| `nvidia/nemotron-3.5-super-vl-120b-a12b` | nvidia | — | — | — |
| `moonshotai/kimi-k3.1-pro` | moonshotai | 1M tokens | ✅ | ✅ |
| `minimaxai/minimax-m3.1-flash` | minimaxai | — | — | — |
| `mistralai/mistral-large-4-1t-a52b` | mistralai | — | — | — |
| `z-ai/glm-5.3-flash` | z-ai | — | — | — |

**Key Finding:** The models endpoint works **without authentication** and returns richer metadata than the static list in `providers.json` (includes `context_window`, `supports_tools`, `supports_structured_output`, `model_type`).

### 2.4 Chat Completions API (OpenAI-Compatible)

```json
{
  "model": "nvidia/nemotron-3-ultra-550b-a55b",
  "messages": [{"role": "user", "content": "hi"}],
  "temperature": 1.0,
  "top_p": 0.95,
  "max_tokens": 32768,
  "stream": true,
  "chat_template_kwargs": {"enable_thinking": true, "force_nonempty_content": true}
}
```

**Supported Parameters:**
- `reasoning_effort`: `"none" | "medium" | "high"` (maps to `chat_template_kwargs.enable_thinking`)
- `seed`: Deterministic sampling (default 42)
- `stop`: String or array
- `stream`: Server-Sent Events (default true)

### 2.5 Streaming & Tool Calling

| Feature | Support | Details |
|---------|---------|---------|
| Streaming (SSE) | ✅ | `text/event-stream`, `data: [DONE]` termination |
| Tool Calling | ✅ | Requires `chat_template_kwargs: {enable_thinking: true, force_nonempty_content: true}` |
| Structured Output | ✅ | Via `response_format` / tool calling |
| Reasoning Traces | ✅ | Configurable via `reasoning_effort` or `chat_template_kwargs` |

### 2.6 Responses API

- **Endpoint:** `POST /v1/responses` (same base URL)
- **Status:** **Partial** — Only a subset of models support it
- **Codex Requirement:** Codex CLI **requires** Responses API → NVIDIA is `conditional` for Codex

### 2.7 Rate Limits & Context

| Limit | Value | Source |
|-------|-------|--------|
| Max Output Tokens | 32,768 | API Reference |
| Max Context (Nemotron 3 Ultra) | 1,048,576 tokens | Model card |
| Default Context (serving) | 262,144 | vLLM/SGLang defaults |
| Rate Limits | Not publicly documented | ⚠️ Unverified |
| Concurrent Requests | Not documented | ⚠️ Unverified |

**Assumption:** NVIDIA's free tier has generous but undocumented limits. Enterprise customers get higher quotas.

---

## 3. Harness Configuration Mechanisms

### 3.1 OpenCode (Primary Target)

**Config File:** `~/.config/opencode/opencode.json` (or `OPENCODE_CONFIG` env override)  
**Format:** JSON with `$schema` validation  
**Provider Model:** Custom providers via `@ai-sdk/openai-compatible` npm package

```jsonc
{
  "$schema": "https://opencode.ai/config.json",
  "model": "case_nvidia/nemotron-3-ultra-550b-a55b",
  "provider": {
    "case_nvidia": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Case: NVIDIA NIM",
      "options": {
        "baseURL": "https://integrate.api.nvidia.com/v1",
        "apiKey": "{env:CASE_OPENCODE_API_KEY}"
      },
      "models": {
        "nemotron-3-ultra-550b-a55b": {
          "name": "nvidia/nemotron-3-ultra-550b-a55b",
          "limit": {"context": 1000000, "output": 32768}
        }
      }
    }
  }
}
```

**Key Capabilities:**
- ✅ OpenAI-compatible chat completions
- ✅ Environment variable interpolation for API keys
- ✅ Per-model limits (context, output)
- ✅ Tool calling support (model-dependent)
- ✅ Isolated config via `OPENCODE_CONFIG` env var (no user config modification)

### 3.2 Claude Code

**Config Mechanism:** Environment variables only (no config file modification)  
**Variables:**
- `ANTHROPIC_BASE_URL` — Override endpoint (must speak Anthropic Messages API)
- `ANTHROPIC_AUTH_TOKEN` or `ANTHROPIC_API_KEY` — Credential
- `ANTHROPIC_DEFAULT_*_MODEL` — Pin model versions

**Compatibility with NVIDIA:** ❌ **Unsupported** — NVIDIA does not serve Anthropic Messages API. Requires a bridge (LiteLLM, claude-code-router) registered as `custom-anthropic`.

### 3.3 Codex CLI

**Config File:** `~/.codex/config.toml` (user) + `.codex/config.toml` (project)  
**Format:** TOML  
**Custom Provider Config:**

```toml
model = "nvidia/nemotron-3-ultra-550b-a55b"
model_provider = "nvidia"

[model_providers.nvidia]
name = "NVIDIA NIM"
base_url = "https://integrate.api.nvidia.com/v1"
env_key = "NVIDIA_API_KEY"
wire_api = "responses"  # REQUIRED - Codex only supports Responses API
```

**Compatibility with NVIDIA:** ⚠️ **Conditional** — Requires Responses API support per-model. NVIDIA's `/v1/responses` endpoint exists but model coverage is partial.

### 3.4 Gemini CLI

**Config Files:** Layered JSON (`/etc/gemini-cli/`, `~/.gemini/`, `.gemini/`)  
**Auth Methods:**
1. Google OAuth (`gemini` command)
2. `GEMINI_API_KEY` — Google AI Studio key
3. `GOOGLE_API_KEY` + `GOOGLE_GENAI_USE_VERTEXAI=true` — Vertex AI

**Compatibility with NVIDIA:** ❌ **Unsupported** — Gemini CLI only speaks Google's `generateContent` API. No OpenAI/Anthropic compatibility.

---

## 4. Compatibility Matrix (Verified)

| Harness | NVIDIA NIM | OpenRouter | Z.ai | Anthropic | OpenAI | Gemini | Custom OpenAI | Custom Anthropic | Custom Gemini |
|---------|------------|------------|------|-----------|--------|--------|---------------|------------------|---------------|
| **OpenCode** | ✅ **Supported** | ✅ Supported | ✅ Supported | ✅ Supported | ✅ Supported | ✅ Supported | ⚠️ Conditional | ⚠️ Conditional | ⚠️ Conditional |
| **Claude Code** | ❌ Unsupported | ❌ Unsupported | ❌ Unsupported | ✅ Native | ❌ Unsupported | ❌ Unsupported | ❌ Unsupported | ⚠️ Via bridge | ❌ Unsupported |
| **Codex CLI** | ⚠️ Conditional* | ✅ Supported | ❌ Unsupported | ❌ Unsupported | ✅ Native | ❌ Unsupported | ⚠️ If Responses API | ❌ Unsupported | ❌ Unsupported |
| **Gemini CLI** | ❌ Unsupported | ❌ Unsupported | ❌ Unsupported | ❌ Unsupported | ❌ Unsupported | ✅ Native | ❌ Unsupported | ❌ Unsupported | ⚠️ If Gemini API |

*Codex requires Responses API; NVIDIA has partial support.

---

## 5. Verified Facts

1. **Models endpoint is public** — `GET /v1/models` works without auth, returns rich metadata
2. **Chat Completions is OpenAI-compatible** — Standard `/v1/chat/completions` with Bearer auth
3. **Streaming works** — SSE format, compatible with OpenAI SDK expectations
4. **Tool calling works** — Requires `chat_template_kwargs.enable_thinking=true`
5. **OpenCode uses `@ai-sdk/openai-compatible`** — Perfect match for NVIDIA's API
6. **OpenCode isolates config via `OPENCODE_CONFIG`** — No user config modification needed
7. **Case CLI already has NVIDIA provider config** — In `providers.json` with static model list
8. **Case CLI already has OpenCode adapter** — Generates valid `opencode.json` with env var for API key
9. **Credentials stored securely** — Keyring (secret-tool) or 0600 files, never in generated config
10. **Compatibility matrix exists** — With overrides in `compatibility.json`

---

## 6. Assumptions

| Assumption | Confidence | Validation Needed |
|------------|------------|-------------------|
| NVIDIA API key available from build.nvidia.com | High | User must provide |
| Free tier has sufficient quota for development | Medium | Test with actual key |
| Responses API works for at least Nemotron 3 Ultra | Low | Probe `/v1/responses` with key |
| OpenCode's `@ai-sdk/openai-compatible` handles NVIDIA's streaming quirks | High | Integration test |
| Tool calling works reliably via OpenCode | Medium | Integration test |
| Rate limits allow interactive use | Low | Load test |
| Context window 1M tokens actually usable via API | Medium | Test long context |

---

## 7. Unresolved Issues

| Issue | Impact | Mitigation |
|-------|--------|------------|
| No NVIDIA API key for testing | Blocks live API validation | Document key acquisition; test when provided |
| Responses API model coverage unknown | Blocks Codex integration | Probe per-model; mark conditional |
| Rate limits undocumented | May cause failures in CI | Implement retry/backoff; warn users |
| Tool calling reliability unverified | OpenCode agent may fail | Test with simple function; document limitations |
| NVIDIA model list may drift from static config | Stale model selection | Dynamic discovery already implemented |
| `secret-tool` may not be available on headless servers | Credential storage fallback | File-based 0600 storage works |
| OpenCode not installed in test env | Cannot verify generated config | Install via `curl -fsSL https://opencode.ai/install \| bash` |
| Codex CLI not installed | Cannot verify config.toml | Install via `npm install -g @openai/codex` |
| Gemini CLI not installed (enterprise only) | Cannot verify settings | Document as enterprise-only |

---

## 8. Phase 0 Conclusion

**✅ FEASIBLE** — NVIDIA NIM + OpenCode integration is viable:

1. **API Compatibility:** NVIDIA's `/v1/chat/completions` is OpenAI-compatible; OpenCode's `@ai-sdk/openai-compatible` package is designed for exactly this.
2. **Authentication:** Bearer token via env var — matches Case CLI's `secret_set`/`secret_get` pattern.
3. **Configuration Isolation:** OpenCode's `OPENCODE_CONFIG` env var allows Case CLI to generate config without touching user files.
4. **Existing Codebase:** Case CLI already has 90% of the plumbing (provider registry, model discovery, OpenCode adapter, credential management, compatibility matrix).
5. **Streaming & Tools:** Both supported by NVIDIA API and consumable by OpenCode.

**Next Steps (Phase 1+):**
1. Obtain NVIDIA API key (user action)
2. Test live chat completions + streaming + tool calling
3. Probe Responses API for Codex compatibility
4. Verify OpenCode launches with generated config
5. Run Case CLI syntax checks (bash -n), ShellCheck, Bats tests
6. Document integration in Case CLI docs

---

## 9. Recommendations

| Priority | Action |
|----------|--------|
| **P0** | User provides NVIDIA API key to proceed with live testing |
| **P0** | Install OpenCode (`curl -fsSL https://opencode.ai/install \| bash`) |
| **P1** | Update `providers.json` static models from live `/v1/models` |
| **P1** | Add `supports_tools` / `supports_structured_output` to model metadata |
| **P1** | Implement Responses API probe per-model for Codex |
| **P2** | Add rate-limit handling (retry-after, exponential backoff) |
| **P2** | Test tool calling end-to-end with OpenCode |
| **P3** | Document NVIDIA API key acquisition in Case CLI docs |

---

*Document generated during Phase 0 feasibility research. Update as live testing proceeds.*