#!/usr/bin/env bash
set -euo pipefail
export JENBACH_HEIGHT=0

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0

assert_eq() {
  local desc="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: $desc" >&2
    echo "  expected: [$expected]" >&2
    echo "  actual:   [$actual]" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_contains() {
  local desc="$1" needle="$2" haystack="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: $desc (missing '$needle')" >&2
    echo "  actual: [$haystack]" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_not_contains() {
  local desc="$1" needle="$2" haystack="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: $desc (unexpected '$needle')" >&2
    echo "  actual: [$haystack]" >&2
    FAIL=$((FAIL + 1))
  fi
}

write_fixture_prices() {
  local dest="$1"
  cat << 'JSON' > "$dest"
{
  "updated_at": "2026-11-17",
  "models": {
    "flash":    { "in": 0.75, "cached": 0.1875, "out": 3.75,  "note": "Promo until 2026-12-31" },
    "hydrogen": { "in": 1.50, "cached": 0.375,  "out": 7.50,  "note": "Standard rate" },
    "argon":    { "in": 2.00, "cached": 0.50,   "out": 10.00, "note": "Promo until 2026-11-30" },
    "carbon":   { "in": 2.00, "cached": 0.50,   "out": 10.00, "note": "Promo until 2026-11-30" },
    "sonnet":   { "in": 3.00, "cached": 0.30,   "out": 15.00, "note": "Claude Sonnet 5.5" },
    "opus":     { "in": 5.00, "cached": 0.50,   "out": 25.00, "note": "Claude Opus 5.5" },
    "gpt-oss":  { "in": 0.50, "cached": 0.125,  "out": 2.00,  "note": "GPT-OSS 120B" },
    "default":  { "in": 2.00, "cached": 0.50,   "out": 10.00, "note": "Fallback rate" }
  }
}
JSON
}

# 1. Syntax checks
bash -n "$REPO_DIR/statusline.sh" "$REPO_DIR/report.sh" "$REPO_DIR/install.sh" "$REPO_DIR/uninstall.sh" "$REPO_DIR/lib/auto_update.sh" "$REPO_DIR/lib/app_update.sh" "$REPO_DIR/scripts/sync_prices.sh" "$REPO_DIR/tests/run.sh"
if command -v python3 >/dev/null 2>&1; then
  PYC_TMP=$(mktemp -d)
  PYTHONPYCACHEPREFIX="$PYC_TMP" python3 -m py_compile "$REPO_DIR/lib/subagent_sync.py"
  rm -rf "$PYC_TMP"
fi
jq empty "$REPO_DIR/prices.json" "$REPO_DIR/scripts/price_sources.json"
PASS=$((PASS + 1))

# 1b. Live prices.json & scripts/price_sources.json structural contract tests
assert_eq "live price_sources.json schema valid" "true" "$(jq -r '
  . as $root |
  (.upstream_url | type == "string" and length > 0) and
  (.default_from | type == "string" and length > 0) and
  (.models | type == "object" and length > 0) and
  ($root.models | has($root.default_from)) and
  ([.models[] | (.candidates | type == "array" and length > 0 and all(type == "string" and length > 0))] | all)
' "$REPO_DIR/scripts/price_sources.json")"

assert_eq "live prices.json schema and dynamic key contract valid" "true" "$(jq -r \
  --slurpfile src "$REPO_DIR/scripts/price_sources.json" '
  (.updated_at | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) and
  (.models | type == "object") and
  (.models | has("default")) and
  ((($src[0].models | keys) - (.models | keys)) | length == 0) and
  ([.models[] | (
    (.["in"] | type == "number") and .["in"] > 0 and .["in"] < 500 and
    (.cached | type == "number") and .cached >= 0 and .cached <= .["in"] and
    (.out | type == "number") and .out > 0 and .out < 1000 and
    ((has("note") | not) or (.note == null) or (.note | type == "string"))
  )] | all)
' "$REPO_DIR/prices.json")"

# 2. Unit tests for lib/common.jq
LIB_DIR="$REPO_DIR/lib"
assert_eq "repeat_str(0)" "" "$(jq -L "$LIB_DIR" -rn 'include "common"; repeat_str(" "; 0)')"
assert_eq "repeat_str(-2)" "" "$(jq -L "$LIB_DIR" -rn 'include "common"; repeat_str(" "; -2)')"
assert_eq "fmt_usd3(0)" '$0.000' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_usd3(0)')"
assert_eq "fmt_usd3(0.05)" '$0.050' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_usd3(0.05)')"
assert_eq "fmt_usd3(0.9999)" '$1.000' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_usd3(0.9999)')"
assert_eq "fmt_sub_cell(0)" '-' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_sub_cell(0)')"
assert_eq "fmt_sub_cell(0.0002)" '<$0.001' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_sub_cell(0.0002)')"
assert_eq "fmt_sub_cell(0.15)" '$0.150' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_sub_cell(0.15)')"
assert_eq "fmt_tok(999950)" '1M' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_tok(999950; true)')"
assert_eq "fmt_tok(500)" '500' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_tok(500; true)')"
assert_eq "fmt_tok(1500)" '1.5k' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_tok(1500; true)')"
assert_eq "fmt_tok(1500, false)" '1500' "$(jq -L "$LIB_DIR" -rn 'include "common"; fmt_tok(1500; false)')"
assert_eq "progress_bar(-10)" '------' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(-10; 6; true)')"
assert_eq "progress_bar(0, plain)" '------' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(0; 6; true)')"
assert_eq "progress_bar(0, modern)" '░░░░░░' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(0; 6; false)')"
assert_eq "progress_bar(null, plain)" '------' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(null; 6; true)')"
assert_eq "progress_bar(1, plain)" '#-----' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(1; 6; true)')"
assert_eq "progress_bar(1, modern)" '▓░░░░░' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(1; 6; false)')"
assert_eq "progress_bar(92, plain)" '#####-' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(92; 6; true)')"
assert_eq "progress_bar(92, modern)" '▓▓▓▓▓░' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(92; 6; false)')"
assert_eq "progress_bar(99.9, plain)" '#####-' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(99.9; 6; true)')"
assert_eq "progress_bar(99.99999999999999, plain)" '#####-' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(99.99999999999999; 6; true)')"
assert_eq "progress_bar(100, plain)" '######' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(100; 6; true)')"
assert_eq "progress_bar(100, modern)" '▓▓▓▓▓▓' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(100; 6; false)')"
assert_eq "progress_bar(150)" '######' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(150; 6; true)')"
assert_eq "progress_bar(width=0)" '' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(50; 0; true)')"
assert_eq "progress_bar(width=1, 0)" '-' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(0; 1; true)')"
assert_eq "progress_bar(width=1, 50)" '#' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(50; 1; true)')"
assert_eq "progress_bar(width=1, 50, modern)" '▓' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(50; 1; false)')"
assert_eq "progress_bar(width=1, 100)" '#' "$(jq -L "$LIB_DIR" -rn 'include "common"; progress_bar(100; 1; true)')"
assert_eq "pad_cell(l)" 'hi   ' "$(jq -L "$LIB_DIR" -rn 'include "common"; pad_cell("hi"; 5; "l")')"
assert_eq "pad_cell(r)" '   hi' "$(jq -L "$LIB_DIR" -rn 'include "common"; pad_cell("hi"; 5; "r")')"
assert_eq "paint(off)" 'hi' "$(jq -L "$LIB_DIR" -rn 'include "common"; paint("hi"; "red"; false)')"
assert_eq "paint(empty)" '' "$(jq -L "$LIB_DIR" -rn 'include "common"; paint(""; "red"; true)')"
assert_eq "hit_color(85)" 'bold_green' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(85)')"
assert_eq "hit_color(80)" 'bold_green' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(80)')"
assert_eq "hit_color(79)" 'green' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(79)')"
assert_eq "hit_color(60)" 'green' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(60)')"
assert_eq "hit_color(50)" 'green' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(50)')"
assert_eq "hit_color(49)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(49)')"
assert_eq "hit_color(30)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(30)')"
assert_eq "hit_color(null)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color(null)')"
assert_eq "hit_color(string)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; hit_color("bad")')"
assert_eq "think_color(High)" 'bold' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("High")')"
assert_eq "think_color(high)" 'bold' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("high")')"
assert_eq "think_color(XHigh)" 'bold' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("XHigh")')"
assert_eq "think_color(xhigh)" 'bold' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("xhigh")')"
assert_eq "think_color(Medium)" '' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("Medium")')"
assert_eq "think_color(Low)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("Low")')"
assert_eq "think_color(Minimal)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color("Minimal")')"
assert_eq "think_color(null)" 'dim' "$(jq -L "$LIB_DIR" -rn 'include "common"; think_color(null)')"
assert_eq "short_model modern" '123456789012345…' "$(jq -L "$LIB_DIR" -rn 'include "common"; short_model("Gemini 12345678901234567890"; false)')"
assert_eq "short_model plain" '1234567890123...' "$(jq -L "$LIB_DIR" -rn 'include "common"; short_model("Gemini 12345678901234567890"; true)')"
assert_eq "model_quota_bucket argon" "gemini-argon-wtu-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket("Gemini 3.8 Argon")')"
assert_eq "model_quota_bucket carbon" "gemini-argon-wtu-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket("Carbon Pro")')"
assert_eq "model_quota_bucket flash" "gemini-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket("Gemini 3.8 Flash")')"
assert_eq "model_quota_bucket hydrogen" "gemini-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket("Hydrogen")')"
assert_eq "model_quota_bucket neon" "gemini-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket("Neon")')"
assert_eq "model_quota_bucket 3p" "3p-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket("Claude Sonnet 4.5")')"
assert_eq "model_quota_bucket null" "3p-weekly" "$(jq -L "$LIB_DIR" -rn 'include "common"; model_quota_bucket(null)')"

assert_eq "normalize_default_view week" "week" "$(jq -L "$LIB_DIR" -rn 'include "common"; normalize_default_view("week")')"
assert_eq "normalize_default_view today" "today" "$(jq -L "$LIB_DIR" -rn 'include "common"; normalize_default_view("today")')"
assert_eq "normalize_default_view month" "month" "$(jq -L "$LIB_DIR" -rn 'include "common"; normalize_default_view("month")')"
assert_eq "normalize_default_view all" "all" "$(jq -L "$LIB_DIR" -rn 'include "common"; normalize_default_view("all")')"
assert_eq "normalize_default_view cycle->week" "week" "$(jq -L "$LIB_DIR" -rn 'include "common"; normalize_default_view("cycle")')"
assert_eq "normalize_default_view null->week" "week" "$(jq -L "$LIB_DIR" -rn 'include "common"; normalize_default_view(null)')"

assert_eq "week_monday Mon" "2025-12-29" "$(jq -L "$LIB_DIR" -rn 'include "common"; week_monday("2025-12-29") | strftime("%Y-%m-%d")')"
assert_eq "week_monday Thu year boundary" "2025-12-29" "$(jq -L "$LIB_DIR" -rn 'include "common"; week_monday("2026-01-01") | strftime("%Y-%m-%d")')"
assert_eq "week_monday Sun" "2025-12-29" "$(jq -L "$LIB_DIR" -rn 'include "common"; week_monday("2026-01-04") | strftime("%Y-%m-%d")')"
assert_eq "week_monday leap day" "2024-02-26" "$(jq -L "$LIB_DIR" -rn 'include "common"; week_monday("2024-02-29") | strftime("%Y-%m-%d")')"
assert_eq "week_monday invalid 2026-02-30" "null" "$(jq -L "$LIB_DIR" -rn 'include "common"; week_monday("2026-02-30")')"
assert_eq "week_monday non-date N/A" "null" "$(jq -L "$LIB_DIR" -rn 'include "common"; week_monday("N/A")')"

assert_eq "month_offset_ym 0" "2026-01" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("2026-01-01"; 0)')"
assert_eq "month_offset_ym 1 rollover" "2025-12" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("2026-01-01"; 1)')"
assert_eq "month_offset_ym 12" "2025-01" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("2026-01-01"; 12)')"
assert_eq "month_offset_ym 13" "2024-12" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("2026-01-01"; 13)')"
assert_eq "month_offset_ym pre-0000" "null" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("0000-01-01"; 1)')"
assert_eq "month_offset_ym invalid date" "null" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("bad"; 0)')"
assert_eq "month_offset_ym negative offset" "null" "$(jq -L "$LIB_DIR" -rn 'include "common"; month_offset_ym("2026-01-01"; -1)')"

assert_eq "subagent_spinner(0, false)" "⣷" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(0; false)')"
assert_eq "subagent_spinner(1, false)" "⣯" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(1; false)')"
assert_eq "subagent_spinner(2, false)" "⣟" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(2; false)')"
assert_eq "subagent_spinner(3, false)" "⡿" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(3; false)')"
assert_eq "subagent_spinner(4, false)" "⢿" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(4; false)')"
assert_eq "subagent_spinner(5, false)" "⣻" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(5; false)')"
assert_eq "subagent_spinner(6, false)" "⣽" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(6; false)')"
assert_eq "subagent_spinner(7, false)" "⣾" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(7; false)')"
assert_eq "subagent_spinner(8, false)" "⣷" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(8; false)')"
assert_eq "subagent_spinner(3.9, false)" "⡿" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(3.9; false)')"
assert_eq "subagent_spinner(-1, false)" "⣯" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(-1; false)')"
assert_eq "subagent_spinner(null, false)" "⣷" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(null; false)')"
assert_eq "subagent_spinner(-1, true)" "/" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(-1; true)')"
assert_eq "subagent_spinner(null, true)" "|" "$(jq -L "$LIB_DIR" -rn 'include "common"; subagent_spinner(null; true)')"

# 3. Isolated HOME integration tests
TMP_HOME=$(mktemp -d)
trap 'rm -rf "$TMP_HOME"' EXIT
export HOME="$TMP_HOME"

"$REPO_DIR/install.sh" >/dev/null
JB_DIR="$HOME/.gemini/antigravity-cli/jenbach"
assert_eq "lib/common.jq installed" "true" "$([ -f "$JB_DIR/lib/common.jq" ] && echo true || echo false)"
assert_eq "lib/auto_update.sh installed" "true" "$([ -f "$JB_DIR/lib/auto_update.sh" ] && echo true || echo false)"
assert_eq "lib/app_update.sh installed" "true" "$([ -f "$JB_DIR/lib/app_update.sh" ] && echo true || echo false)"
assert_eq "lib/subagent_sync.py installed" "true" "$([ -x "$JB_DIR/lib/subagent_sync.py" ] && echo true || echo false)"
assert_eq "VERSION installed" "true" "$([ -f "$JB_DIR/VERSION" ] && echo true || echo false)"
assert_eq "config theme migrated" "modern" "$(jq -r '.theme' "$JB_DIR/report_config.json")"
assert_eq "config color migrated" "auto" "$(jq -r '.color' "$JB_DIR/report_config.json")"
assert_eq "config auto_update_prices migrated" "true" "$(jq -r '.auto_update_prices' "$JB_DIR/report_config.json")"
assert_eq "config check_app_updates migrated" "true" "$(jq -r '.check_app_updates' "$JB_DIR/report_config.json")"
assert_eq "config default_view migrated" "week" "$(jq -r '.default_view' "$JB_DIR/report_config.json")"
assert_eq "config subagent_cost_mode migrated" "split" "$(jq -r '.subagent_cost_mode' "$JB_DIR/report_config.json")"
assert_eq "config statusline_subagent_detail migrated" "true" "$(jq -r '.statusline_subagent_detail' "$JB_DIR/report_config.json")"
assert_eq "config show_cost migrated" "true" "$(jq -r '.show_cost' "$JB_DIR/report_config.json")"

# Pre-seed .prices_next_check and .app_update_next_check so baseline tests stay offline before dedicated auto-update suites
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$JB_DIR/.prices_next_check"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$JB_DIR/.app_update_next_check"

# Statusline responsive width tests
PAYLOAD_BASE='{"session_id":"s1","model":{"display_name":"Gemini 3.8 Flash"},"context_window":{"total_input_tokens":12400,"total_output_tokens":1800,"used_percentage":14,"current_usage":{"input_tokens":2400,"cache_read_input_tokens":10000}},"cost":{"total_usd":0.05,"subagent_usd":0.01},"quota":{"gemini-weekly":{"remaining_fraction":0.845}}}'

OUT_WIDE=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 120}' | "$JB_DIR/statusline.sh")
assert_contains "wide has bar" "▓" "$OUT_WIDE"
assert_contains "wide has sub" "(Sub: \$0.010)" "$OUT_WIDE"
assert_contains "modern wide has % cache" $'\x1b[1;32m(80% cache)\x1b[0m' "$OUT_WIDE"

OUT_DEF_W=$(printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh")
assert_contains "modern omitted terminal_width defaults to wide % cache" $'\x1b[1;32m(80% cache)\x1b[0m' "$OUT_DEF_W"

OUT_MOD_105=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 105}' | "$JB_DIR/statusline.sh")
assert_contains "modern width 105 has % cache" "(80% cache)" "$OUT_MOD_105"

OUT_MOD_104=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 104}' | "$JB_DIR/statusline.sh")
assert_contains "modern width 104 keeps compact cache pct" "(80%)" "$OUT_MOD_104"
assert_not_contains "modern width 104 omits % cache" "% cache" "$OUT_MOD_104"

OUT_MED=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 90}' | "$JB_DIR/statusline.sh")
assert_not_contains "medium has no bar" "▓" "$OUT_MED"
assert_contains "medium has down arrow" "↓" "$OUT_MED"
assert_contains "modern medium keeps compact cache pct" "(80%)" "$OUT_MED"
assert_not_contains "modern medium omits % cache" "% cache" "$OUT_MED"

OUT_NAR=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 60}' | "$JB_DIR/statusline.sh")
assert_contains "narrow has dot" "·" "$OUT_NAR"

OUT_MOD_ZERO=$(printf '%s' '{"session_id":"s_zero_mod","model":{"display_name":"Gemini 3.8 Flash"},"terminal_width":120,"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":10,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"quota":{"gemini-weekly":{"remaining_fraction":0.845}}}' | "$JB_DIR/statusline.sh")
assert_contains "modern wide 0% cache emits dim (0% cache)" $'\x1b[90m(0% cache)\x1b[0m' "$OUT_MOD_ZERO"
rm -f "$JB_DIR/usage_logs/s_zero_mod.json"

# NO_COLOR test
OUT_NOCOLOR=$(NO_COLOR=1 bash -c 'printf "%s" "$1" | "$2"' _ "$PAYLOAD_BASE" "$JB_DIR/statusline.sh")
assert_eq "NO_COLOR strips ESC" "0" "$(printf '%s' "$OUT_NOCOLOR" | grep -c $'\x1b' || true)"
assert_contains "NO_COLOR wide has % cache" "(80% cache)" "$OUT_NOCOLOR"

# Plain theme test (pure 7-bit ASCII, zero ESC)
"$JB_DIR/report.sh" set theme plain >/dev/null
OUT_PLAIN=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 120}' | "$JB_DIR/statusline.sh")
assert_eq "plain statusline zero ESC" "0" "$(printf '%s' "$OUT_PLAIN" | grep -c $'\x1b' || true)"
assert_eq "plain statusline pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$OUT_PLAIN") || true)"
assert_contains "plain wide has % cache" "(80% cache)" "$OUT_PLAIN"

OUT_PLAIN_105=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 105}' | "$JB_DIR/statusline.sh")
assert_contains "plain width 105 has % cache" "(80% cache)" "$OUT_PLAIN_105"
assert_eq "plain 105 zero ESC" "0" "$(printf '%s' "$OUT_PLAIN_105" | grep -c $'\x1b' || true)"
assert_eq "plain 105 pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$OUT_PLAIN_105") || true)"

OUT_PLAIN_104=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 104}' | "$JB_DIR/statusline.sh")
assert_contains "plain width 104 keeps compact cache pct" "(80%)" "$OUT_PLAIN_104"
assert_not_contains "plain width 104 omits % cache" "% cache" "$OUT_PLAIN_104"
assert_eq "plain 104 zero ESC" "0" "$(printf '%s' "$OUT_PLAIN_104" | grep -c $'\x1b' || true)"
assert_eq "plain 104 pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$OUT_PLAIN_104") || true)"

OUT_PLAIN_90=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 90}' | "$JB_DIR/statusline.sh")
assert_contains "plain medium keeps compact cache pct" "(80%)" "$OUT_PLAIN_90"
assert_not_contains "plain medium omits % cache" "% cache" "$OUT_PLAIN_90"
assert_eq "plain 90 zero ESC" "0" "$(printf '%s' "$OUT_PLAIN_90" | grep -c $'\x1b' || true)"
assert_eq "plain 90 pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$OUT_PLAIN_90") || true)"

OUT_PLAIN_ZERO=$(printf '%s' '{"session_id":"s_zero_plain","model":{"display_name":"Gemini 3.8 Flash"},"terminal_width":120,"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":10,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"quota":{"gemini-weekly":{"remaining_fraction":0.845}}}' | "$JB_DIR/statusline.sh")
assert_contains "plain wide 0% cache has (0% cache)" "(0% cache)" "$OUT_PLAIN_ZERO"
assert_eq "plain 0% zero ESC" "0" "$(printf '%s' "$OUT_PLAIN_ZERO" | grep -c $'\x1b' || true)"
assert_eq "plain 0% pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$OUT_PLAIN_ZERO") || true)"
rm -f "$JB_DIR/usage_logs/s_zero_plain.json"

# Report tests: set theme/color & invalid values
"$JB_DIR/report.sh" set theme compact >/dev/null
"$JB_DIR/report.sh" set color on >/dev/null
OUT_COMPACT_WIDE=$(printf '%s' "$PAYLOAD_BASE" | jq -c '. + {terminal_width: 120}' | "$JB_DIR/statusline.sh")
assert_contains "compact wide keeps compact cache pct" "(80%)" "$OUT_COMPACT_WIDE"
assert_not_contains "compact wide omits % cache" "% cache" "$OUT_COMPACT_WIDE"
if "$JB_DIR/report.sh" set theme bogus 2>/dev/null; then
  echo "FAIL: invalid theme should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
if "$JB_DIR/report.sh" set color bogus 2>/dev/null; then
  echo "FAIL: invalid color should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# Report KPI box alignment across themes
"$JB_DIR/report.sh" set theme modern >/dev/null
"$JB_DIR/report.sh" set color on >/dev/null
REP_MODERN=$("$JB_DIR/report.sh")
assert_contains "report modern has KPI box" "╭─ Jenbach Usage" "$REP_MODERN"
assert_contains "report modern has Subagent split" "Sub: \$0.010)" "$(printf '%s\n' "$REP_MODERN" | sed $'s/\x1b\\[[0-9;]*m//g')"
# Verify all box lines (╭, │, ╰) have identical visible width
BOX_WIDTHS=$(printf '%s\n' "$REP_MODERN" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^[╭│╰]' | awk '{print length($0)}' | sort -u | wc -l)
assert_eq "modern KPI box consistent width" "1" "$BOX_WIDTHS"

"$JB_DIR/report.sh" set theme plain >/dev/null
REP_PLAIN=$("$JB_DIR/report.sh")
assert_eq "plain report zero ESC" "0" "$(printf '%s' "$REP_PLAIN" | grep -c $'\x1b' || true)"
assert_eq "plain report pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_PLAIN") || true)"

# Prices test (against live $REPO_DIR/prices.json installed by install.sh)
LIVE_PRICES_UPD=$(jq -r '.updated_at' "$REPO_DIR/prices.json")
PRICES_OUT=$("$JB_DIR/report.sh" prices)
assert_contains "prices has Model Key" "Model Key" "$PRICES_OUT"
assert_contains "live report.sh prices renders live updated_at" "(Updated: $LIVE_PRICES_UPD)" "$PRICES_OUT"

# install.sh newer-prices.json preservation test (isolated sub-HOME)
INST_PRICE_HOME="$TMP_HOME/install_prices_test"
INST_PRICE_JB="$INST_PRICE_HOME/.gemini/antigravity-cli/jenbach"
mkdir -p "$INST_PRICE_JB"
LIVE_REPO_UPD=$(jq -r '.updated_at' "$REPO_DIR/prices.json")

# Case 1: Newer local prices.json (2099-01-01) must be preserved
cat << 'JSON' > "$INST_PRICE_JB/prices.json"
{"updated_at":"2099-01-01","models":{"default":{"in":99,"cached":1,"out":199,"note":"Sentinel"}}}
JSON
HOME="$INST_PRICE_HOME" JENBACH_USR_LOCAL_BIN="$INST_PRICE_HOME/no_usr" JENBACH_BREW_BIN="$INST_PRICE_HOME/no_brew" "$REPO_DIR/install.sh" >/dev/null
assert_eq "install.sh preserves newer local prices.json date" "2099-01-01" "$(jq -r '.updated_at' "$INST_PRICE_JB/prices.json")"
assert_eq "install.sh preserves newer local prices.json rate" "true" "$(jq -r '.models.default.in == 99' "$INST_PRICE_JB/prices.json")"

# Case 2: Older local prices.json (2000-01-01) must be upgraded from repo
cat << 'JSON' > "$INST_PRICE_JB/prices.json"
{"updated_at":"2000-01-01","models":{"default":{"in":99,"cached":1,"out":199,"note":"Stale"}}}
JSON
HOME="$INST_PRICE_HOME" JENBACH_USR_LOCAL_BIN="$INST_PRICE_HOME/no_usr" JENBACH_BREW_BIN="$INST_PRICE_HOME/no_brew" "$REPO_DIR/install.sh" >/dev/null
assert_eq "install.sh upgrades older local prices.json date" "$LIVE_REPO_UPD" "$(jq -r '.updated_at' "$INST_PRICE_JB/prices.json")"
assert_eq "install.sh upgrades older local prices.json content" "true" "$(jq -r --slurpfile repo "$REPO_DIR/prices.json" '.models == $repo[0].models' "$INST_PRICE_JB/prices.json")"
rm -rf "$INST_PRICE_HOME"

# Additional statusline & report edge-case tests
OUT_EMPTY=$(printf '' | "$JB_DIR/statusline.sh")
assert_eq "empty stdin fallback" "Statusline ready..." "$OUT_EMPTY"

OUT_STR_MODEL=$(printf '%s' '{"session_id":"s_str","model":"gemini-3.8-flash","context_window":{"total_input_tokens":100,"total_output_tokens":50,"used_percentage":5}}' | "$JB_DIR/statusline.sh")
assert_contains "string model handled" "gemini-3.8-flash" "$OUT_STR_MODEL"
assert_contains "null quota N/A" "N/A" "$OUT_STR_MODEL"

# Turn idempotency
printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh" >/dev/null
COST_1=$(jq -r '.cost_usd' "$JB_DIR/usage_logs/s1.json")
printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh" >/dev/null
COST_2=$(jq -r '.cost_usd' "$JB_DIR/usage_logs/s1.json")
assert_eq "turn idempotency" "$COST_1" "$COST_2"

# Report CLI validation & reset
for bad_cmd in "unknown-cmd" "set limit abc" "set limit 0" "set chain bogus"; do
  if $JB_DIR/report.sh $bad_cmd >/dev/null 2>&1; then
    echo "FAIL: '$bad_cmd' should exit 1" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done

"$JB_DIR/report.sh" set short off >/dev/null
"$JB_DIR/report.sh" set status-short off >/dev/null
"$JB_DIR/report.sh" set limit 10 >/dev/null
"$JB_DIR/report.sh" set chain off >/dev/null
"$JB_DIR/report.sh" reset >/dev/null
EMPTY_REP=$("$JB_DIR/report.sh")
assert_contains "empty logs message" "No recorded sessions found" "$EMPTY_REP"

# 4. Offline sync_prices.sh tests
SYNC_TMP="$TMP_HOME/sync_test"
mkdir -p "$SYNC_TMP"
write_fixture_prices "$SYNC_TMP/prices.json"

cat << 'JSON' > "$SYNC_TMP/upstream.json"
{
  "gemini/gemini-3.8-flash": {
    "input_cost_per_token": 0.0000003,
    "output_cost_per_token": 0.0000025,
    "cache_read_input_token_cost": 0.000000075
  },
  "gemini/gemini-4-hydrogen": {
    "input_cost_per_token": 0.0000015,
    "output_cost_per_token": 0.0000075
  },
  "gemini/gemini-4-argon": {
    "input_cost_per_token": 0.000002,
    "output_cost_per_token": 0.00001
  },
  "gemini/gemini-4-carbon": {
    "input_cost_per_token": 0.00000125,
    "output_cost_per_token": 0.00001
  },
  "gemini/gemini-4-neon": {
    "input_cost_per_token": 0.000003,
    "output_cost_per_token": 0.000015,
    "cache_read_input_token_cost": 0.00000015
  },
  "claude-sonnet-5-5": {
    "input_cost_per_token": 0.000002,
    "output_cost_per_token": 0.00001,
    "cache_read_input_token_cost": 0.0000001
  },
  "claude-opus-5-5": {
    "input_cost_per_token": 0.000004,
    "output_cost_per_token": 0.00002,
    "cache_read_input_token_cost": 0.0000002
  }
}
JSON

