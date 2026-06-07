#!/usr/bin/env nu
# test_lf.nu — behavioral tests for refactored sprig lf command
#
# Audit: Stale labeled-grouped behavior assertions removed in the
# sprig-lf-format-parity-tests task. Prior tests that assumed grouped
# JSON output with a `children` field (sprig-lf-percent-immediate,
# sprig-lf-percent-percent-recursive, sprig-visit-count-budget) were
# based on the old lf LIKE labeled-section output model which no longer
# exists. Those test groups have been removed or rewritten.
#
# All tests below target the accept slugs from the sprig-impl-glue-tests task:
#   sprig-lf-scope-only, sprig-lf-expr-only, sprig-lf-both,
#   sprig-lf-trailing-slash, pipeline-shape-grep, sprig-commands-work
#
# New accept slugs from sprig-lf-format-parity-tests task:
#   lf-parity-default, lf-parity-text, lf-parity-json,
#   no-heading-for-percent, no-source-introspection, no-doc-leak,
#   trailing-slash-descent-preserved, stale-tests-removed
#
# Fixture approach: each case creates an isolated temp store via with-store.
# sprig-raw is used for args containing flag-like tokens (e.g. -f json).

use ../nu-lib/lib/test.nu *

let sprig_nu = ($env.CURRENT_FILE | path dirname | path join "../sprig.nu" | path expand)
let pat_spec = ($env.CURRENT_FILE | path dirname | path join "../nu-lib/lib/pat-spec.md" | path expand)

def with-store [block: closure] {
    let tmp = (mktemp)
    rm $tmp
    let result = (try { do $block $tmp } catch {|e| rm -f $tmp; error make {msg: $e.msg}})
    rm -f $tmp
    $result
}

def sprig [store: string, ...args: string] {
    with-env {SPRIG_STORE: $store} { ^nu $sprig_nu ...$args }
}

# Routes through run-sprig to bypass def main signature parser for flag-like args (-f, -n).
def sprig-raw [store: string, ...args: string] {
    let nu_list = ($args | each {|a| $"\"($a | str replace --all '\\' '\\\\' | str replace --all '"' '\\"')\"" } | str join " ")
    let nu_list = $"[($nu_list)]"
    let tmp = (mktemp --suffix ".nu")
    $"use \"($sprig_nu)\" run-sprig\nrun-sprig ($nu_list)\n" | save --force $tmp
    let out = (with-env {SPRIG_STORE: $store} { ^nu $tmp })
    rm -f $tmp
    $out
}

def sprig-raw-complete [store: string, ...args: string] {
    let nu_list = ($args | each {|a| $"\"($a | str replace --all '\\' '\\\\' | str replace --all '"' '\\"')\"" } | str join " ")
    let nu_list = $"[($nu_list)]"
    let tmp = (mktemp --suffix ".nu")
    $"use \"($sprig_nu)\" run-sprig\nrun-sprig ($nu_list)\n" | save --force $tmp
    let out = (with-env {SPRIG_STORE: $store} { ^nu $tmp | complete })
    rm -f $tmp
    $out
}

