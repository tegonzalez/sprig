#!/usr/bin/env nu

use ../nu-lib/lib/test.nu *

let sprig_nu = ($env.CURRENT_FILE | path dirname | path join "../sprig.nu" | path expand)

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

# Routes through run-sprig directly (bypasses def main signature parser) —
# required for --sources/--format long-flag combinations.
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

def with-sources-dir [block: closure] {
    let dir = (mktemp --directory)
    let result = (try { do $block $dir } catch {|e| rm --recursive --force $dir; error make {msg: $e.msg}})
    rm --recursive --force $dir
    $result
}

def cases [] { [

    # ── basic report shape ───────────────────────────────────────────────────

    {name: "status-01-missing-store-reports-zero-size-and-does-not-create-file"
     iut: {|_| with-store {|s|
         let out = (sprig $s status | str trim)
         let store_created = ($s | path exists)
         [($out | str contains "store_size_bytes=0") $store_created]
     }}
     input: null
     expected: [true false]
     runner: "value"}

    {name: "status-02-store-size-bytes-reflects-file-size"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         let actual_size = (ls -l $s | get size | first | into int)
         $dto.store_size_bytes == $actual_size
     }}
     input: null
     expected: true
     runner: "value"}

    {name: "status-03-trash-ratio-reflects-trash-content"
     iut: {|_| with-store {|s|
         sprig $s "keep/item=hello"
         sprig $s "gone/item=world"
         sprig $s rm "gone/"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         [($dto.trash_size_bytes > 0) ($dto.trash_ratio > 0.0) ($dto.trash_ratio <= 1.0)]
     }}
     input: null
     expected: [true true true]
     runner: "value"}

    {name: "status-04-no-trash-gives-zero-ratio"
     iut: {|_| with-store {|s|
         sprig $s "keep/item=hello"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         [$dto.trash_size_bytes $dto.trash_ratio]
     }}
     input: null
     expected: [0 0.0]
     runner: "value"}

    {name: "status-05-per-root-entry-counts"
     iut: {|_| with-store {|s|
         sprig $s "todos/a=1"
         sprig $s "todos/b=2"
         sprig $s "working/c=3"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         let todos_row = ($dto.roots | where root == "todos" | first)
         let working_row = ($dto.roots | where root == "working" | first)
         [$todos_row.entries $working_row.entries]
     }}
     input: null
     expected: [2 1]
     runner: "value"}

    {name: "status-06-root-cat-lock-levels-reported"
     iut: {|_| with-store {|s|
         sprig $s "docs/item=content"
         sprig $s cat-lock "docs/" "2"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         let docs_row = ($dto.roots | where root == "docs" | first)
         $docs_row.cat_lock
     }}
     input: null
     expected: 2
     runner: "value"}

    {name: "status-07-trash-root-excluded-from-per-root-listing"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         sprig $s rm "a"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         ($dto.roots | any {|r| $r.root == "_trash"})
     }}
     input: null
     expected: false
     runner: "value"}

    {name: "status-08-format-flag-defaults-to-non-json-text-rendering"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         let out = (sprig $s status | str trim)
         (not ($out | str starts-with "{")) and ($out | str contains "store_path")
     }}
     input: null
     expected: true
     runner: "value"}

    # ── core JSON report shape ───────────────────────────────────────────────

    {name: "status-09-json-report-contains-core-health-keys-without-sources"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         [
             ("store_path" in ($dto | columns))
             ("store_size_bytes" in ($dto | columns))
             ("trash_size_bytes" in ($dto | columns))
             ("trash_ratio" in ($dto | columns))
             ("roots" in ($dto | columns))
             ("catalog_drift" in ($dto | columns))
         ]
     }}
     input: null
     expected: [true true true true true false]
     runner: "value"}

    # ── catalog drift (--sources) ────────────────────────────────────────────

    {name: "status-15-no-sources-flag-omits-catalog-drift-key"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         let dto = (sprig-raw $s "-f" "json" "status" | from json)
         ("catalog_drift" in ($dto | columns))
     }}
     input: null
     expected: false
     runner: "value"}

    {name: "status-16-source-newer-than-import-flags-stale"
     iut: {|_| with-store {|s| with-sources-dir {|dir|
         mkdir ($dir | path join "ops" "tool")
         "doc v1" | save --force ($dir | path join "ops" "tool" "doc.md")
         sprig $s "ops/tool/summary=Tool"
         sprig $s "ops/tool/source/path=ops/tool/doc.md"
         sprig $s "ops/tool/source/imported-at=2020-01-01T00:00:00Z"
         let dto = (sprig-raw $s "-f" "json" "status" "--sources" $dir | from json)
         let row = ($dto.catalog_drift | where dest == "ops/tool" | first)
         $row.status
     }}}
     input: null
     expected: "stale"
     runner: "value"}

    {name: "status-17-source-older-than-import-is-current"
     iut: {|_| with-store {|s| with-sources-dir {|dir|
         mkdir ($dir | path join "ops" "tool")
         "doc v1" | save --force ($dir | path join "ops" "tool" "doc.md")
         sprig $s "ops/tool/summary=Tool"
         sprig $s "ops/tool/source/path=ops/tool/doc.md"
         let future = ((date now) + 10hr | format date "%Y-%m-%dT%H:%M:%SZ")
         sprig $s $"ops/tool/source/imported-at=($future)"
         let dto = (sprig-raw $s "-f" "json" "status" "--sources" $dir | from json)
         let row = ($dto.catalog_drift | where dest == "ops/tool" | first)
         $row.status
     }}}
     input: null
     expected: "current"
     runner: "value"}

    {name: "status-18-templates-source-checked-without-name-segment"
     iut: {|_| with-store {|s| with-sources-dir {|dir|
         mkdir ($dir | path join "templates")
         "tpl v1" | save --force ($dir | path join "templates" "task.md")
         sprig $s "templates/summary=Task template"
         sprig $s "templates/source/path=templates/task.md"
         sprig $s "templates/source/imported-at=2020-01-01T00:00:00Z"
         let dto = (sprig-raw $s "-f" "json" "status" "--sources" $dir | from json)
         let row = ($dto.catalog_drift | where dest == "templates" | first)
         $row.status
     }}}
     input: null
     expected: "stale"
     runner: "value"}

    {name: "status-19-guides-name-source-checked"
     iut: {|_| with-store {|s| with-sources-dir {|dir|
         mkdir ($dir | path join "guides" "intro")
         "guide v1" | save --force ($dir | path join "guides" "intro" "doc.md")
         sprig $s "guides/intro/summary=Intro"
         sprig $s "guides/intro/source/path=guides/intro/doc.md"
         sprig $s "guides/intro/source/imported-at=2020-01-01T00:00:00Z"
         let dto = (sprig-raw $s "-f" "json" "status" "--sources" $dir | from json)
         let row = ($dto.catalog_drift | where dest == "guides/intro" | first)
         $row.status
     }}}
     input: null
     expected: "stale"
     runner: "value"}

    {name: "status-20-missing-source-file-reported-as-source-missing"
     iut: {|_| with-store {|s| with-sources-dir {|dir|
         sprig $s "ops/tool/summary=Tool"
         sprig $s "ops/tool/source/path=ops/tool/doc.md"
         sprig $s "ops/tool/source/imported-at=2020-01-01T00:00:00Z"
         let dto = (sprig-raw $s "-f" "json" "status" "--sources" $dir | from json)
         let row = ($dto.catalog_drift | where dest == "ops/tool" | first)
         $row.status
     }}}
     input: null
     expected: "source-missing"
     runner: "value"}

    {name: "status-21-entry-without-source-metadata-is-skipped"
     iut: {|_| with-store {|s| with-sources-dir {|dir|
         mkdir ($dir | path join "ops" "tool")
         "doc v1" | save --force ($dir | path join "ops" "tool" "doc.md")
         sprig $s "ops/tool/summary=Tool"
         let dto = (sprig-raw $s "-f" "json" "status" "--sources" $dir | from json)
         ($dto.catalog_drift | any {|r| $r.dest == "ops/tool"})
     }}}
     input: null
     expected: false
     runner: "value"}

    {name: "status-22-mutating-chain-store-size-observes-prior-write"
     iut: {|_| with-store {|s|
         let out = (sprig-raw $s "-f" "json" "a=1" "!" "status")
         let lines = ($out | lines)
         let json_start = ($lines | enumerate | where item == "{" | get index | first)
         let dto = ($lines | skip $json_start | str join "\n" | from json)
         let a_root_seen = ($dto.roots | any {|r| $r.root == "a"})
         [($dto.store_size_bytes > 0) $a_root_seen]
     }}
     input: null
     expected: [true true]
     runner: "value"}

    # ── invalid input ─────────────────────────────────────────────────────────

    {name: "status-23-read-only-does-not-take-lock"
     iut: {|_| with-store {|s|
         sprig $s "a=1"
         let lock = $"($s).lock"
         mkdir $lock
         let result = (sprig-raw-complete $s "status")
         let lock_still_exists = ($lock | path exists)
         rm --recursive --force $lock
         [$result.exit_code $lock_still_exists]
     }}
     input: null
     expected: [0 true]
     runner: "value"}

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
