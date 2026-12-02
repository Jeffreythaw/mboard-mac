# HostProbe (Week-1 AI Rewrite spike)

Temporary IMK capability probe for the AI Rewrite host matrix. **Not** the rewrite feature.

## Usage

1. Build/install MBoard (`./install.sh`).
2. Select MBoard as input source.
3. Focus a text field in the host app.
4. Paste a known draft (probe uses marker `⟦MBPROBE⟧` for safe replace tests).
5. Select the marker text.
6. Press **⌃⌥P** (Control-Option-P).
7. Read `~/Library/Logs/MBoard/host-probe.jsonl`.

Replace runs only when `attributedSubstring(selectedRange)` **exactly** equals the marker — no blind destructive writes.

**Privacy:** JSONL previews are logged only for that exact marker selection. Neighbor/caret host reads are skipped otherwise; non-marker selections log `[redacted]` (lengths/ranges/flags only).

## Matrix deliverable

Project doc: `ai-rewrite-host-matrix.md` (Cursor Project store / docs).