SYNC_DIFF=$(bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream.json" "$SYNC_TMP/prices.json" 2>/dev/null)
assert_contains "sync_prices outputs diff table" "| Model | Change |" "$SYNC_DIFF"
assert_eq "sync_prices flash in" "0.3" "$(jq -r '.models.flash.in' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices flash cached" "0.075" "$(jq -r '.models.flash.cached' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices flash out" "2.5" "$(jq -r '.models.flash.out' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices hydrogen cached preserved on unchanged in" "0.375" "$(jq -r '.models.hydrogen.cached' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices argon note preserved on unchanged rates" "Promo until 2026-11-30" "$(jq -r '.models.argon.note' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices carbon in" "1.25" "$(jq -r '.models.carbon.in' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices carbon cached recomputed on changed in" "0.3125" "$(jq -r '.models.carbon.cached' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices neon added" "3" "$(jq -r '.models.neon.in' "$SYNC_TMP/prices.json")"
assert_eq "sync_prices gpt-oss fallback preserved" "true" "$(jq -r '.models["gpt-oss"].in == 0.5' "$SYNC_TMP/prices.json")"

# Idempotent second run should not bump updated_at or emit diff
jq '.updated_at = "2020-01-01"' "$SYNC_TMP/prices.json" > "$SYNC_TMP/prices.json.tmp" && mv "$SYNC_TMP/prices.json.tmp" "$SYNC_TMP/prices.json"
SYNC_IDEMP=$(bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream.json" "$SYNC_TMP/prices.json" 2>/dev/null)
assert_eq "sync_prices idempotent empty diff" "" "$SYNC_IDEMP"
assert_eq "sync_prices idempotent keeps updated_at" "2020-01-01" "$(jq -r '.updated_at' "$SYNC_TMP/prices.json")"

# Out-of-range rate rejection (in: 9999)
cat << 'JSON' > "$SYNC_TMP/upstream_bad.json"
{
  "gemini/gemini-3.8-flash": {
    "input_cost_per_token": 0.009999,
    "output_cost_per_token": 0.0000025
  }
}
JSON
if bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_bad.json" "$SYNC_TMP/prices.json" >/dev/null 2>&1; then
  echo "FAIL: sync_prices should reject out-of-range rate" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# Unreadable fixture and non-object upstream payload should exit 1
if bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/nonexistent.json" "$SYNC_TMP/prices.json" >/dev/null 2>&1; then
  echo "FAIL: sync_prices should reject missing fixture" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
printf '[]\n' > "$SYNC_TMP/not_obj.json"
if bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/not_obj.json" "$SYNC_TMP/prices.json" >/dev/null 2>&1; then
  echo "FAIL: sync_prices should reject non-object JSON" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# Fresh generation without existing prices.json + SYNC_SUMMARY_FILE + cached fallback (in*0.25)
rm -f "$SYNC_TMP/fresh_prices.json" "$SYNC_TMP/summary.md"
SYNC_SUMMARY_FILE="$SYNC_TMP/summary.md" bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream.json" "$SYNC_TMP/fresh_prices.json" >/dev/null 2>&1
assert_eq "sync_prices fresh generation creates file" "true" "$([ -s "$SYNC_TMP/fresh_prices.json" ] && echo true || echo false)"
assert_eq "sync_prices fresh carbon cached fallback 0.25x" "0.3125" "$(jq -r '.models.carbon.cached' "$SYNC_TMP/fresh_prices.json")"
assert_contains "sync_prices writes SYNC_SUMMARY_FILE" "| Model | Change |" "$(cat "$SYNC_TMP/summary.md")"

# Stale cached rate > new dropped in rate should fall back to 0.25x instead of failing guard
cat << 'JSON' > "$SYNC_TMP/upstream_drop.json"
{
  "gemini/gemini-4-argon": {
    "input_cost_per_token": 0.0000002,
    "output_cost_per_token": 0.000001
  }
}
JSON
bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_drop.json" "$SYNC_TMP/fresh_prices.json" >/dev/null 2>&1
assert_eq "sync_prices dropped in falls back cached to 0.25x" "0.05" "$(jq -r '.models.argon.cached' "$SYNC_TMP/fresh_prices.json")"

# Stale cached rate <= new dropped in rate (when in changed) and negative cache_read_input_token_cost
write_fixture_prices "$SYNC_TMP/stale_prices.json"
cat << 'JSON' > "$SYNC_TMP/upstream_stale_cached.json"
{
  "together_ai/openai/gpt-oss-120b": {
    "input_cost_per_token": 0.00000015,
    "output_cost_per_token": 0.0000006
  },
  "claude-opus-5-5": {
    "input_cost_per_token": 0.000005,
    "output_cost_per_token": 0.000025,
    "cache_read_input_token_cost": -0.000001
  },
  "gemini/gemini-3.8-flash": {
    "input_cost_per_token": 0.00000075,
    "output_cost_per_token": 0.00000375,
    "cache_read_input_token_cost": -0.000001
  },
  "claude-sonnet-5-5": {
    "input_cost_per_token": 0.000003,
    "output_cost_per_token": 0.000015
  },
  "gemini/gemini-4-neon": {
    "input_cost_per_token": 0.000003,
    "output_cost_per_token": 0.000015,
    "cache_read_input_token_cost": 0
  }
}
JSON
bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_stale_cached.json" "$SYNC_TMP/stale_prices.json" >/dev/null 2>&1
assert_eq "sync_prices stale cached <= new_in recomputes 0.25x on in change" "0.0375" "$(jq -r '.models["gpt-oss"].cached' "$SYNC_TMP/stale_prices.json")"
assert_eq "sync_prices negative cache_read_input_token_cost falls back cleanly" "0.1875" "$(jq -r '.models.flash.cached' "$SYNC_TMP/stale_prices.json")"
assert_eq "sync_prices negative cache_read_input_token_cost preserves non-0.25x prev.cached" "true" "$(jq -r '.models.opus.cached == 0.5' "$SYNC_TMP/stale_prices.json")"
assert_eq "sync_prices unchanged in preserves non-0.25x prev.cached" "true" "$(jq -r '.models.sonnet.cached == 0.3' "$SYNC_TMP/stale_prices.json")"
assert_eq "sync_prices zero cache_read_input_token_cost accepted" "0" "$(jq -r '.models.neon.cached' "$SYNC_TMP/stale_prices.json")"

# Guard rejects cache_read_input_token_cost > input_cost_per_token
cat << 'JSON' > "$SYNC_TMP/upstream_bad_cached.json"
{
  "gemini/gemini-3.8-flash": {
    "input_cost_per_token": 0.000001,
    "output_cost_per_token": 0.000002,
    "cache_read_input_token_cost": 0.000002
  }
}
JSON
if bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_bad_cached.json" "$SYNC_TMP/stale_prices.json" >/dev/null 2>&1; then
  echo "FAIL: sync_prices should reject cached > in" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# Non-object previous model entry in target prices.json should not crash jq
write_fixture_prices "$SYNC_TMP/base_fixture.json"
jq '.models.flash = "corrupt"' "$SYNC_TMP/base_fixture.json" > "$SYNC_TMP/corrupt_prices.json"
bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_stale_cached.json" "$SYNC_TMP/corrupt_prices.json" >/dev/null 2>&1
assert_eq "sync_prices recovers from non-object prev entry" "0.1875" "$(jq -r '.models.flash.cached' "$SYNC_TMP/corrupt_prices.json")"

# Missing default_from (argon) falls back to valid $om.default, and rejects non-object $om.default
jq 'del(.models.argon)' "$SYNC_TMP/base_fixture.json" > "$SYNC_TMP/no_argon_prices.json"
bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_stale_cached.json" "$SYNC_TMP/no_argon_prices.json" >/dev/null 2>&1
assert_eq "sync_prices preserves object om.default when default_from missing" "true" "$(jq -r '.models.default.in == 2' "$SYNC_TMP/no_argon_prices.json")"
jq '.models.default = "corrupt"' "$SYNC_TMP/no_argon_prices.json" > "$SYNC_TMP/corrupt_default_prices.json"
if bash "$REPO_DIR/scripts/sync_prices.sh" "$SYNC_TMP/upstream_stale_cached.json" "$SYNC_TMP/corrupt_default_prices.json" >/dev/null 2>&1; then
  echo "FAIL: sync_prices should reject missing default when om.default is non-object" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# 5. Offline auto_update.sh tests with mock curl shim
"$REPO_DIR/install.sh" >/dev/null
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$JB_DIR/.app_update_next_check"
MOCK_BIN="$TMP_HOME/mock_bin"
MOCK_STATE="$TMP_HOME/mock_state"
mkdir -p "$MOCK_BIN" "$MOCK_STATE"

cat << 'SH' > "$MOCK_BIN/curl"
#!/usr/bin/env bash
set -euo pipefail
STATE_DIR="${JENBACH_MOCK_STATE:?}"
echo "$@" >> "$STATE_DIR/calls.log"
MODE=$(cat "$STATE_DIR/mode" 2>/dev/null || echo "200")
DELAY=$(cat "$STATE_DIR/delay" 2>/dev/null || echo "0")
if [ "$DELAY" != "0" ]; then
  sleep "$DELAY"
fi

HDR_FILE=""
OUT_FILE=""
WRITE_FMT=""
while [ $# -gt 0 ]; do
  case "$1" in
    -D) HDR_FILE="$2"; shift 2 ;;
    -o) OUT_FILE="$2"; shift 2 ;;
    -w) WRITE_FMT="$2"; shift 2 ;;
    -H|-m|--max-time) shift 2 ;;
    *) shift ;;
  esac
done