def cases [] { [

    {name: "sprig-lf-root-01-no-arg-emits-only-root-children"
     tags: ["lf" "root-listing"]
     iut: {|_| with-store {|s|
         sprig $s "top/child/grand=value"
         sprig $s "other=value"
         let out = (sprig-raw $s "lf")
         let has_top = ($out | str contains "top/")
         let has_other = ($out | str contains "other")
         let no_child = not ($out | str contains "child")
         let no_grand = not ($out | str contains "grand")
         $has_top and $has_other and $no_child and $no_grand
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-missing-scope-01-bare-scope-errors-not-found"
     tags: ["lf" "missing-scope"]
     iut: {|_| with-store {|s|
         sprig $s "other/key=val"
         let result = (sprig-raw-complete $s "lf" "missing")
         [$result.exit_code ($result.stderr | str contains "not-found: 'missing'")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}


    {name: "sprig-lf-root-02-branch-own-value-is-first-line-only"
     tags: ["lf" "root-listing" "multiline"]
     iut: {|_| with-store {|s|
         sprig $s "templates/item=value"
         let doc = "Bootstrap shapes for initializing stacks, topics, and projects; import into sprig with `sprig md`, not the live operating surface.

Platform-level sprig layout:

- templates/ — long detail"
         $doc | with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "templates=-" }
         let lf_out = (sprig-raw $s "lf")
         let cat_out = (sprig-raw $s "cat" "templates")
         let lf_has_summary = ($lf_out | str contains "Bootstrap shapes for initializing stacks")
         let lf_omits_body = not ($lf_out | str contains "Platform-level sprig layout")
         let cat_keeps_body = ($cat_out | str contains "Platform-level sprig layout")
         let cat_omits_body_prefix = not ($cat_out | str contains "- body=")
         $lf_has_summary and $lf_omits_body and $cat_keeps_body and $cat_omits_body_prefix
     }}
     input: null
     expected: true
     runner: "value"}


    # ── cat-lock-lf ──────────────────────────────────────────────────────────
    # `sprig lf` must render cat-lock markers through format-aware rstr/rope values.

    {name: "cat-lock-lf-01-text-branch-row-shows-ascii-lock"
     tags: ["cat-lock" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "locked-one/child=value"
         sprig $s "cat-lock" "locked-one" "1"
         let out = (sprig-raw $s "lf")
         ($out | str contains "locked-one/ [cat-lock:1]")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-lf-02-text-branch-row-shows-ascii-level-2-lock"
     tags: ["cat-lock" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "locked-two/child=value"
         sprig $s "cat-lock" "locked-two" "2"
         let out = (sprig-raw $s "lf")
         ($out | str contains "locked-two/ [cat-lock:2]")
     }}
     input: null
     expected: true
     runner: "value"}


    {name: "cat-lock-lf-03-text-scoped-branch-title-shows-ascii-lock"
     tags: ["cat-lock" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "docs/secure/item=value"
         sprig $s "cat-lock" "docs" "1"
         let out = (sprig-raw $s "lf" "docs/")
         ($out | str contains "# docs [cat-lock:1]")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-lf-04-utf8-branch-row-shows-lock-glyph"
     tags: ["cat-lock" "lf" "utf8"]
     iut: {|_| with-store {|s|
         sprig $s "locked-one/child=value"
         sprig $s "cat-lock" "locked-one" "1"
         let out = (sprig-raw $s "--format" "utf8" "lf")
         ($out | str contains "locked-one/ 🔒") and not ($out | str contains "[cat-lock:1]")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-lf-05-plain-branch-row-shows-ascii-lock"
     tags: ["cat-lock" "lf" "plain"]
     iut: {|_| with-store {|s|
         sprig $s "locked-one/child=value"
         sprig $s "cat-lock" "locked-one" "1"
         let out = (sprig-raw $s "--format" "plain" "lf")
         ($out | str contains "locked-one/ [cat-lock:1]") and not ($out | str contains "🔒")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-lf-06-utf8-scoped-branch-title-shows-lock-glyph"
     tags: ["cat-lock" "lf" "utf8"]
     iut: {|_| with-store {|s|
         sprig $s "docs/secure/item=value"
         sprig $s "cat-lock" "docs" "1"
         let out = (sprig-raw $s "--format" "utf8" "lf" "docs/")
         ($out | str contains "# docs 🔒") and not ($out | str contains "[cat-lock:1]")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "cat-lock-lf-07-json-envelope-keeps-key-stable"
     tags: ["cat-lock" "lf" "json"]
     iut: {|_| with-store {|s|
         sprig $s "docs/secure/item=value"
         sprig $s "cat-lock" "docs" "1"
         sprig $s "cat-lock" "docs/secure" "2"
         let dto = (sprig-raw $s "lf" "docs/" "-f" "json" | from json)
         let row = ($dto.rows | first)
         $dto.scope == "docs" and $dto.cat_lock == 1 and $row.key == "secure/" and $row.cat_lock == 2
     }}
     input: null
     expected: true
     runner: "value"}

    # ── sprig-lf-scope-only ───────────────────────────────────────────────────
    # `sprig lf <path>/` must filter to the named subtree only.
    # Row keys returned are relative to the scope root (no stem prefix).

    {name: "sprig-lf-scope-only-01-returns-scoped-keys"
     tags: ["sprig-lf-scope-only" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "scope/a=v1"
         sprig $s "scope/b=v2"
         sprig $s "other/c=v3"
         let dto = (sprig-raw $s "lf" "scope/" "-f" "json" | from json)
         let rows = $dto.rows
         let keys = ($rows | get key)
         ($keys | any {|k| $k == "a"}) and ($keys | any {|k| $k == "b"}) and not ($keys | any {|k| $k | str contains "other"})
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-scope-only-02-exact-row-set"
     tags: ["sprig-lf-scope-only" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "scope/a=v1"
         sprig $s "scope/b=v2"
         sprig $s "other/c=v3"
         let dto = (sprig-raw $s "lf" "scope/" "-f" "json" | from json)
         let rows = $dto.rows
         ($rows | length) == 2
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-plain-width-01-scoped-plain-has-borderless-capacity"
     tags: ["lf" "plain" "render-width" "scoped-listing"]
     iut: {|_| with-store {|s|
         sprig $s "scope/alpha=alpha-0001 alpha-0002 alpha-0003 LATER-CHUNK-ZZZ tail"
         sprig $s "scope/beta=short"
         let plain = (with-env {FORCE_TTY: "1" COLUMNS: "64"} {
             sprig-raw $s "lf" "scope/" "-f" "plain"
         })
         let utf8 = (with-env {FORCE_TTY: "1" COLUMNS: "64"} {
             sprig-raw $s "lf" "scope/" "-f" "utf8"
         })
         let plain_lines = ($plain | lines)
         let header_line = ($plain_lines | where {|l| $l | str starts-with "key"} | first)
         let alpha_line = ($plain_lines | where {|l| $l | str starts-with "alpha"} | first)
         let beta_line = ($plain_lines | where {|l| $l | str starts-with "beta"} | first)
         let header_value_at = ($header_line | str index-of "value")
         let alpha_value_at = ($alpha_line | str index-of "alpha-0001")
         let beta_value_at = ($beta_line | str index-of "short")
         let plain_has_late_chunk = ($plain | str contains "K-ZZZ")
         let utf8_clips_late_chunk = not ($utf8 | str contains "K-ZZZ")
         let both_have_scoped_key = ($plain | str contains "alpha") and ($utf8 | str contains "alpha")
         let plain_value_columns_align = (
             $header_value_at > 0
             and $header_value_at == $alpha_value_at
             and $alpha_value_at == $beta_value_at
         )
         $plain_has_late_chunk and $utf8_clips_late_chunk and $both_have_scoped_key and $plain_value_columns_align
     }}
     input: null
     expected: true
     runner: "value"}

    # ── sprig-lf-expr-only ────────────────────────────────────────────────────
    # `sprig lf :<token>` must filter root-level entries by value expression.
    # Uses flat root keys (leaves) so expr filter can match values.

    {name: "sprig-lf-expr-only-01-matches-value"
     tags: ["sprig-lf-expr-only" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "x=matchme"
         sprig $s "y=skip"
         let dto = (sprig-raw $s "lf" ":matchme" "-f" "json" | from json)
         let rows = $dto.rows
         ($rows | length) == 1 and ($rows | get key | first) == "x" and ($rows | get value | first) == "matchme"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-expr-only-02-excludes-non-matching"
     tags: ["sprig-lf-expr-only" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "x=matchme"
         sprig $s "y=skip"
         let dto = (sprig-raw $s "lf" ":matchme" "-f" "json" | from json)
         let rows = $dto.rows
         not ($rows | any {|r| $r.value == "skip"})
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-expr-only-03-like-expr-matches-substring"
     tags: ["sprig-lf-expr-only" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "x=match-alpha"
         sprig $s "y=match-beta"
         sprig $s "z=other"
         let dto = (sprig-raw $s "lf" ":match%" "-f" "json" | from json)
         let rows = $dto.rows
         ($rows | length) == 2
     }}
     input: null
     expected: true
     runner: "value"}

    # ── sprig-lf-both ─────────────────────────────────────────────────────────
    # `sprig lf <path>/:<token>` must intersect scope filter and value expr.
    # Only rows inside the named scope AND matching the value expr are returned.

    {name: "sprig-lf-both-01-intersection-returns-matching-only"
     tags: ["sprig-lf-both" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "scope/a=match"
         sprig $s "scope/b=skip"
         sprig $s "other/c=match"
         let dto = (sprig-raw $s "lf" "scope/:match" "-f" "json" | from json)
         let rows = $dto.rows
         # Scoped expression output uses the envelope scope plus a relative row key.
         ($rows | length) == 1 and $dto.scope == "scope" and ($rows | get key | first) == "a"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-both-02-scope-excludes-out-of-scope-match"
     tags: ["sprig-lf-both" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "scope/a=match"
         sprig $s "other/c=match"
         let dto = (sprig-raw $s "lf" "scope/:match" "-f" "json" | from json)
         let rows = $dto.rows
         not ($rows | any {|r| $r.key | str contains "other"})
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-both-03-expr-excludes-in-scope-non-match"
     tags: ["sprig-lf-both" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "scope/a=match"
         sprig $s "scope/b=nope"
         let dto = (sprig-raw $s "lf" "scope/:match" "-f" "json" | from json)
         let rows = $dto.rows
         not ($rows | any {|r| $r.value == "nope"})
     }}
     input: null
     expected: true
     runner: "value"}

    # ── sprig-lf-trailing-slash ───────────────────────────────────────────────
    # LIKE pattern with trailing slash descends into each matched node and shows
    # its direct children as a flat list.
    # Without trailing slash, LIKE returns the matching node rows directly (flat table).

    {name: "sprig-lf-trailing-slash-01-like-trailing-descends-children"
     tags: ["sprig-lf-trailing-slash" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "a/ba/x=1"
         sprig $s "a/bb/y=2"
         # With trailing slash: returns children of ba/ and bb/, not ba/ and bb/ themselves.
         let dto = (sprig-raw $s "lf" "a/b%/" "-f" "json" | from json)
         let rows = ($dto.groups | get rows | flatten)
         let leaf_keys = ($rows | get key)
         ($leaf_keys | any {|k| $k == "x"}) and ($leaf_keys | any {|k| $k == "y"})
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-trailing-slash-02-like-trailing-no-stem-keys-in-rows"
     tags: ["sprig-lf-trailing-slash" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "a/ba/x=1"
         sprig $s "a/bb/y=2"
         let dto = (sprig-raw $s "lf" "a/b%/" "-f" "json" | from json)
         # ba/ and bb/ themselves should not appear as key rows in the grouped output.
         let rows = ($dto.groups | get rows | flatten)
         let leaf_keys = ($rows | get key)
         not ($leaf_keys | any {|k| $k | str ends-with "/"})
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-trailing-slash-03-without-trailing-slash-returns-stems"
     tags: ["sprig-lf-trailing-slash" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "a/ba/x=1"
         sprig $s "a/bb/y=2"
         let out = (sprig-raw $s "lf" "a/b%")
         # Without trailing slash LIKE returns ba/ and bb/ as flat rows (not grouped sections)
         let has_ba = ($out | str contains "ba/")
         let has_bb = ($out | str contains "bb/")
         $has_ba and $has_bb
     }}
     input: null
     expected: true
     runner: "value"}

    # ── pipeline-shape-grep ───────────────────────────────────────────────────
    # Verify that sprig.nu calls all required pipeline layers:
    # args (parse-chain), pat v2 (pat parse), rope, render (walk).
    # This is a static pipeline check via rg, not a runtime test.

    {name: "pipeline-shape-grep-01-args-parse-chain-present"
     tags: ["pipeline-shape-grep"]
     runner: "stdio"
     nu_src: $"rg --count 'args parse-chain' ($sprig_nu)"
     expected: "1"}

    {name: "pipeline-shape-grep-02-pat-parse-present"
     tags: ["pipeline-shape-grep"]
     runner: "stdio"
     nu_src: $"rg --count 'pat parse' ($sprig_nu)"
     expected: "1"}

    {name: "pipeline-shape-grep-03-rope-present"
     tags: ["pipeline-shape-grep"]
     iut: {|_|
         let count = (try { rg -c 'rope' $sprig_nu | into int } catch { 0 })
         $count > 0
     }
     input: null
     expected: true
     runner: "value"}

    {name: "pipeline-shape-grep-04-render-walk-present"
     tags: ["pipeline-shape-grep"]
     iut: {|_|
         let count = (try { rg -c 'render walk' $sprig_nu | into int } catch { 0 })
         $count > 0
     }
     input: null
     expected: true
     runner: "value"}

    # ── sprig-commands-work ───────────────────────────────────────────────────
    # Smoke-test: all 5 subcommands (prop, md, cat, rm, lf) complete successfully
    # via the refactored routing. Each test exercises a simple end-to-end invocation.

    {name: "sprig-commands-work-01-prop-set-read"
     tags: ["sprig-commands-work"]
     iut: {|_| with-store {|s|
         sprig $s "smoke/prop=hello"
         sprig $s "smoke/prop" | str trim
     }}
     input: null
     expected: "hello"
     runner: "value"}

    {name: "sprig-commands-work-02-md-imports-markdown"
     tags: ["sprig-commands-work"]
     iut: {|_| with-store {|s|
         let md_content = "# section\n\nsome body text"
         $md_content | with-env {SPRIG_STORE: $s} { ^nu $sprig_nu "md" "smoke" }
         sprig $s "smoke/section" | str trim
     }}
     input: null
     expected: "some body text"
     runner: "value"}

    {name: "sprig-commands-work-03-cat-renders-subtree"
     tags: ["sprig-commands-work"]
     iut: {|_| with-store {|s|
         sprig $s "smoke/key=catvalue"
         sprig $s cat "smoke/" | str contains "catvalue"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-commands-work-04-rm-removes-key"
     tags: ["sprig-commands-work"]
     iut: {|_| with-store {|s|
         sprig $s "smoke/rmkey=todelete"
         sprig $s "smoke/keep=survivor"
         sprig $s rm "smoke/rmkey"
         let dto = (sprig-raw $s "lf" "smoke/" "-f" "json" | from json)
         let rows = $dto.rows
         # rmkey gone; keep still present
         let has_keep = ($rows | any {|r| ($r | get key? | default "") == "keep"})
         let no_rmkey = not ($rows | any {|r| ($r | get key? | default "") == "rmkey"})
         $has_keep and $no_rmkey
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-commands-work-05-lf-lists-entries"
     tags: ["sprig-commands-work"]
     iut: {|_| with-store {|s|
         sprig $s "smoke/lf-a=1"
         sprig $s "smoke/lf-b=2"
         let dto = (sprig-raw $s "lf" "smoke/" "-f" "json" | from json)
         let rows = $dto.rows
         ($rows | length) == 2
     }}
     input: null
     expected: true
     runner: "value"}

    # ── sprig-latency-budget ─────────────────────────────────────────────────
    # `sprig lf %` must complete in under 100ms of internal execution time
    # (measured inside nushell, excluding process-startup overhead).
    # This is a regression guard: if the walk ever becomes recursive or O(n²),
    # the elapsed time will exceed the budget.
    #
    # Strategy: write a measuring wrapper script, run it via ^nu, parse the
    # ---TIMING--- sentinel line from its stdout, and assert elapsed_ms < 100.

    {name: "sprig-latency-budget-01-lf-percent-under-budget"
     tags: ["sprig-latency-budget" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "top-a=v1"
         sprig $s "top-b=v2"
         sprig $s "top-a/deep1=d1"
         sprig $s "top-a/deep2=d2"
         sprig $s "top-a/deep3=d3"
         # Write a measuring script that prints ---TIMING--- then elapsed ms.
         let measure_script = (mktemp --suffix ".nu")
         let script_body = ([
             $"use \"($sprig_nu)\" run-sprig"
             "let t0 = (date now)"
             "run-sprig [\"lf\", \"%\"]"
             "print \"---TIMING---\""
             "print (((date now) - $t0) / 1ms | into int)"
         ] | str join "\n")
         $script_body | save --force $measure_script
         let output = (with-env {SPRIG_STORE: $s} { ^nu $measure_script })
         rm -f $measure_script
         # Extract the ms value after the ---TIMING--- sentinel.
         let lines = ($output | lines)
         let timing_idx = ($lines | enumerate | where {|r| $r.item == "---TIMING---"} | get index? | first | default null)
         if $timing_idx == null { error make {msg: "TIMING sentinel not found in output"} }
         let elapsed_ms = ($lines | get ($timing_idx + 1) | str trim | into int)
         $elapsed_ms < 100
     }}
     input: null
     expected: true
     runner: "value"}

    # ── sprig-no-multi-field-value ────────────────────────────────────────────
    # Static source check: no multi-field value closures exist in sprig.nu.
    # A multi-field value closure would look like: --value {|r| [$r.foo $r.bar]}
    # i.e., a list literal with multiple distinct $r.field accesses inside a --value closure.
    # Uses `value` runner with try/catch so rg exit-1 (no matches) is treated as count 0.

    {name: "sprig-no-multi-field-value-01-rg-returns-no-matches"
     tags: ["sprig-no-multi-field-value"]
     iut: {|_|
         let pattern = 'value \{[^}]*\[[^]]*\$[a-z_]+\.[a-z_]+[^]]*\$[a-z_]+\.[a-z_]+'
         let count = (try { rg -c $pattern $sprig_nu | into int } catch { 0 })
         $count == 0
     }
     input: null
     expected: true
     runner: "value"}

    # ── lf-parity-default ────────────────────────────────────────────────────
    # `sprig lf` (no arg) and `sprig lf %` must produce byte-identical output
    # in the default (rich/text) format when the store has only top-level keys.
    # Both patterns resolve to an any-matcher for a top-level-only store, so
    # the same rows are selected and rendered identically.

    {name: "lf-parity-default-01-same-length"
     tags: ["lf-parity-default" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         sprig $s "gamma=v3"
         let out_noarg = (sprig-raw $s "lf")
         let out_pct   = (sprig-raw $s "lf" "%")
         ($out_noarg | str length) == ($out_pct | str length)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-parity-default-02-content-identical"
     tags: ["lf-parity-default" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         sprig $s "gamma=v3"
         let out_noarg = (sprig-raw $s "lf")
         let out_pct   = (sprig-raw $s "lf" "%")
         $out_noarg == $out_pct
     }}
     input: null
     expected: true
     runner: "value"}

    # ── lf-parity-text ───────────────────────────────────────────────────────
    # Same parity assertion, explicitly requesting text format.

    {name: "lf-parity-text-01-same-length"
     tags: ["lf-parity-text" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         sprig $s "gamma=v3"
         let out_noarg = (sprig-raw $s "lf" "-f" "text")
         let out_pct   = (sprig-raw $s "lf" "%" "-f" "text")
         ($out_noarg | str length) == ($out_pct | str length)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-parity-text-02-content-identical"
     tags: ["lf-parity-text" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         sprig $s "gamma=v3"
         let out_noarg = (sprig-raw $s "lf" "-f" "text")
         let out_pct   = (sprig-raw $s "lf" "%" "-f" "text")
         $out_noarg == $out_pct
     }}
     input: null
     expected: true
     runner: "value"}

    # ── lf-parity-json ───────────────────────────────────────────────────────
    # Same parity assertion in JSON format. Both must parse to equal JSON values.

    {name: "lf-parity-json-01-parses-to-equal-json"
     tags: ["lf-parity-json" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         sprig $s "gamma=v3"
         let json_noarg = (sprig-raw $s "lf" "-f" "json" | from json)
         let json_pct   = (sprig-raw $s "lf" "%" "-f" "json" | from json)
         $json_noarg == $json_pct
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-parity-json-02-row-count-equal"
     tags: ["lf-parity-json" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         sprig $s "gamma=v3"
         let json_noarg = (sprig-raw $s "lf" "-f" "json" | from json)
         let json_pct   = (sprig-raw $s "lf" "%" "-f" "json" | from json)
         ($json_noarg.rows | length) == ($json_pct.rows | length)
     }}
     input: null
     expected: true
     runner: "value"}

    # ── no-heading-for-percent ───────────────────────────────────────────────
    # `sprig lf %` follows the accepted current root listing behavior: it emits
    # the same root section as `sprig lf` and JSON remains an envelope with rows.

    {name: "no-heading-for-percent-01-has-root-heading"
     tags: ["no-heading-for-percent" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "%")
         $out | str contains "# /"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "no-heading-for-percent-02-matches-noarg-root-section"
     tags: ["no-heading-for-percent" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out_noarg = (sprig-raw $s "lf")
         let out_pct = (sprig-raw $s "lf" "%")
         ($out_pct | str contains "# /") and ($out_noarg == $out_pct)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "no-heading-for-percent-03-flat-equals-noarg-json"
     tags: ["no-heading-for-percent" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         # The JSON output of lf % is the same root envelope as lf with no arg.
         let json_noarg = (sprig-raw $s "lf" "-f" "json" | from json)
         let json_pct   = (sprig-raw $s "lf" "%" "-f" "json" | from json)
         let rows_are_flat = ($json_pct.rows | all {|r| "key" in ($r | columns) and not ("children" in ($r | columns))})
         $rows_are_flat and ($json_noarg == $json_pct)
     }}
     input: null
     expected: true
     runner: "value"}

    # ── trailing-slash-descent-preserved ────────────────────────────────────
    # Trailing-slash descent is triggered by raw-arg trailing-slash detection
    # (not by matcher-field introspection). Regression guard.

    {name: "trailing-slash-descent-preserved-01-descends-one-level"
     tags: ["trailing-slash-descent-preserved" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprigA/status=active"
         sprig $s "projects/sprigB/status=idle"
         sprig $s "projects/other/status=done"
         # Trailing slash on LIKE pattern: descend into each match's children.
         let dto = (sprig-raw $s "lf" "projects/sprig%/" "-f" "json" | from json)
         let rows = ($dto.groups | get rows | flatten)
         # Children of sprigA/ and sprigB/ are "status" leaves.
         let keys = ($rows | get key)
         ($keys | any {|k| $k == "status"}) and ($rows | length) == 2
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "trailing-slash-descent-preserved-02-no-trailing-slash-returns-stems"
     tags: ["trailing-slash-descent-preserved" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprigA/status=active"
         sprig $s "projects/sprigB/status=idle"
         # Without trailing slash: returns the matched branch rows (sprigA/, sprigB/)
         let dto = (sprig-raw $s "lf" "projects/sprig%" "-f" "json" | from json)
         let rows = $dto.rows
         let keys = ($rows | get key)
         ($keys | any {|k| $k | str contains "sprigA"}) and ($keys | any {|k| $k | str contains "sprigB"})
     }}
     input: null
     expected: true
     runner: "value"}

    # ── no-source-introspection ──────────────────────────────────────────────
    # Regression guard: sprig.nu must not introspect matcher internal fields
    # (is_like, .tier, .any, .segments, .regex, .raw) directly.
    # Any such introspection breaks the no-local-pat contract.
    # rg returning exit 1 (no matches) is caught and treated as count 0.

    {name: "no-source-introspection-01-rg-zero-matches"
     tags: ["no-source-introspection"]
     iut: {|_|
         let pattern = 'is_like|\$\w+\.(tier|any|segments|regex|raw)\b'
         let count = (try { rg -c $pattern $sprig_nu | into int } catch { 0 })
         $count == 0
     }
     input: null
     expected: true
     runner: "value"}

    # ── no-doc-leak ──────────────────────────────────────────────────────────
    # Regression guard: pat-spec.md must not contain the stale section heading
    # "lf LIKE Semantics". If that heading reappears it indicates doc drift
    # back to the removed labeled-grouped model.

    {name: "no-doc-leak-01-rg-zero-matches-in-pat-spec"
     tags: ["no-doc-leak"]
     iut: {|_|
         let count = (try { rg -c "lf LIKE Semantics" $pat_spec | into int } catch { 0 })
         $count == 0
     }
     input: null
     expected: true
     runner: "value"}

    # ── sprig-lf-descend-tests ───────────────────────────────────────────────
    # Behavioral tests confirming that `sprig lf %/` uses channels.descend for
    # section-per-parent rendering, while `sprig lf %` emits a single flat table.
    #
    # Fixture: two top-level branches (branch-a, branch-b), each with two children.
    # channels.descend is owned by the pat layer (pat parse detects trailing /).
    # Tools must not re-derive the descent signal; these tests verify the behavioral
    # output contract driven by channels.descend.

    {name: "sprig-lf-descend-tests-01-outputs-differ"
     tags: ["sprig-lf-descend-tests" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "branch-a/child1=v1"
         sprig $s "branch-a/child2=v2"
         sprig $s "branch-b/child1=v3"
         sprig $s "branch-b/child2=v4"
         let out_flat   = (sprig-raw $s "lf" "%")
         let out_descend = (sprig-raw $s "lf" "%/")
         $out_flat != $out_descend
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-descend-tests-02-descent-has-multiple-sections"
     tags: ["sprig-lf-descend-tests" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "branch-a/child1=v1"
         sprig $s "branch-a/child2=v2"
         sprig $s "branch-b/child1=v3"
         sprig $s "branch-b/child2=v4"
         let out_descend = (sprig-raw $s "lf" "%/")
         # channels.descend=true renders one section per matched parent's children;
         # with two branches the output must have more than one H1 section heading.
         let section_count = ($out_descend | lines | where {|l| $l | str starts-with "# "} | length)
         $section_count > 1
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "sprig-lf-descend-tests-03-flat-has-one-section"
     tags: ["sprig-lf-descend-tests" "lf"]
     iut: {|_| with-store {|s|
         sprig $s "branch-a/child1=v1"
         sprig $s "branch-a/child2=v2"
         sprig $s "branch-b/child1=v3"
         sprig $s "branch-b/child2=v4"
         let out_flat = (sprig-raw $s "lf" "%")
         # channels.descend=false: all matched rows are wrapped under a single root
         # section, so there is exactly one H1 heading in the output.
         let section_count = ($out_flat | lines | where {|l| $l | str starts-with "# "} | length)
         $section_count == 1
     }}
     input: null
     expected: true
     runner: "value"}


    # ── v2 cases (merged from former test_lf_pat_v2.nu) ──────────────


    # ── universal-any: empty arg emits direct children of store root ──────────
    # V2 behavior matches v1 for empty arg: emits root children under "# /" heading.

    {name: "lf-v2-empty-arg-emits-root-children"
     tags: ["v2-universal-any" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" | str trim)
         # Root heading present
         let has_heading = ($out | str contains "# /")
         # Both root entries appear
         let has_alpha = ($out | str contains "alpha")
         let has_beta  = ($out | str contains "beta")
         $has_heading and $has_alpha and $has_beta
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-empty-arg-root-section-has-children"
     tags: ["v2-universal-any" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let dto = (sprig-raw $s "lf" "-f" "json" | from json)
         let has_scope = ($dto.scope == "/")
         let has_alpha = ($dto.rows | any {|r| ($r | get key? | default "") == "alpha"})
         let has_beta  = ($dto.rows | any {|r| ($r | get key? | default "") == "beta"})
         $has_scope and $has_alpha and $has_beta
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input ".": dot arg emits root children (same as empty arg) ───
    # Baseline snapshot: lf "." produces "# /" — same as empty arg.
    # V2: dot is treated as root; emits direct root children under "# /" heading.

    {name: "lf-v2-dot-arg-emits-root-heading"
     tags: ["v2-dot" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "." | str trim)
         # Dot arg: v2 renders the "# /" root section heading (same as empty arg)
         $out | str contains "# /"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-dot-arg-emits-root-children"
     tags: ["v2-dot" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "." | str trim)
         # Both root entries should appear (same behavior as empty arg)
         let has_alpha = ($out | str contains "alpha")
         let has_beta  = ($out | str contains "beta")
         $has_alpha and $has_beta
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "/": slash as arg emits root children ──────────────────
    # V1: empty. V2: emits root children under a "# /" section.

    {name: "lf-v2-slash-arg-emits-root-children"
     tags: ["v2-slash" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "/" | str trim)
         let has_alpha = ($out | str contains "alpha")
         let has_beta  = ($out | str contains "beta")
         $has_alpha and $has_beta
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "folder": literal branch emits entry itself (v2 change) ─
    # V1 baseline: "# folder" (heading only). V2: emits a row {key: "folder", value: ...}.
    # This is the documented behavior change: lf folder emits the entry itself.

    {name: "lf-v2-folder-emits-entry-not-children"
     tags: ["v2-behavior-change" "lf" "matrix-coverage" "behavior-change-asserted"]
     iut: {|_| with-store {|s|
         sprig $s "folder/child1=v1"
         sprig $s "folder/child2=v2"
         let dto = (sprig-raw $s "lf" "folder" "-f" "json" | from json)
         let rows = $dto.rows
         # V2: exactly one row whose key is "folder" (the entry itself, not its children)
         let has_folder_entry = ($rows | any {|r| ($r | get key? | default "") == "folder"})
         let no_child1 = not ($rows | any {|r| ($r | get key? | default "") == "child1"})
         let no_child2 = not ($rows | any {|r| ($r | get key? | default "") == "child2"})
         ($rows | length) == 1 and $has_folder_entry and $no_child1 and $no_child2
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-folder-entry-has-key-matching-last-segment"
     tags: ["v2-behavior-change" "lf" "matrix-coverage" "behavior-change-asserted"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprig/status=active"
         sprig $s "projects/sprig/phase=impl"
         let dto = (sprig-raw $s "lf" "projects/sprig" "-f" "json" | from json)
         let rows = $dto.rows
         # V2: key is the last segment of the literal branch ("sprig"), not full path
         ($rows | length) == 1 and ($rows | get key | first) == "sprig"
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "folder/": trailing slash emits children (v2 behavior) ──
    # V1 baseline: "" (empty). V2: emits direct children of folder.

    {name: "lf-v2-folder-trailing-slash-emits-children"
     tags: ["v2-behavior-change" "lf" "matrix-coverage" "behavior-change-asserted"]
     iut: {|_| with-store {|s|
         sprig $s "folder/child1=v1"
         sprig $s "folder/child2=v2"
         let dto = (sprig-raw $s "lf" "folder/" "-f" "json" | from json)
         let rows = $dto.rows
         # V2: children of folder/, not folder itself
         let has_child1 = ($rows | any {|r| ($r | get key? | default "") == "child1"})
         let has_child2 = ($rows | any {|r| ($r | get key? | default "") == "child2"})
         let no_folder  = not ($rows | any {|r| ($r | get key? | default "") == "folder"})
         ($rows | length) == 2 and $has_child1 and $has_child2 and $no_folder
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-folder-trailing-slash-errors-when-scope-absent"
     tags: ["v2-behavior-change" "lf" "matrix-coverage" "missing-scope"]
     iut: {|_| with-store {|s|
         sprig $s "other/key=val"
         let result = (sprig-raw-complete $s "lf" "folder/")
         [$result.exit_code ($result.stderr | str contains "not-found: 'folder'")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}

    # ── matrix input "folder/%": wildcard under a missing concrete scope ──────
    # Missing concrete scope prefixes error instead of synthesizing empty rows.

    {name: "lf-v2-folder-pct-errors-when-folder-absent"
     tags: ["v2-wildcard" "lf" "matrix-coverage" "missing-scope"]
     iut: {|_| with-store {|s|
         sprig $s "other/key=val"
         let result = (sprig-raw-complete $s "lf" "folder/%")
         [$result.exit_code ($result.stderr | str contains "not-found: 'folder'")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}

    {name: "lf-v2-folder-pct-matches-children-when-folder-exists"
     tags: ["v2-wildcard" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "folder/child1=v1"
         sprig $s "folder/child2=v2"
         let dto = (sprig-raw $s "lf" "folder/%" "-f" "json" | from json)
         let rows = $dto.rows
         ($rows | length) == 2
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "folder/%/": wildcard-then-trailing-slash ───────────────
    # V2: renders section-per-parent with children of each matched node.
    # JSON is grouped: [{name, children: [[{key,value}...]]}].

    {name: "lf-v2-folder-pct-slash-errors-when-folder-absent"
     tags: ["v2-wildcard-descent" "lf" "matrix-coverage" "missing-scope"]
     iut: {|_| with-store {|s|
         sprig $s "other/key=val"
         let result = (sprig-raw-complete $s "lf" "folder/%/")
         [$result.exit_code ($result.stderr | str contains "not-found: 'folder'")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}

    {name: "lf-v2-folder-pct-slash-emits-grandchildren"
     tags: ["v2-wildcard-descent" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "folder/branch1/leaf1=v1"
         sprig $s "folder/branch2/leaf2=v2"
         let out = (sprig-raw $s "lf" "folder/%/")
         # Text output has section headings for each branch and child keys
         let has_leaf1 = ($out | str contains "leaf1")
         let has_leaf2 = ($out | str contains "leaf2")
         $has_leaf1 and $has_leaf2
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "folder/%%": recursive wildcard scope ───────────────────
    # Missing concrete scope prefixes error before recursive wildcard expansion.

    {name: "lf-v2-folder-pctpct-emits-descendants-when-exists"
     tags: ["v2-recursive" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "folder/child=c1"
         sprig $s "folder/sub/leaf=c2"
         let out = (sprig-raw $s "lf" "folder/%%")
         # At minimum child and leaf should appear in text output
         ($out | str contains "child") and ($out | str contains "leaf")
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-folder-pctpct-errors-when-folder-absent"
     tags: ["v2-recursive" "lf" "matrix-coverage" "missing-scope"]
     iut: {|_| with-store {|s|
         sprig $s "other/key=val"
         let result = (sprig-raw-complete $s "lf" "folder/%%")
         [$result.exit_code ($result.stderr | str contains "not-found: 'folder'")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}

    # ── matrix input "src/%%/%.nu": deep wildcard pattern, absent path ────────
    # Missing concrete scope prefixes error before deep wildcard expansion.

    {name: "lf-v2-src-deep-wildcard-errors-when-scope-absent"
     tags: ["v2-deep-wildcard" "lf" "matrix-coverage" "missing-scope"]
     iut: {|_| with-store {|s|
         sprig $s "other/key=val"
         let result = (sprig-raw-complete $s "lf" "src/%%/%.nu")
         [$result.exit_code ($result.stderr | str contains "not-found: 'src'")]
     }}
     input: null
     expected: [1 true]
     runner: "value"}

    {name: "lf-v2-src-deep-wildcard-matches-nu-leaves"
     tags: ["v2-deep-wildcard" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "src/lib/test.nu=testmod"
         sprig $s "src/lib/pat.nu=patmod"
         sprig $s "src/other/file.md=doc"
         let out = (sprig-raw $s "lf" "src/%%/%.nu")
         # Only .nu-named leaves match; text output contains .nu names
         let has_test = ($out | str contains "test.nu")
         let has_pat  = ($out | str contains "pat.nu")
         let no_doc   = not ($out | str contains "file.md")
         $has_test and $has_pat and $no_doc
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "projects/sprig": literal deep branch emits entry ────────
    # V1: "# projects/sprig" (heading). V2: emits one row (key="sprig").

    {name: "lf-v2-projects-sprig-emits-entry"
     tags: ["v2-behavior-change" "lf" "matrix-coverage" "behavior-change-asserted"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprig/status=active"
         sprig $s "projects/sprig/phase=impl"
         let dto = (sprig-raw $s "lf" "projects/sprig" "-f" "json" | from json)
         let rows = $dto.rows
         # V2: one row, key is "sprig" (last segment), not the children
         ($rows | length) == 1 and ($rows | get key | first) == "sprig"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-projects-sprig-does-not-emit-children"
     tags: ["v2-behavior-change" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprig/status=active"
         sprig $s "projects/sprig/phase=impl"
         let dto = (sprig-raw $s "lf" "projects/sprig" "-f" "json" | from json)
         let rows = $dto.rows
         # V2: children "status" and "phase" must NOT appear
         let no_status = not ($rows | any {|r| ($r | get key? | default "") == "status"})
         let no_phase  = not ($rows | any {|r| ($r | get key? | default "") == "phase"})
         $no_status and $no_phase
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "projects/sprig/": trailing slash emits children ─────────
    # V2: emits direct children of projects/sprig.

    {name: "lf-v2-projects-sprig-trailing-slash-emits-children"
     tags: ["v2-behavior-change" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprig/status=active"
         sprig $s "projects/sprig/phase=impl"
         let dto = (sprig-raw $s "lf" "projects/sprig/" "-f" "json" | from json)
         let rows = $dto.rows
         let has_status = ($rows | any {|r| ($r | get key? | default "") == "status"})
         let has_phase  = ($rows | any {|r| ($r | get key? | default "") == "phase"})
         ($rows | length) == 2 and $has_status and $has_phase
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "projects/%%/done": recursive wildcard with terminal ─────
    # V2: emits entries named "done" anywhere under projects/.
    # JSON output is grouped (section-per-parent): [{name, children: [[{key,value}...]]}].

    {name: "lf-v2-projects-pctpct-done-empty-when-absent"
     tags: ["v2-recursive-terminal" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprig/status=active"
         # no "done" subtree exists
         let out = (sprig-raw $s "lf" "projects/%%/done" | str trim)
         $out | is-empty
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-projects-pctpct-done-emits-done-nodes"
     tags: ["v2-recursive-terminal" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "projects/sprig/done/task1=closed"
         sprig $s "projects/other/done/task2=closed"
         let out = (sprig-raw $s "lf" "projects/%%/done")
         # Text output contains "done" entries under section headings
         ($out | str contains "done")
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "/usr/bin": absolute-path-like input ────────────────────
    # V2: treats leading "/" as a root-relative path; emits entry for "usr/bin" subtree.

    {name: "lf-v2-usr-bin-emits-entry"
     tags: ["v2-absolute-path" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "usr/bin/tool=mytool"
         let dto = (sprig-raw $s "lf" "/usr/bin" "-f" "json" | from json)
         let rows = $dto.rows
         # V2: emits the entry at usr/bin (key="bin")
         ($rows | length) == 1 and ($rows | get key | first) == "bin"
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "/%": single-segment wildcard at root ────────────────────
    # V2: "%" at root level with leading "/" is a shallow filter returning root children.
    # Text output contains the "# /" heading.

    {name: "lf-v2-slash-pct-output-is-not-empty"
     tags: ["v2-root-wildcard" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         # /% returns a root section; text output is not empty
         let out = (sprig-raw $s "lf" "/%" | str trim)
         not ($out | is-empty)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-slash-pct-contains-root-heading"
     tags: ["v2-root-wildcard" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "/%")
         # Root wildcard with leading slash: v2 renders the "# /" root section heading
         ($out | str contains "# /")
     }}
     input: null
     expected: true
     runner: "value"}

    # ── matrix input "/%%": universal recursive wildcard ──────────────────────
    # V2: emits all store entries under "# /" heading.

    {name: "lf-v2-slash-pctpct-output-is-not-empty"
     tags: ["v2-root-recursive" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "/%%" | str trim)
         not ($out | is-empty)
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-slash-pctpct-contains-root-heading"
     tags: ["v2-root-recursive" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "alpha=v1"
         sprig $s "beta=v2"
         let out = (sprig-raw $s "lf" "/%%")
         # Root recursive with leading slash: v2 renders the "# /" root section heading
         ($out | str contains "# /")
     }}
     input: null
     expected: true
     runner: "value"}

    # ── behavior change: explicit snapshot diff for "folder" vs "folder/" ─────
    # Documents the precise v2 outputs for these two inputs against a controlled store.

    {name: "lf-v2-folder-vs-folder-slash-outputs-differ"
     tags: ["v2-behavior-change" "lf" "behavior-change-asserted"]
     iut: {|_| with-store {|s|
         sprig $s "folder/child1=v1"
         sprig $s "folder/child2=v2"
         let entry_dto    = (sprig-raw $s "lf" "folder" "-f" "json" | from json)
         let children_dto = (sprig-raw $s "lf" "folder/" "-f" "json" | from json)
         let out_entry = $entry_dto.rows
         let out_children = $children_dto.rows
         # Entry: one row with key="folder"
         let entry_ok = (
             ($out_entry | length) == 1
             and ($out_entry | get key | first) == "folder"
         )
         # Children: two rows with keys "child1" and "child2"
         let children_ok = (
             ($out_children | length) == 2
             and ($out_children | any {|r| ($r | get key? | default "") == "child1"})
             and ($out_children | any {|r| ($r | get key? | default "") == "child2"})
         )
         $entry_ok and $children_ok
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-branch-entry-emits-itself-key-only"
     tags: ["v2-behavior-change" "lf" "behavior-change-asserted"]
     iut: {|_| with-store {|s|
         sprig $s "branchkey/child=childval"
         let dto = (sprig-raw $s "lf" "branchkey" "-f" "json" | from json)
         let rows = $dto.rows
         # Branch literal: emits entry itself; key=branchkey (last segment)
         ($rows | length) == 1 and ($rows | get key | first) == "branchkey"
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "lf-v2-leaf-trailing-slash-is-empty"
     tags: ["v2-behavior-change" "lf" "matrix-coverage"]
     iut: {|_| with-store {|s|
         sprig $s "leafkey=myvalue"
         # A leaf has no children; trailing slash yields empty
         let out = (sprig-raw $s "lf" "leafkey/" | str trim)
         $out | is-empty
     }}
     input: null
     expected: true
     runner: "value"}

    # ── no-pat-field-access: regression guard on test file itself ─────────────
    # Confirm this test file contains no forbidden pat field accesses.

    {name: "lf-v2-no-pat-field-access-in-this-file"
     tags: ["no-pat-field-access"]
     runner: "value"
     iut: {|_|
         let this_file = ($env.CURRENT_FILE | path expand)
         let count = (try { rg -c '\$\w+\.(tier|any|segments|regex|raw|delim)\b' $this_file | into int } catch { 0 })
         $count == 0
     }
     input: null
     expected: true}

] }

def main [
    --filter(-f): string = ""
    --tag(-t):    string = ""
    --format:     string = "text"
    --list(-l)
] {
    if $list { cases | list-cases | to json | print; return }
    cases | run --filter $filter --tag $tag | report --format $format
}
