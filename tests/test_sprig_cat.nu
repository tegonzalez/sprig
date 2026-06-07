#!/usr/bin/env nu
# test_sprig_cat.nu — verbatim-equality tests for sprig cat (cat-impl) after rope md migration.
#
# Fixture store layout:
#   "Project A" (branch, intro) → "Task 1" (leaf, do x), "Task 2" (branch, subgoal) → "Sub a" (leaf, details)
#   "loose" (leaf, value at root)
#
# Six cases: {root-cat, branch-cat, leaf-cat} × {rich, text, json}
# Each uses assert-eq against a verbatim expected string (stdio runner trims stdout).

use ../nu-lib/lib/test.nu *

# Path to the cat helper that holds the fixture store and pure cat-impl-pure logic.
let helper = ($env.CURRENT_FILE | path dirname | path join "cat_helper.nu" | path expand)

# ── Cases ─────────────────────────────────────────────────────────────────────

def cases [] { [

    # ── root-cat × rich ───────────────────────────────────────────────────────
    {name: "sc-01-root-cat-rich"
     tags: ["cat" "rich" "root"]
     runner: "stdio"
     nu_src: $"^nu '($helper)' '' 'rich' | ansi strip"
     expected: "# Project A\nintro\n\n## Task 1\ndo x\n\n## Task 2\nsubgoal\n\n### Sub a\ndetails\n# loose\nvalue at root"}

    # ── root-cat × text ───────────────────────────────────────────────────────
    {name: "sc-02-root-cat-text"
     tags: ["cat" "text" "root"]
     runner: "stdio"
     nu_src: $"^nu '($helper)' '' 'text'"
     expected: "# Project A\nintro\n\n## Task 1\ndo x\n\n## Task 2\nsubgoal\n\n### Sub a\ndetails\n# loose\nvalue at root"}

    # ── root-cat × json ───────────────────────────────────────────────────────
    {name: "sc-03-root-cat-json"
     tags: ["cat" "json" "root"]
     runner: "stdio"
     nu_src: $"^nu '($helper)' '' 'json'"
     expected: "[\n  {\n    \"name\": \"Project A\",\n    \"body\": \"intro\",\n    \"children\": [\n      {\n        \"name\": \"Task 1\",\n        \"body\": \"do x\"\n      },\n      {\n        \"name\": \"Task 2\",\n        \"body\": \"subgoal\",\n        \"children\": [\n          {\n            \"name\": \"Sub a\",\n            \"body\": \"details\"\n          }\n        ]\n      }\n    ]\n  },\n  {\n    \"name\": \"loose\",\n    \"body\": \"value at root\"\n  }\n]"}

    # ── branch-cat × rich ─────────────────────────────────────────────────────
    {name: "sc-04-branch-cat-rich"
     tags: ["cat" "rich" "branch"]
     runner: "stdio"
     nu_src: $"^nu '($helper)' 'Project A' 'rich' | ansi strip"
     expected: "# Project A\nintro\n\n## Task 1\ndo x\n\n## Task 2\nsubgoal\n\n### Sub a\ndetails"}

    # ── branch-cat × text ─────────────────────────────────────────────────────
    {name: "sc-05-branch-cat-text"
     tags: ["cat" "text" "branch"]
     runner: "stdio"
     nu_src: $"^nu '($helper)' 'Project A' 'text'"
     expected: "# Project A\nintro\n\n## Task 1\ndo x\n\n## Task 2\nsubgoal\n\n### Sub a\ndetails"}

    # ── leaf-cat × json ───────────────────────────────────────────────────────
    {name: "sc-06-leaf-cat-json"
     tags: ["cat" "json" "leaf"]
     runner: "stdio"
     nu_src: $"^nu '($helper)' 'loose' 'json'"
     expected: "[\n  {\n    \"name\": \"loose\",\n    \"body\": \"value at root\"\n  }\n]"}

] }

# ── Harness entry point ───────────────────────────────────────────────────────

def main [
    --filter(-f): string = ""
    --tag(-t):    string = ""
    --format:     string = "text"
    --list(-l)
] {
    if $list { cases | list-cases | to json | print; return }
    cases | run --filter $filter --tag $tag | report --format $format
}