if [ "$MODE" = "304" ]; then
  [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 304 Not Modified\r\n\r\n' > "$HDR_FILE"
  [ -n "$OUT_FILE" ] && : > "$OUT_FILE"
  [ "$WRITE_FMT" = "%{http_code}" ] && printf '304'
  exit 0
elif [ "$MODE" = "bad_json" ]; then
  [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 200 OK\r\nETag: "bad1"\r\n\r\n' > "$HDR_FILE"
  [ -n "$OUT_FILE" ] && printf '{"updated_at":"2026-11-21","models":{"default":{"in":9999,"cached":0,"out":10}}}\n' > "$OUT_FILE"
  [ "$WRITE_FMT" = "%{http_code}" ] && printf '200'
  exit 0
elif [ "$MODE" = "000" ]; then
  [ -n "$HDR_FILE" ] && : > "$HDR_FILE"
  [ -n "$OUT_FILE" ] && : > "$OUT_FILE"
  [ "$WRITE_FMT" = "%{http_code}" ] && printf '000'
  exit 7
elif [ "$MODE" = "empty_200" ]; then
  [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 200 OK\r\n\r\n' > "$HDR_FILE"
  [ -n "$OUT_FILE" ] && : > "$OUT_FILE"
  [ "$WRITE_FMT" = "%{http_code}" ] && printf '200'
  exit 0
elif [ "$MODE" = "500" ]; then
  [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 500 Internal Server Error\r\n\r\n' > "$HDR_FILE"
  [ -n "$OUT_FILE" ] && printf 'error\n' > "$OUT_FILE"
  [ "$WRITE_FMT" = "%{http_code}" ] && printf '500'
  exit 0
else
  [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 200 OK\r\nETag: "v2-etag"\r\n\r\n' > "$HDR_FILE"
  [ -n "$OUT_FILE" ] && cat "$STATE_DIR/body.json" > "$OUT_FILE"
  [ "$WRITE_FMT" = "%{http_code}" ] && printf '200'
  exit 0
fi
SH
# Use bash wrapper since chmod +x may not be needed if invoked directly, wait: PATH lookup needs +x!
# Let's check if chmod +x works inside the test script itself (tests/run.sh runs in bash)
chmod +x "$MOCK_BIN/curl"

export JENBACH_MOCK_STATE="$MOCK_STATE"
export PATH="$MOCK_BIN:$PATH"

cat << 'JSON' > "$MOCK_STATE/body.json"
{
  "updated_at": "2099-01-01",
  "models": {
    "flash": { "in": 0.42, "cached": 0.1, "out": 2.1, "note": "Mock Flash" },
    "default": { "in": 2.0, "cached": 0.5, "out": 10.0, "note": "Fallback rate" }
  }
}
JSON

wait_for_bg() {
  local tries=0
  while [ -d "$JB_DIR/.prices_update.lock" ] && [ "$tries" -lt 40 ]; do
    sleep 0.1
    tries=$((tries + 1))
  done
}

# 5a. HTTP 200 + ETag -> updates prices.json, writes .prices.etag and .prices_next_check
rm -f "$JB_DIR/.prices_next_check" "$JB_DIR/.prices.etag" "$MOCK_STATE/calls.log"
echo "200" > "$MOCK_STATE/mode"
NOW_200=$(date +%s)
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_eq "auto_update 200 updated prices.json" "2099-01-01" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
assert_eq "auto_update 200 wrote .prices.etag" '"v2-etag"' "$(cat "$JB_DIR/.prices.etag")"
assert_eq "auto_update 200 wrote .prices_next_check" "true" "$([ -s "$JB_DIR/.prices_next_check" ] && echo true || echo false)"
NEXT_200=$(cat "$JB_DIR/.prices_next_check")
assert_eq "auto_update 200 promoted TTL to ~24h" "true" "$([ "$NEXT_200" -ge $((NOW_200 + 86340)) ] && [ "$NEXT_200" -le $((NOW_200 + 86460)) ] && echo true || echo false)"

# 5b. TTL fast path -> subsequent statusline.sh and report.sh do not invoke mock curl
CALLS_BEFORE=$(wc -l < "$MOCK_STATE/calls.log")
printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh" >/dev/null
"$JB_DIR/report.sh" --help >/dev/null
"$JB_DIR/report.sh" config >/dev/null
CALLS_AFTER=$(wc -l < "$MOCK_STATE/calls.log")
assert_eq "TTL fast path 0 curl calls" "$CALLS_BEFORE" "$CALLS_AFTER"

# 5c. HTTP 304 -> sends If-None-Match and leaves prices.json untouched, promotes TTL
rm -f "$JB_DIR/.prices_next_check"
echo "304" > "$MOCK_STATE/mode"
NOW_304=$(date +%s)
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_contains "HTTP 304 sent If-None-Match" "If-None-Match: \"v2-etag\"" "$(tail -n 1 "$MOCK_STATE/calls.log")"
assert_eq "HTTP 304 preserved prices.json" "2099-01-01" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
NEXT_304=$(cat "$JB_DIR/.prices_next_check")
assert_eq "HTTP 304 promoted TTL to ~24h" "true" "$([ "$NEXT_304" -ge $((NOW_304 + 86340)) ] && [ "$NEXT_304" -le $((NOW_304 + 86460)) ] && echo true || echo false)"

# 5d. HTTP 200 with out-of-range JSON -> rejected cleanly, keeps 15m backoff
rm -f "$JB_DIR/.prices_next_check"
echo "bad_json" > "$MOCK_STATE/mode"
NOW_BAD=$(date +%s)
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_eq "bad_json rejected, prices.json preserved" "2099-01-01" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
NEXT_BAD=$(cat "$JB_DIR/.prices_next_check")
assert_eq "bad_json kept 15m backoff" "true" "$([ "$NEXT_BAD" -ge $((NOW_BAD + 840)) ] && [ "$NEXT_BAD" -le $((NOW_BAD + 960)) ] && echo true || echo false)"

# 5e. set auto-update off -> mock curl never invoked
"$JB_DIR/report.sh" set auto-update off >/dev/null
rm -f "$JB_DIR/.prices_next_check"
CALLS_BEFORE=$(wc -l < "$MOCK_STATE/calls.log")
echo "200" > "$MOCK_STATE/mode"
printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh" >/dev/null
"$JB_DIR/report.sh" prices >/dev/null
CALLS_AFTER=$(wc -l < "$MOCK_STATE/calls.log")
assert_eq "auto-update off skips curl" "$CALLS_BEFORE" "$CALLS_AFTER"

# 5f. set check-interval validation & .prices_next_check clearing
for bad_iv in 0 721 abc; do
  if "$JB_DIR/report.sh" set check-interval "$bad_iv" >/dev/null 2>&1; then
    echo "FAIL: set check-interval $bad_iv should exit 1" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done
"$JB_DIR/report.sh" set check-interval 12 >/dev/null
assert_eq "set check-interval 12 persisted" "12" "$(jq -r '.price_check_interval_hours' "$JB_DIR/report_config.json")"
assert_eq "set check-interval clears .prices_next_check" "false" "$([ -f "$JB_DIR/.prices_next_check" ] && echo true || echo false)"
"$JB_DIR/report.sh" set auto-update on >/dev/null

# 5g. Stale lock recovery (ts = now - 300)
rm -f "$JB_DIR/.prices_next_check"
mkdir -p "$JB_DIR/.prices_update.lock"
printf '%s\n' "$(( $(date +%s) - 300 ))" > "$JB_DIR/.prices_update.lock/ts"
cat << 'JSON' > "$MOCK_STATE/body.json"
{
  "updated_at": "2099-02-02",
  "models": {
    "flash": { "in": 0.45, "cached": 0.1, "out": 2.2, "note": "Recovered" },
    "default": { "in": 2.0, "cached": 0.5, "out": 10.0, "note": "Fallback rate" }
  }
}
JSON
echo "200" > "$MOCK_STATE/mode"
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_eq "stale lock recovered and updated" "2099-02-02" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"

# 5h. Pipe EOF test (statusline.sh | cat must not block on 2s sleeping mock curl)
rm -f "$JB_DIR/.prices_next_check"
echo "200" > "$MOCK_STATE/mode"
echo "2" > "$MOCK_STATE/delay"
cat << 'JSON' > "$MOCK_STATE/body.json"
{
  "updated_at": "2099-03-03",
  "models": {
    "flash": { "in": 0.48, "cached": 0.1, "out": 2.3, "note": "Pipe EOF" },
    "default": { "in": 2.0, "cached": 0.5, "out": 10.0, "note": "Fallback rate" }
  }
}
JSON
SECONDS=0
OUT_PIPE=$(printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh" | cat)
PIPE_ELAPSED=$SECONDS
assert_contains "pipe EOF statusline returned output" "Flash" "$OUT_PIPE"
assert_eq "pipe EOF completed in <= 1s" "true" "$([ "$PIPE_ELAPSED" -le 1 ] && echo true || echo false)"
wait_for_bg
assert_eq "pipe EOF background curl completed" "2099-03-03" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
echo "0" > "$MOCK_STATE/delay"

# 5i. HTTP 500 leaves prices.json and .prices.etag untouched and keeps 15m backoff
rm -f "$JB_DIR/.prices_next_check"
echo "500" > "$MOCK_STATE/mode"
NOW_500=$(date +%s)
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_eq "HTTP 500 preserves prices.json" "2099-03-03" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
assert_eq "HTTP 500 preserves .prices.etag" '"v2-etag"' "$(cat "$JB_DIR/.prices.etag")"
NEXT_500=$(cat "$JB_DIR/.prices_next_check")
assert_eq "HTTP 500 kept 15m backoff" "true" "$([ "$NEXT_500" -ge $((NOW_500 + 840)) ] && [ "$NEXT_500" -le $((NOW_500 + 960)) ] && echo true || echo false)"

# 5i2. HTTP 000 (offline/sandbox curl exit 7) keeps 15m backoff
rm -f "$JB_DIR/.prices_next_check"
echo "000" > "$MOCK_STATE/mode"
NOW_000=$(date +%s)
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_eq "HTTP 000 preserves prices.json" "2099-03-03" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
NEXT_000=$(cat "$JB_DIR/.prices_next_check")
assert_eq "HTTP 000 kept 15m backoff" "true" "$([ "$NEXT_000" -ge $((NOW_000 + 840)) ] && [ "$NEXT_000" -le $((NOW_000 + 960)) ] && echo true || echo false)"

# 5i3. Empty HTTP 200 body keeps 15m backoff
rm -f "$JB_DIR/.prices_next_check"
echo "empty_200" > "$MOCK_STATE/mode"
NOW_E200=$(date +%s)
"$JB_DIR/report.sh" prices >/dev/null
wait_for_bg
assert_eq "empty_200 preserves prices.json" "2099-03-03" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"
NEXT_E200=$(cat "$JB_DIR/.prices_next_check")
assert_eq "empty_200 kept 15m backoff" "true" "$([ "$NEXT_E200" -ge $((NOW_E200 + 840)) ] && [ "$NEXT_E200" -le $((NOW_E200 + 960)) ] && echo true || echo false)"

# 5i4. Compare-and-promote skips when .prices_next_check is deleted or overwritten mid-flight
(
  . "$JB_DIR/lib/auto_update.sh"
  PROMOTE_STAMP="$TMP_HOME/.promote_test_stamp"
  PROMOTE_TMP="$TMP_HOME/.promote_test_tmp"
  rm -f "$PROMOTE_STAMP" "$PROMOTE_TMP"
  _jenbach_promote_prices_ttl "$PROMOTE_STAMP" 43200 12345 "$PROMOTE_TMP"
  [ ! -f "$PROMOTE_STAMP" ] || exit 1
  printf '9999999999\n' > "$PROMOTE_STAMP"
  _jenbach_promote_prices_ttl "$PROMOTE_STAMP" 43200 12345 "$PROMOTE_TMP"
  [ "$(cat "$PROMOTE_STAMP")" = "9999999999" ] || exit 1
  rm -f "$PROMOTE_STAMP" "$PROMOTE_TMP"
)
assert_eq "compare-and-promote respects mid-flight delete/overwrite" "0" "$?"

# 5j. Missing prices.json with existing .prices.etag skips If-None-Match and restores prices.json
rm -f "$JB_DIR/.prices_next_check" "$JB_DIR/prices.json"
echo "200" > "$MOCK_STATE/mode"
printf '%s' "$PAYLOAD_BASE" | "$JB_DIR/statusline.sh" >/dev/null
wait_for_bg
assert_not_contains "missing prices.json omits If-None-Match" "If-None-Match" "$(tail -n 1 "$MOCK_STATE/calls.log")"
assert_eq "missing prices.json restored" "2099-03-03" "$(jq -r '.updated_at' "$JB_DIR/prices.json")"

# 5k. Active lock (and fresh lock without ts yet) prevents duplicate curl
rm -f "$JB_DIR/.prices_next_check"
mkdir -p "$JB_DIR/.prices_update.lock"
CALLS_BEFORE=$(wc -l < "$MOCK_STATE/calls.log")
"$JB_DIR/report.sh" prices >/dev/null
CALLS_AFTER=$(wc -l < "$MOCK_STATE/calls.log")
assert_eq "fresh lock without ts skips curl (no TOCTOU)" "$CALLS_BEFORE" "$CALLS_AFTER"
rm -rf "$JB_DIR/.prices_update.lock"

# 5l. report.sh update-prices success & invalid JSON rejection
UPD_OUT=$("$JB_DIR/report.sh" update-prices "https://example.test/prices.json")
assert_contains "update-prices prints version" "2099-03-03" "$UPD_OUT"
assert_eq "update-prices clears .prices.etag" "false" "$([ -f "$JB_DIR/.prices.etag" ] && echo true || echo false)"
echo "bad_json" > "$MOCK_STATE/mode"
if "$JB_DIR/report.sh" update-prices "https://example.test/prices.json" >/dev/null 2>&1; then
  echo "FAIL: update-prices should reject invalid JSON" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# 5m. set auto-update invalid value exits 1
if "$JB_DIR/report.sh" set auto-update bogus >/dev/null 2>&1; then
  echo "FAIL: set auto-update bogus should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

# 6. Info, version, quota cycle detection, and date/cycle filter tests
VER_EXPECTED=$(tr -d '[:space:]' < "$REPO_DIR/VERSION")
assert_eq "--version output" "jenbach v$VER_EXPECTED" "$("$JB_DIR/report.sh" --version)"
assert_eq "-v output" "jenbach v$VER_EXPECTED" "$("$JB_DIR/report.sh" -v)"

"$JB_DIR/report.sh" set theme modern >/dev/null
"$JB_DIR/report.sh" set color on >/dev/null
INFO_MOD=$("$JB_DIR/report.sh" info)
assert_contains "info has version" "$VER_EXPECTED" "$INFO_MOD"
assert_contains "info has GitHub URL" "https://github.com/utariddev/jenbach" "$INFO_MOD"
assert_contains "info has Jenbach colophon" "Named after the peaceful town of Jenbach." "$INFO_MOD"
assert_not_contains "info has no markdown asterisks" "*Named" "$INFO_MOD"

"$JB_DIR/report.sh" set theme compact >/dev/null
INFO_CMP=$("$JB_DIR/report.sh" info)
assert_contains "compact info has version" "$VER_EXPECTED" "$INFO_CMP"

"$JB_DIR/report.sh" set theme plain >/dev/null
INFO_PLN=$("$JB_DIR/report.sh" info)
assert_eq "plain info zero ESC" "0" "$(printf '%s' "$INFO_PLN" | grep -c $'\x1b' || true)"
assert_eq "plain info pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$INFO_PLN") || true)"
"$JB_DIR/report.sh" set theme modern >/dev/null

# 6a. Calendar week/month/weeks/range filtering & JENBACH_TODAY tests
rm -f "$JB_DIR/usage_logs"/*.json

# Invalid JENBACH_TODAY fails fast even with empty usage_logs
for bad_today in "bogus" "2026-02-30" "2026-02-29"; do
  if JENBACH_TODAY="$bad_today" "$JB_DIR/report.sh" week >/dev/null 2>&1; then
    echo "FAIL: JENBACH_TODAY='$bad_today' should exit 1" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done

# Seed sessions across year boundary, gap weeks, future week, subagent residual, and HH:MM ranges
cat << 'JSON' > "$JB_DIR/usage_logs/s_w0_mon.json"
{"timestamp":"2025-12-29 09:00","session_id":"s_w0_mon","model":"Gemini 3.8 Flash","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"main_cost_usd":1.000,"subagent_cost_usd":0.0004,"cost_usd":1.0004,"has_subagents":true,"subagent_records":[]}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/s_w0_sun.json"
{"timestamp":"2026-01-04 22:00","session_id":"s_w0_sun","model":"Claude Sonnet 4.5","input_tokens":2000,"uncached_tokens":1500,"cache_tokens":500,"output_tokens":200,"main_cost_usd":0.500,"subagent_cost_usd":0,"cost_usd":0.500}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/s_w1_sun.json"
{"timestamp":"2025-12-28 23:59","session_id":"s_w1_sun","model":"Gemini 3.8 Flash","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":2.000}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/s_w2_mid.json"
{"timestamp":"2025-12-17 14:30","session_id":"s_w2_mid","model":"Gemini 3.8 Argon","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":3.000}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/s_w_gap.json"
{"timestamp":"2025-05-10 12:00","session_id":"s_w_gap","model":"Neon","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":4.000}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/s_m13.json"
{"timestamp":"2024-12-15 10:00","session_id":"s_m13","model":"Neon","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":5.000}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/s_future.json"
{"timestamp":"2026-02-10 10:00","session_id":"s_future","model":"Neon","input_tokens":500,"uncached_tokens":500,"cache_tokens":0,"output_tokens":50,"cost_usd":0.750}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/sr1.json"
{"timestamp":"2026-11-22 14:00","session_id":"sr1","model":"Gemini 3.8 Flash","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":1.100}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/sr2.json"
{"timestamp":"2026-11-22 18:00","session_id":"sr2","model":"Gemini 3.8 Flash","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":1.200}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/sr3_late.json"
{"timestamp":"2026-11-22 18:01","session_id":"sr3_late","model":"Gemini 3.8 Flash","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":1.300}
JSON
cat << 'JSON' > "$JB_DIR/usage_logs/sr_date.json"
{"timestamp":"2026-11-21","session_id":"sr_date","model":"Gemini 3.8 Flash","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"output_tokens":100,"cost_usd":1.400}
JSON
TODAY_D=$(date +"%Y-%m-%d")
cat << 'JSON' > "$JB_DIR/usage_logs/s_bad_ts.json"
{"timestamp":"N/A","session_id":"s_bad_ts","model":"Gemini 3.8 Flash","input_tokens":100,"uncached_tokens":100,"cache_tokens":0,"output_tokens":10,"cost_usd":0.100}
JSON

# Calendar week 0 / 1 / 2 / 01 with JENBACH_TODAY=2026-01-01 (Thu -> Mon 2025-12-29..Sun 2026-01-04)
REP_W0=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" week)
assert_contains "week 0 label" "week (2025-12-29..2026-01-04)" "$REP_W0"
assert_contains "week 0 includes Mon 2025-12-29" "s_w0_mon" "$REP_W0"
assert_contains "week 0 includes Sun 2026-01-04" "s_w0_sun" "$REP_W0"
assert_not_contains "week 0 excludes prev Sun 2025-12-28" "s_w1_sun" "$REP_W0"

REP_W1=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" week 1)
assert_contains "week 1 label" "week #1 (2025-12-22..2025-12-28)" "$REP_W1"
assert_contains "week 1 includes Sun 2025-12-28" "s_w1_sun" "$REP_W1"
assert_not_contains "week 1 excludes Mon 2025-12-29" "s_w0_mon" "$REP_W1"

REP_W01=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" week 01)
assert_contains "week 01 octal-safe matches week 1" "week #1 (2025-12-22..2025-12-28)" "$REP_W01"

REP_W2=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" week 2)
assert_contains "week 2 label" "week #2 (2025-12-15..2025-12-21)" "$REP_W2"
assert_contains "week 2 includes s_w2_mid" "s_w2_mid" "$REP_W2"

# Calendar month 0 / 1 / 08 / 12 / 13 / explicit YYYY-MM
REP_M0=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" month)
assert_contains "month 0 label" "month 2026-01" "$REP_M0"
assert_contains "month 0 includes 2026-01-04" "s_w0_sun" "$REP_M0"
assert_not_contains "month 0 excludes 2025-12-29" "s_w0_mon" "$REP_M0"

REP_M1=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" month 1)
assert_contains "month 1 label" "month 2025-12" "$REP_M1"
assert_contains "month 1 includes 2025-12-29" "s_w0_mon" "$REP_M1"

REP_M08=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" month 08)
assert_contains "month 08 octal-safe" "month 2025-05" "$REP_M08"
assert_contains "month 08 includes s_w_gap" "s_w_gap" "$REP_M08"

REP_M13=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" month 13)
assert_contains "month 13 label" "month 2024-12" "$REP_M13"
assert_contains "month 13 includes s_m13" "s_m13" "$REP_M13"

REP_M_EXP=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" month 2026-11)
assert_contains "month 2026-11 label" "month 2026-11" "$REP_M_EXP"
assert_contains "month 2026-11 includes sr1" "sr1" "$REP_M_EXP"

REP_M_FLAG=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" --month 2026-11)
assert_contains "--month 2026-11 includes sr1" "sr1" "$REP_M_FLAG"

# jenbach weeks: exact offsets, future '-', residual millidollar parity, -n truncation, width/plain
REP_WEEKS=$(JENBACH_TODAY=2026-01-01 JENBACH_WIDTH=115 "$JB_DIR/report.sh" weeks)
assert_contains "weeks header" "WEEKLY USAGE" "$REP_WEEKS"
assert_contains "weeks future row has -" "2026-02-09 - 2026-02-15" "$REP_WEEKS"
assert_contains "weeks #0 exact residual total \$1.500" "\$1.500" "$REP_WEEKS"
assert_contains "weeks #0 matches week 0 KPI \$1.500" "\$1.500" "$REP_W0"
assert_contains "weeks #2 offset preserved" "2025-12-15 - 2025-12-21" "$REP_WEEKS"
assert_contains "weeks inspection hint" "Run 'jenbach week <#>' to inspect a week." "$REP_WEEKS"
MAX_WKS_W115=$(printf '%s\n' "$REP_WEEKS" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "weeks width 115 raw line length <= 160" "true" "$([ "$MAX_WKS_W115" -le 160 ] && echo true || echo false)"

REP_WEEKS_N2=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" weeks -n 2)
assert_contains "weeks -n 2 shows SHOWING 2 OF" "WEEKLY USAGE (SHOWING 2 OF " "$REP_WEEKS_N2"
assert_contains "weeks -n 2 footer" "Run 'jenbach weeks -n " "$REP_WEEKS_N2"
# Top 2 weeks are 2026-11-16 ($5.000) and 2026-02-09 ($0.750) -> GRAND TOTAL $5.750
assert_contains "weeks -n 2 GRAND TOTAL sums displayed weeks only" "\$5.750" "$REP_WEEKS_N2"

"$JB_DIR/report.sh" set theme plain >/dev/null
REP_WEEKS_PLN=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh" weeks)
assert_eq "plain weeks zero ESC" "0" "$(printf '%s' "$REP_WEEKS_PLN" | grep -c $'\x1b' || true)"
assert_eq "plain weeks pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_WEEKS_PLN") || true)"
"$JB_DIR/report.sh" set theme modern >/dev/null

# --from / --to HH:MM ranges (quoted, T, unquoted 2-arg, date-only, open-ended excludes N/A)
REP_RNG_Q=$("$JB_DIR/report.sh" --from "2026-11-22 14:00" --to "2026-11-22 18:00")
assert_contains "quoted range includes 14:00" "sr1" "$REP_RNG_Q"
assert_contains "quoted range includes 18:00" "sr2" "$REP_RNG_Q"
assert_not_contains "quoted range excludes 18:01" "sr3_late" "$REP_RNG_Q"

REP_RNG_T=$("$JB_DIR/report.sh" --from 2026-11-22T14:00 --to 2026-11-22T18:00)
assert_contains "T range includes 14:00" "sr1" "$REP_RNG_T"
assert_not_contains "T range excludes 18:01" "sr3_late" "$REP_RNG_T"

REP_RNG_U=$("$JB_DIR/report.sh" --from 2026-11-22 14:00 --to 2026-11-22 18:00)
assert_contains "unquoted 2-arg range includes 14:00" "sr1" "$REP_RNG_U"
assert_contains "unquoted 2-arg range includes 18:00" "sr2" "$REP_RNG_U"
assert_not_contains "unquoted 2-arg range excludes 18:01" "sr3_late" "$REP_RNG_U"

REP_FROM_NA=$("$JB_DIR/report.sh" --from 2026-11-22)
assert_contains "open-ended --from includes sr1" "sr1" "$REP_FROM_NA"
assert_not_contains "open-ended --from excludes N/A timestamp" "s_bad_ts" "$REP_FROM_NA"

REP_TO_DATE=$("$JB_DIR/report.sh" --from 2026-11-21 --to 2026-11-22)
assert_contains "date-only --to includes 2026-11-22 18:01 (23:59 bound)" "sr3_late" "$REP_TO_DATE"
assert_contains "date-only timestamp included in range" "sr_date" "$REP_TO_DATE"

# All-corrupt timestamps in jenbach weeks prints clean message
mkdir -p "$TMP_HOME/corrupt_wks_home/.gemini/antigravity-cli/jenbach/usage_logs"
cp "$JB_DIR/report_config.json" "$TMP_HOME/corrupt_wks_home/.gemini/antigravity-cli/jenbach/report_config.json"
cp "$JB_DIR/prices.json" "$TMP_HOME/corrupt_wks_home/.gemini/antigravity-cli/jenbach/prices.json"
cp "$JB_DIR/usage_logs/s_bad_ts.json" "$TMP_HOME/corrupt_wks_home/.gemini/antigravity-cli/jenbach/usage_logs/s_bad_ts.json"
CORRUPT_WKS=$(HOME="$TMP_HOME/corrupt_wks_home" "$JB_DIR/report.sh" weeks)
assert_contains "all-corrupt weeks clean message" "No sessions with valid timestamps found." "$CORRUPT_WKS"
rm -rf "$TMP_HOME/corrupt_wks_home"

# Legacy default_view=cycle runtime fallback & install.sh migration
TMP_CFG_CYC=$(jq '.default_view = "cycle"' "$JB_DIR/report_config.json")
printf '%s\n' "$TMP_CFG_CYC" > "$JB_DIR/report_config.json"
touch "$JB_DIR/quota_cycles.json" "$JB_DIR/.quota_cycles.tmp.123"
CFG_LEGACY_OUT=$("$JB_DIR/report.sh" config)
assert_contains "config normalizes legacy cycle->week" "week" "$CFG_LEGACY_OUT"
INFO_LEGACY_OUT=$("$JB_DIR/report.sh" info)
assert_contains "info normalizes legacy cycle->week" "default_view=week" "$INFO_LEGACY_OUT"
REP_LEGACY_DEF=$(JENBACH_TODAY=2026-01-01 "$JB_DIR/report.sh")
assert_contains "default report normalizes legacy cycle->week" "week (2025-12-29..2026-01-04)" "$REP_LEGACY_DEF"

# install.sh migrates cycle->week and deletes quota_cycles.json
"$REPO_DIR/install.sh" >/dev/null
assert_eq "install migrates legacy default_view cycle->week" "week" "$(jq -r '.default_view' "$JB_DIR/report_config.json")"
assert_eq "install deletes quota_cycles.json" "false" "$([ -f "$JB_DIR/quota_cycles.json" ] && echo true || echo false)"
assert_eq "install deletes .quota_cycles.tmp.*" "false" "$([ -f "$JB_DIR/.quota_cycles.tmp.123" ] && echo true || echo false)"

# set default-view accepts week|today|month|all and rejects cycle|bogus
for dv in "today" "month" "all" "week"; do
  "$JB_DIR/report.sh" set default-view "$dv" >/dev/null
  assert_eq "set default-view $dv" "$dv" "$(jq -r '.default_view' "$JB_DIR/report_config.json")"
done

# Error matrix: cycle, cycles, invalid offsets, inverted/invalid ranges, conflicting filters
for bad_flt in \
  "cycle" "cycles" "today week" "weeks today" \
  "week -1" "week 2601" "week 99999999999999999999" "week abc" \
  "month -1" "month 1201" "month 2026-13" "month 2026-00" "month abc" \
  "--month" "--month 2026-13" "--from" "--to" "--from 2026-02-30" \
  "--from 2026-11-22 25:00" "--from \"2026-11-22 25:00\"" \
  "--from 2026-11-22 18:00 --to 2026-11-22 14:00" \
  "--from 2026-11-01 --from 2026-11-02" "--to 2026-11-01 --to 2026-11-02" \
  "--month 2026-11 --from 2026-11-01" \
  "set default-view cycle" "set default-view bogus"; do
  if eval "\"$JB_DIR/report.sh\" $bad_flt" >/dev/null 2>&1; then
    echo "FAIL: '$bad_flt' should exit 1" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done

# Info fallback paths (missing VERSION, invalid/missing prices.json)
mv "$JB_DIR/VERSION" "$JB_DIR/VERSION.bak"
mv "$JB_DIR/prices.json" "$JB_DIR/prices.json.bak"
printf '{\n' > "$JB_DIR/prices.json"
INFO_INVALID_P=$("$JB_DIR/report.sh" info)
assert_contains "info invalid prices" "updated invalid" "$INFO_INVALID_P"
rm -f "$JB_DIR/prices.json"
INFO_MISSING_P=$("$JB_DIR/report.sh" info)
assert_contains "info missing prices" "updated missing" "$INFO_MISSING_P"
mv "$JB_DIR/prices.json.bak" "$JB_DIR/prices.json"
mv "$JB_DIR/VERSION.bak" "$JB_DIR/VERSION"

# 6d. Responsive report width, Think column split, ANSI budget, and unified width alignment
assert_eq "split_model_think Medium" '{"base":"Gemini 4 Hydrogen","think":"Medium"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Gemini 4 Hydrogen (Medium)")')"
assert_eq "split_model_think High" '{"base":"Gemini 4 Hydrogen","think":"High"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Gemini 4 Hydrogen (High)")')"
assert_eq "split_model_think Low" '{"base":"Gemini 4 Hydrogen","think":"Low"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Gemini 4 Hydrogen (Low)")')"
assert_eq "split_model_think Minimal" '{"base":"Gemini 4 Hydrogen","think":"Minimal"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Gemini 4 Hydrogen (Minimal)")')"
assert_eq "split_model_think extra parens" '{"base":"Custom Model (v2)","think":"High"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Custom Model (v2) (High)")')"
assert_eq "split_model_think no think tier" '{"base":"Claude Opus 5.5","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Claude Opus 5.5")')"
assert_eq "split_model_think empty" '{"base":"Unknown","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("")')"
assert_eq "split_model_think null" '{"base":"Unknown","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think(null)')"
assert_eq "split_model_think space-only base fallback" '{"base":" (High)","think":"High"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think(" (High)")')"
assert_eq "split_model_think case-insensitive lowercase" '{"base":"Model","think":"high"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Model (high)")')"
assert_eq "split_model_think case-insensitive minimal" '{"base":"Model","think":"minimal"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Model (minimal)")')"
assert_eq "split_model_think non-trailing parens unchanged" '{"base":"Model (High) v2","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Model (High) v2")')"
assert_eq "split_model_think XHigh" '{"base":"Gemini 4 Hydrogen","think":"XHigh"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Gemini 4 Hydrogen (XHigh)")')"
assert_eq "split_model_think case-insensitive xhigh" '{"base":"Model","think":"xhigh"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Model (xhigh)")')"
assert_eq "split_model_think extra parens XHigh" '{"base":"Custom Model (v2)","think":"XHigh"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Custom Model (v2) (XHigh)")')"
assert_eq "split_model_think space-only base fallback XHigh" '{"base":" (XHigh)","think":"XHigh"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think(" (XHigh)")')"
assert_eq "split_model_think non-trailing XHigh unchanged" '{"base":"Model (XHigh) v2","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Model (XHigh) v2")')"
assert_eq "split_model_think invalid XXHigh unchanged" '{"base":"Model (XXHigh)","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("Model (XXHigh)")')"
assert_eq "split_model_think bare XHigh unchanged" '{"base":"(XHigh)","think":"-"}' "$(jq -L "$LIB_DIR" -cn 'include "common"; split_model_think("(XHigh)")')"

assert_eq "merge_segments merges adjacent same-style" '[{"t":"ab","c":""},{"t":"cd","c":"bold"}]' "$(jq -L "$LIB_DIR" -cn 'include "common"; merge_segments([{t:"a",c:""},{t:"b",c:""},{t:"c",c:"bold"},{t:"d",c:"bold"}])')"
assert_eq "merge_segments empty" '[]' "$(jq -L "$LIB_DIR" -cn 'include "common"; merge_segments([])')"
assert_eq "merge_segments single" '[{"t":"x","c":"cyan"}]' "$(jq -L "$LIB_DIR" -cn 'include "common"; merge_segments([{t:"x",c:"cyan"}])')"
assert_eq "merge_segments alternating" '[{"t":"a","c":"dim"},{"t":"b","c":"cyan"},{"t":"c","c":"dim"}]' "$(jq -L "$LIB_DIR" -cn 'include "common"; merge_segments([{t:"a",c:"dim"},{t:"b",c:"cyan"},{t:"c",c:"dim"}])')"
assert_eq "merge_segments null/omitted t and c" '[{"t":"ab","c":""},{"t":"c","c":"dim"}]' "$(jq -L "$LIB_DIR" -cn 'include "common"; merge_segments([{t:"a"},{},{t:"b",c:null},{t:"c",c:"dim"}])')"

assert_eq "render_table 6-arg expands to target_w" "1" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_table(["A","B","C"]; ["l","r","r"]; [{sep_before:false,bold_row:false,cells:[{t:"x",c:""},{t:"1",c:""},{t:"2",c:""}]}]; true; false; 20)' | awk '{print length($0)}' | sort -u | wc -l)"
assert_eq "render_table 6-arg exact width 20" "20" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_table(["A","B","C"]; ["l","r","r"]; [{sep_before:false,bold_row:false,cells:[{t:"x",c:""},{t:"1",c:""},{t:"2",c:""}]}]; true; false; 20)' | head -n 1 | awk '{print length($0)}')"
assert_eq "render_table 6-arg 1-col stays min_w" "3" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_table(["Col"]; ["l"]; [{sep_before:false,bold_row:false,cells:[{t:"abc",c:""}]}]; true; false; 20)' | head -n 1 | awk '{print length($0)}')"
assert_eq "render_table 6-arg null target_w falls back to min_w" "4" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_table(["A","B"]; ["l","r"]; [{sep_before:false,bold_row:false,cells:[{t:"x",c:""},{t:"1",c:""}]}]; true; false; null)' | head -n 1 | awk '{print length($0)}')"
assert_eq "render_kpi_box 5-arg modern width 100" "100" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_kpi_box("Title"; [[{t:"hello",c:""}]]; false; false; 100)' | awk '{print length($0)}' | sort -u)"
assert_eq "render_kpi_box 5-arg plain width 100" "100" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_kpi_box("Title"; [[{t:"hello",c:""}]]; true; false; 100)' | awk '{print length($0)}' | sort -u)"
assert_eq "render_kpi_box 5-arg null target_w falls back to 76" "76" "$(jq -L "$LIB_DIR" -rn 'include "common"; render_kpi_box("Title"; [[{t:"hello",c:""}]]; true; false; null)' | head -n 1 | awk '{print length($0)}')"

rm -f "$JB_DIR/usage_logs"/*.json
cat << JSON > "$JB_DIR/usage_logs/s_h2.json"
{"timestamp":"$TODAY_D 12:00","session_id":"s_hyd_001","model":"Gemini 4 Hydrogen (Medium)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"cost_usd":0.123,"subagent_cost_usd":0.01}
JSON

"$JB_DIR/report.sh" set theme modern >/dev/null
"$JB_DIR/report.sh" set color on >/dev/null
"$JB_DIR/report.sh" set history on >/dev/null
REP_W120=$(JENBACH_WIDTH=120 "$JB_DIR/report.sh" all)
assert_not_contains "wide 120 splits thinking mode from model name" "Gemini 4 Hydrogen (Medium)" "$REP_W120"
assert_eq "wide 120 shows base model in both tables" "2" "$(printf '%s\n' "$REP_W120" | grep -c 'Gemini 4 Hydrogen' || true)"
assert_eq "wide 120 shows Think header in both tables" "2" "$(printf '%s\n' "$REP_W120" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -c 'Think' || true)"
assert_eq "wide 120 shows Medium in Think column in both tables" "2" "$(printf '%s\n' "$REP_W120" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -c 'Medium' || true)"
assert_eq "wide 120 unified line width 104" "104" "$(printf '%s\n' "$REP_W120" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u)"
assert_contains "modern untrimmed footer shows Prices updated" "Prices updated: " "$REP_W120"

REP_W115=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_eq "width 115 unified line width 103" "103" "$(printf '%s\n' "$REP_W115" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u)"
MAX_RAW_W115=$(printf '%s\n' "$REP_W115" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "width 115 raw line length <= 160" "true" "$([ "$MAX_RAW_W115" -le 160 ] && echo true || echo false)"

REP_W200=$(JENBACH_WIDTH=200 "$JB_DIR/report.sh" all)
assert_eq "ultra-wide 200 capped at 104" "104" "$(printf '%s\n' "$REP_W200" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u)"

"$JB_DIR/report.sh" set theme compact >/dev/null
REP_COMPACT_W120=$(JENBACH_WIDTH=120 "$JB_DIR/report.sh" all)
assert_eq "compact wide 120 divider width 104" "104" "$(printf '%s\n' "$REP_COMPACT_W120" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^─+$' | awk '{print length($0)}' | sort -u)"
assert_contains "compact untrimmed footer shows Prices updated" "Prices updated: " "$REP_COMPACT_W120"

"$JB_DIR/report.sh" set theme plain >/dev/null
REP_PLAIN_W120=$(JENBACH_WIDTH=120 "$JB_DIR/report.sh" all)
assert_eq "plain wide 120 zero ESC" "0" "$(printf '%s' "$REP_PLAIN_W120" | grep -c $'\x1b' || true)"
assert_eq "plain wide 120 pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_PLAIN_W120") || true)"
assert_eq "plain wide 120 unified width 104" "104" "$(printf '%s\n' "$REP_PLAIN_W120" | grep -E '^(\+--|\||\+|Model |-|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u)"
assert_contains "plain untrimmed footer shows Prices updated" "Prices updated: " "$REP_PLAIN_W120"

"$JB_DIR/report.sh" set theme modern >/dev/null
REP_W80=$(JENBACH_WIDTH=80 "$JB_DIR/report.sh" all)
assert_contains "narrow 80 falls back to short_model of base in RECENT SESSIONS" "4 Hydrogen" "$REP_W80"
assert_contains "narrow 80 untrimmed footer shows Prices updated" "Prices updated: " "$REP_W80"
W80_T2_LEN=$(printf '%s\n' "$REP_W80" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^Date ' | awk '{print length($0)}')
assert_eq "narrow 80 table 2 stays at natural min_w (91)" "91" "$W80_T2_LEN"

cat << JSON > "$JB_DIR/usage_logs/s_h2.json"
{"timestamp":"$TODAY_D 12:00","session_id":"s_fl_001","model":"Flash","input_tokens":500,"uncached_tokens":200,"cache_tokens":300,"output_tokens":40,"cost_usd":0.012,"subagent_cost_usd":0}
JSON
REP_W70=$(JENBACH_WIDTH=70 "$JB_DIR/report.sh" all)
W70_T1_LEN=$(printf '%s\n' "$REP_W70" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^Model ' | awk '{print length($0)}')
assert_eq "very narrow 70 table 1 stays at natural min_w 68 (not stretched to KPI 76)" "68" "$W70_T1_LEN"

cat << JSON > "$JB_DIR/usage_logs/s_h2.json"
{"timestamp":"$TODAY_D 12:00","session_id":"s_hyd_001","model":"Gemini 4 Hydrogen (Medium)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"cost_usd":0.123,"subagent_cost_usd":0.01}
JSON
cat << JSON > "$JB_DIR/usage_logs/s_h3.json"
{"timestamp":"$TODAY_D 12:05","session_id":"s_hyd_002","model":"Gemini 4 Hydrogen (Low)","input_tokens":2500,"uncached_tokens":1000,"cache_tokens":1500,"output_tokens":200,"cost_usd":0.061,"subagent_cost_usd":0}
JSON
REP_MULTI_THINK=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_eq "USAGE BY MODEL keeps distinct rows per thinking tier" "2" "$(printf '%s\n' "$REP_MULTI_THINK" | sed $'s/\x1b\\[[0-9;]*m//g' | awk '/^USAGE BY MODEL/,/^RECENT SESSIONS/' | grep -c 'Gemini 4 Hydrogen' || true)"
MAX_RAW_MULTI=$(printf '%s\n' "$REP_MULTI_THINK" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "multi-tier width 115 raw line length <= 160" "true" "$([ "$MAX_RAW_MULTI" -le 160 ] && echo true || echo false)"
rm -f "$JB_DIR/usage_logs/s_h3.json"

"$JB_DIR/report.sh" set history off >/dev/null
REP_NOHIST_W120=$(JENBACH_WIDTH=120 "$JB_DIR/report.sh" all)
assert_not_contains "show_history off omits RECENT SESSIONS" "RECENT SESSIONS" "$REP_NOHIST_W120"
assert_contains "show_history off still shows Prices updated" "Prices updated: " "$REP_NOHIST_W120"
assert_eq "show_history off unified width 104" "104" "$(printf '%s\n' "$REP_NOHIST_W120" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND )' | awk '{print length($0)}' | sort -u)"
"$JB_DIR/report.sh" set history on >/dev/null

# Malformed/missing/non-ASCII prices.json updated_at falls back to N/A
PRICES_BAK=$(cat "$JB_DIR/prices.json")
rm -f "$JB_DIR/prices.json"
REP_P_MISS=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "missing prices.json renders Prices updated: N/A" "Prices updated: N/A" "$REP_P_MISS"
printf 'not-json\n' > "$JB_DIR/prices.json"
REP_P_CORRUPT=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "corrupt prices.json renders Prices updated: N/A" "Prices updated: N/A" "$REP_P_CORRUPT"
printf '{"updated_at":123,"models":{"default":{"in":1,"cached":0,"out":2}}}\n' > "$JB_DIR/prices.json"
REP_P_NUM=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "non-string updated_at renders Prices updated: N/A" "Prices updated: N/A" "$REP_P_NUM"
printf '[]\n' > "$JB_DIR/prices.json"
REP_P_ARR=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "non-object prices.json renders Prices updated: N/A" "Prices updated: N/A" "$REP_P_ARR"
printf '{"updated_at":"2026-01-01\\n","models":{"default":{"in":1,"cached":0,"out":2}}}\n' > "$JB_DIR/prices.json"
REP_P_NL=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "trailing-newline updated_at renders Prices updated: N/A" "Prices updated: N/A" "$REP_P_NL"
printf '{"updated_at":"2026-01-01ü","models":{"default":{"in":1,"cached":0,"out":2}}}\n' > "$JB_DIR/prices.json"
"$JB_DIR/report.sh" set theme plain >/dev/null
REP_P_NONASCII=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "non-ASCII updated_at renders Prices updated: N/A" "Prices updated: N/A" "$REP_P_NONASCII"
assert_eq "non-ASCII updated_at fallback keeps plain pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_P_NONASCII") || true)"
"$JB_DIR/report.sh" set theme modern >/dev/null
printf '%s\n' "$PRICES_BAK" > "$JB_DIR/prices.json"

REP_BADW=$(JENBACH_WIDTH=abc "$JB_DIR/report.sh" all)
assert_contains "invalid JENBACH_WIDTH falls back cleanly" "Gemini 4 Hydrogen" "$REP_BADW"

REP_SMALLW=$(JENBACH_WIDTH=20 "$JB_DIR/report.sh" all)
assert_contains "numeric JENBACH_WIDTH < 40 falls back cleanly" "Gemini 4 Hydrogen" "$REP_SMALLW"

REP_COLS100=$(env -u JENBACH_WIDTH COLUMNS=100 "$JB_DIR/report.sh" all)
assert_eq "COLUMNS=100 fallback aligns across all blocks" "1" "$(printf '%s\n' "$REP_COLS100" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u | wc -l)"

REP_W90=$(JENBACH_WIDTH=90 "$JB_DIR/report.sh" all)
assert_eq "wide 90 expands to content_min (> 78) across all blocks" "1" "$(printf '%s\n' "$REP_W90" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u | wc -l)"
assert_eq "wide 90 content_min > 78" "true" "$([ "$(printf '%s\n' "$REP_W90" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^Date ' | awk '{print length($0)}')" -gt 78 ] && echo true || echo false)"

REP_ZERO=$(JENBACH_WIDTH=085 "$JB_DIR/report.sh" all)
assert_contains "leading-zero JENBACH_WIDTH=085 normalized cleanly" "Gemini 4 Hydrogen" "$REP_ZERO"

cat << JSON > "$JB_DIR/usage_logs/s_h_high.json"
{"timestamp":"$TODAY_D 12:10","session_id":"s_hyd_003","model":"Gemini 4 Hydrogen (High)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"cost_usd":0.123,"subagent_cost_usd":0}
JSON
cat << JSON > "$JB_DIR/usage_logs/s_h_low.json"
{"timestamp":"$TODAY_D 12:11","session_id":"s_hyd_004","model":"Gemini 4 Hydrogen (Low)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"cost_usd":0.123,"subagent_cost_usd":0}
JSON
cat << JSON > "$JB_DIR/usage_logs/s_h_xhigh.json"
{"timestamp":"$TODAY_D 12:12","session_id":"s_hyd_005","model":"Gemini 4 Hydrogen (XHigh)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"cost_usd":0.123,"subagent_cost_usd":0}
JSON
REP_COLORS=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "think_color High emits bold (1m)" $'\x1b[1mHigh  \x1b[0m' "$REP_COLORS"
assert_contains "think_color XHigh emits bold (1m)" $'\x1b[1mXHigh \x1b[0m' "$REP_COLORS"
assert_not_contains "REP_COLORS splits XHigh from model name" "Gemini 4 Hydrogen (XHigh)" "$REP_COLORS"
assert_eq "REP_COLORS shows XHigh in both tables" "2" "$(printf '%s\n' "$REP_COLORS" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -c 'XHigh' || true)"
assert_eq "REP_COLORS width 115 unified visible width" "1" "$(printf '%s\n' "$REP_COLORS" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |Subagent |GRAND |Date |[0-9]{2}-[0-9]{2} |[├└]─ )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"
assert_not_contains "think_color Medium is not cyan (36m)" $'\x1b[36mMedium' "$REP_COLORS"
assert_not_contains "think_color Medium is not magenta (35m)" $'\x1b[35mMedium' "$REP_COLORS"
assert_contains "think_color Low emits dim (90m)" $'\x1b[90mLow   \x1b[0m' "$REP_COLORS"
KPI_L1_LINE=$(printf '%s\n' "$REP_COLORS" | grep 'Est. Cost:')
assert_not_contains "KPI Main: is not painted magenta (35m)" $'\x1b[35m (Main:' "$KPI_L1_LINE"
assert_contains "KPI Sub: is painted magenta (35m)" $'\x1b[35mSub:' "$KPI_L1_LINE"
assert_not_contains "KPI cached tokens not painted cyan (36m)" $'\x1b[36m' "$(printf '%s\n' "$REP_COLORS" | grep 'Tokens:')"
KPI_L1_ESC=$(printf '%s\n' "$KPI_L1_LINE" | grep -o $'\x1b\\[[0-9;]*m' | wc -l)
assert_eq "KPI Line 1 merged ANSI count <= 12" "true" "$([ "$KPI_L1_ESC" -le 12 ] && echo true || echo false)"
MAX_RAW_COLORS_W115=$(printf '%s\n' "$REP_COLORS" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "REP_COLORS width 115 raw line length <= 160" "true" "$([ "$MAX_RAW_COLORS_W115" -le 160 ] && echo true || echo false)"
write_fixture_prices "$JB_DIR/prices.json"
PRICES_COLOR_OUT=$("$JB_DIR/report.sh" prices)
assert_not_contains "prices Promo note not painted yellow (33m)" $'\x1b[33m' "$PRICES_COLOR_OUT"
assert_contains "prices Promo note emits bold (1m)" $'\x1b[1mPromo' "$PRICES_COLOR_OUT"

# Statusline semantic color checks (Cache 3-tier, Ctx/Wk mid-tier bold, null & boundaries)
SL_MID=$(printf '%s' '{"session_id":"s_col_1","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":65,"current_usage":{"input_tokens":400,"cache_read_input_tokens":600}},"quota":{"gemini-weekly":{"remaining_fraction":0.20}}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Cache 60% emits green (32m)" $'\x1b[32m(60% cache)\x1b[0m' "$SL_MID"
assert_contains "statusline Ctx 65% emits bold (1m)" $'\x1b[1m65%\x1b[0m' "$SL_MID"
assert_contains "statusline Wk 20% emits bold (1m)" $'\x1b[1m20%\x1b[0m' "$SL_MID"
assert_not_contains "statusline mid-tier does not emit plain yellow (33m)" $'\x1b[33m' "$SL_MID"

SL_HIGH=$(printf '%s' '{"session_id":"s_col_2","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":85,"current_usage":{"input_tokens":100,"cache_read_input_tokens":900}},"quota":{"gemini-weekly":{"remaining_fraction":0.10}}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Cache 90% emits bold_green (1;32m)" $'\x1b[1;32m(90% cache)\x1b[0m' "$SL_HIGH"
assert_contains "statusline Ctx 85% emits bold_red (1;31m)" $'\x1b[1;31m85%\x1b[0m' "$SL_HIGH"
assert_contains "statusline Wk 10% emits bold_red (1;31m)" $'\x1b[1;31m10%\x1b[0m' "$SL_HIGH"

SL_LOW=$(printf '%s' '{"session_id":"s_col_3","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":20,"current_usage":{"input_tokens":800,"cache_read_input_tokens":200}},"quota":{"gemini-weekly":{"remaining_fraction":0.80}}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Cache 20% emits dim (90m)" $'\x1b[90m(20% cache)\x1b[0m' "$SL_LOW"
assert_contains "statusline Ctx 20% emits green (32m)" $'\x1b[32m20%\x1b[0m' "$SL_LOW"
assert_contains "statusline Wk 80% emits green (32m)" $'\x1b[32m80%\x1b[0m' "$SL_LOW"

SL_NULL_WK=$(printf '%s' '{"session_id":"s_col_4","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":59,"current_usage":{"input_tokens":500,"cache_read_input_tokens":500}},"quota":{}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Wk null emits dim (90m)" $'\x1b[90mN/A\x1b[0m' "$SL_NULL_WK"
assert_contains "statusline Ctx 59% emits green (32m)" $'\x1b[32m59%\x1b[0m' "$SL_NULL_WK"

SL_BND1=$(printf '%s' '{"session_id":"s_col_5","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":60,"current_usage":{"input_tokens":500,"cache_read_input_tokens":500}},"quota":{"gemini-weekly":{"remaining_fraction":0.15}}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Ctx 60% boundary emits bold (1m)" $'\x1b[1m60%\x1b[0m' "$SL_BND1"
assert_contains "statusline Wk 15% boundary emits bold (1m)" $'\x1b[1m15%\x1b[0m' "$SL_BND1"

SL_BND2=$(printf '%s' '{"session_id":"s_col_6","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":79,"current_usage":{"input_tokens":500,"cache_read_input_tokens":500}},"quota":{"gemini-weekly":{"remaining_fraction":0.30}}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Ctx 79% boundary emits bold (1m)" $'\x1b[1m79%\x1b[0m' "$SL_BND2"
assert_contains "statusline Wk 30% boundary emits bold (1m)" $'\x1b[1m30%\x1b[0m' "$SL_BND2"

SL_BND3=$(printf '%s' '{"session_id":"s_col_7","model":{"display_name":"Gemini 4 Hydrogen"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":80,"current_usage":{"input_tokens":500,"cache_read_input_tokens":500}},"quota":{"gemini-weekly":{"remaining_fraction":0.31}}}' | "$JB_DIR/statusline.sh")
assert_contains "statusline Ctx 80% boundary emits bold_red (1;31m)" $'\x1b[1;31m80%\x1b[0m' "$SL_BND3"
assert_contains "statusline Wk 31% boundary emits green (32m)" $'\x1b[32m31%\x1b[0m' "$SL_BND3"
cat << JSON > "$JB_DIR/usage_logs/s_h_xhigh_sub.json"
{"timestamp":"$TODAY_D 12:13","session_id":"s_hyd_006","model":"Gemini 4 Hydrogen (Medium)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"main_cost_usd":0.100,"subagent_cost_usd":0.023,"cost_usd":0.123,"has_subagents":false,"subagent_records":[{"session_id":"s_sub_xhigh","timestamp":"$TODAY_D 12:13","model":"Gemini 4 Neon (XHigh)","uncached_tokens":1000,"cache_tokens":500,"output_tokens":100,"cost_usd":0.023}]}
JSON
REP_XHIGH_SUB=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_not_contains "REP_XHIGH_SUB splits XHigh from child model name" "Gemini 4 Neon (XHigh)" "$REP_XHIGH_SUB"
assert_contains "REP_XHIGH_SUB child row renders bold XHigh" $'\x1b[1mXHigh \x1b[0m' "$(printf '%s\n' "$REP_XHIGH_SUB" | grep -E 'Neon')"
assert_eq "REP_XHIGH_SUB width 115 unified visible width" "1" "$(printf '%s\n' "$REP_XHIGH_SUB" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |Subagent |GRAND |Date |[0-9]{2}-[0-9]{2} |[├└]─ )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"
MAX_RAW_XHIGH_SUB_W115=$(printf '%s\n' "$REP_XHIGH_SUB" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "REP_XHIGH_SUB width 115 raw line length <= 160" "true" "$([ "$MAX_RAW_XHIGH_SUB_W115" -le 160 ] && echo true || echo false)"
rm -f "$JB_DIR/usage_logs/s_h_high.json" "$JB_DIR/usage_logs/s_h_low.json" "$JB_DIR/usage_logs/s_h_xhigh.json" "$JB_DIR/usage_logs/s_h_xhigh_sub.json"

cat << JSON > "$JB_DIR/usage_logs/s_long.json"
{"timestamp":"$TODAY_D 12:12","session_id":"s_long_01","model":"Extremely Long Custom Enterprise Model Name For Wide Table Expansion (High)","input_tokens":5000,"uncached_tokens":2000,"cache_tokens":3000,"output_tokens":400,"cost_usd":0.123,"subagent_cost_usd":0}
JSON
REP_LONG_W200=$(JENBACH_WIDTH=200 "$JB_DIR/report.sh" all)
LONG_W200_LEN=$(printf '%s\n' "$REP_LONG_W200" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^╭' | awk '{print length($0)}')
assert_eq "content_min > 104 expands unified width above 104" "true" "$([ "$LONG_W200_LEN" -gt 104 ] && echo true || echo false)"
assert_eq "content_min > 104 unifies all blocks" "1" "$(printf '%s\n' "$REP_LONG_W200" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |Extremely |GRAND |Date |[0-9]{2}-[0-9]{2} )' | awk '{print length($0)}' | sort -u | wc -l)"
rm -f "$JB_DIR/usage_logs/s_long.json"

# 6e. Live Subagent DB Sync, Animated Statusline Spinner, Tree Report & Accounting Invariants
write_fixture_prices "$JB_DIR/prices.json"
rm -f "$JB_DIR/usage_logs"/*.json "$JB_DIR/usage_logs"/.sub_*.json "$JB_DIR/usage_logs"/.sub_*.ttl
rm -rf "$JB_DIR/usage_logs"/.sub_*.lock "$HOME/.gemini/antigravity-cli/brain" "$HOME/.gemini/antigravity-cli/conversations"

# Build realistic SQLite/Protobuf fixtures for root session + depth-1 + depth-2 + WAL + corrupted DB + cycle
ROOT_SID="root-sub-test-001"
SUB1_ID="sub-child-1111"
SUB2_ID="sub-nested-2222"
SUB_BAD_ID="sub-corrupt-3333"
BRAIN_DIR="$HOME/.gemini/antigravity-cli/brain"
CONV_DIR="$HOME/.gemini/antigravity-cli/conversations"
mkdir -p "$BRAIN_DIR/$ROOT_SID/.system_generated/subagents" "$BRAIN_DIR/$SUB1_ID/.system_generated/subagents" "$BRAIN_DIR/$SUB2_ID/.system_generated/subagents" "$CONV_DIR"

cat << JSON > "$BRAIN_DIR/$ROOT_SID/.system_generated/subagents/$SUB1_ID.json"
{"conversationId":"$SUB1_ID","subagentDescriptor":{"typeName":"research"}}
JSON
cat << JSON > "$BRAIN_DIR/$ROOT_SID/.system_generated/subagents/$SUB_BAD_ID.json"
{"conversationId":"$SUB_BAD_ID","subagentDescriptor":{"typeName":"broken"}}
JSON
cat << JSON > "$BRAIN_DIR/$SUB1_ID/.system_generated/subagents/$SUB2_ID.json"
{"conversationId":"$SUB2_ID","subagentDescriptor":{"typeName":"self"}}
JSON
# Cycle back to root_sid to verify cycle safety
cat << JSON > "$BRAIN_DIR/$SUB2_ID/.system_generated/subagents/$ROOT_SID.json"
{"conversationId":"$ROOT_SID","subagentDescriptor":{"typeName":"cycle"}}
JSON

python3 - "$CONV_DIR" "$SUB1_ID" "$SUB2_ID" "$SUB_BAD_ID" << 'PYEOF'
import sqlite3, sys
from pathlib import Path

conv_dir = Path(sys.argv[1])
sub1, sub2, sub_bad = sys.argv[2], sys.argv[3], sys.argv[4]

def varint(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)

def field_bytes(fnum: int, data: bytes) -> bytes:
    return varint((fnum << 3) | 2) + varint(len(data)) + data

def field_varint(fnum: int, val: int) -> bytes:
    return varint((fnum << 3) | 0) + varint(val)

def make_blob(u: int, c: int, o: int, thoughts: int, mkey: str, mdisp: str) -> bytes:
    usage = field_varint(2, u) + field_varint(3, o) + field_varint(5, c) + field_varint(9, thoughts)
    inner = field_bytes(4, usage) + field_bytes(19, mkey.encode()) + field_bytes(21, mdisp.encode())
    return field_bytes(1, inner)

# SUB1: multi-turn, multi-model, plus thoughts=99999 (must be excluded)
c1 = sqlite3.connect(conv_dir / f"{sub1}.db")
c1.execute("CREATE TABLE gen_metadata (id INTEGER PRIMARY KEY, bytes BLOB)")
c1.execute("INSERT INTO gen_metadata (bytes) VALUES (?)", (make_blob(10000, 40000, 1000, 99999, "gemini-4-argon", "Gemini 4 Argon (Medium)"),))
c1.execute("INSERT INTO gen_metadata (bytes) VALUES (?)", (make_blob(5000, 10000, 500, 5000, "gemini-3.8-flash", "Gemini 3.8 Flash"),))
c1.commit()
c1.close()

# SUB2: WAL mode active with uncommitted WAL frame (held open by background reader during sync)
c2 = sqlite3.connect(conv_dir / f"{sub2}.db")
c2.execute("PRAGMA journal_mode=WAL")
c2.execute("PRAGMA wal_autocheckpoint=0")
c2.execute("CREATE TABLE gen_metadata (id INTEGER PRIMARY KEY, bytes BLOB)")
c2.commit()
c2.close()

# Corrupted DB
(conv_dir / f"{sub_bad}.db").write_bytes(b"NOT A SQLITE DB")
PYEOF

# Hold a read snapshot on sub2.db while writing a WAL frame, then run subagent_sync.py while -wal is live
WAL_HOLD_READY="$TMP_HOME/wal_ready"
WAL_HOLD_DONE="$TMP_HOME/wal_done"
python3 - "$CONV_DIR/$SUB2_ID.db" "$WAL_HOLD_READY" "$WAL_HOLD_DONE" << 'PYEOF' &
import sqlite3, sys, time
from pathlib import Path

db_path, ready_p, done_p = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
def varint(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n & 0x7F; n >>= 7
        out.append(b | 0x80 if n else b)
        if not n: return bytes(out)
def field_bytes(f: int, d: bytes) -> bytes: return varint((f << 3) | 2) + varint(len(d)) + d
def field_varint(f: int, v: int) -> bytes: return varint((f << 3) | 0) + varint(v)
blob = field_bytes(1, field_bytes(4, field_varint(2, 2000) + field_varint(3, 200) + field_varint(5, 8000) + field_varint(9, 1234)) + field_bytes(19, b"gemini-4-argon") + field_bytes(21, b"Gemini 4 Argon (Medium)"))

cr = sqlite3.connect(db_path)
cr.execute("BEGIN").fetchall()
cw = sqlite3.connect(db_path)
cw.execute("PRAGMA wal_autocheckpoint=0")
cw.execute("INSERT INTO gen_metadata (bytes) VALUES (?)", (blob,))
cw.commit()
cw.close()
ready_p.write_text("1")
for _ in range(100):
    if done_p.exists(): break
    time.sleep(0.05)
cr.close()
PYEOF
WAL_PID=$!
for _ in $(seq 1 50); do [ -f "$WAL_HOLD_READY" ] && break; sleep 0.05; done

SIDECAR_OUT="$JB_DIR/usage_logs/.sub_${ROOT_SID}.json"
"$JB_DIR/lib/subagent_sync.py" \
  --sid "$ROOT_SID" \
  --brain-dir "$BRAIN_DIR" \
  --conv-dir "$CONV_DIR" \
  --prices "$JB_DIR/prices.json" \
  --out "$SIDECAR_OUT" \
  --now "$TODAY_D 12:00"
touch "$WAL_HOLD_DONE"
wait "$WAL_PID" 2>/dev/null || true

assert_eq "subagent_sync creates sidecar" "true" "$([ -f "$SIDECAR_OUT" ] && echo true || echo false)"
assert_eq "subagent_sync count is 2 (skips corrupt, avoids cycle)" "2" "$(jq -r '.subagent_count' "$SIDECAR_OUT")"
assert_eq "subagent_sync excludes thoughts usage[9] from output_tokens" "1700" "$(jq -r '.output_tokens' "$SIDECAR_OUT")"
assert_eq "subagent_sync uncached_tokens" "17000" "$(jq -r '.uncached_tokens' "$SIDECAR_OUT")"
assert_eq "subagent_sync cache_tokens" "58000" "$(jq -r '.cache_tokens' "$SIDECAR_OUT")"
# Argon: (12000*2 + 48000*0.5 + 1200*10)/1e6 = 0.060; Flash: (5000*0.75 + 10000*0.1875 + 500*3.75)/1e6 = 0.0075 -> total 0.0675
assert_eq "subagent_sync cost_usd exact" "0.0675" "$(jq -r '.cost_usd' "$SIDECAR_OUT")"

# Statusline non-blocking EOF test with sleeping mock python3 in PATH
MOCK_PY_DIR=$(mktemp -d)
cat << 'SH' > "$MOCK_PY_DIR/python3"
#!/usr/bin/env bash
sleep 5
SH
chmod +x "$MOCK_PY_DIR/python3"
rm -f "$JB_DIR/usage_logs/.sub_${ROOT_SID}.ttl"
rm -rf "$JB_DIR/usage_logs/.sub_${ROOT_SID}.lock"
PAYLOAD_SUB_RUN=$(jq -nc --arg sid "$ROOT_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:5000,total_output_tokens:500,used_percentage:10,current_usage:{input_tokens:2000,cache_read_input_tokens:3000}},cost:{total_usd:0},subagents:[{id:"s1",status:"running"}],terminal_width:120}')
T_START=$(date +%s)
OUT_SUB_BUSY=$(PATH="$MOCK_PY_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$PAYLOAD_SUB_RUN" "$JB_DIR/statusline.sh")
T_END=$(date +%s)
assert_eq "statusline non-blocking <= 2s on sleeping python3" "true" "$([ $((T_END - T_START)) -le 2 ] && echo true || echo false)"
assert_contains "statusline busy shows (Sub: ...)" "(Sub: \$0.068 " "$OUT_SUB_BUSY"
assert_eq "statusline modern busy has Braille spinner" "true" "$(printf '%s' "$OUT_SUB_BUSY" | grep -qE '[⣷⣯⣟⡿⢿⣻⣽⣾]' && echo true || echo false)"

# Plain spinner test
"$JB_DIR/report.sh" set theme plain >/dev/null
OUT_SUB_BUSY_PLAIN=$(printf '%s' "$PAYLOAD_SUB_RUN" | "$JB_DIR/statusline.sh")
assert_eq "statusline plain busy has ASCII spinner" "true" "$(printf '%s' "$OUT_SUB_BUSY_PLAIN" | grep -qE '\(Sub: \$0\.068 [|/\\-]\)' && echo true || echo false)"
"$JB_DIR/report.sh" set theme modern >/dev/null

# Clean up any sleeping mock python3 bg process and lock
pkill -f "$MOCK_PY_DIR/python3" 2>/dev/null || true
rm -rf "$MOCK_PY_DIR" "$JB_DIR/usage_logs/.sub_${ROOT_SID}.lock"

# set status-sub off hides (Sub: ...) while keeping spinner when busy
"$JB_DIR/report.sh" set status-sub off >/dev/null
OUT_SUB_OFF=$(printf '%s' "$PAYLOAD_SUB_RUN" | "$JB_DIR/statusline.sh")
assert_not_contains "status-sub off hides (Sub:" "(Sub:" "$OUT_SUB_OFF"
assert_eq "status-sub off still shows spinner when busy" "true" "$(printf '%s' "$OUT_SUB_OFF" | grep -qE '[⣷⣯⣟⡿⢿⣻⣽⣾]' && echo true || echo false)"
"$JB_DIR/report.sh" set status-sub on >/dev/null

# Zero double-counting across repeated ticks (Pro total_usd == 0 and API total_usd > 0)
PAYLOAD_SUB_DONE=$(jq -nc --arg sid "$ROOT_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:5000,total_output_tokens:500,used_percentage:10,current_usage:{input_tokens:2000,cache_read_input_tokens:3000}},cost:{total_usd:0},subagents:[{id:"s1",status:"completed"}],terminal_width:120}')
printf '%s' "$PAYLOAD_SUB_DONE" | "$JB_DIR/statusline.sh" >/dev/null
COST_1=$(jq -r '.cost_usd' "$JB_DIR/usage_logs/${ROOT_SID}.json")
printf '%s' "$PAYLOAD_SUB_DONE" | "$JB_DIR/statusline.sh" >/dev/null
COST_2=$(jq -r '.cost_usd' "$JB_DIR/usage_logs/${ROOT_SID}.json")
assert_eq "Pro repeated statusline ticks zero double-counting" "$COST_1" "$COST_2"
assert_eq "has_subagents persisted true" "true" "$(jq -r '.has_subagents' "$JB_DIR/usage_logs/${ROOT_SID}.json")"

PAYLOAD_API_SUB='{"session_id":"api-sub-001","model":{"display_name":"Gemini 4 Argon (Medium)"},"context_window":{"total_input_tokens":5000,"total_output_tokens":500,"used_percentage":10,"current_usage":{"input_tokens":2000,"cache_read_input_tokens":3000}},"cost":{"total_usd":0.10,"subagent_usd":0.04},"terminal_width":120}'
printf '%s' "$PAYLOAD_API_SUB" | "$JB_DIR/statusline.sh" >/dev/null
assert_eq "API main_cost_usd decoupled" "true" "$(jq -e '((.main_cost_usd - 0.06) | fabs) < 1e-9' "$JB_DIR/usage_logs/api-sub-001.json")"
assert_eq "API subagent_cost_usd preserved" "true" "$(jq -e '((.subagent_cost_usd - 0.04) | fabs) < 1e-9' "$JB_DIR/usage_logs/api-sub-001.json")"
assert_eq "API cost_usd preserved" "true" "$(jq -e '((.cost_usd - 0.10) | fabs) < 1e-9' "$JB_DIR/usage_logs/api-sub-001.json")"

# Tiny subagent cost <$0.001 formatting
OUT_TINY_SUB=$(printf '%s' '{"session_id":"tiny-sub","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0.002,"subagent_usd":0.0002},"terminal_width":120}' | "$JB_DIR/statusline.sh")
assert_contains "tiny subagent cost formats <$0.001" "(Sub: <\$0.001)" "$OUT_TINY_SUB"
rm -f "$JB_DIR/usage_logs/tiny-sub.json"

# Report tests: split mode tree view, USAGE BY MODEL unique Sess, token & cost equality, combined mode
"$JB_DIR/report.sh" set theme modern >/dev/null
"$JB_DIR/report.sh" set color on >/dev/null
"$JB_DIR/report.sh" set subagent-mode split >/dev/null
REP_SPLIT=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "split KPI shows Main · Sub" "(Main: \$0.071 · Sub: \$0.108)" "$(printf '%s\n' "$REP_SPLIT" | sed $'s/\x1b\\[[0-9;]*m//g')"
assert_contains "split tree shows ├─" "├─ " "$REP_SPLIT"
assert_contains "split tree shows └─" "└─ " "$REP_SPLIT"
assert_contains "split shows Subagent (API) residual" "Subagent (API)" "$REP_SPLIT"
assert_eq "split width 115 raw line <= 160" "true" "$([ "$(printf '%s\n' "$REP_SPLIT" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')" -le 160 ] && echo true || echo false)"
assert_eq "split width 115 unified visible width 103" "103" "$(printf '%s\n' "$REP_SPLIT" | sed $'s/\x1b\\[[0-9;]*m//g' | grep -E '^(╭|│|╰|Model |─|Gemini |Subagent |GRAND |Date |[0-9]{2}-[0-9]{2} |├─ |└─ )' | awk '{print length($0)}' | sort -u)"

# Verify USAGE BY MODEL unique Sess for Gemini 4 Argon (Medium): root-sub-test-001 (parent+2 children) + api-sub-001 = 2 sessions (not 4!)
ARGON_SESS=$(printf '%s\n' "$REP_SPLIT" | sed $'s/\x1b\\[[0-9;]*m//g' | awk '/^USAGE BY MODEL/,/^RECENT SESSIONS/' | grep 'Gemini 4 Argon' | awk '{print $5}')
assert_eq "USAGE BY MODEL counts unique root_sid Sess (2)" "2" "$ARGON_SESS"

# Verify KPI Est. Cost == GRAND TOTAL
KPI_SPEND=$(printf '%s\n' "$REP_SPLIT" | sed $'s/\x1b\\[[0-9;]*m//g' | grep 'Est. Cost:' | sed -n 's/.*Est\. Cost: ~\?\([^ ]*\).*/\1/p')
GRAND_SPEND=$(printf '%s\n' "$REP_SPLIT" | sed $'s/\x1b\\[[0-9;]*m//g' | grep '^GRAND TOTAL' | awk '{print $NF}')
assert_eq "KPI Est. Cost == GRAND TOTAL" "$KPI_SPEND" "$GRAND_SPEND"

# Plain split mode uses |- prefix and | separator
"$JB_DIR/report.sh" set theme plain >/dev/null
REP_SPLIT_PLAIN=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "plain split uses |- prefix" "|- " "$REP_SPLIT_PLAIN"
assert_contains "plain split KPI uses | separator" "(Main: \$0.071 | Sub: \$0.108)" "$REP_SPLIT_PLAIN"
"$JB_DIR/report.sh" set theme modern >/dev/null

# Combined mode merges children into parent row, keeps USAGE BY MODEL identical
"$JB_DIR/report.sh" set subagent-mode combined >/dev/null
REP_COMB=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_not_contains "combined mode omits ├─" "├─ " "$REP_COMB"
assert_not_contains "combined mode omits Main · Sub in KPI" "(Main:" "$REP_COMB"
GRAND_COMB=$(printf '%s\n' "$REP_COMB" | sed $'s/\x1b\\[[0-9;]*m//g' | grep '^GRAND TOTAL' | awk '{print $NF}')
assert_eq "combined GRAND TOTAL == split GRAND TOTAL" "$GRAND_SPEND" "$GRAND_COMB"
"$JB_DIR/report.sh" set subagent-mode split >/dev/null

# On-read sync in report.sh refreshes missing sidecar for has_subagents: true, ignores legacy without has_subagents
rm -f "$SIDECAR_OUT"
cat << JSON > "$JB_DIR/usage_logs/legacy-no-sub.json"
{"timestamp":"$TODAY_D 11:00","session_id":"legacy-no-sub","model":"Flash","input_tokens":100,"uncached_tokens":100,"cache_tokens":0,"output_tokens":10,"cost_usd":0.001}
JSON
"$JB_DIR/report.sh" all >/dev/null
assert_eq "report.sh on-read sync recreated missing sidecar" "true" "$([ -f "$SIDECAR_OUT" ] && echo true || echo false)"
assert_eq "report.sh does not backfill legacy session" "false" "$([ -f "$JB_DIR/usage_logs/.sub_legacy-no-sub.json" ] && echo true || echo false)"

# CLI validation for subagent-mode and status-sub
for bad_sub in "set subagent-mode bogus" "set status-sub bogus"; do
  if "$JB_DIR/report.sh" $bad_sub >/dev/null 2>&1; then
    echo "FAIL: '$bad_sub' should exit 1" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done

# Additional edge-case tests: subagent_sync.py path traversal, depth>5, malformed JSON/prices, protobuf edge cases
PY_EDGE_OUT=$(PYTHONPATH="$REPO_DIR/lib" python3 -B - "$TMP_HOME" "$JB_DIR/prices.json" << 'PYEOF'
import json, sqlite3, tempfile
from pathlib import Path
import subagent_sync as ss

with tempfile.TemporaryDirectory() as td:
    root = Path(td)
    brain = root / "brain"
    conv = root / "conv"
    conv.mkdir()

    # Path traversal & invalid JSON & missing DB & depth > 5
    sid = "edge-root"
    (brain / sid / ".system_generated" / "subagents").mkdir(parents=True)
    (brain / sid / ".system_generated" / "subagents" / "trav.json").write_text(json.dumps({"conversationId": "../../etc/passwd"}))
    (brain / sid / ".system_generated" / "subagents" / "badutf8.json").write_bytes(b"\xff\xfe{")
    (brain / sid / ".system_generated" / "subagents" / "nodb.json").write_text("{}")

    # Depth 1..6 chain
    cur = sid
    for d in range(1, 7):
        nxt = f"d{d}"
        (brain / cur / ".system_generated" / "subagents").mkdir(parents=True, exist_ok=True)
        (brain / cur / ".system_generated" / "subagents" / f"{nxt}.json").write_text(json.dumps({"conversationId": nxt}))
        cur = nxt
    disc = [x[0] for x in ss.discover_subagents(brain, sid, max_depth=5)]
    assert "d5" in disc and "d6" not in disc, f"depth failed: {disc}"
    assert not any("passwd" in x for x in disc), f"traversal leaked: {disc}"

    # Malformed prices.json, missing prices, non-dict models, null/invalid rates, match_rate fallback
    bad_p = root / "bad_prices.json"
    bad_p.write_text("[1,2,3]")
    rules, def_r = ss.load_prices(bad_p)
    assert rules == [] and def_r["in"] == 2.0
    assert ss.load_prices(root / "missing.json") == ([], ss.DEFAULT_RATE)
    corrupt_p = root / "corrupt_prices.json"
    corrupt_p.write_text("{")
    assert ss.load_prices(corrupt_p) == ([], ss.DEFAULT_RATE)
    non_utf8_p = root / "badutf8_prices.json"
    non_utf8_p.write_bytes(b"\xff\xfe")
    assert ss.load_prices(non_utf8_p) == ([], ss.DEFAULT_RATE)
    nondict_m = root / "nondict_models.json"
    nondict_m.write_text(json.dumps({"models": []}))
    assert ss.load_prices(nondict_m) == ([], ss.DEFAULT_RATE)
    nondict_def = root / "nondict_def.json"
    nondict_def.write_text(json.dumps({"models": {"default": "bad", "bad_entry": "x", "flash": {"in": 1, "cached": 0.2, "out": 2}}}))
    r2, d2 = ss.load_prices(nondict_def)
    assert len(r2) == 1 and d2 == ss.DEFAULT_RATE
    assert ss.match_rate("unknown-model", r2, d2) == d2
    assert ss._safe_float(None, 2.0) == 2.0
    assert ss._safe_float(True, 2.0) == 2.0
    assert ss._safe_float("nan", 2.0) == 2.0
    assert ss._safe_float("inf", 2.0) == 2.0
    assert ss._safe_float("abc", 2.0) == 2.0
    assert ss._safe_float([], 2.0) == 2.0
    assert ss._safe_float("1.5", 2.0) == 1.5

    # Trailing newline ID rejected, non-dict subagent JSON, invalid stem, invalid root_sid
    assert ss.discover_subagents(brain, "bad\n", max_depth=5) == []
    (brain / sid / ".system_generated" / "subagents" / "nondict.json").write_text("[]")
    (brain / sid / ".system_generated" / "subagents" / "bad.stem!.json").write_text("{}")

    # Protobuf edge cases: top-level overlong tag, truncated varint, wire types 1/2/5, field_num 0, invalid wire type 3, non-varint in usage, model fallbacks
    assert ss.parse_gen_metadata_blob(b"\x80" * 11) == []
    assert ss.read_varint(b"\x80" * 11, 0)[0] is None
    assert ss.parse_gen_metadata_blob(b"\x08\x80") == []
    assert ss.parse_gen_metadata_blob(b"\x00\x01") == []
    assert ss.parse_gen_metadata_blob(b"\x0b") == []
    assert ss.parse_gen_metadata_blob(b"\x09\x00\x00") == []
    assert ss.parse_gen_metadata_blob(b"\x0d\x00\x00") == []
    assert ss.parse_gen_metadata_blob(b"\x0a\x80") == []
    assert ss.parse_gen_metadata_blob(b"\x0a\x05\x01") == []
    # wire type 1 (8 bytes) + wire type 5 (4 bytes) + field 1 with 0-token turn
    blob_wt = b"\x09" + (b"\x00" * 8) + b"\x0d" + (b"\x00" * 4) + b"\x0a\x02\x98\x01"
    assert ss.parse_gen_metadata_blob(blob_wt) == []
    # usage with non-varint field + model_key only fallback + Unknown fallback
    def vi(n):
        o = bytearray()
        while True:
            b = n & 0x7F; n >>= 7
            o.append(b | 0x80 if n else b)
            if not n: return bytes(o)
    def fb(f, d): return vi((f << 3) | 2) + vi(len(d)) + d
    def fv(f, v): return vi((f << 3) | 0) + vi(v)
    u_blob = fv(2, 10) + fb(3, b"x")
    t_key_only = ss.parse_gen_metadata_blob(fb(1, fb(4, u_blob) + fb(19, b"mkey")))
    assert t_key_only[0][0] == "mkey"
    t_unk = ss.parse_gen_metadata_blob(fb(1, fb(4, u_blob)))
    assert t_unk[0][0] == "Unknown"

    # DB with NULL bytes column + extra blob column (must NOT misparse extra blob)
    null_db = conv / "d1.db"
    c = sqlite3.connect(null_db)
    c.execute("CREATE TABLE gen_metadata (id INTEGER PRIMARY KEY, bytes BLOB, extra BLOB)")
    c.execute("INSERT INTO gen_metadata (bytes, extra) VALUES (NULL, ?)", (b"\x0a\x05\x22\x02\x10\x05\x00",))
    c.commit()
    c.close()
    assert ss.read_gen_metadata_rows(null_db) == []

    # Table without 'bytes' column falls back to first BLOB column
    nobytes_db = conv / "d2.db"
    cnb = sqlite3.connect(nobytes_db)
    cnb.execute("CREATE TABLE gen_metadata (id INTEGER PRIMARY KEY, payload BLOB)")
    cnb.execute("INSERT INTO gen_metadata (payload) VALUES (?)", (fb(1, fb(4, fv(2, 100))),))
    cnb.commit()
    cnb.close()
    assert len(ss.read_gen_metadata_rows(nobytes_db)) == 1

    # format_timestamp fallbacks: missing db -> json_path -> fallback_now
    jf_only = root / "only.json"
    jf_only.write_text("{}")
    assert ss.format_timestamp(root / "missing.db", jf_only, "1999-01-01 00:00") != "1999-01-01 00:00"
    assert ss.format_timestamp(root / "missing.db", root / "missing.json", "1999-01-01 00:00") == "1999-01-01 00:00"

    res = ss.sync_subagents(sid, brain, conv, bad_p, root / "out.json", "2026-11-22 12:00")
    assert res["subagent_count"] == 1
    print("OK")
PYEOF
)
assert_eq "subagent_sync.py edge cases" "OK" "$PY_EDGE_OUT"

# jenbach_maybe_sync_subagents TTL hit, expired TTL, missing sidecar, sig-change bypass, active lock skip, stale lock recovery (no ts)
SYNC_TEST_DIR=$(mktemp -d)
(
  . "$JB_DIR/lib/auto_update.sh"
  NOW_EP=$(date +%s)
  # Early returns for none / 0_0
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "none" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_0" "2026-11-22 12:00"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s0" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "0_0" "2026-11-22 12:00"
  [ ! -d "$SYNC_TEST_DIR/.sub_none.lock" ] && [ ! -d "$SYNC_TEST_DIR/.sub_s0.lock" ] || exit 1

  # TTL hit with matching sig -> does not create lock
  printf '%s %s\n' "$((NOW_EP + 60))" "1_0" > "$SYNC_TEST_DIR/.sub_s1.ttl"
  printf '{}\n' > "$SYNC_TEST_DIR/.sub_s1.json"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s1" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_0" "2026-11-22 12:00"
  [ ! -d "$SYNC_TEST_DIR/.sub_s1.lock" ] || exit 1

  # Expired TTL -> re-triggers sync
  printf '%s %s\n' "$((NOW_EP - 10))" "1_0" > "$SYNC_TEST_DIR/.sub_s1.ttl"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s1" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_0" "2026-11-22 12:00"
  for _ in $(seq 1 30); do
    _ttl_v=$(cat "$SYNC_TEST_DIR/.sub_s1.ttl" 2>/dev/null || echo "0 0")
    [ "${_ttl_v%% *}" -gt "$NOW_EP" ] && break
    sleep 0.05
  done
  _ttl_v=$(cat "$SYNC_TEST_DIR/.sub_s1.ttl")
  [ "${_ttl_v%% *}" -gt "$NOW_EP" ] || exit 1

  # Valid TTL with missing sidecar -> re-triggers sync
  printf '%s %s\n' "$((NOW_EP + 60))" "1_0" > "$SYNC_TEST_DIR/.sub_s1m.ttl"
  rm -f "$SYNC_TEST_DIR/.sub_s1m.json"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s1m" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_0" "2026-11-22 12:00"
  for _ in $(seq 1 30); do [ -f "$SYNC_TEST_DIR/.sub_s1m.json" ] && [ ! -d "$SYNC_TEST_DIR/.sub_s1m.lock" ] && break; sleep 0.05; done
  [ -f "$SYNC_TEST_DIR/.sub_s1m.json" ] || exit 1

  # Valid TTL + existing sidecar + changed SUB_SIG -> bypasses TTL and syncs
  printf '%s %s\n' "$((NOW_EP + 60))" "1_0" > "$SYNC_TEST_DIR/.sub_s1m.ttl"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s1m" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_1" "2026-11-22 12:00"
  for _ in $(seq 1 30); do
    _ttl_sig=$(cat "$SYNC_TEST_DIR/.sub_s1m.ttl" 2>/dev/null || echo "")
    [ "${_ttl_sig#* }" = "1_1 0" ] && break
    sleep 0.05
  done
  _ttl_sig=$(cat "$SYNC_TEST_DIR/.sub_s1m.ttl")
  [ "${_ttl_sig#* }" = "1_1 0" ] || exit 1

  # Active lock (<= 30s) -> returns 0 without overwriting TTL
  mkdir -p "$SYNC_TEST_DIR/.sub_s2.lock"
  printf '%s\n' "$NOW_EP" > "$SYNC_TEST_DIR/.sub_s2.lock/ts"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s2" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_1" "2026-11-22 12:00"
  [ ! -f "$SYNC_TEST_DIR/.sub_s2.ttl" ] || exit 1
  rm -rf "$SYNC_TEST_DIR/.sub_s2.lock"

  # Stale lock (> 30s) with ts and without ts (stat mtime fallback) -> recovers lock and spawns bg sync
  mkdir -p "$SYNC_TEST_DIR/.sub_s3.lock"
  printf '%s\n' "$((NOW_EP - 100))" > "$SYNC_TEST_DIR/.sub_s3.lock/ts"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s3" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_1" "2026-11-22 12:00"
  for _ in $(seq 1 30); do [ -f "$SYNC_TEST_DIR/.sub_s3.ttl" ] && break; sleep 0.05; done
  [ -f "$SYNC_TEST_DIR/.sub_s3.ttl" ] || exit 1

  mkdir -p "$SYNC_TEST_DIR/.sub_s4.lock"
  touch -d "2020-01-01 00:00:00" "$SYNC_TEST_DIR/.sub_s4.lock"
  jenbach_maybe_sync_subagents "$SYNC_TEST_DIR" "s4" "$HOME/.gemini/antigravity-cli" "$JB_DIR/prices.json" "$JB_DIR/lib" "1_1" "2026-11-22 12:00"
  for _ in $(seq 1 30); do [ -f "$SYNC_TEST_DIR/.sub_s4.ttl" ] && break; sleep 0.05; done
  [ -f "$SYNC_TEST_DIR/.sub_s4.ttl" ] || exit 1
)
assert_eq "jenbach_maybe_sync_subagents TTL/lock branches" "0" "$?"
rm -rf "$SYNC_TEST_DIR"

# Statusline narrow (<75) + zero-cost busy + non-array .subagents + legacy $prev + status-sub off idle + API total <= sub_cost
OUT_NAR_BUSY=$(printf '%s' "$PAYLOAD_SUB_RUN" | jq -c '. + {terminal_width: 60}' | "$JB_DIR/statusline.sh")
assert_not_contains "narrow busy hides (Sub: text" "(Sub:" "$OUT_NAR_BUSY"
assert_eq "narrow busy shows spinner" "true" "$(printf '%s' "$OUT_NAR_BUSY" | grep -qE '[⣷⣯⣟⡿⢿⣻⣽⣾]' && echo true || echo false)"

OUT_NAR_IDLE=$(printf '%s' "$PAYLOAD_SUB_DONE" | jq -c '. + {terminal_width: 60}' | "$JB_DIR/statusline.sh")
assert_not_contains "narrow idle hides (Sub: text" "(Sub:" "$OUT_NAR_IDLE"

OUT_BAD_SUB=$(printf '%s' '{"session_id":"bad-sub-arr","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0.01},"subagents":{"not":"array"},"terminal_width":120}' | "$JB_DIR/statusline.sh")
assert_contains "non-array .subagents still preserves session_id" "Flash" "$OUT_BAD_SUB"
assert_eq "non-array .subagents writes session log" "true" "$([ -f "$JB_DIR/usage_logs/bad-sub-arr.json" ] && echo true || echo false)"
rm -f "$JB_DIR/usage_logs/bad-sub-arr.json"

"$JB_DIR/report.sh" set status-sub off >/dev/null
for _ in $(seq 1 40); do [ ! -d "$JB_DIR/usage_logs/.sub_${ROOT_SID}.lock" ] && break; sleep 0.05; done
printf '%s %s\n' "$(( $(date +%s) + 60 ))" "1_1" > "$JB_DIR/usage_logs/.sub_${ROOT_SID}.ttl"
OUT_OFF_IDLE=$(printf '%s' "$PAYLOAD_SUB_DONE" | "$JB_DIR/statusline.sh")
assert_not_contains "status-sub off idle hides (Sub:" "(Sub:" "$OUT_OFF_IDLE"
assert_eq "status-sub off idle has no spinner" "false" "$(jq -rn --arg s "$OUT_OFF_IDLE" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"
"$JB_DIR/report.sh" set status-sub on >/dev/null

# Legacy $prev without main_cost_usd (both orig_cost >= orig_sub and orig_cost < orig_sub)
cat << JSON > "$JB_DIR/usage_logs/leg-prev.json"
{"timestamp":"$TODAY_D 10:00","session_id":"leg-prev","last_turn_sig":"100_0_0","last_tot_in":100,"model":"Flash","uncached_tokens":100,"cache_tokens":0,"output_tokens":10,"cost_usd":0.02,"subagent_cost_usd":0.05}
JSON
printf '%s' '{"session_id":"leg-prev","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0},"terminal_width":120}' | "$JB_DIR/statusline.sh" >/dev/null
assert_eq "legacy prev orig_cost < orig_sub derives main_cost_usd=0.02" "true" "$(jq -e '((.main_cost_usd - 0.02) | fabs) < 1e-9' "$JB_DIR/usage_logs/leg-prev.json")"
rm -f "$JB_DIR/usage_logs/leg-prev.json"

# Report on-read stale refresh when .sub_<sid>.json exists but DB is newer, plus <$0.001 KPI subagent
sleep 1
touch "$CONV_DIR/$SUB1_ID.db"
"$JB_DIR/report.sh" all >/dev/null
assert_eq "report.sh refreshes stale existing sidecar" "true" "$([ "$SIDECAR_OUT" -nt "$CONV_DIR/$SUB1_ID.db" ] || [ ! "$CONV_DIR/$SUB1_ID.db" -nt "$SIDECAR_OUT" ] && echo true || echo false)"

OUT_ZERO_BUSY=$(printf '%s' '{"session_id":"zero-busy","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0},"subagents":[{"id":"a","status":"running"}],"terminal_width":120}' | "$JB_DIR/statusline.sh")
assert_contains "zero-cost busy shows (sp 1 sub)" "1 sub)" "$OUT_ZERO_BUSY"
OUT_ZERO_BUSY_NAR=$(printf '%s' '{"session_id":"zero-busy","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0},"subagents":[{"id":"a","status":"running"}],"terminal_width":60}' | "$JB_DIR/statusline.sh")
assert_not_contains "zero-cost busy narrow hides 1 sub)" "1 sub)" "$OUT_ZERO_BUSY_NAR"
assert_eq "zero-cost busy narrow shows spinner" "true" "$(jq -rn --arg s "$OUT_ZERO_BUSY_NAR" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"
rm -f "$JB_DIR/usage_logs/zero-busy.json"

# Report: KPI <$0.001 subagent + residual Subagent (API) when sub_records_sum > 0 + nested _nsj staleness
TINY_DIR=$(mktemp -d)
HOME_BAK="$HOME"
export HOME="$TINY_DIR"
"$REPO_DIR/install.sh" >/dev/null
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$TINY_DIR/.gemini/antigravity-cli/jenbach/.prices_next_check"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$TINY_DIR/.gemini/antigravity-cli/jenbach/.app_update_next_check"
cat << JSON > "$TINY_DIR/.gemini/antigravity-cli/jenbach/usage_logs/tiny_kpi.json"
{"timestamp":"$TODAY_D 12:00","session_id":"tiny_kpi","model":"Flash","uncached_tokens":100,"cache_tokens":0,"output_tokens":10,"main_cost_usd":0.0002,"subagent_cost_usd":0.0052,"cost_usd":0.0054,"has_subagents":true,"subagent_records":[{"session_id":"s1","timestamp":"$TODAY_D 12:00","model":"Flash","uncached_tokens":100,"cache_tokens":0,"output_tokens":10,"cost_usd":0.0002}]}
JSON
REP_TINY_RES=$(JENBACH_WIDTH=115 "$TINY_DIR/.gemini/antigravity-cli/jenbach/report.sh" all)
assert_contains "KPI formats tiny main <$0.001" "Main: <\$0.001" "$REP_TINY_RES"
assert_contains "residual > 0.0005 on top of subagent_records emits Subagent (API)" "Subagent (API)" "$REP_TINY_RES"
export HOME="$HOME_BAK"
rm -rf "$TINY_DIR"

OUT_API_LE=$(printf '%s' '{"session_id":"api-le","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0.02,"subagent_usd":0.05},"terminal_width":120}' | "$JB_DIR/statusline.sh")
assert_eq "API total <= sub_cost clamps main=0 and fcost=sub" "0 0.05" "$(jq -r '"\(.main_cost_usd) \(.cost_usd)"' "$JB_DIR/usage_logs/api-le.json")"
rm -f "$JB_DIR/usage_logs/api-le.json"

# Corrupt sidecar for one session must not discard valid sidecars for other sessions
printf '{corrupt' > "$JB_DIR/usage_logs/.sub_corrupt-sess.json"
cat << JSON > "$JB_DIR/usage_logs/corrupt-sess.json"
{"timestamp":"$TODAY_D 10:00","session_id":"corrupt-sess","model":"Flash","input_tokens":100,"uncached_tokens":100,"cache_tokens":0,"output_tokens":10,"cost_usd":0.001,"has_subagents":true}
JSON
REP_CORRUPT_SC=$(JENBACH_WIDTH=115 "$JB_DIR/report.sh" all)
assert_contains "corrupt sidecar does not drop other session Subagent split" "Sub: \$0.108)" "$(printf '%s\n' "$REP_CORRUPT_SC" | sed $'s/\x1b\\[[0-9;]*m//g')"
rm -f "$JB_DIR/usage_logs/corrupt-sess.json" "$JB_DIR/usage_logs/.sub_corrupt-sess.json"

# Missing python3 graceful degradation
NO_PY_DIR=$(mktemp -d)
for bin in bash jq grep awk sed tr date cat mkdir rm mv; do
  bpath=$(command -v "$bin" 2>/dev/null || true)
  [ -n "$bpath" ] && ln -sf "$bpath" "$NO_PY_DIR/$bin"
done
OUT_NOPY=$(PATH="$NO_PY_DIR" "$JB_DIR/report.sh" info)
assert_contains "report info without python3 shows not found" "python3=not found" "$OUT_NOPY"
OUT_SL_NOPY=$(printf '%s' "$PAYLOAD_SUB_RUN" | PATH="$NO_PY_DIR" "$JB_DIR/statusline.sh")
assert_contains "statusline without python3 still renders" "Gemini 4 Argon" "$OUT_SL_NOPY"
rm -rf "$NO_PY_DIR"

# USER_INPUT prompt counting, 10-block KPI bar, and Msgs column tests
PROMPT_DIR=$(mktemp -d)
HOME_BAK="$HOME"
export HOME="$PROMPT_DIR"
"$REPO_DIR/install.sh" >/dev/null
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/.prices_next_check"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/.app_update_next_check"
P_BRAIN="$PROMPT_DIR/.gemini/antigravity-cli/brain"
P_LOGS="$PROMPT_DIR/.gemini/antigravity-cli/jenbach/usage_logs"
mkdir -p "$P_BRAIN/p_sess_01/.system_generated/logs"
cat << 'JSONL' > "$P_BRAIN/p_sess_01/.system_generated/logs/transcript.jsonl"
{"type":"USER_INPUT","content":"hello"}
"USER_INPUT"
["USER_INPUT"]
123
null
{"type":"PLANNER_RESPONSE","content":"{\"type\":\"USER_INPUT\"}"}
{"type":"USER_INPUT","content":"second"}
{"type":"USER_INPUT","content":"third"}
{"type":"USER_INPUT","content":"truncated
JSONL
P_PAYLOAD='{"session_id":"p_sess_01","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":10,"current_usage":{"input_tokens":500,"cache_read_input_tokens":500}},"cost":{"total_usd":0.01},"terminal_width":120}'
printf '%s' "$P_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline counts 3 valid USER_INPUT lines" "3" "$(jq -r '.user_prompts' "$P_LOGS/p_sess_01.json")"

# Idle tick when transcript.jsonl is older than log file skips re-parsing
cat << 'JSONL' >> "$P_BRAIN/p_sess_01/.system_generated/logs/transcript.jsonl"
{"type":"USER_INPUT","content":"fourth"}
JSONL
touch -d "2020-01-01 00:00:00" "$P_BRAIN/p_sess_01/.system_generated/logs/transcript.jsonl"
printf '%s' "$P_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline skips re-parse when transcript older than log" "3" "$(jq -r '.user_prompts' "$P_LOGS/p_sess_01.json")"

# Newer transcript updates user_prompts monotonically to 4
touch -d "2030-01-01 00:00:00" "$P_BRAIN/p_sess_01/.system_generated/logs/transcript.jsonl"
printf '%s' "$P_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline updates user_prompts when transcript newer" "4" "$(jq -r '.user_prompts' "$P_LOGS/p_sess_01.json")"

# Monotonicity: truncated transcript does not reduce user_prompts
printf '{"type":"USER_INPUT","content":"only one"}\n' > "$P_BRAIN/p_sess_01/.system_generated/logs/transcript.jsonl"
touch -d "2035-01-01 00:00:00" "$P_BRAIN/p_sess_01/.system_generated/logs/transcript.jsonl"
printf '%s' "$P_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline preserves max user_prompts monotonically" "4" "$(jq -r '.user_prompts' "$P_LOGS/p_sess_01.json")"

# Test .transcript_path payload override
CUSTOM_TP="$PROMPT_DIR/custom_transcript.jsonl"
printf '{"type":"USER_INPUT","content":"a"}\n{"type":"USER_INPUT","content":"b"}\n' > "$CUSTOM_TP"
P_TP_PAYLOAD=$(printf '{"session_id":"p_tp_01","transcript_path":"%s","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":500,"total_output_tokens":50,"used_percentage":5,"current_usage":{"input_tokens":250,"cache_read_input_tokens":250}},"cost":{"total_usd":0.005},"terminal_width":120}' "$CUSTOM_TP")
printf '%s' "$P_TP_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline uses .transcript_path payload override" "2" "$(jq -r '.user_prompts' "$P_LOGS/p_tp_01.json")"

# Test statusline backfill when log lacks user_prompts even if transcript is older
mkdir -p "$P_BRAIN/p_backfill_01/.system_generated/logs"
printf '{"type":"USER_INPUT","content":"x"}\n{"type":"USER_INPUT","content":"y"}\n' > "$P_BRAIN/p_backfill_01/.system_generated/logs/transcript.jsonl"
touch -d "2020-01-01 00:00:00" "$P_BRAIN/p_backfill_01/.system_generated/logs/transcript.jsonl"
cat << JSON > "$P_LOGS/p_backfill_01.json"
{"timestamp":"$TODAY_D 10:00","session_id":"p_backfill_01","last_turn_sig":"500_250_250","last_tot_in":500,"model":"Flash","input_tokens":500,"uncached_tokens":250,"cache_tokens":250,"cache_pct":50,"output_tokens":50,"main_cost_usd":0.005,"subagent_cost_usd":0,"cost_usd":0.005,"has_subagents":false,"subagent_records":[]}
JSON
P_BF_PAYLOAD='{"session_id":"p_backfill_01","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":500,"total_output_tokens":50,"used_percentage":5,"current_usage":{"input_tokens":250,"cache_read_input_tokens":250}},"cost":{"total_usd":0.005},"terminal_width":120}'
printf '%s' "$P_BF_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline backfills missing user_prompts even when transcript is older" "2" "$(jq -r '.user_prompts' "$P_LOGS/p_backfill_01.json")"

# Test statusline with 0 USER_INPUT lines writes user_prompts: 0, and repairs non-numeric prev.user_prompts
mkdir -p "$P_BRAIN/p_zero_sl/.system_generated/logs"
printf '{"type":"PLANNER_RESPONSE","content":"hi"}\n' > "$P_BRAIN/p_zero_sl/.system_generated/logs/transcript.jsonl"
P_ZSL_PAYLOAD='{"session_id":"p_zero_sl","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":500,"total_output_tokens":50,"used_percentage":5,"current_usage":{"input_tokens":250,"cache_read_input_tokens":250}},"cost":{"total_usd":0.005},"terminal_width":120}'
printf '%s' "$P_ZSL_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline with 0 USER_INPUT writes user_prompts=0" "0" "$(jq -r '.user_prompts' "$P_LOGS/p_zero_sl.json")"

mkdir -p "$P_BRAIN/p_repair_sl/.system_generated/logs"
printf '{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n' > "$P_BRAIN/p_repair_sl/.system_generated/logs/transcript.jsonl"
cat << JSON > "$P_LOGS/p_repair_sl.json"
{"timestamp":"$TODAY_D 10:00","session_id":"p_repair_sl","last_turn_sig":"500_250_250","last_tot_in":500,"model":"Flash","input_tokens":500,"uncached_tokens":250,"cache_tokens":250,"cache_pct":50,"output_tokens":50,"main_cost_usd":0.005,"subagent_cost_usd":0,"cost_usd":0.005,"has_subagents":false,"subagent_records":[],"user_prompts":"bad"}
JSON
touch -d "2030-01-01 00:00:00" "$P_BRAIN/p_repair_sl/.system_generated/logs/transcript.jsonl"
P_REP_PAYLOAD='{"session_id":"p_repair_sl","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":500,"total_output_tokens":50,"used_percentage":5,"current_usage":{"input_tokens":250,"cache_read_input_tokens":250}},"cost":{"total_usd":0.005},"terminal_width":120}'
printf '%s' "$P_REP_PAYLOAD" | "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/statusline.sh" >/dev/null
assert_eq "statusline repairs non-numeric prev.user_prompts" "2" "$(jq -r '.user_prompts' "$P_LOGS/p_repair_sl.json")"

# Session named "brain" must not break /brain/ path extraction
mkdir -p "$P_BRAIN/brain/.system_generated/logs"
printf '{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n' > "$P_BRAIN/brain/.system_generated/logs/transcript.jsonl"
cat << JSON > "$P_LOGS/brain.json"
{"timestamp":"$TODAY_D 10:02","session_id":"brain","model":"Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010}
JSON

# Legacy session without user_prompts + child subagent record, plus newer transcript increasing user_prompts and 0-prompt parent
mkdir -p "$P_BRAIN/p_legacy_01/.system_generated/logs"
cat << 'JSONL' > "$P_BRAIN/p_legacy_01/.system_generated/logs/transcript.jsonl"
{"type":"USER_INPUT","content":"one"}
{"type":"PLANNER_RESPONSE","content":"{\"type\":\"USER_INPUT\"}"}
{"type":"USER_INPUT","content":"two"}
{"type":"USER_INPUT","content":"three"}
{"type":"USER_INPUT","truncated
JSONL
cat << JSON > "$P_LOGS/p_legacy_01.json"
{"timestamp":"$TODAY_D 11:00","session_id":"p_legacy_01","model":"Gemini 4 Hydrogen (Medium)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.050,"subagent_cost_usd":0.010,"cost_usd":0.060,"has_subagents":true,"subagent_records":[{"session_id":"p_sub_01","timestamp":"$TODAY_D 11:01","model":"Gemini 4 Flash (Low)","uncached_tokens":500,"cache_tokens":500,"output_tokens":50,"cost_usd":0.010}]}
JSON

mkdir -p "$P_BRAIN/p_inc_01/.system_generated/logs"
cat << JSON > "$P_LOGS/p_inc_01.json"
{"timestamp":"$TODAY_D 11:05","session_id":"p_inc_01","model":"Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"user_prompts":3}
JSON
printf '{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n' > "$P_BRAIN/p_inc_01/.system_generated/logs/transcript.jsonl"
touch -d "2030-01-01 00:00:00" "$P_BRAIN/p_inc_01/.system_generated/logs/transcript.jsonl"

cat << JSON > "$P_LOGS/p_zero_01.json"
{"timestamp":"$TODAY_D 10:30","session_id":"p_zero_01","model":"Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"user_prompts":0}
JSON

# Report monotonicity (newer shrunk transcript keeps higher user_prompts) and skip-reparse (older transcript skipped)
mkdir -p "$P_BRAIN/p_mono_01/.system_generated/logs"
cat << JSON > "$P_LOGS/p_mono_01.json"
{"timestamp":"$TODAY_D 10:20","session_id":"p_mono_01","model":"Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"user_prompts":4}
JSON
printf '{"type":"USER_INPUT"}\n' > "$P_BRAIN/p_mono_01/.system_generated/logs/transcript.jsonl"
touch -d "2030-01-01 00:00:00" "$P_BRAIN/p_mono_01/.system_generated/logs/transcript.jsonl"

mkdir -p "$P_BRAIN/p_skip_01/.system_generated/logs"
cat << JSON > "$P_LOGS/p_skip_01.json"
{"timestamp":"$TODAY_D 10:10","session_id":"p_skip_01","model":"Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"user_prompts":2}
JSON
printf '{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n' > "$P_BRAIN/p_skip_01/.system_generated/logs/transcript.jsonl"
touch -d "2020-01-01 00:00:00" "$P_BRAIN/p_skip_01/.system_generated/logs/transcript.jsonl"

# Non-numeric user_prompts and numeric session_id resilience
cat << JSON > "$P_LOGS/p_bad_01.json"
{"timestamp":"$TODAY_D 10:05","session_id":99901,"model":"Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"user_prompts":"bad"}
JSON

REP_PROMPT=$(JENBACH_WIDTH=115 "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/report.sh" all)
assert_contains "KPI cache bar has 10 blocks" "50% ▓▓▓▓▓░░░░░" "$REP_PROMPT"
assert_contains "RECENT SESSIONS header has Msgs column" "Msgs" "$REP_PROMPT"
REP_PROMPT_PLAIN_LINES=$(printf '%s\n' "$REP_PROMPT" | sed $'s/\x1b\\[[0-9;]*m//g')
LEGACY_PARENT_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'p_legacy')
LEGACY_CHILD_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'p_sub_01')
INC_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'p_inc_01')
ZERO_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'p_zero_0')
MONO_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'p_mono_0')
SKIP_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'p_skip_0')
BAD_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep '99901')
BRAIN_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep 'brain')
assert_contains "legacy parent row resolves Msgs=3 from transcript" " 3 " "$LEGACY_PARENT_ROW"
assert_contains "child subagent row shows - in Msgs" " - " "$LEGACY_CHILD_ROW"
assert_contains "newer transcript increases Msgs to 5 on read" " 5 " "$INC_ROW"
assert_contains "0-prompt parent row shows - in Msgs" " - " "$ZERO_ROW"
assert_contains "report preserves higher user_prompts monotonically" " 4 " "$MONO_ROW"
assert_contains "report skips re-parse when transcript older than log" " 2 " "$SKIP_ROW"
assert_contains "non-numeric user_prompts falls back to -" " - " "$BAD_ROW"
assert_contains "session named brain resolves Msgs=2" " 2 " "$BRAIN_ROW"
UNIFIED_W115=$(printf '%s\n' "$REP_PROMPT_PLAIN_LINES" | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |└─ )' | awk '{print length($0)}' | sort -u)
assert_eq "JENBACH_WIDTH=115 unified visible width 103" "103" "$UNIFIED_W115"
MAX_RAW_PROMPT=$(printf '%s\n' "$REP_PROMPT" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
if [ "$MAX_RAW_PROMPT" -le 160 ]; then
  PASS=$((PASS + 1))
else
  echo "FAIL: JENBACH_WIDTH=115 raw chars $MAX_RAW_PROMPT > 160" >&2
  FAIL=$((FAIL + 1))
fi

# Plain and compact KPI bar + combined mode Msgs check
"$PROMPT_DIR/.gemini/antigravity-cli/jenbach/report.sh" set theme plain >/dev/null
"$PROMPT_DIR/.gemini/antigravity-cli/jenbach/report.sh" set subagent-mode combined >/dev/null
REP_PROMPT_PLAIN=$(JENBACH_WIDTH=115 "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/report.sh" all)
assert_contains "plain KPI cache bar has 10 blocks" "50% #####-----" "$REP_PROMPT_PLAIN"
LEGACY_COMBINED_ROW=$(printf '%s\n' "$REP_PROMPT_PLAIN" | grep 'p_legacy')
assert_contains "combined mode parent row shows Msgs=3" " 3 " "$LEGACY_COMBINED_ROW"

"$PROMPT_DIR/.gemini/antigravity-cli/jenbach/report.sh" set theme compact >/dev/null
REP_PROMPT_COMPACT=$(JENBACH_WIDTH=115 "$PROMPT_DIR/.gemini/antigravity-cli/jenbach/report.sh" all)
assert_not_contains "compact KPI omits progress bar" "▓▓" "$REP_PROMPT_COMPACT"
assert_not_contains "compact KPI omits plain progress bar" "##" "$REP_PROMPT_COMPACT"

export HOME="$HOME_BAK"
rm -rf "$PROMPT_DIR"

# 14. user_prompts: 0 self-healing, ($TOTAL) $MAIN Cost column, terminal height auto-fit, and -n/--limit
FIT_DIR=$(mktemp -d)
export HOME="$FIT_DIR"
bash "$REPO_DIR/install.sh" >/dev/null
F_JB="$FIT_DIR/.gemini/antigravity-cli/jenbach"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$F_JB/.prices_next_check"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$F_JB/.app_update_next_check"
F_LOGS="$F_JB/usage_logs"
F_BRAIN="$FIT_DIR/.gemini/antigravity-cli/brain"
mkdir -p "$F_LOGS" "$F_BRAIN"
TODAY_F=$(date +"%Y-%m-%d")

# 14a. statusline.sh user_prompts:0 recovery even when log mtime >= transcript mtime & unreadable transcript_path fallback
mkdir -p "$F_BRAIN/s_heal_01/.system_generated/logs"
printf '{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n' > "$F_BRAIN/s_heal_01/.system_generated/logs/transcript.jsonl"
touch -d "2020-01-01 00:00:00" "$F_BRAIN/s_heal_01/.system_generated/logs/transcript.jsonl"
cat << JSON > "$F_LOGS/s_heal_01.json"
{"timestamp":"$TODAY_F 12:00","session_id":"s_heal_01","last_turn_sig":"100_50","last_tot_in":150,"model":"Gemini 3 Flash","input_tokens":150,"uncached_tokens":100,"cache_tokens":50,"cache_pct":33,"output_tokens":20,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"has_subagents":false,"subagent_records":[],"user_prompts":0}
JSON
touch -d "2025-01-01 00:00:00" "$F_LOGS/s_heal_01.json"
printf '{"session_id":"s_heal_01","transcript_path":"/nonexistent/path/transcript.jsonl","model":{"display_name":"Gemini 3 Flash"},"context_window":{"current_usage":{"input_tokens":100,"cache_read_input_tokens":50,"output_tokens":20}}}\n' | "$F_JB/statusline.sh" >/dev/null
HEALED_UP=$(jq -r '.user_prompts' "$F_LOGS/s_heal_01.json")
assert_eq "statusline.sh heals user_prompts:0 when log mtime > transcript mtime" "3" "$HEALED_UP"

# Empty transcript_path fallback in statusline.sh
cat << JSON > "$F_LOGS/s_heal_02.json"
{"timestamp":"$TODAY_F 12:00","session_id":"s_heal_01","last_turn_sig":"100_50","last_tot_in":150,"model":"Gemini 3 Flash","input_tokens":150,"uncached_tokens":100,"cache_tokens":50,"cache_pct":33,"output_tokens":20,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"has_subagents":false,"subagent_records":[],"user_prompts":0}
JSON
mv "$F_LOGS/s_heal_02.json" "$F_LOGS/s_heal_01.json"
printf '{"session_id":"s_heal_01","transcript_path":"","model":{"display_name":"Gemini 3 Flash"},"context_window":{"current_usage":{"input_tokens":100,"cache_read_input_tokens":50,"output_tokens":20}}}\n' | "$F_JB/statusline.sh" >/dev/null
HEALED_UP_EMPTY=$(jq -r '.user_prompts' "$F_LOGS/s_heal_01.json")
assert_eq "statusline.sh heals user_prompts:0 with empty transcript_path" "3" "$HEALED_UP_EMPTY"
assert_eq "install.sh initializes auto_fit_height to true" "true" "$(jq -r '.auto_fit_height' "$F_JB/report_config.json")"

# Directory and 0-byte transcript_path fallback in statusline.sh
mkdir -p "$FIT_DIR/dir_transcript"
: > "$FIT_DIR/empty_transcript.jsonl"
jq '.user_prompts = 0' "$F_LOGS/s_heal_01.json" > "$F_LOGS/s_heal_01.tmp" && mv "$F_LOGS/s_heal_01.tmp" "$F_LOGS/s_heal_01.json"
printf '{"session_id":"s_heal_01","transcript_path":"%s","model":{"display_name":"Gemini 3 Flash"},"context_window":{"current_usage":{"input_tokens":100,"cache_read_input_tokens":50,"output_tokens":20}}}\n' "$FIT_DIR/dir_transcript" | "$F_JB/statusline.sh" >/dev/null
assert_eq "statusline.sh heals user_prompts:0 when transcript_path is a directory" "3" "$(jq -r '.user_prompts' "$F_LOGS/s_heal_01.json")"

jq '.user_prompts = 0' "$F_LOGS/s_heal_01.json" > "$F_LOGS/s_heal_01.tmp" && mv "$F_LOGS/s_heal_01.tmp" "$F_LOGS/s_heal_01.json"
printf '{"session_id":"s_heal_01","transcript_path":"%s","model":{"display_name":"Gemini 3 Flash"},"context_window":{"current_usage":{"input_tokens":100,"cache_read_input_tokens":50,"output_tokens":20}}}\n' "$FIT_DIR/empty_transcript.jsonl" | "$F_JB/statusline.sh" >/dev/null
assert_eq "statusline.sh heals user_prompts:0 when transcript_path is 0-byte" "3" "$(jq -r '.user_prompts' "$F_LOGS/s_heal_01.json")"

# 14b. report.sh user_prompts:0 recovery even when log mtime > transcript mtime
mkdir -p "$F_BRAIN/r_heal_01/.system_generated/logs"
printf '{"type":"USER_INPUT"}\n{"type":"USER_INPUT"}\n' > "$F_BRAIN/r_heal_01/.system_generated/logs/transcript.jsonl"
touch -d "2020-01-01 00:00:00" "$F_BRAIN/r_heal_01/.system_generated/logs/transcript.jsonl"
cat << JSON > "$F_LOGS/r_heal_01.json"
{"timestamp":"$TODAY_F 12:01","session_id":"r_heal_01","model":"Gemini 3 Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"user_prompts":0}
JSON
touch -d "2025-01-01 00:00:00" "$F_LOGS/r_heal_01.json"
REP_HEAL=$(JENBACH_WIDTH=115 "$F_JB/report.sh" all)
R_HEAL_ROW=$(printf '%s\n' "$REP_HEAL" | sed $'s/\x1b\\[[0-9;]*m//g' | grep 'r_heal_0')
assert_contains "report.sh heals user_prompts:0 when log mtime > transcript mtime" " 2 " "$R_HEAL_ROW"

# 14c. ($TOTAL) $MAIN Cost column in split mode, plain $MAIN on narrow/no-subagent, Total in combined, raw <= 160 at width 115
rm -f "$F_LOGS"/*.json
cat << JSON > "$F_LOGS/cost_sub_01.json"
{"timestamp":"$TODAY_F 14:00","session_id":"cost_sub_01","model":"Gemini 4 Hydrogen (Medium)","input_tokens":10000,"uncached_tokens":4000,"cache_tokens":6000,"output_tokens":1000,"main_cost_usd":0.990,"subagent_cost_usd":1.161,"cost_usd":2.151,"has_subagents":true,"subagent_records":[{"session_id":"sub_c_01","timestamp":"$TODAY_F 14:01","model":"Gemini 3 Flash","uncached_tokens":2000,"cache_tokens":1000,"output_tokens":500,"cost_usd":1.161}],"user_prompts":4}
JSON
cat << JSON > "$F_LOGS/cost_nosub_01.json"
{"timestamp":"$TODAY_F 13:50","session_id":"cost_nosub_01","model":"Gemini 3 Flash","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.120,"subagent_cost_usd":0,"cost_usd":0.120,"has_subagents":false,"subagent_records":[],"user_prompts":2}
JSON
"$F_JB/report.sh" set color on >/dev/null
REP_COST_W115=$(JENBACH_WIDTH=115 "$F_JB/report.sh" all)
REP_COST_PLAIN=$(printf '%s\n' "$REP_COST_W115" | sed $'s/\x1b\\[[0-9;]*m//g')
assert_contains "split mode RECENT SESSIONS header uses Cost" "Cost" "$(printf '%s\n' "$REP_COST_PLAIN" | grep 'Date')"
assert_contains "parent with subagents renders (\$2.151) \$0.990 at width 115" '($2.151) $0.990' "$(printf '%s\n' "$REP_COST_PLAIN" | grep 'cost_sub')"
assert_not_contains "parent without subagents omits rollup parens" '($0.120)' "$(printf '%s\n' "$REP_COST_PLAIN" | grep 'cost_nos')"
MAX_RAW_COST=$(printf '%s\n' "$REP_COST_W115" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
if [ "$MAX_RAW_COST" -le 160 ]; then
  PASS=$((PASS + 1))
else
  echo "FAIL: cost rollup raw chars $MAX_RAW_COST > 160" >&2
  FAIL=$((FAIL + 1))
fi
UNIFIED_COST_W115=$(printf '%s\n' "$REP_COST_PLAIN" | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |└─ )' | awk '{print length($0)}' | sort -u)
assert_eq "cost rollup JENBACH_WIDTH=115 unified visible width" "1" "$(printf '%s\n' "$UNIFIED_COST_W115" | wc -l | tr -d ' ')"

REP_COST_W85=$(JENBACH_WIDTH=85 "$F_JB/report.sh" all | sed $'s/\x1b\\[[0-9;]*m//g')
assert_not_contains "narrow width 85 omits (\$2.151) rollup" '($2.151)' "$(printf '%s\n' "$REP_COST_W85" | grep 'cost_sub')"
assert_contains "narrow width 85 keeps \$0.990" '$0.990' "$(printf '%s\n' "$REP_COST_W85" | grep 'cost_sub')"

REP_COST_W89=$(JENBACH_WIDTH=89 "$F_JB/report.sh" all | sed $'s/\x1b\\[[0-9;]*m//g')
assert_not_contains "boundary width 89 omits (\$2.151) rollup" '($2.151)' "$(printf '%s\n' "$REP_COST_W89" | grep 'cost_sub')"
REP_COST_W90=$(JENBACH_WIDTH=90 "$F_JB/report.sh" all | sed $'s/\x1b\\[[0-9;]*m//g')
assert_contains "boundary width 90 shows (\$2.151) \$0.990 rollup" '($2.151) $0.990' "$(printf '%s\n' "$REP_COST_W90" | grep 'cost_sub')"

"$F_JB/report.sh" set subagent-mode combined >/dev/null
REP_COST_COMB=$(JENBACH_WIDTH=115 "$F_JB/report.sh" all | sed $'s/\x1b\\[[0-9;]*m//g')
assert_contains "combined mode RECENT SESSIONS header uses Total" "Total" "$(printf '%s\n' "$REP_COST_COMB" | grep 'Date')"
"$F_JB/report.sh" set subagent-mode split >/dev/null
"$F_JB/report.sh" set color auto >/dev/null

# 14d. Tree-aware auto-fit height (JENBACH_HEIGHT=28 and JENBACH_HEIGHT=15) & -n/--limit & set auto-fit
rm -f "$F_LOGS"/*.json
# Create 15 sessions: newest (s_01) has 2 subagents (3 rows), second newest (s_02) has 2 subagents (3 rows), s_03..s_15 have 0 subagents
cat << JSON > "$F_LOGS/fit_01.json"
{"timestamp":"$TODAY_F 15:15","session_id":"fit_01_aa","model":"Gemini 4 Hydrogen (Medium)","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.200,"subagent_cost_usd":0.100,"cost_usd":0.300,"has_subagents":true,"subagent_records":[{"session_id":"sub_f1a","timestamp":"$TODAY_F 15:15","model":"Gemini 3 Flash","uncached_tokens":100,"cache_tokens":100,"output_tokens":20,"cost_usd":0.050},{"session_id":"sub_f1b","timestamp":"$TODAY_F 15:15","model":"Gemini 3 Flash","uncached_tokens":100,"cache_tokens":100,"output_tokens":20,"cost_usd":0.050}],"user_prompts":2}
JSON
cat << JSON > "$F_LOGS/fit_02.json"
{"timestamp":"$TODAY_F 15:14","session_id":"fit_02_bb","model":"Gemini 4 Hydrogen (Medium)","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.200,"subagent_cost_usd":0.100,"cost_usd":0.300,"has_subagents":true,"subagent_records":[{"session_id":"sub_f2a","timestamp":"$TODAY_F 15:14","model":"Gemini 3 Flash","uncached_tokens":100,"cache_tokens":100,"output_tokens":20,"cost_usd":0.050},{"session_id":"sub_f2b","timestamp":"$TODAY_F 15:14","model":"Gemini 3 Flash","uncached_tokens":100,"cache_tokens":100,"output_tokens":20,"cost_usd":0.050}],"user_prompts":2}
JSON
for i in $(seq -w 3 15); do
  printf -v _mm '%02d' $((15 - 10#$i))
  cat << JSON > "$F_LOGS/fit_${i}.json"
{"timestamp":"$TODAY_F 15:${_mm}","session_id":"fit_${i}_cc","model":"Gemini 4 Hydrogen (Medium)","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.100,"subagent_cost_usd":0,"cost_usd":0.100,"has_subagents":false,"subagent_records":[],"user_prompts":1}
JSON
done

# At JENBACH_HEIGHT=28: fixed_lines = 8 + 5 + (2+5) + 4 = 24 -> row_budget = 4 -> fit_01 (3 rows) fits, fit_02 (3 rows) does not fit -> shows 1 of 15
REP_FIT28=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_contains "JENBACH_HEIGHT=28 shows SHOWING 1 OF 15" "RECENT SESSIONS (SHOWING 1 OF 15)" "$REP_FIT28"
assert_contains "JENBACH_HEIGHT=28 includes fit_01 parent" "fit_01_a" "$REP_FIT28"
assert_contains "JENBACH_HEIGHT=28 includes fit_01 both children" "sub_f1b" "$REP_FIT28"
assert_not_contains "JENBACH_HEIGHT=28 atomically excludes fit_02" "fit_02_b" "$REP_FIT28"
assert_not_contains "JENBACH_HEIGHT=28 excludes fit_02 children" "sub_f2a" "$REP_FIT28"
assert_contains "JENBACH_HEIGHT=28 emits fit-to-terminal footer" "Showing 1 of 15 sessions (fit to terminal). Run 'jenbach -n 15' to view all." "$REP_FIT28"
assert_contains "JENBACH_HEIGHT=28 W115 appends Prices suffix" " · Prices: " "$REP_FIT28"
MAX_RAW_FIT28=$(printf '%s\n' "$REP_FIT28" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "JENBACH_HEIGHT=28 W115 raw line length <= 160" "true" "$([ "$MAX_RAW_FIT28" -le 160 ] && echo true || echo false)"
FIT28_LINES=$(printf '%s\n' "$REP_FIT28" | wc -l | tr -d ' ')
if [ "$FIT28_LINES" -le 20 ]; then
  PASS=$((PASS + 1))
else
  echo "FAIL: JENBACH_HEIGHT=28 output lines $FIT28_LINES > 20" >&2
  FAIL=$((FAIL + 1))
fi

# Width boundary for trimmed footer Prices suffix: 99 omits, 100 includes, plain uses |
REP_FIT_W99=$(JENBACH_WIDTH=99 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_not_contains "JENBACH_WIDTH=99 trimmed footer omits Prices suffix" "Prices:" "$REP_FIT_W99"
REP_FIT_W100=$(JENBACH_WIDTH=100 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_contains "JENBACH_WIDTH=100 trimmed footer includes Prices suffix" " · Prices: " "$REP_FIT_W100"
"$F_JB/report.sh" set theme plain >/dev/null
REP_FIT_PLAIN=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_contains "plain trimmed footer uses | Prices:" " | Prices: " "$REP_FIT_PLAIN"
assert_eq "plain trimmed footer zero ESC" "0" "$(printf '%s' "$REP_FIT_PLAIN" | grep -c $'\x1b' || true)"
assert_eq "plain trimmed footer pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_FIT_PLAIN") || true)"
"$F_JB/report.sh" set theme modern >/dev/null

# Tiny terminal height JENBACH_HEIGHT=15 still shows at least 1 parent + all its subagents
REP_FIT15=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=15 "$F_JB/report.sh" all)
assert_contains "JENBACH_HEIGHT=15 shows at least 1 parent" "fit_01_a" "$REP_FIT15"
assert_contains "JENBACH_HEIGHT=15 keeps all subagents of first parent" "sub_f1b" "$REP_FIT15"

# -n 5 overrides auto-fit and shows non-fit footer
REP_N5=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" all -n 5)
assert_contains "-n 5 shows SHOWING 5 OF 15" "RECENT SESSIONS (SHOWING 5 OF 15)" "$REP_N5"
assert_contains "-n 5 includes fit_05" "fit_05_c" "$REP_N5"
assert_not_contains "-n 5 excludes fit_06" "fit_06_c" "$REP_N5"
assert_contains "-n 5 emits non-fit footer" "Showing 5 of 15 sessions. Run 'jenbach -n 15' to view all." "$REP_N5"
assert_contains "-n 5 W115 appends Prices suffix" " · Prices: " "$REP_N5"
assert_not_contains "-n 5 omits (fit to terminal)" "(fit to terminal)" "$REP_N5"

# --limit 20 shows all 15 without footer
REP_N20=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" --limit 20 all)
assert_contains "--limit 20 shows LAST 20" "RECENT SESSIONS (LAST 20)" "$REP_N20"
assert_contains "--limit 20 includes fit_15" "fit_15_c" "$REP_N20"
assert_not_contains "--limit 20 omits footer" "Showing " "$REP_N20"

# Error cases for -n / --limit
for bad_n_args in "-n 0" "-n abc" "--limit" "--limit 0" "--limit abc" "-n 5 -n 10" "-n 5 --limit 10"; do
  if $F_JB/report.sh $bad_n_args >/dev/null 2>&1; then
    echo "FAIL: expected exit 1 for '$bad_n_args'" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done

# week -n 5, week --limit 5, standalone -n 5
REP_WK_N5=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" week -n 5)
assert_contains "week -n 5 shows SHOWING 5 OF 15" "RECENT SESSIONS (SHOWING 5 OF 15)" "$REP_WK_N5"
REP_WK_LIM5=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" week --limit 5)
assert_contains "week --limit 5 shows SHOWING 5 OF 15" "RECENT SESSIONS (SHOWING 5 OF 15)" "$REP_WK_LIM5"
REP_DEF_N5=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" -n 5)
assert_contains "standalone -n 5 shows SHOWING 5 OF 15" "RECENT SESSIONS (SHOWING 5 OF 15)" "$REP_DEF_N5"

# combined mode auto-fit (1 row per parent -> 3 parents fit in row_budget=3)
"$F_JB/report.sh" set subagent-mode combined >/dev/null
REP_FIT_COMB=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_contains "combined mode auto-fit fits 3 parents" "RECENT SESSIONS (SHOWING 3 OF 15)" "$REP_FIT_COMB"
"$F_JB/report.sh" set subagent-mode split >/dev/null

# compact theme auto-fit ($fixed_lines uses 4 instead of 5 -> row_budget=5 -> fit_01=3 still fits, fit_02=3 does not)
"$F_JB/report.sh" set theme compact >/dev/null
REP_FIT_COMPACT=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_contains "compact theme auto-fit shows SHOWING 1 OF 15" "RECENT SESSIONS (SHOWING 1 OF 15)" "$REP_FIT_COMPACT"
"$F_JB/report.sh" set theme modern >/dev/null

# history_limit=5 with large JENBACH_HEIGHT=100 truncates via history_limit -> non-fit footer
"$F_JB/report.sh" set limit 5 >/dev/null
REP_LIM_TRUNC=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=100 "$F_JB/report.sh" all)
assert_contains "history_limit=5 at height 100 emits non-fit footer" "Showing 5 of 15 sessions. Run 'jenbach -n 15' to view all." "$REP_LIM_TRUNC"
assert_contains "history_limit=5 at height 100 W115 appends Prices suffix" " · Prices: " "$REP_LIM_TRUNC"
assert_not_contains "history_limit=5 at height 100 omits (fit to terminal)" "(fit to terminal)" "$REP_LIM_TRUNC"
"$F_JB/report.sh" set limit 20 >/dev/null

# detect_term_size: octal-safe leading zero, LINES/COLUMNS fallback, non-numeric fallback
REP_OCTAL=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=028 "$F_JB/report.sh" all)
assert_contains "JENBACH_HEIGHT=028 parses octal-safely" "RECENT SESSIONS (SHOWING 1 OF 15)" "$REP_OCTAL"
REP_LINES=$(env -u JENBACH_HEIGHT -u JENBACH_WIDTH LINES=28 COLUMNS=115 "$F_JB/report.sh" all)
assert_contains "LINES=28 COLUMNS=115 fallback works" "RECENT SESSIONS (SHOWING 1 OF 15)" "$REP_LINES"
REP_NONNUM=$(JENBACH_WIDTH=abc JENBACH_HEIGHT=abc "$F_JB/report.sh" all)
assert_contains "non-numeric JENBACH_HEIGHT/WIDTH does not crash" "RECENT SESSIONS" "$REP_NONNUM"

# set auto-fit off / on / bogus & config output [13] / [14] / [15]
CFG_MENU_OUT=$("$F_JB/report.sh" set auto-fit off)
assert_contains "set auto-fit off updates [13]" "[13] Auto-Fit Terminal Height" "$CFG_MENU_OUT"
assert_contains "config menu shows [14] Check App Updates" "[14] Check App Updates" "$CFG_MENU_OUT"
assert_contains "config menu shows [15] Show Cost / Est. Cost" "[15] Show Cost / Est. Cost" "$CFG_MENU_OUT"
assert_contains "config menu shifts Reset to [16]" "[16] Reset / Clear All Session Logs" "$CFG_MENU_OUT"
REP_NOFIT=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$F_JB/report.sh" all)
assert_contains "auto-fit off shows all 15 even at JENBACH_HEIGHT=28" "fit_15_c" "$REP_NOFIT"
"$F_JB/report.sh" set auto-fit on >/dev/null
if "$F_JB/report.sh" set auto-fit bogus >/dev/null 2>&1; then
  echo "FAIL: set auto-fit bogus should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

export HOME="$HOME_BAK"
rm -rf "$FIT_DIR"

# reset cleans .sub_*.json, .sub_*.ttl, .sub_*.lock
mkdir -p "$JB_DIR/usage_logs/.sub_dummy.lock"
touch "$JB_DIR/usage_logs/.sub_dummy.ttl"
"$JB_DIR/report.sh" reset >/dev/null
assert_eq "reset removes .sub_*.json" "false" "$([ -f "$SIDECAR_OUT" ] && echo true || echo false)"
assert_eq "reset removes .sub_*.ttl" "false" "$([ -f "$JB_DIR/usage_logs/.sub_dummy.ttl" ] && echo true || echo false)"
assert_eq "reset removes .sub_*.lock" "false" "$([ -d "$JB_DIR/usage_logs/.sub_dummy.lock" ] && echo true || echo false)"

# Uninstall tests
if bash "$REPO_DIR/uninstall.sh" --bogus 2>/dev/null; then
  echo "FAIL: uninstall --bogus should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
touch "$JB_DIR/quota_cycles.json" "$JB_DIR/.quota_cycles.tmp.999" "$JB_DIR/usage_logs/.sub_u1.json" "$JB_DIR/usage_logs/.sub_u1.ttl"
touch "$JB_DIR/.latest_version" "$JB_DIR/.latest_version.tmp.999" "$JB_DIR/.app_update_next_check" "$JB_DIR/.app_update_next_check.tmp.999" "$JB_DIR/.app_update.hdr.999"
mkdir -p "$JB_DIR/usage_logs/.sub_u1.lock" "$JB_DIR/.app_update.lock" "$JB_DIR/lib/__pycache__"
touch "$JB_DIR/lib/__pycache__/subagent_sync.cpython-314.pyc"
bash "$REPO_DIR/uninstall.sh" >/dev/null
assert_eq "uninstall removes lib/common.jq" "false" "$([ -f "$JB_DIR/lib/common.jq" ] && echo true || echo false)"
assert_eq "uninstall removes lib/auto_update.sh" "false" "$([ -f "$JB_DIR/lib/auto_update.sh" ] && echo true || echo false)"
assert_eq "uninstall removes lib/app_update.sh" "false" "$([ -f "$JB_DIR/lib/app_update.sh" ] && echo true || echo false)"
assert_eq "uninstall removes .latest_version" "false" "$([ -f "$JB_DIR/.latest_version" ] && echo true || echo false)"
assert_eq "uninstall removes .latest_version.tmp.*" "false" "$([ -f "$JB_DIR/.latest_version.tmp.999" ] && echo true || echo false)"
assert_eq "uninstall removes .app_update_next_check" "false" "$([ -f "$JB_DIR/.app_update_next_check" ] && echo true || echo false)"
assert_eq "uninstall removes .app_update_next_check.tmp.*" "false" "$([ -f "$JB_DIR/.app_update_next_check.tmp.999" ] && echo true || echo false)"
assert_eq "uninstall removes .app_update.hdr.*" "false" "$([ -f "$JB_DIR/.app_update.hdr.999" ] && echo true || echo false)"
assert_eq "uninstall removes .app_update.lock" "false" "$([ -d "$JB_DIR/.app_update.lock" ] && echo true || echo false)"
assert_eq "uninstall removes lib/subagent_sync.py" "false" "$([ -f "$JB_DIR/lib/subagent_sync.py" ] && echo true || echo false)"
assert_eq "uninstall removes lib/__pycache__" "false" "$([ -d "$JB_DIR/lib/__pycache__" ] && echo true || echo false)"
assert_eq "uninstall removes lib directory" "false" "$([ -d "$JB_DIR/lib" ] && echo true || echo false)"
assert_eq "uninstall removes .sub_*.json" "false" "$([ -f "$JB_DIR/usage_logs/.sub_u1.json" ] && echo true || echo false)"
assert_eq "uninstall removes .sub_*.ttl" "false" "$([ -f "$JB_DIR/usage_logs/.sub_u1.ttl" ] && echo true || echo false)"
assert_eq "uninstall removes .sub_*.lock" "false" "$([ -d "$JB_DIR/usage_logs/.sub_u1.lock" ] && echo true || echo false)"
assert_eq "uninstall removes VERSION" "false" "$([ -f "$JB_DIR/VERSION" ] && echo true || echo false)"
assert_eq "uninstall removes .quota_cycles.tmp.*" "false" "$([ -f "$JB_DIR/.quota_cycles.tmp.999" ] && echo true || echo false)"
assert_eq "uninstall removes .prices_next_check" "false" "$([ -f "$JB_DIR/.prices_next_check" ] && echo true || echo false)"
assert_eq "uninstall removes .prices.etag" "false" "$([ -f "$JB_DIR/.prices.etag" ] && echo true || echo false)"
assert_eq "uninstall preserves usage_logs" "true" "$([ -d "$JB_DIR/usage_logs" ] && echo true || echo false)"
assert_eq "uninstall removes quota_cycles.json" "false" "$([ -f "$JB_DIR/quota_cycles.json" ] && echo true || echo false)"

bash "$REPO_DIR/uninstall.sh" --purge >/dev/null
assert_eq "uninstall --purge removes JB_DIR" "false" "$([ -d "$JB_DIR" ] && echo true || echo false)"

# Cross-platform system bin symlink install/uninstall tests
SYS_TMP="$TMP_HOME/sys_bin_test"
SYS_LOCAL_BIN="$SYS_TMP/usr_local_bin"
SYS_BREW_BIN="$SYS_TMP/brew_bin"
mkdir -p "$SYS_LOCAL_BIN" "$SYS_BREW_BIN"

# Writable JENBACH_USR_LOCAL_BIN and JENBACH_BREW_BIN create symlinks
JENBACH_USR_LOCAL_BIN="$SYS_LOCAL_BIN" JENBACH_BREW_BIN="$SYS_BREW_BIN" "$REPO_DIR/install.sh" >/dev/null
assert_eq "install creates usr/local/bin symlink" "true" "$([ -L "$SYS_LOCAL_BIN/jenbach" ] && echo true || echo false)"
assert_eq "install usr/local/bin symlink target" "$JB_DIR/report.sh" "$(readlink "$SYS_LOCAL_BIN/jenbach")"
assert_eq "install creates brew bin symlink" "true" "$([ -L "$SYS_BREW_BIN/jenbach" ] && echo true || echo false)"
assert_eq "install brew bin symlink target" "$JB_DIR/report.sh" "$(readlink "$SYS_BREW_BIN/jenbach")"

# Uninstall removes dangling symlinks even after target report.sh is deleted
rm -f "$JB_DIR/report.sh"
JENBACH_USR_LOCAL_BIN="$SYS_LOCAL_BIN" JENBACH_BREW_BIN="$SYS_BREW_BIN" bash "$REPO_DIR/uninstall.sh" --purge >/dev/null
assert_eq "uninstall removes dangling usr/local/bin symlink" "false" "$([ -L "$SYS_LOCAL_BIN/jenbach" ] && echo true || echo false)"
assert_eq "uninstall removes dangling brew bin symlink" "false" "$([ -L "$SYS_BREW_BIN/jenbach" ] && echo true || echo false)"

# Uninstall preserves regular non-symlink files
printf '#!/usr/bin/env bash\necho keep\n' > "$SYS_LOCAL_BIN/jenbach"
printf '#!/usr/bin/env bash\necho keep\n' > "$SYS_BREW_BIN/jenbach"
JENBACH_USR_LOCAL_BIN="$SYS_LOCAL_BIN" JENBACH_BREW_BIN="$SYS_BREW_BIN" bash "$REPO_DIR/uninstall.sh" >/dev/null
assert_eq "uninstall preserves regular file in usr/local/bin" "true" "$([ -f "$SYS_LOCAL_BIN/jenbach" ] && [ ! -L "$SYS_LOCAL_BIN/jenbach" ] && echo true || echo false)"
assert_eq "uninstall preserves regular file in brew bin" "true" "$([ -f "$SYS_BREW_BIN/jenbach" ] && [ ! -L "$SYS_BREW_BIN/jenbach" ] && echo true || echo false)"
rm -f "$SYS_LOCAL_BIN/jenbach" "$SYS_BREW_BIN/jenbach"

# Missing and read-only (chmod 555) system bin dirs do not fail install.sh or uninstall.sh
chmod 555 "$SYS_BREW_BIN"
JENBACH_USR_LOCAL_BIN="$SYS_TMP/missing_bin" JENBACH_BREW_BIN="$SYS_BREW_BIN" "$REPO_DIR/install.sh" >/dev/null
assert_eq "install succeeds with missing/readonly sys bins" "true" "$([ -L "$HOME/.local/bin/jenbach" ] && echo true || echo false)"
assert_eq "readonly brew bin has no symlink" "false" "$([ -L "$SYS_BREW_BIN/jenbach" ] && echo true || echo false)"
assert_eq "missing usr/local/bin not created" "false" "$([ -d "$SYS_TMP/missing_bin" ] && echo true || echo false)"

chmod 755 "$SYS_BREW_BIN"
ln -sf "$JB_DIR/report.sh" "$SYS_BREW_BIN/jenbach"
chmod 555 "$SYS_BREW_BIN"
JENBACH_USR_LOCAL_BIN="$SYS_TMP/missing_bin" JENBACH_BREW_BIN="$SYS_BREW_BIN" bash "$REPO_DIR/uninstall.sh" --purge >/dev/null
assert_eq "uninstall skips readonly brew bin symlink safely" "true" "$([ -L "$SYS_BREW_BIN/jenbach" ] && echo true || echo false)"
chmod 755 "$SYS_BREW_BIN"
rm -rf "$SYS_TMP"

# 15. Offline app_update.sh and jenbach update tests
APP_UPD_DIR=$(mktemp -d)
HOME_BAK="$HOME"
PATH_BAK="$PATH"
export HOME="$APP_UPD_DIR"
APP_MOCK_BIN="$APP_UPD_DIR/mock_bin"
APP_MOCK_STATE="$APP_UPD_DIR/mock_state"
mkdir -p "$APP_MOCK_BIN" "$APP_MOCK_STATE" "$APP_UPD_DIR/sys_local_bin" "$APP_UPD_DIR/sys_brew_bin"
export JENBACH_USR_LOCAL_BIN="$APP_UPD_DIR/sys_local_bin"
export JENBACH_BREW_BIN="$APP_UPD_DIR/sys_brew_bin"
export JENBACH_APP_MOCK_STATE="$APP_MOCK_STATE"

cat << 'SH' > "$APP_MOCK_BIN/curl"
#!/usr/bin/env bash
set -euo pipefail
STATE_DIR="${JENBACH_APP_MOCK_STATE:?}"
echo "$@" >> "$STATE_DIR/calls.log"
MODE=$(cat "$STATE_DIR/mode" 2>/dev/null || echo "302_v2")
DELAY=$(cat "$STATE_DIR/delay" 2>/dev/null || echo "0")
if [ "$DELAY" != "0" ]; then
  sleep "$DELAY"
fi

HDR_FILE=""
OUT_FILE=""
WRITE_FMT=""
URL=""
while [ $# -gt 0 ]; do
  case "$1" in
    -D) HDR_FILE="$2"; shift 2 ;;
    -o) OUT_FILE="$2"; shift 2 ;;
    -w) WRITE_FMT="$2"; shift 2 ;;
    -H|-m|--max-time) shift 2 ;;
    -*) shift ;;
    *) URL="$1"; shift ;;
  esac
done

if [[ "$URL" == *".tar.gz" ]]; then
  if [ "$MODE" = "tarball_fail" ]; then
    exit 22
  fi
  [ -n "$OUT_FILE" ] && cp "$STATE_DIR/release.tar.gz" "$OUT_FILE"
  exit 0
fi

case "$MODE" in
  302_v2|tarball_fail)
    [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 302 Found\r\nLocation: https://github.com/utariddev/jenbach/releases/tag/v2\r\n\r\n' > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '302'
    exit 0
    ;;
  302_rel_query)
    [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 302 Found\r\nlocation: /utariddev/jenbach/releases/tag/2?foo=1\r\n\r\n' > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '302'
    exit 0
    ;;
  302_no_releases)
    [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 302 Found\r\nLocation: https://github.com/utariddev/jenbach/releases\r\n\r\n' > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '302'
    exit 0
    ;;
  404)
    [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 404 Not Found\r\n\r\n' > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '404'
    exit 0
    ;;
  500)
    [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 500 Internal Server Error\r\n\r\n' > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '500'
    exit 0
    ;;
  000)
    [ -n "$HDR_FILE" ] && : > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '000'
    exit 7
    ;;
  *)
    [ -n "$HDR_FILE" ] && printf 'HTTP/1.1 404 Not Found\r\n\r\n' > "$HDR_FILE"
    [ "$WRITE_FMT" = "%{http_code}" ] && printf '404'
    exit 0
    ;;
esac
SH
chmod +x "$APP_MOCK_BIN/curl"
export PATH="$APP_MOCK_BIN:$PATH"

"$REPO_DIR/install.sh" >/dev/null
A_JB="$APP_UPD_DIR/.gemini/antigravity-cli/jenbach"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$A_JB/.prices_next_check"
printf '1\n' > "$A_JB/VERSION"

wait_app_bg_done() {
  local i=0
  while [ -d "$A_JB/.app_update.lock" ] && [ "$i" -lt 60 ]; do
    sleep 0.05
    i=$((i + 1))
  done
}

# 15a. Background check HTTP 302 -> v2 writes .latest_version and promotes TTL to ~24h
printf '302_v2\n' > "$APP_MOCK_STATE/mode"
rm -f "$A_JB/.latest_version" "$A_JB/.app_update_next_check"
NOW_BEFORE=$(date +%s)
"$A_JB/report.sh" -v >/dev/null
"$A_JB/report.sh" info >/dev/null
wait_app_bg_done
assert_eq "bg 302 v2 writes .latest_version=2" "2" "$(cat "$A_JB/.latest_version" 2>/dev/null || echo "")"
TTL_302=$(cat "$A_JB/.app_update_next_check" 2>/dev/null || echo 0)
assert_eq "bg 302 v2 promotes TTL to ~24h" "true" "$([ "$TTL_302" -ge $((NOW_BEFORE + 86340)) ] && [ "$TTL_302" -le $((NOW_BEFORE + 86460)) ] && echo true || echo false)"

# 15b. Background check HTTP 302 relative URL with query -> writes .latest_version=2
rm -f "$A_JB/.latest_version" "$A_JB/.app_update_next_check"
printf '302_rel_query\n' > "$APP_MOCK_STATE/mode"
"$A_JB/report.sh" info >/dev/null
wait_app_bg_done
assert_eq "bg 302 relative/query writes .latest_version=2" "2" "$(cat "$A_JB/.latest_version" 2>/dev/null || echo "")"

# 15c. Background check HTTP 302 to /releases (0 releases) & HTTP 404 -> no .latest_version, promotes TTL to ~24h
rm -f "$A_JB/.latest_version" "$A_JB/.app_update_next_check"
printf '302_no_releases\n' > "$APP_MOCK_STATE/mode"
NOW_BEFORE=$(date +%s)
"$A_JB/report.sh" info >/dev/null
wait_app_bg_done
assert_eq "bg 302 /releases does not write .latest_version" "false" "$([ -f "$A_JB/.latest_version" ] && echo true || echo false)"
TTL_NOREL=$(cat "$A_JB/.app_update_next_check" 2>/dev/null || echo 0)
assert_eq "bg 302 /releases promotes TTL to ~24h" "true" "$([ "$TTL_NOREL" -ge $((NOW_BEFORE + 86340)) ] && echo true || echo false)"

rm -f "$A_JB/.app_update_next_check"
printf '404\n' > "$APP_MOCK_STATE/mode"
NOW_BEFORE=$(date +%s)
"$A_JB/report.sh" info >/dev/null
wait_app_bg_done
assert_eq "bg 404 does not write .latest_version" "false" "$([ -f "$A_JB/.latest_version" ] && echo true || echo false)"
TTL_404=$(cat "$A_JB/.app_update_next_check" 2>/dev/null || echo 0)
assert_eq "bg 404 promotes TTL to ~24h" "true" "$([ "$TTL_404" -ge $((NOW_BEFORE + 86340)) ] && echo true || echo false)"

# 15d. Background check HTTP 000 and HTTP 500 -> keeps 15m backoff [now+840, now+960]
for fail_mode in 000 500; do
  rm -f "$A_JB/.app_update_next_check"
  printf '%s\n' "$fail_mode" > "$APP_MOCK_STATE/mode"
  NOW_BEFORE=$(date +%s)
  "$A_JB/report.sh" info >/dev/null
  wait_app_bg_done
  TTL_FAIL=$(cat "$A_JB/.app_update_next_check" 2>/dev/null || echo 0)
  assert_eq "bg $fail_mode keeps 15m backoff" "true" "$([ "$TTL_FAIL" -ge $((NOW_BEFORE + 840)) ] && [ "$TTL_FAIL" -le $((NOW_BEFORE + 960)) ] && echo true || echo false)"
done

# 15e. Compare-and-promote unit test (_jenbach_promote_app_ttl)
(
  . "$A_JB/lib/app_update.sh"
  PROM_STAMP="$APP_UPD_DIR/prom_stamp"
  PROM_TMP="$APP_UPD_DIR/prom_tmp"
  # Deleted mid-flight -> stays deleted
  rm -f "$PROM_STAMP"
  _jenbach_promote_app_ttl "$PROM_STAMP" "12345" "$PROM_TMP"
  assert_eq "promote_app_ttl skips deleted stamp" "false" "$([ -f "$PROM_STAMP" ] && echo true || echo false)"
  # Modified mid-flight -> preserves newer value
  printf '99999\n' > "$PROM_STAMP"
  _jenbach_promote_app_ttl "$PROM_STAMP" "12345" "$PROM_TMP"
  assert_eq "promote_app_ttl preserves modified stamp" "99999" "$(cat "$PROM_STAMP")"
  # Matching -> promotes to ~24h
  printf '12345\n' > "$PROM_STAMP"
  _jenbach_promote_app_ttl "$PROM_STAMP" "12345" "$PROM_TMP"
  assert_eq "promote_app_ttl promotes matching stamp" "true" "$([ "$(cat "$PROM_STAMP")" -gt 86400 ] && echo true || echo false)"
)

# 15f. Active lock & stale lock (>120s with and without ts) recovery
(
  . "$A_JB/lib/app_update.sh"
  printf '302_v2\n' > "$APP_MOCK_STATE/mode"
  rm -f "$A_JB/.app_update_next_check" "$A_JB/.latest_version"
  mkdir -p "$A_JB/.app_update.lock"
  printf '%s\n' "$(date +%s)" > "$A_JB/.app_update.lock/ts"
  CALLS_BEFORE=$(wc -l < "$APP_MOCK_STATE/calls.log" 2>/dev/null || echo 0)
  jenbach_maybe_check_app_update "$A_JB" "$A_JB/report_config.json"
  CALLS_AFTER=$(wc -l < "$APP_MOCK_STATE/calls.log" 2>/dev/null || echo 0)
  assert_eq "active app_update lock skips curl" "$CALLS_BEFORE" "$CALLS_AFTER"

  # Stale lock with old ts (>120s)
  printf '%s\n' "$(( $(date +%s) - 200 ))" > "$A_JB/.app_update.lock/ts"
  jenbach_maybe_check_app_update "$A_JB" "$A_JB/report_config.json"
  wait_app_bg_done
  assert_eq "stale lock with ts recovers and updates .latest_version" "2" "$(cat "$A_JB/.latest_version" 2>/dev/null || echo "")"

  # Stale lock without ts (old mtime >120s)
  rm -f "$A_JB/.app_update_next_check" "$A_JB/.latest_version"
  mkdir -p "$A_JB/.app_update.lock"
  touch -d "2020-01-01 00:00:00" "$A_JB/.app_update.lock"
  jenbach_maybe_check_app_update "$A_JB" "$A_JB/report_config.json"
  wait_app_bg_done
  assert_eq "stale lock without ts recovers and updates .latest_version" "2" "$(cat "$A_JB/.latest_version" 2>/dev/null || echo "")"
)

# 15g. Passive update banner tests in report.sh, jenbach info, and never in statusline.sh
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$A_JB/.app_update_next_check"
printf '2\n' > "$A_JB/.latest_version"
printf '1\n' > "$A_JB/VERSION"
mkdir -p "$A_JB/usage_logs"
TODAY_U=$(date +"%Y-%m-%d")
for ui in 01 02 03 04 05 06 07 08 09 10; do
  cat << JSON > "$A_JB/usage_logs/u_${ui}.json"
{"timestamp":"$TODAY_U 10:${ui}","session_id":"u_${ui}","model":"Gemini 3 Flash","uncached_tokens":100,"cache_tokens":50,"output_tokens":20,"main_cost_usd":0.01,"subagent_cost_usd":0,"cost_usd":0.01,"has_subagents":false,"subagent_records":[],"user_prompts":1}
JSON
done

# statusline.sh never renders update banner
SL_UPD_OUT=$(printf '%s' '{"session_id":"u_sl","model":{"display_name":"Flash"},"context_window":{"total_input_tokens":100,"total_output_tokens":10,"used_percentage":1},"cost":{"total_usd":0.01},"terminal_width":120}' | "$A_JB/statusline.sh")
assert_not_contains "statusline never shows update banner" "Update available" "$SL_UPD_OUT"
rm -f "$A_JB/usage_logs/u_sl.json"

# info shows Update line
INFO_UPD=$(NO_COLOR=1 "$A_JB/report.sh" info)
assert_contains "jenbach info shows Update line" "Update     : v1 → v2 (run 'jenbach update')" "$INFO_UPD"

# modern, compact, plain themes in report.sh
REP_UPD_MOD=$(NO_COLOR=1 JENBACH_WIDTH=115 "$A_JB/report.sh" all)
assert_contains "modern report shows update banner" "Update available: v1 → v2 — run 'jenbach update'" "$REP_UPD_MOD"

"$A_JB/report.sh" set theme compact >/dev/null
REP_UPD_COMP=$(NO_COLOR=1 JENBACH_WIDTH=115 "$A_JB/report.sh" all)
assert_contains "compact report shows update banner" "Update available: v1 → v2 — run 'jenbach update'" "$REP_UPD_COMP"

"$A_JB/report.sh" set theme plain >/dev/null
REP_UPD_PLAIN=$(JENBACH_WIDTH=115 "$A_JB/report.sh" all)
assert_contains "plain report shows ASCII update banner" "Update available: v1 -> v2 - run 'jenbach update'" "$REP_UPD_PLAIN"
assert_eq "plain report with banner zero ESC" "0" "$(printf '%s' "$REP_UPD_PLAIN" | grep -c $'\x1b' || true)"
assert_eq "plain report with banner pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_UPD_PLAIN") || true)"
INFO_UPD_PLAIN=$("$A_JB/report.sh" info)
assert_contains "plain info shows ASCII Update line" "Update     : v1 -> v2 (run 'jenbach update')" "$INFO_UPD_PLAIN"
"$A_JB/report.sh" set theme modern >/dev/null

# JENBACH_HEIGHT=28 stays <= 20 lines and JENBACH_WIDTH=115 stays <= 160 chars
REP_UPD_FIT=$(JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$A_JB/report.sh" all)
assert_contains "auto-fit report still shows update banner" "Update available: v1 → v2" "$REP_UPD_FIT"
FIT_LINE_CNT=$(printf '%s\n' "$REP_UPD_FIT" | wc -l)
assert_eq "JENBACH_HEIGHT=28 with banner stays <= 20 lines" "true" "$([ "$FIT_LINE_CNT" -le 20 ] && echo true || echo false)"
MAX_RAW_LEN=$(printf '%s\n' "$REP_UPD_FIT" | awk '{ if (length($0) > m) m = length($0) } END { print m+0 }')
assert_eq "JENBACH_WIDTH=115 with banner raw len <= 160" "true" "$([ "$MAX_RAW_LEN" -le 160 ] && echo true || echo false)"

# set check-updates off hides banner immediately and skips background curl; set check-updates on clears .app_update_next_check
"$A_JB/report.sh" set check-updates off >/dev/null
REP_UPD_OFF=$(NO_COLOR=1 JENBACH_WIDTH=115 "$A_JB/report.sh" all)
assert_not_contains "check-updates off hides report banner" "Update available" "$REP_UPD_OFF"
INFO_UPD_OFF=$(NO_COLOR=1 "$A_JB/report.sh" info)
assert_not_contains "check-updates off hides info Update line" "Update     :" "$INFO_UPD_OFF"
rm -f "$A_JB/.app_update_next_check"
CALLS_BEFORE=$(wc -l < "$APP_MOCK_STATE/calls.log" 2>/dev/null || echo 0)
"$A_JB/report.sh" all >/dev/null
CALLS_AFTER=$(wc -l < "$APP_MOCK_STATE/calls.log" 2>/dev/null || echo 0)
assert_eq "check-updates off skips background curl" "$CALLS_BEFORE" "$CALLS_AFTER"

printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$A_JB/.app_update_next_check"
"$A_JB/report.sh" set check-updates on >/dev/null
assert_eq "set check-updates on clears .app_update_next_check" "false" "$([ -f "$A_JB/.app_update_next_check" ] && echo true || echo false)"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$A_JB/.app_update_next_check"

# Stale .latest_version (<= local VERSION) shows no banner
printf '2\n' > "$A_JB/VERSION"
printf '2\n' > "$A_JB/.latest_version"
REP_UPD_EQ=$(NO_COLOR=1 JENBACH_WIDTH=115 "$A_JB/report.sh" all)
assert_not_contains "latest == local shows no banner" "Update available" "$REP_UPD_EQ"
printf '1\n' > "$A_JB/.latest_version"
REP_UPD_OLD=$(NO_COLOR=1 JENBACH_WIDTH=115 "$A_JB/report.sh" all)
assert_not_contains "latest < local shows no banner" "Update available" "$REP_UPD_OLD"

# 15h. End-to-end jenbach update & jenbach update --force with synthetic v2 tarball
printf '1\n' > "$A_JB/VERSION"
rm -f "$A_JB/.latest_version"
"$A_JB/report.sh" set theme compact >/dev/null

# Build synthetic v2 release tarball
SYN_ROOT="$APP_UPD_DIR/syn_src"
mkdir -p "$SYN_ROOT/jenbach-v2"
cp -R "$REPO_DIR/lib" "$REPO_DIR/install.sh" "$REPO_DIR/uninstall.sh" "$REPO_DIR/statusline.sh" "$REPO_DIR/report.sh" "$REPO_DIR/prices.json" "$SYN_ROOT/jenbach-v2/"
printf '2\n' > "$SYN_ROOT/jenbach-v2/VERSION"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$SYN_ROOT" "jenbach-v2"

printf '302_v2\n' > "$APP_MOCK_STATE/mode"
UPD_OUT=$("$A_JB/report.sh" update)
assert_contains "jenbach update prints upgrade message" "Jenbach updated: v1 -> v2" "$UPD_OUT"
assert_eq "jenbach update upgrades VERSION to 2" "2" "$(cat "$A_JB/VERSION")"
assert_eq "jenbach update sets .latest_version to 2" "2" "$(cat "$A_JB/.latest_version")"
assert_eq "jenbach update preserves usage_logs" "true" "$([ -f "$A_JB/usage_logs/u_01.json" ] && echo true || echo false)"
assert_eq "jenbach update preserves user theme=compact" "compact" "$(jq -r '.theme' "$A_JB/report_config.json")"

# Subsequent jenbach update prints already up to date without downloading tarball
printf '302_v2\n' > "$APP_MOCK_STATE/mode"
: > "$APP_MOCK_STATE/calls.log"
UPD_AGAIN=$("$A_JB/report.sh" update)
assert_eq "subsequent jenbach update prints already up to date" "Jenbach is already up to date (v2)." "$UPD_AGAIN"
assert_not_contains "already up to date skips tarball download" ".tar.gz" "$(cat "$APP_MOCK_STATE/calls.log")"

# jenbach update --force reinstalls
: > "$APP_MOCK_STATE/calls.log"
UPD_FORCE=$("$A_JB/report.sh" update --force)
assert_contains "jenbach update --force reinstalls" "Jenbach updated: v2 -> v2" "$UPD_FORCE"
assert_contains "jenbach update --force downloads tarball" ".tar.gz" "$(cat "$APP_MOCK_STATE/calls.log")"

# 15i. Error handling for jenbach update
if "$A_JB/report.sh" update --bogus 2>/dev/null; then
  echo "FAIL: jenbach update --bogus should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

for bad_mode in 302_no_releases 500; do
  printf '%s\n' "$bad_mode" > "$APP_MOCK_STATE/mode"
  if "$A_JB/report.sh" update 2>/dev/null; then
    echo "FAIL: jenbach update ($bad_mode) should exit 1" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
done

printf '1\n' > "$A_JB/VERSION"
printf '302_v2\n' > "$APP_MOCK_STATE/mode"

# Corrupted tarball
printf 'not a gzip\n' > "$APP_MOCK_STATE/release.tar.gz"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: corrupted tarball should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "corrupted tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

# Missing required file in tarball
BAD_MISS="$APP_UPD_DIR/bad_miss"
mkdir -p "$BAD_MISS/jenbach-v2"
cp -R "$SYN_ROOT/jenbach-v2/"* "$BAD_MISS/jenbach-v2/"
rm -f "$BAD_MISS/jenbach-v2/lib/app_update.sh"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$BAD_MISS" "jenbach-v2"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: missing required file in tarball should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "missing file tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

# Invalid bash -n syntax in tarball
BAD_SYN="$APP_UPD_DIR/bad_syn"
mkdir -p "$BAD_SYN/jenbach-v2"
cp -R "$SYN_ROOT/jenbach-v2/"* "$BAD_SYN/jenbach-v2/"
printf 'if [ 1; then\n' > "$BAD_SYN/jenbach-v2/report.sh"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$BAD_SYN" "jenbach-v2"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: invalid bash syntax in tarball should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "invalid syntax tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

# Invalid prices.json in tarball
BAD_JSON="$APP_UPD_DIR/bad_json"
mkdir -p "$BAD_JSON/jenbach-v2"
cp -R "$SYN_ROOT/jenbach-v2/"* "$BAD_JSON/jenbach-v2/"
printf '{bad json' > "$BAD_JSON/jenbach-v2/prices.json"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$BAD_JSON" "jenbach-v2"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: invalid prices.json in tarball should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "invalid prices.json tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

# Tarball download failure
printf 'tarball_fail\n' > "$APP_MOCK_STATE/mode"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: tarball download failure should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "tarball download failure leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"
printf '302_v2\n' > "$APP_MOCK_STATE/mode"

# Invalid archive root (0 and >1 install.sh roots)
BAD_NOROOT="$APP_UPD_DIR/bad_noroot"
mkdir -p "$BAD_NOROOT/empty_dir"
printf 'hi\n' > "$BAD_NOROOT/empty_dir/README.md"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$BAD_NOROOT" "empty_dir"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: archive with 0 install.sh roots should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "0-root tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

BAD_TWO="$APP_UPD_DIR/bad_two"
mkdir -p "$BAD_TWO/dir1" "$BAD_TWO/dir2"
cp -R "$SYN_ROOT/jenbach-v2/"* "$BAD_TWO/dir1/"
cp -R "$SYN_ROOT/jenbach-v2/"* "$BAD_TWO/dir2/"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$BAD_TWO" "dir1" "dir2"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: archive with >1 install.sh roots should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "multi-root tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

# Failing install.sh inside valid tarball
BAD_INST="$APP_UPD_DIR/bad_inst"
mkdir -p "$BAD_INST/jenbach-v2"
cp -R "$SYN_ROOT/jenbach-v2/"* "$BAD_INST/jenbach-v2/"
printf '#!/usr/bin/env bash\nexit 1\n' > "$BAD_INST/jenbach-v2/install.sh"
tar -czf "$APP_MOCK_STATE/release.tar.gz" -C "$BAD_INST" "jenbach-v2"
if "$A_JB/report.sh" update 2>/dev/null; then
  echo "FAIL: failing install.sh in tarball should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi
assert_eq "failing install.sh tarball leaves VERSION=1" "1" "$(cat "$A_JB/VERSION")"

unset JENBACH_USR_LOCAL_BIN JENBACH_BREW_BIN JENBACH_APP_MOCK_STATE
export HOME="$HOME_BAK"
export PATH="$PATH_BAK"
rm -rf "$APP_UPD_DIR"

# 16. Cost-source labeling (~$, Est. Cost vs Total Spend) and show_cost toggle
COST_DIR=$(mktemp -d)
HOME_BAK2="$HOME"
export HOME="$COST_DIR"
bash "$REPO_DIR/install.sh" >/dev/null
C_JB="$COST_DIR/.gemini/antigravity-cli/jenbach"
C_LOGS="$C_JB/usage_logs"
write_fixture_prices "$C_JB/prices.json"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$C_JB/.prices_next_check"
printf '%s\n' "$(( $(date +%s) + 3600 ))" > "$C_JB/.app_update_next_check"
assert_eq "install.sh initializes show_cost to true" "true" "$(jq -r '.show_cost' "$C_JB/report_config.json")"

# 16a. statusline.sh cost_source tracking, ~$ prefix, sticky api, and subagent formatting
SL_EST_ZERO=$(printf '%s' '{"session_id":"cs_zero","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":0,"total_output_tokens":0,"used_percentage":0},"cost":null,"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_contains "zero-cost est statusline shows ~\$0.000" '~$0.000' "$SL_EST_ZERO"

SL_EST_1=$(printf '%s' '{"session_id":"cs_est_1","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":20000,"total_output_tokens":2000,"used_percentage":10,"current_usage":{"input_tokens":10000,"cache_read_input_tokens":10000}},"cost":null,"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_contains "est statusline prefixes ~\$" '~$0.034' "$SL_EST_1"
assert_eq "est statusline persists cost_source=est" "est" "$(jq -r '.cost_source' "$C_LOGS/cs_est_1.json")"

# est with subagent cost -> ~$... (Sub: $...) with no ~ inside parens
cat << 'JSON' > "$C_LOGS/cs_est_sub.json"
{"timestamp":"2026-11-28 12:00","session_id":"cs_est_sub","last_turn_sig":"1000_1000_0","last_tot_in":1000,"model":"Gemini 4 Hydrogen (Medium)","input_tokens":1000,"uncached_tokens":1000,"cache_tokens":0,"cache_pct":0,"output_tokens":100,"main_cost_usd":0.002,"subagent_cost_usd":0.050,"cost_usd":0.052,"cost_source":"est","has_subagents":true,"subagent_records":[],"user_prompts":1}
JSON
SL_EST_SUB=$(printf '%s' '{"session_id":"cs_est_sub","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":5,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"cost":null,"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_contains "est with subagent prefixes leading ~\$ only" '~$0.052 (Sub: $0.050)' "$SL_EST_SUB"
assert_not_contains "est with subagent omits ~ inside Sub parens" '(Sub: ~$' "$SL_EST_SUB"

# api session -> $ without ~, sticky across subsequent tick omitting .cost
SL_API_1=$(printf '%s' '{"session_id":"cs_api_1","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":5,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"cost":{"total_usd":1.50,"subagent_usd":0.25},"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_contains "api statusline omits ~ prefix" '| $1.500 (Sub: $0.250) |' "$(printf '%s' "$SL_API_1" | tr '│' '|')"
assert_not_contains "api statusline has no ~\$" '~$' "$SL_API_1"
assert_eq "api statusline persists cost_source=api" "api" "$(jq -r '.cost_source' "$C_LOGS/cs_api_1.json")"

SL_API_2=$(printf '%s' '{"session_id":"cs_api_1","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":2000,"total_output_tokens":200,"used_percentage":8,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_not_contains "sticky api statusline stays without ~\$ when .cost omitted" '~$' "$SL_API_2"
assert_eq "sticky api keeps cost_source=api" "api" "$(jq -r '.cost_source' "$C_LOGS/cs_api_1.json")"

# Syncing spinner when lock exists and .subagents is empty ($sub_total == 0)
mkdir -p "$C_LOGS/.sub_cs_sync.lock"
SL_SYNC_EMPTY=$(printf '%s' '{"session_id":"cs_sync","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":5,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[],"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_not_contains "sync lock with 0 subagents never prints 0 sub" "0 sub" "$SL_SYNC_EMPTY"
assert_eq "sync lock with 0 subagents prints bare spinner" "true" "$(printf '%s' "$SL_SYNC_EMPTY" | grep -qE '│ ~\$0\.002 [⣷⣯⣟⡿⢿⣻⣽⣾] │' && echo true || echo false)"

# 16b. statusline.sh with show_cost=false across widths (120/85/60) x themes (modern/compact/plain) + spinner + persistence
"$C_JB/report.sh" set cost off >/dev/null
rm -f "$C_LOGS/cs_off_persist.json"

for th in modern compact plain; do
  "$C_JB/report.sh" set theme "$th" >/dev/null
  for tw in 120 85 60; do
    SL_OFF_IDLE=$(printf '%s' "{\"session_id\":\"cs_off_persist\",\"model\":{\"display_name\":\"Gemini 4 Hydrogen (Medium)\"},\"context_window\":{\"total_input_tokens\":10000,\"total_output_tokens\":1000,\"used_percentage\":32,\"current_usage\":{\"input_tokens\":2000,\"cache_read_input_tokens\":8000}},\"quota\":{\"gemini-weekly\":{\"remaining_fraction\":0.81}},\"terminal_width\":$tw}" | "$C_JB/statusline.sh")
    SL_OFF_STRIP=$(printf '%s' "$SL_OFF_IDLE" | sed $'s/\x1b\\[[0-9;]*m//g')
    assert_not_contains "show_cost=false ($th w=$tw idle) has zero \$" '$' "$SL_OFF_STRIP"
    assert_not_contains "show_cost=false ($th w=$tw idle) has no │ │" '│ │' "$SL_OFF_STRIP"
    assert_not_contains "show_cost=false ($th w=$tw idle) has no | |" '| |' "$SL_OFF_STRIP"
    assert_not_contains "show_cost=false ($th w=$tw idle) has no · ·" '· ·' "$SL_OFF_STRIP"
    if [ "$th" = "plain" ]; then
      assert_eq "show_cost=false (plain w=$tw idle) pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$SL_OFF_STRIP") || true)"
    fi
  done
done

# Non-destructive persistence check when show_cost=false
assert_eq "show_cost=false still persists cost_usd > 0" "true" "$(jq -e '.cost_usd > 0' "$C_LOGS/cs_off_persist.json")"
assert_eq "show_cost=false still persists main_cost_usd > 0" "true" "$(jq -e '.main_cost_usd > 0' "$C_LOGS/cs_off_persist.json")"
assert_eq "show_cost=false still persists cost_source=est" "est" "$(jq -r '.cost_source' "$C_LOGS/cs_off_persist.json")"

# Busy subagent spinner preserved when show_cost=false (wide/medium/narrow, status-sub off, plain, sync lock with 0 sub)
"$C_JB/report.sh" set theme modern >/dev/null
SL_OFF_BUSY_120=$(printf '%s' '{"session_id":"cs_off_busy","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":32,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[{"status":"running"}],"quota":{"gemini-weekly":{"remaining_fraction":0.81}},"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_eq "show_cost=false modern w=120 busy shows spinner + count" "true" "$(printf '%s' "$SL_OFF_BUSY_120" | grep -qE '│ [⣷⣯⣟⡿⢿⣻⣽⣾] 1 sub │' && echo true || echo false)"
assert_not_contains "show_cost=false modern w=120 busy has zero \$" '$' "$SL_OFF_BUSY_120"

SL_OFF_BUSY_85=$(printf '%s' '{"session_id":"cs_off_busy","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":32,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[{"status":"running"}],"quota":{"gemini-weekly":{"remaining_fraction":0.81}},"terminal_width":85}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_eq "show_cost=false modern w=85 busy shows spinner + count" "true" "$(printf '%s' "$SL_OFF_BUSY_85" | grep -qE '│ [⣷⣯⣟⡿⢿⣻⣽⣾] 1 sub │' && echo true || echo false)"

SL_OFF_BUSY_60=$(printf '%s' '{"session_id":"cs_off_busy","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":32,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[{"status":"running"}],"quota":{"gemini-weekly":{"remaining_fraction":0.81}},"terminal_width":60}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_eq "show_cost=false modern w=60 busy shows bare spinner" "true" "$(printf '%s' "$SL_OFF_BUSY_60" | grep -qE '· [⣷⣯⣟⡿⢿⣻⣽⣾] ·' && echo true || echo false)"

SL_OFF_SYNC_0=$(printf '%s' '{"session_id":"cs_sync","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":32,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[],"quota":{"gemini-weekly":{"remaining_fraction":0.81}},"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_eq "show_cost=false sync lock with 0 sub prints bare spinner" "true" "$(printf '%s' "$SL_OFF_SYNC_0" | grep -qE '│ [⣷⣯⣟⡿⢿⣻⣽⣾] │' && echo true || echo false)"
assert_not_contains "show_cost=false sync lock never prints 0 sub" "0 sub" "$SL_OFF_SYNC_0"
rmdir "$C_LOGS/.sub_cs_sync.lock" 2>/dev/null || true

"$C_JB/report.sh" set status-sub off >/dev/null
SL_OFF_NOSUBD=$(printf '%s' '{"session_id":"cs_off_busy","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":32,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[{"status":"running"}],"quota":{"gemini-weekly":{"remaining_fraction":0.81}},"terminal_width":120}' | NO_COLOR=1 "$C_JB/statusline.sh")
assert_eq "show_cost=false status-sub=off busy shows bare spinner" "true" "$(printf '%s' "$SL_OFF_NOSUBD" | grep -qE '│ [⣷⣯⣟⡿⢿⣻⣽⣾] │' && echo true || echo false)"
"$C_JB/report.sh" set status-sub on >/dev/null

"$C_JB/report.sh" set theme plain >/dev/null
SL_OFF_PLAIN_BUSY=$(printf '%s' '{"session_id":"cs_off_busy","model":{"display_name":"Gemini 4 Hydrogen (Medium)"},"context_window":{"total_input_tokens":1000,"total_output_tokens":100,"used_percentage":32,"current_usage":{"input_tokens":1000,"cache_read_input_tokens":0}},"subagents":[{"status":"running"}],"quota":{"gemini-weekly":{"remaining_fraction":0.81}},"terminal_width":120}' | "$C_JB/statusline.sh")
assert_eq "show_cost=false plain busy shows ASCII spinner + count" "true" "$(printf '%s' "$SL_OFF_PLAIN_BUSY" | grep -qE '\| [|/\\-] 1 sub \|' && echo true || echo false)"
assert_eq "show_cost=false plain busy pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$SL_OFF_PLAIN_BUSY") || true)"
"$C_JB/report.sh" set theme modern >/dev/null

# 16c. report.sh Est. Cost vs Total Spend, weeks header, and show_cost=false layout/footer/auto-fit
"$C_JB/report.sh" set cost on >/dev/null
rm -f "$C_LOGS"/*.json

# All API sessions -> Total Spend: and weeks Total
cat << 'JSON' > "$C_LOGS/r_api_1.json"
{"timestamp":"2026-11-23 10:00","session_id":"r_api_1","model":"Gemini 4 Hydrogen (High)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.100,"subagent_cost_usd":0,"cost_usd":0.100,"cost_source":"api","user_prompts":2}
JSON
cat << 'JSON' > "$C_LOGS/r_api_2.json"
{"timestamp":"2026-11-24 11:00","session_id":"r_api_2","model":"Gemini 4 Hydrogen (High)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.200,"subagent_cost_usd":0,"cost_usd":0.200,"cost_source":"api","user_prompts":1}
JSON
REP_ALL_API=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_contains "all-api report shows Total Spend:" "Total Spend: \$0.300" "$REP_ALL_API"
assert_not_contains "all-api report omits Est. Cost:" "Est. Cost:" "$REP_ALL_API"
assert_not_contains "all-api report omits Estimation only" "Estimation only" "$REP_ALL_API"
assert_not_contains "all-api report omits ~ Estimated from token prices" "~ Estimated from token prices" "$REP_ALL_API"
"$C_JB/report.sh" set theme plain >/dev/null
REP_ALL_API_PLN=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_contains "all-api plain shows Jenbach Usage (all)" "Jenbach Usage (all)" "$REP_ALL_API_PLN"
assert_contains "all-api plain shows Total Spend:" "Total Spend: \$0.300" "$REP_ALL_API_PLN"
assert_not_contains "all-api plain omits Estimation only" "Estimation only" "$REP_ALL_API_PLN"
"$C_JB/report.sh" set cost off >/dev/null
REP_ALL_API_OFF=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_not_contains "all-api show_cost=false omits Estimation only" "Estimation only" "$REP_ALL_API_OFF"
assert_not_contains "all-api show_cost=false omits Total Spend" "Total Spend" "$REP_ALL_API_OFF"
"$C_JB/report.sh" set cost on >/dev/null
"$C_JB/report.sh" set theme modern >/dev/null
WEEKS_ALL_API=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" weeks)
assert_contains "all-api weeks header shows Total" "Output Total" "$(printf '%s\n' "$WEEKS_ALL_API" | tr -s ' ')"
assert_not_contains "all-api weeks omits Est. Cost" "Est. Cost" "$WEEKS_ALL_API"

# Mixed (api + est) -> Est. Cost: ~$ and weeks Est. Cost, plus filter-scoped $all_api isolation
cat << 'JSON' > "$C_LOGS/r_est_1.json"
{"timestamp":"2026-11-25 12:00","session_id":"r_est_1","model":"Gemini 4 Hydrogen (High)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.050,"subagent_cost_usd":0.025,"cost_usd":0.075,"cost_source":"est","has_subagents":true,"subagent_records":[{"session_id":"sub_r1","timestamp":"2026-11-25 12:01","model":"Gemini 3 Flash","uncached_tokens":500,"cache_tokens":500,"output_tokens":50,"cost_usd":0.010}],"user_prompts":1}
JSON
REP_MIXED=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_contains "mixed report shows Est. Cost: ~\$" "Est. Cost: ~\$0.375" "$REP_MIXED"
assert_contains "mixed report shows Subagent (API) residual when cost on" "Subagent (API)" "$REP_MIXED"
assert_not_contains "mixed report omits Estimation only suffix" "Estimation only" "$REP_MIXED"
assert_contains "mixed report shows ~ Estimated from token prices footer" "· ~ Estimated from token prices" "$REP_MIXED"
MAX_RAW_MIXED=$(printf '%s\n' "$REP_MIXED" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "mixed report W115 raw <= 160" "true" "$([ "$MAX_RAW_MIXED" -le 160 ] && echo true || echo false)"
assert_eq "mixed report (modern) unified visible width" "1" "$(printf '%s\n' "$REP_MIXED" | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |[├└]─ )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"
"$C_JB/report.sh" set theme compact >/dev/null
REP_MIXED_CMP=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_contains "mixed compact report shows Est. Cost: ~\$" "Est. Cost: ~\$0.375" "$REP_MIXED_CMP"
assert_contains "mixed compact report shows ~ Estimated from token prices footer" "· ~ Estimated from token prices" "$REP_MIXED_CMP"
"$C_JB/report.sh" set theme modern >/dev/null
REP_TODAY_API=$(NO_COLOR=1 JENBACH_TODAY=2026-11-23 JENBACH_WIDTH=115 "$C_JB/report.sh" today)
assert_contains "filter-scoped today (api only) shows Total Spend:" "Total Spend: \$0.100" "$REP_TODAY_API"
assert_not_contains "filter-scoped today (api only) omits ~ Estimated from token prices" "~ Estimated from token prices" "$REP_TODAY_API"
WEEKS_MIXED=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" weeks)
assert_contains "mixed weeks header shows Est. Cost" "Est. Cost" "$WEEKS_MIXED"

# Legacy log missing cost_source and malformed cost_source -> treated as est -> Est. Cost: ~$
rm -f "$C_LOGS/r_api_1.json" "$C_LOGS/r_api_2.json" "$C_LOGS/r_est_1.json"
cat << 'JSON' > "$C_LOGS/r_leg_1.json"
{"timestamp":"2026-11-26 09:00","session_id":"r_leg_1","model":"Gemini 4 Hydrogen (High)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.040,"subagent_cost_usd":0,"cost_usd":0.040,"user_prompts":1}
JSON
cat << 'JSON' > "$C_LOGS/r_mal_1.json"
{"timestamp":"2026-11-26 10:00","session_id":"r_mal_1","model":"Gemini 4 Hydrogen (High)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"cost_source":null,"user_prompts":1}
JSON
REP_LEG=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_contains "legacy/null cost_source shows Est. Cost: ~\$" "Est. Cost: ~\$0.050" "$REP_LEG"
assert_contains "legacy/null cost_source shows ~ Estimated from token prices" "· ~ Estimated from token prices" "$REP_LEG"
rm -f "$C_LOGS/r_mal_1.json"
WEEKS_LEG=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" weeks)
assert_contains "legacy weeks header shows Est. Cost" "Est. Cost" "$WEEKS_LEG"

# week & week #1 filters with estimated sessions across modern/plain and W115/W80
REP_WK_MOD=$(NO_COLOR=1 JENBACH_TODAY=2026-11-28 JENBACH_WIDTH=115 "$C_JB/report.sh" week)
assert_contains "week modern shows Jenbach Usage · week (" "Jenbach Usage · week (" "$REP_WK_MOD"
assert_contains "week modern shows Est. Cost: ~\$" "Est. Cost: ~\$0.040" "$REP_WK_MOD"
assert_not_contains "week modern omits Estimation only" "Estimation only" "$REP_WK_MOD"
MAX_RAW_WK_MOD=$(printf '%s\n' "$REP_WK_MOD" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "week modern W115 raw <= 160" "true" "$([ "$MAX_RAW_WK_MOD" -le 160 ] && echo true || echo false)"
assert_eq "week modern W115 unified visible width" "1" "$(printf '%s\n' "$REP_WK_MOD" | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |[├└]─ )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"

REP_WK1_MOD=$(NO_COLOR=1 JENBACH_TODAY=2026-12-03 JENBACH_WIDTH=115 "$C_JB/report.sh" week 1)
assert_contains "week #1 modern shows Jenbach Usage · week #1 (" "Jenbach Usage · week #1 (" "$REP_WK1_MOD"
assert_contains "week #1 modern shows Est. Cost: ~\$" "Est. Cost: ~\$0.040" "$REP_WK1_MOD"
assert_eq "week #1 modern W115 unified visible width" "1" "$(printf '%s\n' "$REP_WK1_MOD" | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |[├└]─ )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"

REP_WK_MOD_80=$(NO_COLOR=1 JENBACH_TODAY=2026-11-28 JENBACH_WIDTH=80 "$C_JB/report.sh" week)
assert_contains "week modern W80 shows Est. Cost: ~\$" "Est. Cost: ~\$0.040" "$REP_WK_MOD_80"
WK80_KPI_W=$(printf '%s\n' "$REP_WK_MOD_80" | grep -m1 '^╭' | awk '{print length($0)}')
assert_eq "week modern W80 KPI box width <= 78" "true" "$([ "$WK80_KPI_W" -le 78 ] && echo true || echo false)"

"$C_JB/report.sh" set theme plain >/dev/null
REP_WK_PLN=$(NO_COLOR=1 JENBACH_TODAY=2026-11-28 JENBACH_WIDTH=115 "$C_JB/report.sh" week)
assert_contains "week plain shows Jenbach Usage (week (" "Jenbach Usage (week (" "$REP_WK_PLN"
assert_contains "week plain shows Est. Cost: ~\$" "Est. Cost: ~\$0.040" "$REP_WK_PLN"
assert_contains "week plain shows | ~ Estimated from token prices" "| ~ Estimated from token prices" "$REP_WK_PLN"
assert_eq "week plain pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_WK_PLN") || true)"
MAX_RAW_WK_PLN=$(printf '%s\n' "$REP_WK_PLN" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
assert_eq "week plain W115 raw <= 160" "true" "$([ "$MAX_RAW_WK_PLN" -le 160 ] && echo true || echo false)"
assert_eq "week plain W115 unified visible width" "1" "$(printf '%s\n' "$REP_WK_PLN" | grep -E '^(\+-|\||Model |-|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |\|- )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"
"$C_JB/report.sh" set theme modern >/dev/null

# Restore mixed fixture with Subagent (API) residual and test show_cost=false across themes & modes
cat << 'JSON' > "$C_LOGS/r_est_1.json"
{"timestamp":"2026-11-25 12:00","session_id":"r_est_1","model":"Gemini 4 Hydrogen (High)","input_tokens":2000,"uncached_tokens":1000,"cache_tokens":1000,"output_tokens":200,"main_cost_usd":0.050,"subagent_cost_usd":0.025,"cost_usd":0.075,"cost_source":"est","has_subagents":true,"subagent_records":[{"session_id":"sub_r1","timestamp":"2026-11-25 12:01","model":"Gemini 3 Flash","uncached_tokens":500,"cache_tokens":500,"output_tokens":50,"cost_usd":0.010}],"user_prompts":1}
JSON
"$C_JB/report.sh" set cost off >/dev/null

for th in modern compact plain; do
  "$C_JB/report.sh" set theme "$th" >/dev/null
  for sm in split combined; do
    "$C_JB/report.sh" set subagent-mode "$sm" >/dev/null
    REP_OFF=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
    assert_not_contains "show_cost=false ($th $sm) has zero \$" '$' "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits Subagent (API)" "Subagent (API)" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits Prices updated" "Prices updated:" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits Est. Cost" "Est. Cost" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits Total Spend" "Total Spend" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits ~ Estimated from token prices" "~ Estimated from token prices" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) has no │  │" '│  │' "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) has no | |" '| |' "$REP_OFF"
    assert_contains "show_cost=false ($th $sm) keeps Sessions in KPI" "Sessions: 2" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits Cost/Total header in RECENT SESSIONS" "Out  Cost" "$REP_OFF"
    assert_not_contains "show_cost=false ($th $sm) omits Output  Total in USAGE BY MODEL" "Output  Total" "$REP_OFF"
    MAX_RAW_OFF=$(printf '%s\n' "$REP_OFF" | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')
    assert_eq "show_cost=false ($th $sm) W115 raw <= 160" "true" "$([ "$MAX_RAW_OFF" -le 160 ] && echo true || echo false)"
    if [ "$th" = "modern" ]; then
      assert_eq "show_cost=false (modern $sm) unified visible width" "1" "$(printf '%s\n' "$REP_OFF" | grep -E '^(╭|│|╰|Model |─|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |[├└]─ )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"
    elif [ "$th" = "plain" ]; then
      assert_eq "show_cost=false (plain $sm) pure ASCII" "0" "$(LC_ALL=C grep -c '[^ -~]' <(printf '%s\n' "$REP_OFF") || true)"
      assert_eq "show_cost=false (plain $sm) unified visible width" "1" "$(printf '%s\n' "$REP_OFF" | grep -E '^(\+-|\||Model |-|Gemini |GRAND |Date |[0-9]{2}-[0-9]{2} |\|- )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"
    fi
  done
done

"$C_JB/report.sh" set theme modern >/dev/null
"$C_JB/report.sh" set subagent-mode split >/dev/null

# show_cost=false with show_history=false omits Prices updated footer; truncated footer omits Prices suffix
"$C_JB/report.sh" set history off >/dev/null
REP_OFF_NOHIST=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all)
assert_not_contains "show_cost=false history=off omits Prices updated" "Prices updated:" "$REP_OFF_NOHIST"
"$C_JB/report.sh" set history on >/dev/null

REP_OFF_N1=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" all -n 1)
assert_contains "show_cost=false truncated keeps Showing footer" "Showing 1 of 2 sessions." "$REP_OFF_N1"
assert_not_contains "show_cost=false truncated omits Prices suffix" "Prices:" "$REP_OFF_N1"

# show_cost=false jenbach weeks -> 7 columns, zero $, unified width
WEEKS_OFF=$(NO_COLOR=1 JENBACH_WIDTH=115 "$C_JB/report.sh" weeks)
assert_not_contains "show_cost=false weeks has zero \$" '$' "$WEEKS_OFF"
assert_not_contains "show_cost=false weeks omits Total" "Total" "$WEEKS_OFF"
assert_not_contains "show_cost=false weeks omits Est. Cost" "Est. Cost" "$WEEKS_OFF"
assert_eq "show_cost=false weeks unified visible width" "1" "$(printf '%s\n' "$WEEKS_OFF" | grep -E '^(#|─|0 |GRAND )' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"

# show_cost=false auto_fit_height: reclaimed untrimmed line vs truncated <= 20 lines at JENBACH_HEIGHT=28
rm -f "$C_LOGS"/*.json
for i in 1 2 3 4 5; do
  cat << JSON > "$C_LOGS/af_0${i}.json"
{"timestamp":"2026-11-28 10:0${i}","session_id":"af_0${i}","model":"Gemini 4 Hydrogen (High)","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"cost_source":"est","user_prompts":1}
JSON
done
# With 1 model row ($model_rows=2), fixed_lines = 8 + 5 + (2+5) + 4 = 24. At JENBACH_HEIGHT=28:
# show_cost=true -> row_budget=4 -> 5 sessions truncate to 4.
# show_cost=false -> cand_rows=5 <= 28 - (24 - 1) = 5 -> all 5 fit without truncation, total lines = 20!
"$C_JB/report.sh" set cost on >/dev/null
REP_AF_ON=$(NO_COLOR=1 JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$C_JB/report.sh" all)
assert_contains "show_cost=true H=28 5 sessions truncates to 4" "RECENT SESSIONS (SHOWING 4 OF 5)" "$REP_AF_ON"

"$C_JB/report.sh" set cost off >/dev/null
REP_AF_OFF=$(NO_COLOR=1 JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$C_JB/report.sh" all)
assert_not_contains "show_cost=false H=28 reclaims Prices line and shows all 5" "SHOWING 4 OF 5" "$REP_AF_OFF"
assert_eq "show_cost=false H=28 reclaimed line count <= 20" "true" "$([ "$(printf '%s\n' "$REP_AF_OFF" | wc -l)" -le 20 ] && echo true || echo false)"

# Add 2 more sessions so truncation IS required even with show_cost=false -> must still stay <= 20 lines
for i in 6 7; do
  cat << JSON > "$C_LOGS/af_0${i}.json"
{"timestamp":"2026-11-28 10:0${i}","session_id":"af_0${i}","model":"Gemini 4 Hydrogen (High)","input_tokens":1000,"uncached_tokens":500,"cache_tokens":500,"output_tokens":100,"main_cost_usd":0.010,"subagent_cost_usd":0,"cost_usd":0.010,"cost_source":"est","user_prompts":1}
JSON
done
REP_AF_OFF_TRUNC=$(NO_COLOR=1 JENBACH_WIDTH=115 JENBACH_HEIGHT=28 "$C_JB/report.sh" all)
assert_contains "show_cost=false H=28 7 sessions truncates to 4" "RECENT SESSIONS (SHOWING 4 OF 7)" "$REP_AF_OFF_TRUNC"
assert_eq "show_cost=false H=28 truncated line count <= 20" "true" "$([ "$(printf '%s\n' "$REP_AF_OFF_TRUNC" | wc -l)" -le 20 ] && echo true || echo false)"

# jenbach info, jenbach config, jenbach prices, set cost validation & restore
INFO_OFF=$(NO_COLOR=1 "$C_JB/report.sh" info)
assert_contains "jenbach info shows cost=off" "Display    : subagent_mode=split, status_sub=on, cost=off" "$INFO_OFF"
assert_eq "jenbach info with cost=off unified box width" "1" "$(printf '%s\n' "$INFO_OFF" | grep -E '^(╭|│|╰)' | awk '{print length($0)}' | sort -u | wc -l | tr -d ' ')"

PRICES_WHILE_OFF=$(NO_COLOR=1 "$C_JB/report.sh" prices)
assert_contains "jenbach prices still works when show_cost=false" "MODEL PRICING PER 1M TOKENS" "$PRICES_WHILE_OFF"
assert_contains "jenbach prices still displays \$ amounts when show_cost=false" '$1.500' "$PRICES_WHILE_OFF"

CFG_OUT_OFF=$(NO_COLOR=1 "$C_JB/report.sh" config)
assert_contains "config non-TTY lists set cost [on|off]" "!jenbach set cost [on|off]" "$CFG_OUT_OFF"
assert_contains "config non-TTY shows [15] Show Cost / Est. Cost" "[15] Show Cost / Est. Cost" "$CFG_OUT_OFF"
assert_contains "config non-TTY shows [16] Reset / Clear All Session Logs" "[16] Reset / Clear All Session Logs" "$CFG_OUT_OFF"

if "$C_JB/report.sh" set cost invalid >/dev/null 2>&1; then
  echo "FAIL: set cost invalid should exit 1" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

"$C_JB/report.sh" set cost on >/dev/null
INFO_ON=$(NO_COLOR=1 "$C_JB/report.sh" info)
assert_contains "jenbach info shows cost=on after re-enable" "Display    : subagent_mode=split, status_sub=on, cost=on" "$INFO_ON"

# install.sh preserves existing show_cost=false on re-install
"$C_JB/report.sh" set cost off >/dev/null
bash "$REPO_DIR/install.sh" >/dev/null
assert_eq "install.sh preserves existing show_cost=false" "false" "$(jq -r '.show_cost' "$C_JB/report_config.json")"

export HOME="$HOME_BAK2"
rm -rf "$COST_DIR"

# 17. Subagent finalization sync, 0-fork settled skip, legacy 2-token TTL, terminal statuses & Path B lock handling
SETTLE_DIR=$(mktemp -d)
HOME_BAK3="$HOME"
export HOME="$SETTLE_DIR"
bash "$REPO_DIR/install.sh" >/dev/null
S_JB="$HOME/.gemini/antigravity-cli/jenbach"
S_LOGS="$S_JB/usage_logs"

MOCK_CNT_DIR=$(mktemp -d)
MOCK_CNT_FILE="$SETTLE_DIR/py_calls.count"
: > "$MOCK_CNT_FILE"
cat << 'SH' > "$MOCK_CNT_DIR/python3"
#!/usr/bin/env bash
echo 1 >> "$MOCK_CNT_FILE"
OUT_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT_FILE="$2"; shift 2 ;;
    *) shift ;;
  esac
done
if [ "${MOCK_PY_FAIL:-0}" = "1" ]; then
  exit 1
fi
if [ -n "$OUT_FILE" ]; then
  printf '{"cost_usd":0.123,"records":[{"id":"sub-1","cost_usd":0.123}]}\n' > "$OUT_FILE"
fi
exit 0
SH
chmod +x "$MOCK_CNT_DIR/python3"

# 17a. Running (settled=0, spinner visible) -> Completed transition (sync settle, final cost immediate, no spinner, settled=1)
S_SID="settle_001"
P_RUN=$(jq -nc --arg sid "$S_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"running"}],terminal_width:120}')
OUT_RUN=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_RUN" "$S_JB/statusline.sh")
assert_eq "running tick shows 4-row Braille spinner" "true" "$(printf '%s' "$OUT_RUN" | grep -qE '[⣷⣯⣟⡿⢿⣻⣽⣾]' && echo true || echo false)"
for _ in $(seq 1 30); do [ -f "$S_LOGS/.sub_${S_SID}.ttl" ] && [ ! -d "$S_LOGS/.sub_${S_SID}.lock" ] && break; sleep 0.05; done
assert_eq "running tick stamps async ttl ending in 0" "1_0 0" "$(_t=$(cat "$S_LOGS/.sub_${S_SID}.ttl"); echo "${_t#* }")"

P_DONE=$(jq -nc --arg sid "$S_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
OUT_DONE=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_DONE" "$S_JB/statusline.sh")
assert_contains "completion tick shows final subagent cost immediately" "(Sub: \$0.123)" "$OUT_DONE"
assert_eq "completion tick emits zero Braille spinner" "false" "$(jq -rn --arg s "$OUT_DONE" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"
assert_eq "completion tick cleans lock" "false" "$([ -d "$S_LOGS/.sub_${S_SID}.lock" ] && echo true || echo false)"
assert_eq "completion tick stamps settled=1 in ttl" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${S_SID}.ttl"); echo "${_t#* }")"

# 17b. Subsequent tick after settlement with expired epoch + same SUB_SIG -> 0 python3 forks and no lock
printf '1 1_1 1\n' > "$S_LOGS/.sub_${S_SID}.ttl"
: > "$MOCK_CNT_FILE"
OUT_SETTLED=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_DONE" "$S_JB/statusline.sh")
assert_eq "settled tick with expired epoch executes 0 python3 forks" "0" "$(wc -l < "$MOCK_CNT_FILE" | tr -d ' ')"
assert_eq "settled tick creates no lock" "false" "$([ -d "$S_LOGS/.sub_${S_SID}.lock" ] && echo true || echo false)"
assert_eq "settled tick emits zero Braille spinner" "false" "$(jq -rn --arg s "$OUT_SETTLED" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"

# 17c. Legacy 2-token .ttl ("1 1_1") settles once to "<ep> 1_1 1"
printf '1 1_1\n' > "$S_LOGS/.sub_${S_SID}.ttl"
: > "$MOCK_CNT_FILE"
OUT_LEGACY=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_DONE" "$S_JB/statusline.sh")
assert_eq "legacy 2-token ttl triggers 1 settlement sync" "1" "$(wc -l < "$MOCK_CNT_FILE" | tr -d ' ')"
assert_eq "legacy 2-token ttl upgrades to 3-token settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${S_SID}.ttl"); echo "${_t#* }")"

# 17d. Non-"completed" terminal statuses (failed, cancelled, error, timeout, aborted, "") clear spinner immediately
for term_st in failed cancelled error timeout aborted ""; do
  TS_SID="term_${term_st:-empty}"
  P_TERM=$(jq -nc --arg sid "$TS_SID" --arg st "$term_st" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:$st}],terminal_width:120}')
  OUT_TERM=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_TERM" "$S_JB/statusline.sh")
  assert_eq "terminal status '${term_st:-empty}' emits zero spinner" "false" "$(jq -rn --arg s "$OUT_TERM" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"
  assert_eq "terminal status '${term_st:-empty}' settles SUB_SIG 1_1 1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${TS_SID}.ttl"); echo "${_t#* }")"
done

# 17e. Final sync failure (mock python3 exiting 1) does NOT stamp settled=1 and cleans lock
FAIL_SID="settle_fail_001"
P_FAIL=$(jq -nc --arg sid "$FAIL_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
OUT_FAIL=$(MOCK_PY_FAIL=1 MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_FAIL" "$S_JB/statusline.sh")
assert_eq "failed final sync does not stamp ttl" "false" "$([ -f "$S_LOGS/.sub_${FAIL_SID}.ttl" ] && echo true || echo false)"
assert_eq "failed final sync cleans lock" "false" "$([ -d "$S_LOGS/.sub_${FAIL_SID}.lock" ] && echo true || echo false)"

# 17f. Path B lock drain (in-flight lock released after 100ms) + stale lock (>30s) recovery + active lock held past drain limit
DRAIN_SID="settle_drain_001"
mkdir -p "$S_LOGS/.sub_${DRAIN_SID}.lock"
date +%s > "$S_LOGS/.sub_${DRAIN_SID}.lock/ts"
( sleep 0.1; rm -rf "$S_LOGS/.sub_${DRAIN_SID}.lock" ) &
DRAIN_BG_PID=$!
P_DRAIN=$(jq -nc --arg sid "$DRAIN_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
OUT_DRAIN=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_DRAIN" "$S_JB/statusline.sh")
wait "$DRAIN_BG_PID" 2>/dev/null || true
assert_contains "Path B drains in-flight lock and displays final cost" "(Sub: \$0.123)" "$OUT_DRAIN"
assert_eq "Path B after drain stamps settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${DRAIN_SID}.ttl"); echo "${_t#* }")"

STALE_SID="settle_stale_001"
mkdir -p "$S_LOGS/.sub_${STALE_SID}.lock"
echo $(( $(date +%s) - 100 )) > "$S_LOGS/.sub_${STALE_SID}.lock/ts"
P_STALE=$(jq -nc --arg sid "$STALE_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
OUT_STALE=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_STALE" "$S_JB/statusline.sh")
assert_eq "Path B recovers stale lock and stamps settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${STALE_SID}.ttl"); echo "${_t#* }")"

HELD_SID="settle_held_001"
mkdir -p "$S_LOGS/.sub_${HELD_SID}.lock"
date +%s > "$S_LOGS/.sub_${HELD_SID}.lock/ts"
P_HELD=$(jq -nc --arg sid "$HELD_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
OUT_HELD=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_HELD" "$S_JB/statusline.sh")
assert_eq "Path B returns cleanly without ttl when lock stays held" "false" "$([ -f "$S_LOGS/.sub_${HELD_SID}.ttl" ] && echo true || echo false)"
rm -rf "$S_LOGS/.sub_${HELD_SID}.lock"

# 17g. Direct call under set -euo pipefail on python3 failure, timeout 2 hung python3, non-GNU timeout else branch, and missing sidecar
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  DIRECT_FAIL_RC=0
  MOCK_PY_FAIL=1 PATH="$MOCK_CNT_DIR:$PATH" jenbach_maybe_sync_subagents "$S_LOGS" "direct_fail" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_1" "2026-11-22 12:00" "false" || DIRECT_FAIL_RC=$?
  [ "$DIRECT_FAIL_RC" -eq 0 ] || exit 1
  [ ! -f "$S_LOGS/.sub_direct_fail.ttl" ] || exit 1
  [ ! -d "$S_LOGS/.sub_direct_fail.lock" ] || exit 1
)
assert_eq "direct Path B under set -euo pipefail survives python3 failure" "0" "$?"

MOCK_HANG_DIR=$(mktemp -d)
cat << 'SH' > "$MOCK_HANG_DIR/python3"
#!/usr/bin/env bash
sleep 4
SH
chmod +x "$MOCK_HANG_DIR/python3"
T_TO_START=$(date +%s)
P_TO=$(jq -nc '{session_id:"to_001",model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
PATH="$MOCK_HANG_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_TO" "$S_JB/statusline.sh" >/dev/null
T_TO_END=$(date +%s)
assert_eq "Path B timeout 2 bounds hung python3 <= 4s" "true" "$([ $((T_TO_END - T_TO_START)) -le 4 ] && echo true || echo false)"
assert_eq "Path B timeout 2 does not stamp settled ttl" "false" "$([ -f "$S_LOGS/.sub_to_001.ttl" ] && echo true || echo false)"
assert_eq "Path B timeout 2 cleans lock" "false" "$([ -d "$S_LOGS/.sub_to_001.lock" ] && echo true || echo false)"
rm -rf "$MOCK_HANG_DIR"

MOCK_NOGNU_DIR=$(mktemp -d)
cat << 'SH' > "$MOCK_NOGNU_DIR/timeout"
#!/usr/bin/env bash
exit 1
SH
chmod +x "$MOCK_NOGNU_DIR/timeout"
P_NOGNU=$(jq -nc '{session_id:"nognu_001",model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
OUT_NOGNU=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_NOGNU_DIR:$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_NOGNU" "$S_JB/statusline.sh")
assert_contains "Path B non-GNU timeout fallback runs python3 and shows cost" "(Sub: \$0.123)" "$OUT_NOGNU"
assert_eq "Path B non-GNU timeout fallback stamps settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_nognu_001.ttl"); echo "${_t#* }")"
rm -rf "$MOCK_NOGNU_DIR"

MOCK_NOOUT_DIR=$(mktemp -d)
cat << 'SH' > "$MOCK_NOOUT_DIR/python3"
#!/usr/bin/env bash
exit 0
SH
chmod +x "$MOCK_NOOUT_DIR/python3"
P_NOOUT=$(jq -nc '{session_id:"noout_001",model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
PATH="$MOCK_NOOUT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_NOOUT" "$S_JB/statusline.sh" >/dev/null
assert_eq "Path B without readable sidecar does not stamp ttl" "false" "$([ -f "$S_LOGS/.sub_noout_001.ttl" ] && echo true || echo false)"
rm -rf "$MOCK_NOOUT_DIR"

# 17h. Path B lock without ts (fresh + stale stat mtime), corrupt non-numeric ts, and sleep 0.05 failure fallback
NO_TS_STALE="nots_stale_001"
mkdir -p "$S_LOGS/.sub_${NO_TS_STALE}.lock"
touch -d "2020-01-01 00:00:00" "$S_LOGS/.sub_${NO_TS_STALE}.lock"
P_NOTS_STALE=$(jq -nc --arg sid "$NO_TS_STALE" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_NOTS_STALE" "$S_JB/statusline.sh" >/dev/null
assert_eq "Path B recovers lock without ts via stale mtime" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${NO_TS_STALE}.ttl"); echo "${_t#* }")"

CORRUPT_TS="corrupt_ts_001"
mkdir -p "$S_LOGS/.sub_${CORRUPT_TS}.lock"
printf 'notanumber\n' > "$S_LOGS/.sub_${CORRUPT_TS}.lock/ts"
P_CORRUPT=$(jq -nc --arg sid "$CORRUPT_TS" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"}],terminal_width:120}')
MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_CORRUPT" "$S_JB/statusline.sh" >/dev/null
assert_eq "Path B recovers lock with corrupt non-numeric ts" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${CORRUPT_TS}.ttl"); echo "${_t#* }")"

NO_TS_FRESH="nots_fresh_001"
mkdir -p "$S_LOGS/.sub_${NO_TS_FRESH}.lock"
MOCK_SLEEP_DIR=$(mktemp -d)
cat << 'SH' > "$MOCK_SLEEP_DIR/sleep"
#!/usr/bin/env bash
if [ "$1" = "0.05" ]; then exit 1; fi
exit 0
SH
chmod +x "$MOCK_SLEEP_DIR/sleep"
(
  . "$S_JB/lib/auto_update.sh"
  PATH="$MOCK_SLEEP_DIR:$MOCK_CNT_DIR:$PATH" jenbach_maybe_sync_subagents "$S_LOGS" "$NO_TS_FRESH" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_1" "2026-11-22 12:00" "false"
)
assert_eq "Path B sleep 0.05 fallback breaks cleanly on fresh lock without ts" "false" "$([ -f "$S_LOGS/.sub_${NO_TS_FRESH}.ttl" ] && echo true || echo false)"
rm -rf "$S_LOGS/.sub_${NO_TS_FRESH}.lock" "$MOCK_SLEEP_DIR"

# 17i. settled=1 + unexpired epoch re-triggers sync when SUB_SIG changes
SIGCHG_SID="sigchg_001"
printf '9999999999 1_1 1\n' > "$S_LOGS/.sub_${SIGCHG_SID}.ttl"
printf '{"cost_usd":0.050,"records":[]}\n' > "$S_LOGS/.sub_${SIGCHG_SID}.json"
: > "$MOCK_CNT_FILE"
P_SIGCHG=$(jq -nc --arg sid "$SIGCHG_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"sub-1",status:"completed"},{id:"sub-2",status:"completed"}],terminal_width:120}')
MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_SIGCHG" "$S_JB/statusline.sh" >/dev/null
assert_eq "settled=1 re-triggers sync when SUB_SIG changes to 2_2" "1" "$(wc -l < "$MOCK_CNT_FILE" | tr -d ' ')"
assert_eq "changed SUB_SIG updates ttl to 2_2 1" "2_2 1" "$(_t=$(cat "$S_LOGS/.sub_${SIGCHG_SID}.ttl"); echo "${_t#* }")"

# 17j. Mixed-status .subagents, remaining terminal tokens (done/finished/canceled/timed_out/stopped), uppercase, missing .status, and [null]
P_MIXED=$(jq -nc '{session_id:"mixed_001",model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"s1",status:"completed"},{id:"s2",status:"running"}],terminal_width:120}')
OUT_MIXED=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_MIXED" "$S_JB/statusline.sh")
assert_eq "mixed completed+running keeps spinner on" "true" "$(printf '%s' "$OUT_MIXED" | grep -qE '[⣷⣯⣟⡿⢿⣻⣽⣾]' && echo true || echo false)"
for _ in $(seq 1 30); do [ -f "$S_LOGS/.sub_mixed_001.ttl" ] && [ ! -d "$S_LOGS/.sub_mixed_001.lock" ] && break; sleep 0.05; done
assert_eq "mixed completed+running stamps 2_1 0" "2_1 0" "$(_t=$(cat "$S_LOGS/.sub_mixed_001.ttl"); echo "${_t#* }")"

for term_st2 in done finished canceled timed_out stopped COMPLETED; do
  TS2_SID="term2_${term_st2}"
  P_TERM2=$(jq -nc --arg sid "$TS2_SID" --arg st "$term_st2" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"s1",status:$st}],terminal_width:120}')
  OUT_TERM2=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_TERM2" "$S_JB/statusline.sh")
  assert_eq "terminal status '$term_st2' emits zero spinner" "false" "$(jq -rn --arg s "$OUT_TERM2" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"
  assert_eq "terminal status '$term_st2' settles 1_1 1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${TS2_SID}.ttl"); echo "${_t#* }")"
done

P_NO_STATUS=$(jq -nc '{session_id:"nost_001",model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"s1"}],terminal_width:120}')
OUT_NO_STATUS=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_NO_STATUS" "$S_JB/statusline.sh")
assert_eq "missing .status key emits zero spinner" "false" "$(jq -rn --arg s "$OUT_NO_STATUS" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"

P_NULL_ARR=$(jq -nc '{session_id:"nullarr_001",model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[null],terminal_width:120}')
OUT_NULL_ARR=$(MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_NULL_ARR" "$S_JB/statusline.sh")
assert_eq "subagents=[null] emits zero spinner" "false" "$(jq -rn --arg s "$OUT_NULL_ARR" '$s | test("[⣷⣯⣟⡿⢿⣻⣽⣾]")')"

# 17k. Unexpired settled=0 + matching SUB_SIG in Path B, corrupt next_ep, non-GNU timeout failure, leading-zero ts, and .reap contention
UNEXP_SID="unexp_001"
printf '9999999999 1_1 0\n' > "$S_LOGS/.sub_${UNEXP_SID}.ttl"
printf '{"cost_usd":0.010,"records":[]}\n' > "$S_LOGS/.sub_${UNEXP_SID}.json"
: > "$MOCK_CNT_FILE"
P_UNEXP=$(jq -nc --arg sid "$UNEXP_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"s1",status:"completed"}],terminal_width:120}')
MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_UNEXP" "$S_JB/statusline.sh" >/dev/null
assert_eq "unexpired settled=0 triggers Path B sync" "1" "$(wc -l < "$MOCK_CNT_FILE" | tr -d ' ')"
assert_eq "unexpired settled=0 upgrades to settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${UNEXP_SID}.ttl"); echo "${_t#* }")"

BADEP_SID="badep_001"
printf 'badep 1_1 1\n' > "$S_LOGS/.sub_${BADEP_SID}.ttl"
printf '{"cost_usd":0.010,"records":[]}\n' > "$S_LOGS/.sub_${BADEP_SID}.json"
: > "$MOCK_CNT_FILE"
P_BADEP=$(jq -nc --arg sid "$BADEP_SID" '{session_id:$sid,model:{display_name:"Gemini 4 Argon (Medium)"},context_window:{total_input_tokens:1000,total_output_tokens:100,used_percentage:5,current_usage:{input_tokens:1000,cache_read_input_tokens:0}},cost:{total_usd:0},subagents:[{id:"s1",status:"completed"}],terminal_width:120}')
MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" bash -c 'printf "%s" "$1" | "$2"' _ "$P_BADEP" "$S_JB/statusline.sh" >/dev/null
assert_eq "corrupt next_ep in ttl triggers sync" "1" "$(wc -l < "$MOCK_CNT_FILE" | tr -d ' ')"
assert_eq "corrupt next_ep in ttl repairs to settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${BADEP_SID}.ttl"); echo "${_t#* }")"

MOCK_NOGNU_FAIL_DIR=$(mktemp -d)
cat << 'SH' > "$MOCK_NOGNU_FAIL_DIR/timeout"
#!/usr/bin/env bash
exit 1
SH
chmod +x "$MOCK_NOGNU_FAIL_DIR/timeout"
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  MOCK_PY_FAIL=1 PATH="$MOCK_NOGNU_FAIL_DIR:$MOCK_CNT_DIR:$PATH" jenbach_maybe_sync_subagents "$S_LOGS" "nognufail_001" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_1" "2026-11-22 12:00" "false"
)
assert_eq "non-GNU timeout else branch failure exits 0 under set -euo pipefail" "0" "$?"
assert_eq "non-GNU timeout else branch failure does not stamp ttl" "false" "$([ -f "$S_LOGS/.sub_nognufail_001.ttl" ] && echo true || echo false)"
rm -rf "$MOCK_NOGNU_FAIL_DIR"

LEADZERO_SID="leadzero_001"
mkdir -p "$S_LOGS/.sub_${LEADZERO_SID}.lock"
printf '08\n' > "$S_LOGS/.sub_${LEADZERO_SID}.lock/ts"
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  PATH="$MOCK_CNT_DIR:$PATH" jenbach_maybe_sync_subagents "$S_LOGS" "$LEADZERO_SID" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_1" "2026-11-22 12:00" "false"
)
assert_eq "leading-zero ts 08 does not crash under set -euo pipefail" "0" "$?"
assert_eq "leading-zero ts 08 reaped and settled=1" "1_1 1" "$(_t=$(cat "$S_LOGS/.sub_${LEADZERO_SID}.ttl"); echo "${_t#* }")"

REAP_CONT_SID="reapcont_001"
mkdir -p "$S_LOGS/.sub_${REAP_CONT_SID}.lock" "$S_LOGS/.sub_${REAP_CONT_SID}.lock.reap"
printf '1\n' > "$S_LOGS/.sub_${REAP_CONT_SID}.lock/ts"
REAP_RC=0
(
  . "$S_JB/lib/auto_update.sh"
  _jenbach_reap_stale_sub_lock "$S_LOGS/.sub_${REAP_CONT_SID}.lock" "$(date +%s)"
) || REAP_RC=$?
assert_eq "reap contention returns 1 without deleting lock" "true" "$([ "$REAP_RC" -eq 1 ] && [ -d "$S_LOGS/.sub_${REAP_CONT_SID}.lock" ] && echo true || echo false)"
rm -rf "$S_LOGS/.sub_${REAP_CONT_SID}.lock" "$S_LOGS/.sub_${REAP_CONT_SID}.lock.reap"

# 17l. Path A bg error/no-out/owner-mismatch, Path B owner-mismatch, stale .reap recovery, and mv-fail reap
PA_FAIL_SID="pafail_001"
mkdir -p "$S_LOGS/.sub_${PA_FAIL_SID}.lock"
printf 'tok1\n' > "$S_LOGS/.sub_${PA_FAIL_SID}.lock/owner"
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  MOCK_PY_FAIL=1 PATH="$MOCK_CNT_DIR:$PATH" _jenbach_sync_subagents_bg "$S_LOGS" "$PA_FAIL_SID" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_0" "2026-11-22 12:00" "$S_LOGS/.sub_${PA_FAIL_SID}.lock" "tok1"
)
assert_eq "Path A bg failure leaves no sidecar or ttl or lock" "true" "$([ ! -f "$S_LOGS/.sub_${PA_FAIL_SID}.json" ] && [ ! -f "$S_LOGS/.sub_${PA_FAIL_SID}.ttl" ] && [ ! -d "$S_LOGS/.sub_${PA_FAIL_SID}.lock" ] && echo true || echo false)"

PA_NOOUT_DIR=$(mktemp -d)
cat << 'SH' > "$PA_NOOUT_DIR/python3"
#!/usr/bin/env bash
exit 0
SH
chmod +x "$PA_NOOUT_DIR/python3"
PA_NOOUT_SID="panoout_001"
mkdir -p "$S_LOGS/.sub_${PA_NOOUT_SID}.lock"
printf 'tok2\n' > "$S_LOGS/.sub_${PA_NOOUT_SID}.lock/owner"
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  PATH="$PA_NOOUT_DIR:$PATH" _jenbach_sync_subagents_bg "$S_LOGS" "$PA_NOOUT_SID" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_0" "2026-11-22 12:00" "$S_LOGS/.sub_${PA_NOOUT_SID}.lock" "tok2"
)
assert_eq "Path A bg no-out leaves no ttl and cleans lock" "true" "$([ ! -f "$S_LOGS/.sub_${PA_NOOUT_SID}.ttl" ] && [ ! -d "$S_LOGS/.sub_${PA_NOOUT_SID}.lock" ] && echo true || echo false)"
rm -rf "$PA_NOOUT_DIR"

PA_OWN_SID="paown_001"
mkdir -p "$S_LOGS/.sub_${PA_OWN_SID}.lock"
printf 'new_owner\n' > "$S_LOGS/.sub_${PA_OWN_SID}.lock/owner"
printf '{"cost_usd":0.999}\n' > "$S_LOGS/.sub_${PA_OWN_SID}.json"
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  MOCK_CNT_FILE="$MOCK_CNT_FILE" PATH="$MOCK_CNT_DIR:$PATH" _jenbach_sync_subagents_bg "$S_LOGS" "$PA_OWN_SID" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_0" "2026-11-22 12:00" "$S_LOGS/.sub_${PA_OWN_SID}.lock" "stale_tok"
)
assert_eq "Path A bg owner mismatch preserves newer sidecar and lock" "true" "$(grep -q '0.999' "$S_LOGS/.sub_${PA_OWN_SID}.json" && [ -d "$S_LOGS/.sub_${PA_OWN_SID}.lock" ] && [ ! -f "$S_LOGS/.sub_${PA_OWN_SID}.ttl" ] && echo true || echo false)"
rm -rf "$S_LOGS/.sub_${PA_OWN_SID}.lock"

PB_OWN_DIR=$(mktemp -d)
cat << 'SH' > "$PB_OWN_DIR/python3"
#!/usr/bin/env bash
OUT_FILE=""
while [ $# -gt 0 ]; do
  case "$1" in
    --out) OUT_FILE="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$OUT_FILE" ] && printf '{"cost_usd":0.111,"records":[]}\n' > "$OUT_FILE"
printf 'hijacked_owner\n' > "${OUT_FILE%.json.tmp.*}.lock/owner"
exit 0
SH
chmod +x "$PB_OWN_DIR/python3"
PB_OWN_SID="pbown_001"
printf '{"cost_usd":0.888}\n' > "$S_LOGS/.sub_${PB_OWN_SID}.json"
(
  set -euo pipefail
  . "$S_JB/lib/auto_update.sh"
  PATH="$PB_OWN_DIR:$PATH" jenbach_maybe_sync_subagents "$S_LOGS" "$PB_OWN_SID" "$HOME/.gemini/antigravity-cli" "$S_JB/prices.json" "$S_JB/lib" "1_1" "2026-11-22 12:00" "false"
)
assert_eq "Path B owner mismatch preserves newer sidecar, lock, and skips ttl" "true" "$(grep -q '0.888' "$S_LOGS/.sub_${PB_OWN_SID}.json" && [ -d "$S_LOGS/.sub_${PB_OWN_SID}.lock" ] && [ ! -f "$S_LOGS/.sub_${PB_OWN_SID}.ttl" ] && echo true || echo false)"
rm -rf "$S_LOGS/.sub_${PB_OWN_SID}.lock" "$PB_OWN_DIR"

REAP_STALE_DIR_SID="reapstale_001"
mkdir -p "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock" "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock.reap"
printf '1\n' > "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock/ts"
touch -d "2020-01-01 00:00:00" "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock.reap"
(
  . "$S_JB/lib/auto_update.sh"
  _jenbach_reap_stale_sub_lock "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock" "$(date +%s)"
)
assert_eq "stale .reap dir (>5s) is recovered and reaps stale lock" "true" "$([ "$?" -eq 0 ] && [ ! -d "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock" ] && [ ! -d "$S_LOGS/.sub_${REAP_STALE_DIR_SID}.lock.reap" ] && echo true || echo false)"

MV_FAIL_SID="mvfail_001"
MV_FAIL_RC=0
(
  . "$S_JB/lib/auto_update.sh"
  _jenbach_reap_stale_sub_lock "$S_LOGS/.sub_${MV_FAIL_SID}.lock" "$(date +%s)"
) || MV_FAIL_RC=$?
assert_eq "reap mv failure on missing lock returns 1" "1" "$MV_FAIL_RC"

export HOME="$HOME_BAK3"
rm -rf "$SETTLE_DIR" "$MOCK_CNT_DIR"

echo "Tests finished: $PASS passed, $FAIL failed."
[ "$FAIL" -eq 0 ]
