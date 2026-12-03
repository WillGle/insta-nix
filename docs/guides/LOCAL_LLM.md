# Local LLM on laptop

Run `llama.cpp` Vulkan on the integrated AMD GPU. The tools and 22 GiB GTT
(`ttm.pages_limit=5767168`) are already in the NixOS configuration.

## Tools

| Tool | Purpose |
|---|---|
| `llmfit` | Browse and find hardware-compatible models (TUI/CLI, `--memory 22G` by default) |
| `llm-pull` | Plan/apply pinned model manifests; legacy repo mode prefers Unsloth UD and links into the `llmfit` cache |
| `llm-list` | List installed models, sizes, and the router's current model |
| `llm-fit` | Check whether a model fits RAM/VRAM at a given context size |
| Router | `llama-server` at `http://127.0.0.1:8080/v1` |
| `pi` | Coding agent connected directly to the router |

Models default to `/mnt/vault/lmstudio-models/`; override with
`LLM_MODELS_DIR`.

## Declarative model inventory

`instaNix.llm.models` is the single source of truth for optional, pinned
models. The module writes `/etc/insta-nix/llm/models.json` (schema 1) at build
time. Nothing is downloaded during evaluation, build, activation, or switch.
The production list stays empty until owner decision O08 approves exact models.

A record identifies an immutable HuggingFace revision, the exact quantization,
the complete file and shard set, and its destination on the Vault:

```nix
instaNix.llm.models = [
  {
    name = "example-model";
    repository = "owner/model-GGUF";
    revision = "<40-character lowercase commit SHA>";
    quantization = "UD-Q4_K_XL";
    destination = "/mnt/vault/lmstudio-models/example-model";
    files = [
      {
        path = "model-00001-of-00002.gguf";
        sha256 = "<64-character lowercase SHA-256>";
        size = 123456789;
      }
      # one entry for every shard; no wildcard or partial set
    ];
    enable = true; # defaults to false; true still requires explicit --apply
  }
];
```

Rules enforced by the typed options:

- `repository` must be `owner/name`; `revision` must be a full 40-character
  lowercase commit SHA, never a branch or tag.
- `destination` must be an absolute directory below
  `instaNix.llm.modelRoot` (default `/mnt/vault/lmstudio-models`), and it cannot
  be the root itself.
- Each file `path` is relative to the destination and must stay inside it.
  `sha256` is the expected hash of the complete file and `size` is its exact
  byte count.
- Model names, destinations, and file paths must be unique, and every model
  must list at least one file.
- Records default to `enable = false`. The downloader skips disabled records
  and never substitutes another quantization.

### Plan and apply

`llm-pull --plan` is read-only: it reports enabled models, missing files,
present files, required bytes, and free space. `--apply` is the explicit opt-in
that downloads and verifies files:

```bash
llm-pull --plan
llm-pull --plan --model example-model
llm-pull --apply --model example-model
sudo llm-pull --apply                  # only if the Vault paths need root
```

The manifest path is `/etc/insta-nix/llm/models.json` by default; override it
with `--manifest PATH`. `--apply` requires the Vault to be mounted at the
expected device path, verifies that the destination filesystem is really the
Vault (including symlink and path aliases), and refuses to run when free space
is insufficient.

Downloads go to `<file>.<revision>.part` with `curl -C -`, so an interrupted
run resumes. A file is published only after its size and SHA-256 match the
manifest. The downloader never overwrites a mismatched existing file, never
removes unmanaged models, and makes a second apply a no-op when everything
matches. Exit codes are 0 success, 1 metadata/network/checksum failure,
2 usage/manifest error, 3 Vault blocked, 4 insufficient space, and 5 existing
file mismatch.

The legacy repository mode remains available for experiments:

```bash
llm-pull unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF
llm-pull bartowski/<Model>-GGUF Q4_K_M
```

Legacy mode keeps its own SHA-256 verification and is not a path for adding
approved models; use the manifest for anything that must survive a rebuild.

## Workflow

### 1. Find a model

```bash
llmfit                    # TUI
llmfit --cli fit -n 10    # CLI ranking
```

### 2. Download a model

Prefer Unsloth UD quantizations for better quality at the same bandwidth:

```bash
llm-pull unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF   # auto-selects UD-Q4_K_XL
llm-pull bartowski/<Model>-GGUF Q4_K_M               # explicit quantization
```

### 3. Check memory

```bash
llm-fit /mnt/vault/lmstudio-models/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF/*.gguf 32768
```

The result shows whether the model fits with an f16 KV cache; if not, it
suggests the lightest compression (`q8`, `q4`).

### 4. Inspect metadata

```bash
llm-list
llm-list --detail <file.gguf>
```

### 5. Call the API

The router runs continuously on port `8080`:

- Base URL: `http://127.0.0.1:8080/v1`
- API key: any value (the server does not check it)

```bash
curl http://127.0.0.1:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{"messages":[{"role":"user","content":"hello"}]}'
```

## Editor integration

| App | Setup |
|---|---|
| `pi` | Config in `~/.pi/agent/`; model `qwen3-coder-30b-a3b` |
| Zed | OpenAI provider + ACP in `~/.config/zed/settings.json` |
| VS Code | Continue/Cline/Roo pointing at `http://127.0.0.1:8080/v1` |

Run the agent in a project:

```bash
cd <project>
pi --model qwen3-coder-30b-a3b
pi -p --model qwen3-coder-30b-a3b "your request"
```

## Maximum speed

1. Use the `performance` profile: `native-power-profile performance` or the
   Waybar button.
2. Plug in AC power.
3. Do not tune GTT manually; the kernel already reserves 22 GiB.

## Model selection for the integrated GPU

Decode speed is limited by LPDDR5 bandwidth (~102 GB/s):

```text
decode (t/s) ≈ memory bandwidth / model size
```

- Prefer MoE models with few active parameters. `Qwen3-Coder-30B-A3B` reaches
  ~29 t/s at 32k context, about 3x faster than a dense 14B with similar
  knowledge.
- Prefer Unsloth UD quantization: close to BF16 at roughly Q4_K_M size.
- 4–8B or small MoE: ~15–33 t/s, good for daily use.
- Dense 14B: ~9–10 t/s.
- Dense 27–32B: very slow; batch work only.

## Policy

- Do not use Ollama; all clients go through the `llama-server` router.
- Do not train/fine-tune on this machine: iGPU often hits MES hangs with
  ROCm PyTorch. Train in the cloud, then export GGUF for local inference.

## Quick checks

```bash
command -v llmfit llm-pull llm-list llm-fit llama-server pi
llm-list
curl http://127.0.0.1:8080/v1/models
```
